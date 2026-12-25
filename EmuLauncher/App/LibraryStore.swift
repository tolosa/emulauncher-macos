import AppKit
import Observation

@MainActor @Observable
final class LibraryStore {
    private static let pinnedPlatformIDsKey = "pinnedPlatformIDs"

    var catalog = Catalog()
    var loading = false
    var errorMessage: String?
    var activeGame: Game.ID?
    var pending: FinishedSession?
    var saving = false
    private(set) var savingFavorite = false
    private var process: Process?
    private var initialized = false
    private(set) var revision = 0
    private(set) var reloadID = 0
    private(set) var location: Location
    private(set) var pinnedPlatformIDs: Set<Platform.ID>
    private let defaults: UserDefaults

    init(location source: Location? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pinnedPlatformIDs = Set(defaults.stringArray(forKey: Self.pinnedPlatformIDsKey) ?? [])
        if let source { location = source; return }
        let home = defaults.string(forKey: "dataFolder") ?? NSHomeDirectory() + "/ES-DE"
        let app = defaults.string(forKey: "esApplication") ??
            ["/Applications/ES-DE.app", NSHomeDirectory() + "/Applications/ES-DE.app"].first { FileManager.default.fileExists(atPath: $0) } ?? "/Applications/ES-DE.app"
        location = Location(home: URL(fileURLWithPath: home), application: URL(fileURLWithPath: app))
    }

    func togglePlatformPin(_ id: Platform.ID) {
        if pinnedPlatformIDs.contains(id) {
            pinnedPlatformIDs.remove(id)
        } else {
            pinnedPlatformIDs.insert(id)
        }
        defaults.set(pinnedPlatformIDs.sorted(), forKey: Self.pinnedPlatformIDsKey)
    }

    func start() async {
        guard !initialized else { return }
        initialized = true
        await reload()
    }

    func reload() async {
        guard !busy else { return }
        loading = true
        defer { loading = false }
        do {
            let source = location
            let next = try await Task.detached(priority: .userInitiated) { try CatalogReader.load(source) }.value
            await Artwork.clearCache()
            catalog = next
            reloadID += 1
            revision += 1
            if !next.issues.isEmpty { errorMessage = next.issues.joined(separator: "\n\n") }
        } catch { errorMessage = error.localizedDescription }
    }

    func choose(application: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = !application
        panel.canChooseFiles = application
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = application ? "Choose ES-DE.app" : "Choose your ES-DE data folder"
        if application { panel.allowedContentTypes = [.applicationBundle] }
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.defaults.set(url.path, forKey: application ? "esApplication" : "dataFolder")
            self.location = Location(home: application ? self.location.home : url,
                                     application: application ? url : self.location.application)
            self.catalog = Catalog()
            Task { await self.reload() }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: finish) }
        else { panel.begin(completionHandler: finish) }
    }

    var busy: Bool { loading || activeGame != nil || pending != nil || savingFavorite }
    var canToggleFavorite: Bool { !loading && !savingFavorite }

    func toggleFavorite(_ id: Game.ID) async {
        guard canToggleFavorite,
              let game = catalog.games.first(where: { $0.id == id }),
              let platform = catalog.systems.first(where: { $0.id == id.system }) else { return }
        savingFavorite = true
        defer { savingFavorite = false }
        do {
            let value = String(!game.isFavorite)
            let fields = try await Task.detached {
                try GamelistWriter.update(game, platform: platform) { _ in [("favorite", value)] }
            }.value
            updateMetadata(fields, for: id)
        } catch { errorMessage = "Couldn’t update the favorite for \(game.name).\n\n\(error.localizedDescription)" }
    }

    func revealInFinder(_ game: Game) {
        let rom = game.rom
        if !NSWorkspace.shared.selectFile(rom.path, inFileViewerRootedAtPath: rom.deletingLastPathComponent().path) {
            errorMessage = "Couldn’t reveal the ROM for \(game.name).\n\n\(rom.path)"
        }
    }

    func launch(_ game: Game) {
        guard !busy, let system = catalog.systems.first(where: { $0.id == game.id.system }) else { return }
        do {
            let plan = try LaunchResolver.plan(game, system: system, catalog: catalog, location: location)
            let child = plan.process()
            let start = ContinuousClock.now
            let limit = catalog.maxHours
            child.terminationHandler = { [weak self] child in
                let elapsed = Int(start.duration(to: .now).components.seconds)
                let end = Date()
                Task { @MainActor in
                    guard let self else { return }
                    self.process = nil
                    self.activeGame = nil
                    if child.terminationStatus != 0 && elapsed < 5 {
                        self.errorMessage = "\(system.command(for: game, perGame: self.catalog.perGame)?.label ?? "The emulator") exited with status \(child.terminationStatus) before the session started."
                        return
                    }
                    self.pending = FinishedSession(game: game, platform: system, ended: end, seconds: elapsed, maxHours: limit)
                    await self.savePending()
                }
            }
            try child.run()
            process = child
            activeGame = game.id
        } catch { errorMessage = error.localizedDescription }
    }

    func savePending() async {
        guard let session = pending, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let values = try await Task.detached { try PlayHistory.save(session) }.value
            updateMetadata(values, for: session.game.id)
            pending = nil
        } catch { errorMessage = "Couldn’t save the session for \(session.game.name).\n\n\(error.localizedDescription)" }
    }

    private func updateMetadata(_ fields: [String: String], for id: Game.ID) {
        guard let index = catalog.games.firstIndex(where: { $0.id == id }) else { return }
        catalog.games[index].listed = true
        catalog.games[index].fields.merge(fields) { _, new in new }
        catalog.index()
        revision += 1
    }
}

