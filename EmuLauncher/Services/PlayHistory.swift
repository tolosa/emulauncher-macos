import Foundation
import Darwin

struct FinishedSession: Sendable {
    let game: Game
    let platform: Platform
    let ended: Date
    let seconds: Int
    let maxHours: Int
}

enum PlayHistory {
    static func timestampFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        return formatter
    }

    static func save(_ session: FinishedSession) throws -> [String: String] {
        let file = session.platform.gamelist.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Lock the containing directory so the lock survives atomic inode replacement
        // and so tracking never leaves a sidecar file inside ES-DE.
        let folder = open(file.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY)
        guard folder >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(folder) }
        guard flock(folder, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { flock(folder, LOCK_UN) }
        let old = try existing(file)
        let (updated, fields) = try patch(old, session: session)
        guard try existing(file) == old else {
            throw LibraryError("ES-DE changed this gamelist while saving. Retry to merge the session into the latest version.")
        }
        try updated.write(to: file, options: .atomic)
        return fields
    }

    private static func existing(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private static func patch(_ original: Data?, session: FinishedSession) throws -> (Data, [String: String]) {
        var data = original ?? Data("<?xml version=\"1.0\"?>\n<gameList>\n</gameList>\n".utf8)
        let document = try ESXML.parse(data)
        guard let list = document.child("gameList") else { throw LibraryError("The gamelist has no gameList element.") }
        let matches = list.children.filter {
            guard $0.name == "game", let path = $0["path"] else { return false }
            return relativePath(fileURL(path, relativeTo: session.platform.directory), to: session.platform.directory) == session.game.id.path
        }
        guard matches.count <= 1 else { throw LibraryError("More than one gamelist entry matches this ROM.") }
        let game = matches.first
        if game == nil && session.game.listed { throw LibraryError("The selected game was removed from its gamelist during play.") }
        func total(_ tag: String, adding delta: Int) throws -> String {
            let existing = game?[tag] ?? "0"
            guard let value = Int(existing), value >= 0, value <= Int.max - delta else {
                throw LibraryError("The existing \(tag) value is invalid. The gamelist was left intact.")
            }
            return String(value + delta)
        }
        let lastPlayed = max(game?["lastplayed"] ?? "", timestampFormatter().string(from: session.ended))
        var fields = ["playcount": try total("playcount", adding: 1), "lastplayed": lastPlayed]
        if session.maxHours > 0 && (session.maxHours == 24 || session.seconds <= session.maxHours * 3600) {
            fields["playtime"] = try total("playtime", adding: max(0, session.seconds))
        }
        var edits: [(Range<Int>, String)] = []
        var inserted = ""
        for tag in ["playcount", "playtime", "lastplayed"] {
            guard let value = fields[tag] else { continue }
            let text = "<\(tag)>\(value)</\(tag)>"
            if let element = game?.child(tag) {
                edits.append((element.begin..<element.end, text))
            } else { inserted += "\n\t\t" + text }
        }
        if let game {
            if !inserted.isEmpty { edits.append((game.closing..<game.closing, inserted + "\n\t")) }
        } else {
            let path = session.game.id.path
            let escaped = (path.hasPrefix("/") ? path : "./" + path)
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            let entry = "\t<game>\n\t\t<path>\(escaped)</path>\(inserted)\n\t</game>\n"
            if list.closing == list.end { // ES-DE may have serialized an empty <gameList/>.
                edits.append((list.end - 2..<list.end, ">\n" + entry + "</gameList>"))
            } else { edits.append((list.closing..<list.closing, entry)) }
        }
        for (range, text) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            data.replaceSubrange(range, with: text.utf8)
        }
        return (data, fields)
    }
}

