import SwiftUI

struct GameInspector: View {
    let game: Game
    let platform: Platform
    let store: LibraryStore
    @Binding var pinnedGameID: Game.ID?
    @State private var romSize: Int64?
    private let fieldNames = [
        "developer": "Developer", "publisher": "Publisher", "sortname": "Sort name",
        "kidgame": "Kid-friendly", "hidden": "Hidden", "nogamecount": "Exclude from count",
        "nomultiscrape": "Exclude from multi-scrape", "altemulator": "Game emulator",
        "scraperid": "Scraper ID", "controller": "Controller"
    ]
    private let creditKeys = ["developer", "publisher"]

    private var additionalKeys: [String] {
        let featured: Set<String> = ["name", "genre", "desc", "playcount", "playtime", "lastplayed",
                                     "path", "favorite", "releasedate", "players", "rating"]
        return game.fields.keys.filter { !featured.contains($0) && !creditKeys.contains($0) && hasMetadata($0) }.sorted()
    }

    private var genres: [String] {
        let separators = CharacterSet(charactersIn: "/;|").union(.newlines)
        let parts = (game.fields["genre"] ?? "").components(separatedBy: separators)
        var seen: Set<String> = []
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var lastPlayed: String {
        guard !game.lastPlayed.isEmpty else { return "Never played" }
        guard let date = PlayHistory.timestampFormatter().date(from: game.lastPlayed) else { return game.lastPlayed }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .wide))
    }

    private var playTime: String {
        let seconds = Int(game.fields["playtime"] ?? "") ?? 0
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
    }

    var body: some View {
        GeometryReader { geometry in
            inspectorContent(toolbarHeight: geometry.safeAreaInsets.top)
                .ignoresSafeArea(.container, edges: .top)
        }
    }

    private func inspectorContent(toolbarHeight: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Artwork(request: .game(game, media: store.catalog.media,
                                       kinds: ["screenshots", "fanart", "titlescreens", "covers"], pixels: 760),
                        fallback: nil)
                    .frame(maxWidth: .infinity)
                    .background(Color(white: 0.105))
                    .frame(minHeight: toolbarHeight, alignment: .top)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 13) {
                    identity
                    if hasMetadata("releasedate") || hasMetadata("players") || hasMetadata("rating") {
                        quickFacts
                    }
                    actions
                    if let description = game.fields["desc"], hasMetadata("desc") {
                        Text(description).font(.callout).foregroundStyle(.secondary)
                            .lineSpacing(2).textSelection(.enabled)
                    }
                    section("Play History") { playHistory }
                    let credits = creditKeys.filter(hasMetadata)
                    if !credits.isEmpty {
                        section("Credits") { labeledFields(credits) }
                    }
                    let other = additionalKeys
                    if !other.isEmpty {
                        section("Game Details") { labeledFields(other) }
                    }
                    section("Emulator & ROM") { emulatorAndROM }
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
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

    private var identity: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(platform.name).font(.caption.weight(.semibold)).foregroundStyle(Color.libraryAccent)
            Text(game.name).font(.title.bold()).textSelection(.enabled)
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
                Text(genres.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var quickFacts: some View {
        WrappingRow(spacing: 10) {
            if let release = game.fields["releasedate"], hasMetadata("releasedate") {
                let parsed = PlayHistory.timestampFormatter().date(from: release)
                let fullDate = parsed?.formatted(date: .abbreviated, time: .omitted) ?? release
                field("Released", icon: "calendar", value: parsed?.formatted(.dateTime.year()) ?? release)
                    .help("Released \(fullDate)")
                    .accessibilityValue(fullDate)
            }
            if let players = game.fields["players"], hasMetadata("players") {
                let value = switch Int(players) {
                case 1: "1 player"
                case .some: "\(players) players"
                case nil: players
                }
                field("Players", icon: "person.2", value: value)
            }
            let rating = game.fields["rating"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !rating.isEmpty {
                let percent = Double(rating)?.formatted(.percent.precision(.fractionLength(0...1)))
                field("Rating", icon: "star", value: percent ?? rating)
            }
        }
    }

    private var actions: some View {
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
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider()
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var playHistory: some View {
        let count = game.fields["playcount"] ?? "0"
        let sessions = count == "1" ? "1 session" : "\(count) sessions"
        return VStack(alignment: .leading, spacing: 5) {
            Text("\(Text(playTime).font(.body.weight(.semibold)).foregroundStyle(.primary)) across \(sessions)")
                .monospacedDigit()
            field("Last played", icon: "clock.arrow.circlepath", value: lastPlayed)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private func labeledFields(_ keys: [String]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 9, verticalSpacing: 5) {
            ForEach(keys, id: \.self) { key in
                GridRow(alignment: .firstTextBaseline) {
                    Text(fieldNames[key] ?? key.capitalized).foregroundStyle(.secondary)
                    let raw = game.fields[key] ?? ""
                    Text(raw == "true" ? "Yes" : raw == "false" ? "No" : raw)
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var emulatorAndROM: some View {
        VStack(alignment: .leading, spacing: 6) {
            WrappingRow(spacing: 10) {
                if let emulator = platform.command(for: game, perGame: store.catalog.perGame) {
                    field("Emulator", icon: "desktopcomputer", value: emulator.label)
                }
                field("ROM file size", icon: "internaldrive",
                      value: romSize?.formatted(.byteCount(style: .file)) ?? "—")
            }
            field("ROM path", icon: "folder", value: game.fields["path"] ?? game.rom.path,
                  valueFont: .caption.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    private func hasMetadata(_ key: String) -> Bool {
        game.fields[key]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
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

private struct WrappingRow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = itemFrames(width: proposal.width, subviews: subviews)
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? frames.map(\.maxX).max() ?? 0
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = itemFrames(width: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func itemFrames(width: CGFloat?, subviews: Subviews) -> [CGRect] {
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
