import SwiftUI

struct GameInspector: View {
    let game: Game
    let platform: Platform
    let store: LibraryStore
    @Binding var pinnedGameID: Game.ID?
    @State private var romSize: Int64?
    private let metadata: [String: (title: String, icon: String)] = [
        "releasedate": ("Released", "calendar"),
        "players": ("Players", "person.2"),
        "rating": ("Rating", "star"),
        "developer": ("Developer", "hammer"),
        "publisher": ("Publisher", "building.2"),
        "sortname": ("Sort name", "textformat.abc"),
        "kidgame": ("Kid-friendly", "figure.child"),
        "hidden": ("Hidden", "eye.slash"),
        "nogamecount": ("Exclude from count", "number"),
        "nomultiscrape": ("Exclude from multi-scrape", "arrow.trianglehead.clockwise"),
        "altemulator": ("Game emulator", "switch.2"),
        "scraperid": ("Scraper ID", "tag"),
        "controller": ("Controller", "gamecontroller")
    ]
    private let releaseFields = ["releasedate", "players"]
    private let flagFields = ["kidgame", "hidden", "nogamecount", "nomultiscrape"]
    private let credits = ["developer", "publisher"]
    private let featured = ["name", "genre", "desc", "playcount", "playtime", "lastplayed", "path", "favorite"]
    private let fieldColumns = [GridItem(.flexible(), spacing: 10, alignment: .topLeading),
                                GridItem(.flexible(), alignment: .topLeading)]

    private var genres: [String] {
        let separators = CharacterSet(charactersIn: "/;|").union(.newlines)
        let parts = (game.fields["genre"] ?? "").components(separatedBy: separators)
        var seen: Set<String> = []
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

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
                        .onGeometryChange(for: Bool.self) { geometry in
                            geometry.frame(in: .scrollView(axis: .vertical)).maxY <= 0
                        } action: { titleScrolledPastTop in
                            if titleScrolledPastTop {
                                pinnedGameID = game.id
                            } else if pinnedGameID == game.id {
                                pinnedGameID = nil
                            }
                        }
                    let genres = genres
                    if !genres.isEmpty {
                        GenrePillLayout(spacing: 6) {
                            ForEach(genres, id: \.self) { genre in
                                Text(genre)
                                    .font(.caption.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.primary.opacity(0.08), in: .capsule)
                            }
                        }
                        .padding(.top, 2)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Genres")
                    }
                }
                HStack(spacing: 8) {
                    let title = game.isFavorite ? "Remove from Favorites" : "Add to Favorites"
                    Button {
                        Task { await store.toggleFavorite(game.id) }
                    } label: {
                        Label(title, systemImage: game.isFavorite ? "heart.fill" : "heart")
                            .labelStyle(.iconOnly)
                            .fontWeight(.semibold)
                            .padding(.horizontal, 6)
                    }
                    .tint(.favoriteAccent)
                    .disabled(!store.canToggleFavorite)
                    .help(title)

                    Button {
                        store.launch(game)
                    } label: {
                        Label(store.activeGame == game.id ? "Playing" : "Launch", systemImage: "play.fill")
                            .fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .tint(Color(red: 0.43, green: 0.33, blue: 0.76))
                    .disabled(store.busy)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                Divider()
                playHistory
                Divider()
                details
                if let description = game.fields["desc"], !description.isEmpty {
                    Divider()
                    Text(description).font(.callout).foregroundStyle(.secondary)
                        .lineSpacing(3).textSelection(.enabled)
                }
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollEdgeEffectStyle(pinnedGameID == game.id ? .hard : .automatic, for: .top)
        .task(id: game.rom) {
            romSize = nil
            let bytes = await Task.detached(priority: .utility) { [url = game.rom] () -> Int64? in
                let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values?.isRegularFile == true, let size = values?.fileSize else { return nil }
                return Int64(size)
            }.value
            if !Task.isCancelled { romSize = bytes }
        }
        .id(game.id)
    }

    private var playHistory: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Play history").font(.headline)
            LazyVGrid(columns: fieldColumns, alignment: .leading, spacing: 8) {
                field("Play time", icon: "clock", value: playTime, valueFont: .title3.weight(.semibold))
                    .monospacedDigit()
                field("Sessions", icon: "play.circle", value: game.fields["playcount"] ?? "0",
                      valueFont: .title3.weight(.semibold))
                    .monospacedDigit()
            }
            field("Last played", icon: "calendar.badge.clock",
                  value: game.lastPlayed.isEmpty ? "Never" : date(game.lastPlayed, time: true))
        }
    }

    private var details: some View {
        let releaseKeys = releaseFields.filter(hasMetadata)
        let reserved = Set(featured + releaseFields + ["rating"] + flagFields + credits)
        let remainingKeys = game.fields.keys.filter { !reserved.contains($0) && hasMetadata($0) }.sorted()

        return VStack(alignment: .leading, spacing: 9) {
            Text("Game details").font(.headline)
            if !releaseKeys.isEmpty {
                LazyVGrid(columns: fieldColumns, alignment: .leading, spacing: 8) {
                    ForEach(releaseKeys, id: \.self, content: metadataField)
                }
            }
            LazyVGrid(columns: fieldColumns, alignment: .leading, spacing: 8) {
                if hasMetadata("rating") {
                    metadataField("rating")
                } else {
                    field("Rating", icon: "star", value: "Unrated")
                }
                field("ROM file size", icon: "internaldrive",
                      value: romSize?.formatted(.byteCount(style: .file)) ?? "—")
                ForEach(flagFields.filter(hasMetadata), id: \.self, content: metadataField)
            }
            ForEach(credits.filter(hasMetadata) + remainingKeys, id: \.self, content: metadataField)
            if let emulator = platform.command(for: game, perGame: store.catalog.perGame) {
                field("Emulator", icon: "desktopcomputer", value: emulator.label)
            }
            field("ROM path", icon: "doc", value: game.fields["path"] ?? game.rom.path,
                  valueFont: .caption.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    private func hasMetadata(_ key: String) -> Bool {
        game.fields[key]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private func metadataField(_ key: String) -> some View {
        let fieldInfo = metadata[key] ?? (title: key.capitalized, icon: "info.circle")
        return field(fieldInfo.title, icon: fieldInfo.icon, value: formatted(game.fields[key] ?? "", key: key))
    }

    private func formatted(_ raw: String, key: String) -> String {
        if key == "releasedate" { return date(raw, time: false) }
        if key == "rating", let value = Double(raw) { return value.formatted(.percent.precision(.fractionLength(0...1))) }
        if raw == "true" { return "Yes" }
        if raw == "false" { return "No" }
        return raw
    }

    private func field(_ title: String, icon: String, value: String, valueFont: Font = .callout) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(value)
                .font(valueFont)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .help(title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

private struct GenrePillLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = pillFrames(width: proposal.width, subviews: subviews)
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? frames.map(\.maxX).max() ?? 0
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = pillFrames(width: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func pillFrames(width: CGFloat?, subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        return subviews.map { subview in
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if let width, x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            return frame
        }
    }
}
