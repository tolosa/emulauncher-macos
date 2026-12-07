import Foundation

struct EmulatorCommand: Sendable {
    let label: String
    let template: String
}

struct Platform: Identifiable, Sendable {
    let id: String
    let name: String
    let directory: URL
    let gamelist: URL
    let artwork: URL
    let extensions: Set<String>
    let commands: [EmulatorCommand]
    var alternative: String?

    func command(for game: Game, perGame: Bool) -> EmulatorCommand? {
        for label in [perGame ? game.fields["altemulator"] : nil, alternative].compactMap({ $0 }) {
            if let command = commands.first(where: { $0.label == label }) { return command }
        }
        return commands.first
    }
}

struct Game: Identifiable, Sendable {
    struct ID: Hashable, Sendable {
        let system: String
        let path: String
    }
    let id: ID
    var name: String
    let rom: URL
    let mediaPath: String
    var listed: Bool
    var fields: [String: String]
    var lastPlayed: String { fields["lastplayed"] ?? "" }
    var isFavorite: Bool { fields["favorite"] == "true" }
}

enum Shelf: Hashable {
    case all, recent, favorites, platform(String)

    var title: String {
        switch self {
        case .all: "All Games"
        case .recent: "Recently Played"
        case .favorites: "Favorites"
        case let .platform(id): id
        }
    }

    var symbolName: String {
        switch self {
        case .all: "square.grid.2x2"
        case .recent: "clock.arrow.circlepath"
        case .favorites: "heart"
        case .platform: "gamecontroller"
        }
    }
}

struct Location: Sendable {
    let home: URL
    let application: URL
    var resources: URL { application.appendingPathComponent("Contents/Resources") }
    var definitions: URL { resources.appendingPathComponent("resources/systems/macos") }
    var custom: URL { home.appendingPathComponent("custom_systems") }

    func definitionFiles(_ filename: String) -> [URL] {
        [definitions, custom].map { $0.appendingPathComponent(filename) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

struct Catalog: Sendable {
    var systems: [Platform] = []
    var games: [Game] = []
    var byPlatform: [String: [Game]] = [:]
    var romBytesByPlatform: [String: Int64] = [:]
    var recent: [Game] = []
    var media = URL(filePath: "/")
    var romRoot = URL(filePath: "/")
    var perGame = true
    var maxHours = 8
    var rules = FindRules()
    var issues: [String] = []

    var platformsWithGames: [Platform] {
        systems.filter { byPlatform[$0.id] != nil }
    }

    mutating func index() {
        games.sort {
            let order = ($0.fields["sortname"] ?? $0.name).localizedStandardCompare($1.fields["sortname"] ?? $1.name)
            if order != .orderedSame { return order == .orderedAscending }
            if $0.listed != $1.listed { return $0.listed }
            return ($0.id.system, $0.id.path) < ($1.id.system, $1.id.path)
        }
        byPlatform = Dictionary(grouping: games, by: \.id.system)
        recent = Array(games.filter { !$0.lastPlayed.isEmpty && $0.lastPlayed > "19700101T000000" }
            .sorted { $0.lastPlayed > $1.lastPlayed }.prefix(100))
    }

    func shelf(_ shelf: Shelf, favoritesOnly: Bool = false) -> [Game] {
        let games = switch shelf {
        case .all, .favorites: self.games
        case .recent: recent
        case .platform(let id): byPlatform[id] ?? []
        }
        return shelf == .favorites || favoritesOnly ? games.filter(\.isFavorite) : games
    }
}

func fileURL(_ path: String, relativeTo base: URL) -> URL {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath,
        relativeTo: URL(fileURLWithPath: base.path, isDirectory: true)).standardizedFileURL
}

func relativePath(_ file: URL, to directory: URL) -> String {
    let prefix = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
    return file.path.hasPrefix(prefix) ? String(file.path.dropFirst(prefix.count)) : file.path
}

