import Darwin
import Foundation

enum GamelistWriter {
    static func update(_ game: Game, platform: Platform, fields: (Element?) throws -> [(String, String)]) throws -> [String: String] {
        let file = platform.gamelist.resolvingSymlinksInPath()
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Lock the directory so the lock survives atomic file replacement.
        let folder = open(directory.path, O_RDONLY | O_DIRECTORY)
        guard folder >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(folder) }
        guard flock(folder, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { flock(folder, LOCK_UN) }

        let original = try existing(file)
        var data = original ?? Data("<?xml version=\"1.0\"?>\n<gameList>\n</gameList>\n".utf8)
        let document = try ESXML.parse(data)
        guard let list = document.child("gameList") else { throw LibraryError("The gamelist has no gameList element.") }
        let matches = list.children.filter {
            guard $0.name == "game", let path = $0["path"] else { return false }
            return relativePath(fileURL(path, relativeTo: platform.directory), to: platform.directory) == game.id.path
        }
        guard matches.count <= 1 else { throw LibraryError("More than one gamelist entry matches this ROM.") }
        let entry = matches.first
        if entry == nil && game.listed { throw LibraryError("The selected game was removed from its gamelist.") }

        let updates = try fields(entry)
        patch(&data, list: list, entry: entry, path: game.id.path, updates: updates)
        guard try existing(file) == original else {
            throw LibraryError("ES-DE changed this gamelist while saving. Retry to merge the change into the latest version.")
        }
        if data != original { try data.write(to: file, options: .atomic) }
        return Dictionary(uniqueKeysWithValues: updates)
    }

    private static func existing(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private static func patch(_ data: inout Data, list: Element, entry: Element?, path: String, updates: [(String, String)]) {
        var edits: [(Range<Int>, String)] = []
        var inserted = ""
        for (tag, value) in updates {
            let text = "<\(tag)>\(escape(value))</\(tag)>"
            if let element = entry?.child(tag) {
                edits.append((element.begin..<element.end, text))
            } else { inserted += "\n\t\t" + text }
        }
        if let entry {
            if !inserted.isEmpty { edits.append((entry.closing..<entry.closing, inserted + "\n\t")) }
        } else {
            let relative = path.hasPrefix("/") ? path : "./" + path
            let game = "\t<game>\n\t\t<path>\(escape(relative))</path>\(inserted)\n\t</game>\n"
            if list.closing == list.end { // ES-DE may serialize an empty <gameList/>.
                edits.append((list.end - 2..<list.end, ">\n" + game + "</gameList>"))
            } else { edits.append((list.closing..<list.closing, game)) }
        }
        for (range, text) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            data.replaceSubrange(range, with: text.utf8)
        }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
