import Foundation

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
        try GamelistWriter.update(session.game, platform: session.platform) { game in
            func total(_ tag: String, adding delta: Int) throws -> String {
                let existing = game?[tag] ?? "0"
                guard let value = Int(existing), value >= 0, value <= Int.max - delta else {
                    throw LibraryError("The existing \(tag) value is invalid. The gamelist was left intact.")
                }
                return String(value + delta)
            }
            var fields = [("playcount", try total("playcount", adding: 1))]
            if session.maxHours > 0 && (session.maxHours == 24 || session.seconds <= session.maxHours * 3600) {
                fields.append(("playtime", try total("playtime", adding: max(0, session.seconds))))
            }
            let lastPlayed = max(game?["lastplayed"] ?? "", timestampFormatter().string(from: session.ended))
            fields.append(("lastplayed", lastPlayed))
            return fields
        }
    }
}

