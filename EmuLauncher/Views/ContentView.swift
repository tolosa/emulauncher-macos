import SwiftUI

struct ContentView: View {
    @Bindable var store: LibraryStore
    @State private var shelf: Shelf? = .all
    @State private var selection: Game.ID?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @AppStorage("showInspector") private var showInspector = true
    @AppStorage("coverWidth") private var coverWidth = 145.0
    @State private var query = ""
    @State private var visible: [Game] = []
    @State private var refreshID = 0

    private var title: String {
        switch shelf ?? .all {
        case .all: "All Games"
        case .recent: "Recently Played"
        case let .platform(id): store.catalog.systems.first(where: { $0.id == id })?.name ?? id
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar(catalog: store.catalog, shelf: $shelf)
        } detail: {
            Group {
                if store.loading && store.catalog.systems.isEmpty {
                    ProgressView("Reading ES-DE library…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.catalog.systems.isEmpty {
                    ContentUnavailableView {
                        Label("Connect your ES-DE library", systemImage: "externaldrive")
                    } description: {
                        Text("Choose the ES-DE data folder containing your gamelists and downloaded media.")
                    } actions: {
                        Button("Choose Data Folder…") { store.choose(application: false) }
                        Button("Choose ES-DE Application…") { store.choose(application: true) }
                    }
                } else {
                    GameGrid(title: title, games: visible, media: store.catalog.media, coverWidth: coverWidth,
                             platformCount: shelf == .all && query.isEmpty ? store.catalog.byPlatform.count : nil,
                             selection: $selection, launch: store.launch)
                        .id(refreshID)
                }
            }
            .inspector(isPresented: $showInspector) {
                Group {
                    if let id = selection, let game = visible.first(where: { $0.id == id }),
                       let platform = store.catalog.systems.first(where: { $0.id == id.system }) {
                        GameInspector(game: game, platform: platform, store: store)
                    } else {
                        ContentUnavailableView("Select a game", systemImage: "sidebar.right")
                    }
                }.inspectorColumnWidth(min: 240, ideal: 292, max: 380)
            }
        }
        .frame(minWidth: 850, minHeight: 530)
        .searchable(text: $query, placement: .toolbar, prompt: "Search games")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.3x3.fill").font(.caption)
                    Slider(value: $coverWidth, in: 100...215).frame(width: 78).controlSize(.small)
                }.padding(.horizontal, 5).help("Cover size")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Game Information", systemImage: "sidebar.right") { showInspector.toggle() }
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
        .safeAreaInset(edge: .bottom) {
            if store.pending != nil && !store.saving {
                HStack {
                    Text("Session history is waiting to be saved.")
                    Button("Retry Save") { Task { await store.savePending() } }
                }.padding(8).glassEffect()
            }
        }
        .alert("EmuLauncher", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .onChange(of: store.revision, initial: true) {
            if case let .platform(id) = shelf, store.catalog.byPlatform[id] == nil {
                shelf = .all
            }
            refreshID += 1
            updateGames()
        }
        .onChange(of: shelf) { refreshID += 1; updateGames() }
        .onChange(of: query) { refreshID += 1; updateGames() }
    }

    private func updateGames() {
        let games = store.catalog.shelf(shelf ?? .all)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        visible = term.isEmpty ? games : games.filter { $0.name.localizedStandardContains(term) }
        if !visible.contains(where: { $0.id == selection }) { selection = visible.first?.id }
    }
}

