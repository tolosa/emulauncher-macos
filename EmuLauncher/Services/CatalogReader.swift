import Foundation

enum CatalogReader {
    static func load(_ location: Location) throws -> Catalog {
        let fm = FileManager.default
        guard fm.fileExists(atPath: location.home.path) else {
            throw LibraryError("Choose your ES-DE data folder. It normally contains gamelists, downloaded_media, and settings.")
        }
        let settingsFile = location.home.appendingPathComponent("settings/es_settings.xml")
        var settings: [String: String] = [:]
        if fm.fileExists(atPath: settingsFile.path) {
            let fragment = try ESXML.read(settingsFile)
            for node in (fragment.child("settings") ?? fragment).children {
                if let key = node.attributes["name"] { settings[key] = node.attributes["value"] }
            }
        }
        func settingPath(_ key: String, fallback: String) -> URL {
            let value = settings[key].flatMap { $0.isEmpty ? nil : $0 } ?? fallback
            return fileURL(value.replacingOccurrences(of: "%ESPATH%", with: location.application.appendingPathComponent("Contents/MacOS").path), relativeTo: location.home)
        }
        var library = Catalog()
        library.media = settingPath("MediaDirectory", fallback: location.home.appendingPathComponent("downloaded_media").path)
        library.romRoot = settingPath("ROMDirectory", fallback: "~/ROMs")
        library.perGame = settings["AlternativeEmulatorPerGame"] != "false"
        library.maxHours = min(24, max(0, Int(settings["MaxPlayTimeTracking"] ?? "") ?? 8))
        library.rules = try FindRules(location: location)

        let userThemes = settingPath("UserThemeDirectory", fallback: location.home.appendingPathComponent("themes").path)
        let canvasLogos = userThemes.appendingPathComponent("canvas-es-de/_inc/carousel-icons-logo/color")
        let linearArtwork = location.resources.appendingPathComponent("themes/linear-es-de/system/systemart")
        var systems: [String: Platform] = [:]
        var arcade: Set<String> = []
        for file in location.definitionFiles("es_systems.xml") {
            guard let list = try ESXML.read(file).child("systemList") else { throw LibraryError("Missing systemList in \(file.path).") }
            if list.child("loadExclusive") != nil { systems.removeAll(); arcade.removeAll() }
            for node in list.children where node.name == "system" {
                guard let id = node["name"], !id.isEmpty, !id.contains("/"), id != ".", id != "..",
                      let path = node["path"] else { continue }
                let directory = fileURL(path.replacingOccurrences(of: "%ROMPATH%", with: library.romRoot.path)
                    .replacingOccurrences(of: "%ESPATH%", with: location.application.appendingPathComponent("Contents/MacOS").path), relativeTo: library.romRoot)
                let ids = (node["platform"] ?? "").lowercased().split { $0.isWhitespace || $0 == "," }
                if ids.contains("arcade") || ids.contains("neogeo") { arcade.insert(id) } else { arcade.remove(id) }
                let artworkName = (node["theme"] ?? id) + ".webp"
                let canvasLogo = canvasLogos.appendingPathComponent(artworkName)
                let artwork = fm.fileExists(atPath: canvasLogo.path) ? canvasLogo : linearArtwork.appendingPathComponent(artworkName)
                systems[id] = Platform(id: id, name: node["fullname"] ?? id, directory: directory,
                    gamelist: location.home.appendingPathComponent("gamelists/\(id)/gamelist.xml"),
                    artwork: artwork,
                    extensions: Set((node["extension"] ?? "").split(whereSeparator: \.isWhitespace).map { $0.lowercased() }),
                    commands: node.children.filter { $0.name == "command" }.map {
                        EmulatorCommand(label: $0.attributes["label"] ?? "Default", template: $0.text)
                    })
            }
        }
        guard !systems.isEmpty else { throw LibraryError("Choose the ES-DE application that contains your macOS system definitions.") }

        for var system in systems.values.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            try Task.checkCancellation()
            do {
                let games = try readGames(platform: &system, settings: settings)
                library.games.append(contentsOf: games)
            } catch { library.issues.append("\(system.name) — \(error.localizedDescription)") }
            library.systems.append(system)
        }
        try applyArcadeNames(to: &library.games, platforms: arcade, resources: location.resources,
                            stripExtra: settings["MAMENameStripExtraInfo"] != "false")
        library.index()
        for system in library.platformsWithGames {
            try Task.checkCancellation()
            let externalROMs = library.shelf(.platform(system.id)).filter { $0.id.path.hasPrefix("/") }.map(\.rom)
            library.romBytesByPlatform[system.id] = romBytes(in: [system.directory] + externalROMs)
        }
        let populated = Set(library.byPlatform.keys)
        library.systems = library.systems.filter { populated.contains($0.id) } + library.systems.filter { !populated.contains($0.id) }
        return library
    }

    private static func romBytes(in roots: [URL]) -> Int64 {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let directoryKeys = Array(keys)
        var visited: Set<String> = []
        var total: Int64 = 0

        // Normalize roots and link targets to the same physical paths returned by directory listings.
        func resolved(_ file: URL) -> URL? {
            file.withUnsafeFileSystemRepresentation { path in
                guard let path, let target = realpath(path, nil) else { return nil }
                defer { free(target) }
                return URL(fileURLWithFileSystemRepresentation: target, isDirectory: false, relativeTo: nil)
            }
        }

        func visit(_ file: URL) {
            guard visited.insert(file.path).inserted,
                  let values = try? file.resourceValues(forKeys: keys) else { return }
            if values.isSymbolicLink == true {
                if let target = resolved(file) { visit(target) }
            } else if values.isDirectory == true {
                let contents = try? fm.contentsOfDirectory(at: file, includingPropertiesForKeys: directoryKeys)
                for child in contents ?? [] { visit(child) }
            } else if values.isRegularFile == true, let bytes = values.fileSize {
                total += Int64(bytes)
            }
        }

        for root in roots.compactMap(resolved) { visit(root) }
        return total
    }

    private static func applyArcadeNames(to games: inout [Game], platforms: Set<String>, resources: URL, stripExtra: Bool) throws {
        let directory = resources.appendingPathComponent("resources/MAME")
        guard games.contains(where: { platforms.contains($0.id.system) }) else { return }
        var assets: Set<String> = []
        for name in ["mamebioses.xml", "mamedevices.xml"] {
            let file = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: file.path) {
                try ESXML.forEachTopLevel(in: file) { assets.insert($0.text) }
            }
        }
        games.removeAll { platforms.contains($0.id.system) && assets.contains($0.rom.deletingPathExtension().lastPathComponent) }
        let indices = games.indices.filter { platforms.contains(games[$0].id.system) && games[$0].fields["name"]?.isEmpty != false }
        let needed = Set(indices.map { games[$0].name })
        let file = directory.appendingPathComponent("mamenames.xml")
        guard !needed.isEmpty, FileManager.default.fileExists(atPath: file.path) else { return }
        var names: [String: String] = [:]
        try ESXML.forEachTopLevel(in: file) { node in
            if let id = node["mamename"], needed.contains(id), let name = node["realname"] {
                names[id] = stripExtra ? name.components(separatedBy: " (").first : name
            }
        }
        for index in indices { if let name = names[games[index].name] { games[index].name = name } }
    }

    private static func readGames(platform: inout Platform, settings: [String: String]) throws -> [Game] {
        let fm = FileManager.default
        var metadata: [String: [String: String]] = [:]
        var hiddenFolders: Set<String> = []
        let showHidden = settings["ShowHiddenGames"] == "true"
        if fm.fileExists(atPath: platform.gamelist.path) {
            let fragment = try ESXML.read(platform.gamelist)
            guard let list = fragment.child("gameList") else { throw LibraryError("Missing gameList in \(platform.gamelist.path).") }
            platform.alternative = (fragment.child("alternativeEmulator") ?? list.child("alternativeEmulator"))?["label"]
            for node in list.children {
                guard let path = node["path"], !path.isEmpty else { continue }
                let relative = relativePath(fileURL(path, relativeTo: platform.directory), to: platform.directory)
                if node.name == "folder", node["hidden"] == "true" { hiddenFolders.insert(relative) }
                guard node.name == "game" else { continue }
                var fields: [String: String] = [:]
                for field in node.children { fields[field.name] = field.text }
                metadata[relative] = fields
            }
        }
        let paths: [String]
        if settings["ParseGamelistOnly"] == "true" {
            paths = Array(metadata.keys)
        } else {
            paths = scan(platform, showDotFiles: settings["ShowHiddenFiles"] == "true")
        }
        return paths.compactMap { path in
            let fields = metadata[path] ?? [:]
            if !showHidden && (fields["hidden"] == "true" || hiddenFolders.contains(where: { path.hasPrefix($0 + "/") })) { return nil }
            let rom = fileURL(path, relativeTo: platform.directory)
            let isDirectory = (try? rom.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            let title = fields["name"].flatMap { $0.isEmpty ? nil : $0 } ?? rom.deletingPathExtension().lastPathComponent
            return Game(id: .init(system: platform.id, path: path), name: title, rom: rom,
                        mediaPath: isDirectory ? path : (path as NSString).deletingPathExtension,
                        listed: metadata[path] != nil, fields: fields)
        }
    }

    // Keep the logical path to a linked ROM folder for matching media and metadata.
    // Only compare physical paths along the active branch to break symlink cycles.
    private static func scan(_ platform: Platform, showDotFiles: Bool) -> [String] {
        let fm = FileManager.default
        var paths: [String] = []
        func visit(_ directory: URL, ancestors: Set<String>) {
            let physical = directory.resolvingSymlinksInPath().path
            guard !ancestors.contains(physical),
                  let entries = try? fm.contentsOfDirectory(atPath: directory.path),
                  !entries.contains("noload.txt") else { return }
            let branch = ancestors.union([physical])
            for name in entries where !name.hasPrefix("._") && (showDotFiles || !name.hasPrefix(".")) {
                let file = directory.appendingPathComponent(name, isDirectory: false)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: file.path, isDirectory: &isDir) else { continue }
                if platform.extensions.contains("." + file.pathExtension.lowercased()) {
                    paths.append(relativePath(file, to: platform.directory))
                } else if isDir.boolValue {
                    visit(file, ancestors: branch)
                }
            }
        }
        visit(platform.directory, ancestors: [])
        return paths
    }
}

