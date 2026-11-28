import SwiftUI

struct GameInspector: View {
    let game: Game
    let platform: Platform
    let store: LibraryStore
    private let labels = ["releasedate": "Released", "sortname": "Sort name", "kidgame": "Kid-friendly",
                          "nogamecount": "Exclude from count", "nomultiscrape": "Exclude from multi-scrape",
                          "altemulator": "Game emulator", "scraperid": "Scraper ID",
                          "controller": "Controller", "favorite": "Favorite"]
    private let featured = ["name", "desc", "playcount", "playtime", "lastplayed", "path"]
    private let order = ["developer", "publisher", "releasedate", "genre", "players", "rating"]

    private func date(_ raw: String, time: Bool) -> String {
        guard let date = PlayHistory.timestampFormatter().date(from: raw) else { return raw }
        return date.formatted(date: .abbreviated, time: time ? .shortened : .omitted)
    }

    private var playTime: String {
        let seconds = Int(game.fields["playtime"] ?? "") ?? 0
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Color(white: 0.105).aspectRatio(1.78, contentMode: .fit)
                    .overlay {
                        Artwork(request: .game(game, media: store.catalog.media, kinds: ["screenshots", "fanart", "titlescreens", "covers"], pixels: 700), mode: .fit)
                    }.clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 5) {
                    Text(platform.name).font(.caption.weight(.semibold)).foregroundStyle(Color.libraryAccent)
                    Text(game.name).font(.title2.bold()).textSelection(.enabled)
                }
                Button {
                    store.launch(game)
                } label: {
                    Label(store.activeGame == game.id ? "Playing" : "Launch Game", systemImage: "play.fill")
                        .fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent).tint(Color(red: 0.43, green: 0.33, blue: 0.76))
                .controlSize(.large).disabled(store.busy)
                if let emulator = platform.command(for: game, perGame: store.catalog.perGame) {
                    row("Emulator", emulator.label)
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Play history").font(.headline)
                    HStack(spacing: 30) {
                        metric("Play time", playTime)
                        metric("Sessions", game.fields["playcount"] ?? "0")
                    }
                    row("Last played", game.lastPlayed.isEmpty ? "Never" : date(game.lastPlayed, time: true))
                }
                if let description = game.fields["desc"], !description.isEmpty {
                    Divider()
                    Text(description).font(.callout).foregroundStyle(.secondary)
                        .lineSpacing(3).textSelection(.enabled)
                }
                Divider()
                Text("Game details").font(.headline)
                let keys = order.filter { game.fields[$0] != nil } + game.fields.keys.filter { !featured.contains($0) && !order.contains($0) }.sorted()
                ForEach(keys, id: \.self) { key in
                    let raw = game.fields[key] ?? ""
                    row(labels[key] ?? key.capitalized, formatted(raw, key: key))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("ROM path").font(.caption).foregroundStyle(.secondary)
                    Text(game.fields["path"] ?? game.rom.path).font(.caption.monospaced())
                        .foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(game.id)
    }

    private func formatted(_ raw: String, key: String) -> String {
        if key == "releasedate" { return date(raw, time: false) }
        if key == "rating", let value = Double(raw) { return value.formatted(.percent.precision(.fractionLength(0...1))) }
        if raw == "true" { return "Yes" }
        if raw == "false" { return "No" }
        return raw
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Text(text).multilineTextAlignment(.trailing).textSelection(.enabled)
        }.font(.callout)
    }
}

