import SwiftUI

struct GameGrid: View {
    let title: String
    let games: [Game]
    let media: URL
    let coverWidth: CGFloat
    let coverPlatforms: [String: Platform]
    let platformCount: Int?
    let platformArtwork: URL?
    let platformROMBytes: Int64?
    let platformPin: (isPinned: Bool, toggle: () -> Void)?
    let searchTerm: String
    let searchScope: String
    let favoritesOnly: Bool
    let onTitleScrollChange: (Bool) -> Void
    @Binding var selection: Game.ID?
    let launch: (Game) -> Void
    let revealInFinder: (Game) -> Void
    let canToggleFavorite: Bool
    let toggleFavorite: (Game.ID) async -> Void
    @FocusState private var focused: Bool
    @State private var titleHeight: CGFloat = 0

    private let headerTopPadding: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header.padding(.top, headerTopPadding).id("library-header")
                        if games.isEmpty {
                            if searchTerm.isEmpty {
                                emptyShelf.frame(minHeight: 280)
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: coverWidth), spacing: 18)],
                                      alignment: .leading, spacing: 20) {
                                ForEach(games) { game in
                                    VStack(spacing: 8) {
                                        cover(for: game)
                                        Text(game.name).font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(selection == game.id ? Color.libraryAccent : .primary)
                                            .lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
                                    }
                                    .contentShape(Rectangle()).help(game.name)
                                    .onTapGesture(count: 2) { selection = game.id; launch(game) }
                                    .onTapGesture { selection = game.id; focused = true }
                                    .contextMenu {
                                        Button("Launch") { selection = game.id; launch(game) }
                                        Button(game.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                                            Task { await toggleFavorite(game.id) }
                                        }
                                        .disabled(!canToggleFavorite)
                                        Button("Reveal in Finder") { revealInFinder(game) }
                                    }
                                    .id(game.id)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 26).padding(.bottom, 26)
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    titleHeight > 0 && geometry.contentOffset.y + geometry.contentInsets.top >= headerTopPadding + titleHeight
                } action: { _, scrolledOut in
                    onTitleScrollChange(scrolledOut)
                }
                .onChange(of: searchTerm) { scroll.scrollTo("library-header", anchor: .top) }
                .onChange(of: favoritesOnly) { scroll.scrollTo("library-header", anchor: .top) }
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(.return) {
                    guard let game = games.first(where: { $0.id == selection }) else { return .ignored }
                    launch(game)
                    return .handled
                }
                .onMoveCommand { direction in
                    guard !games.isEmpty else { return }
                    let columns = max(1, Int((geometry.size.width - 52 + 18) / (coverWidth + 18)))
                    let index = games.firstIndex(where: { $0.id == selection }) ?? 0
                    let step: Int
                    switch direction {
                    case .left: step = -1
                    case .right: step = 1
                    case .up: step = -columns
                    case .down: step = columns
                    @unknown default: return
                    }
                    let next = games[min(games.count - 1, max(0, index + step))]
                    selection = next.id
                    scroll.scrollTo(next.id)
                }
            }
        }
    }

    private func cover(for game: Game) -> some View {
        let coverShape = RoundedRectangle(cornerRadius: 7)
        let platform = coverPlatforms[game.id.system]
        let request = ArtRequest.game(game, media: media, kinds: ["covers", "3dboxes", "miximages", "screenshots"], pixels: 448)
        return ArtworkImage(request: request) { image in
            Color.primary.opacity(0.05)
                .aspectRatio(0.76, contentMode: .fit)
                .overlay {
                    if let image {
                        image.aspectRatio(contentMode: .fit)
                            .shadow(color: .black.opacity(0.50), radius: 3)
                    } else if let platform {
                        Artwork(request: .platform(platform.artwork, pixels: 112), fallbackSize: 36)
                            .frame(width: 70, height: 70)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(platform.name)
                            .accessibilityAddTraits(.isImage)
                    } else {
                        Image(systemName: "gamecontroller")
                            .font(.system(size: 70, weight: .light))
                            .foregroundStyle(.secondary.opacity(0.6))
                    }
                }
                .clipShape(coverShape)
                .overlay {
                    if selection == game.id {
                        coverShape.strokeBorder(Color.libraryAccent, lineWidth: 2.5)
                    }
                }
                .overlay {
                    coverBadges(for: game, platform: image != nil && platformArtwork == nil ? platform : nil)
                }
        }
    }

    @ViewBuilder
    private func coverBadges(for game: Game, platform: Platform?) -> some View {
        if game.isFavorite || platform != nil {
            GeometryReader { geometry in
                let scale = min(1, geometry.size.width / 120, geometry.size.height / 44)
                Color.clear
                    .overlay(alignment: .topLeading) {
                        if game.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 13 * scale, weight: .semibold))
                                .foregroundStyle(Color.favoriteAccent)
                                .frame(width: 24 * scale, height: 24 * scale)
                                .background(.regularMaterial, in: .rect(cornerRadius: 6 * scale))
                                .accessibilityLabel("Favorite")
                                .padding(5 * scale)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let platform {
                            Artwork(request: .platform(platform.artwork), fallbackSize: 15 * scale)
                                .frame(width: 34 * scale, height: 34 * scale)
                                .background(.regularMaterial, in: .rect(cornerRadius: 6 * scale))
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(platform.name)
                                .accessibilityAddTraits(.isImage)
                                .padding(5 * scale)
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private var emptyShelf: some View {
        if favoritesOnly {
            ContentUnavailableView("No favorites here", systemImage: "heart")
        } else if title == "Recently Played" {
            ContentUnavailableView("No recent sessions", systemImage: "clock",
                                   description: Text("Played games appear here after a session."))
        } else {
            ContentUnavailableView("No games here", systemImage: "gamecontroller",
                                   description: Text("No games match this view."))
        }
    }

    private var header: some View {
        let artworkWidth: CGFloat = 88
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 32, weight: .bold)).tracking(-1)
                if let platformPin {
                    let actionTitle = platformPin.isPinned ? "Unpin Platform" : "Pin Platform"
                    let glass: Glass = platformPin.isPinned ? .regular.tint(.libraryAccent) : .clear
                    Button(action: platformPin.toggle) {
                        Label(actionTitle, systemImage: platformPin.isPinned ? "pin.fill" : "pin")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 24)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(glass.interactive(), in: .circle)
                    .help(actionTitle)
                }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                titleHeight = height
            }
            .contextMenu {
                if let platformPin {
                    Button(platformPin.isPinned ? "Unpin Platform" : "Pin Platform",
                           systemImage: platformPin.isPinned ? "pin.slash" : "pin", action: platformPin.toggle)
                }
            }
            HStack(spacing: 7) {
                if searchTerm.isEmpty {
                    Text("\(games.count.formatted()) \(games.count == 1 ? "game" : "games")")
                    if let count = platformCount, count > 0 {
                        Text("·")
                        Text("\(count) \(count == 1 ? "platform" : "platforms")")
                    }
                    if let bytes = platformROMBytes {
                        Text("·").accessibilityHidden(true)
                        Text(bytes, format: .byteCount(style: .file))
                    }
                } else if games.isEmpty {
                    Text("No matches in \(searchScope)")
                } else {
                    Text("\(games.count.formatted()) \(games.count == 1 ? "match" : "matches") in \(searchScope)")
                }
            }.font(.callout).foregroundStyle(.secondary)
        }
        .padding(.trailing, platformArtwork == nil ? 0 : artworkWidth + 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) {
            if let platformArtwork {
                GeometryReader { geometry in
                    Artwork(request: .platform(platformArtwork, pixels: 192), fallbackSize: geometry.size.height)
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .trailing)
                }
                .frame(width: artworkWidth)
                .accessibilityHidden(true)
            }
        }
    }
}

extension Color {
    static let libraryAccent = Color(red: 0.72, green: 0.67, blue: 1)
    static let favoriteAccent = Color(red: 0.85, green: 0.23, blue: 0.38)
}

