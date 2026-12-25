import SwiftUI

struct ContentView: View {
    @Bindable var store: LibraryStore
    @State private var shelf: Shelf? = .all
    @State private var selection: Game.ID?
    @State private var pinnedGameID: Game.ID?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @AppStorage("showInspector") private var showInspector = true
    @AppStorage("coverWidth") private var coverWidth = 145.0
    @State private var query = ""
    @State private var searchTerm = ""
    @State private var searchFocusRequest = 0
    @State private var favoritesOnly = false
    @State private var visible: [Game] = []
    @State private var shelfTitleScrolledOut = false

    private let coverWidthRange = 100.0...215.0
    private let coverWidthStep = 10.0

    private var platform: Platform? {
        guard case let .platform(id) = shelf else { return nil }
        return store.catalog.systems.first { $0.id == id }
    }

    private var currentShelf: Shelf { shelf ?? .all }

    private var title: String { platform?.name ?? currentShelf.title }

    private var showingFavorites: Bool { favoritesOnly || shelf == .favorites }

    private var searchScope: String {
        guard favoritesOnly && currentShelf != .favorites else { return title }
        return currentShelf == .all ? Shelf.favorites.title : "\(title) (favorites only)"
    }

    var body: some View {
        let requestedTerm = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let game = visible.first { $0.id == selection }
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar(catalog: store.catalog, pinnedPlatformIDs: store.pinnedPlatformIDs,
                    shelf: $shelf, togglePlatformPin: store.togglePlatformPin)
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
                    let platform = platform
                    let coverPlatforms = Dictionary(uniqueKeysWithValues: store.catalog.systems.map { ($0.id, $0) })
                    GameGrid(title: title, games: visible, media: store.catalog.media, coverWidth: coverWidth,
                             coverPlatforms: coverPlatforms,
                             platformCount: shelf == .all && searchTerm.isEmpty && !showingFavorites ? store.catalog.byPlatform.count : nil,
                             platformArtwork: platform?.artwork,
                             platformROMBytes: platform.flatMap { store.catalog.romBytesByPlatform[$0.id] },
                             platformPin: platform.map { system in
                                 (store.pinnedPlatformIDs.contains(system.id), { store.togglePlatformPin(system.id) })
                             },
                             searchTerm: searchTerm, searchScope: searchScope, favoritesOnly: showingFavorites,
                             onTitleScrollChange: { shelfTitleScrolledOut = $0 },
                             selection: $selection, launch: store.launch, revealInFinder: store.revealInFinder,
                             canToggleFavorite: store.canToggleFavorite, toggleFavorite: store.toggleFavorite)
                        .id(currentShelf)
                        .id(store.reloadID)
                }
            }
            .toolbar(removing: .title)
            .scrollEdgeEffectStyle(.hard, for: .top)
            .toolbar { gamesToolbar(for: game) }
        }
        .inspector(isPresented: $showInspector) {
            Group {
                if let game, let platform = store.catalog.systems.first(where: { $0.id == game.id.system }) {
                    GameInspector(game: game, platform: platform, store: store, pinnedGameID: $pinnedGameID)
                } else {
                    ContentUnavailableView("Select a game", systemImage: "sidebar.right")
                }
            }
            .inspectorColumnWidth(min: 240, ideal: 292, max: 380)
            .toolbar {
                if showInspector {
                    gameActionsItem(for: game, placement: .automatic)
                    if let game, game.id == pinnedGameID {
                        ToolbarItem {
                            Text(game.name)
                                .font(.headline)
                                .lineLimit(1)
                                .frame(maxWidth: 170, alignment: .leading)
                                .padding(.leading, 10)
                                .help(game.name)
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                    ToolbarSpacer(.flexible)
                    gameDetailsItem(placement: .automatic)
                }
            }
        }
        .frame(minWidth: 850, minHeight: 530)
        .focusedSceneValue(\.focusLibrarySearch, { searchFocusRequest += 1 })
        .focusedSceneValue(\.gameDetailsVisibility, $showInspector)
        .focusedSceneValue(\.selectedGame, game)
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
            updateGames()
        }
        .onChange(of: shelf) {
            shelfTitleScrolledOut = false
            updateGames()
        }
        .onChange(of: store.reloadID) { shelfTitleScrolledOut = false }
        .onChange(of: selection) { pinnedGameID = nil }
        .onChange(of: favoritesOnly) { updateGames() }
        .task(id: requestedTerm) {
            if !requestedTerm.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled, searchTerm != requestedTerm else { return }
            searchTerm = requestedTerm
            updateGames()
        }
    }

    @ToolbarContentBuilder
    private func gamesToolbar(for game: Game?) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            let toolbarTitle = shelfTitleScrolledOut ? title : "EmuLauncher"
            HStack(spacing: 6) {
                Group {
                    if !shelfTitleScrolledOut {
                        Image(nsImage: NSApplication.shared.applicationIconImage)
                            .resizable()
                            .scaledToFit()
                    } else if let platform {
                        Artwork(request: .platform(platform.artwork), fallbackSize: 22)
                    } else {
                        Image(systemName: currentShelf.symbolName)
                            .font(.system(size: 22))
                    }
                }
                .frame(width: 40, height: 32)
                .accessibilityHidden(true)
                Text(toolbarTitle)
                    .font(.headline)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .help(toolbarTitle)
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible, placement: .navigation)
        ToolbarItem(placement: .primaryAction) {
            let title = shelf == .favorites ? "Showing Favorites" : (favoritesOnly ? "Clear Favorites Filter" : "Show Only Favorites")
            Button(title, systemImage: showingFavorites ? "heart.fill" : "heart") {
                favoritesOnly.toggle()
            }
            .labelStyle(.iconOnly)
            .tint(.primary)
            .disabled(shelf == .favorites || store.catalog.systems.isEmpty)
            .help(title)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 4) {
                Button {
                    coverWidth = max(coverWidthRange.lowerBound, coverWidth - coverWidthStep)
                } label: {
                    Label("Decrease Cover Size", systemImage: "minus")
                        .font(.caption)
                        .frame(width: 18, height: 24)
                        .contentShape(.rect)
                }
                .disabled(coverWidth <= coverWidthRange.lowerBound)
                .help("Decrease Cover Size")

                Slider(value: $coverWidth, in: coverWidthRange)
                    .frame(width: 78)
                    .controlSize(.small)
                    .accessibilityLabel("Cover size")
                    .help("Cover size")

                Button {
                    coverWidth = min(coverWidthRange.upperBound, coverWidth + coverWidthStep)
                } label: {
                    Label("Increase Cover Size", systemImage: "plus")
                        .font(.caption)
                        .frame(width: 18, height: 24)
                        .contentShape(.rect)
                }
                .disabled(coverWidth >= coverWidthRange.upperBound)
                .help("Increase Cover Size")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .padding(.horizontal, 5)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            ToolbarSearchField(text: $query, focusRequest: searchFocusRequest)
                .frame(width: 180, height: 36)
        }
        if !showInspector {
            ToolbarSpacer(.fixed, placement: .primaryAction)
            gameActionsItem(for: game, placement: .primaryAction)
            ToolbarSpacer(.fixed, placement: .primaryAction)
            gameDetailsItem(placement: .primaryAction)
        }
    }

    private func gameActionsItem(for game: Game?, placement: ToolbarItemPlacement) -> some ToolbarContent {
        ToolbarItem(placement: placement) {
            Menu("Game Actions", systemImage: "ellipsis") {
                Button("Reveal in Finder") {
                    if let game { store.revealInFinder(game) }
                }
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .tint(.primary)
            .disabled(game == nil)
            .help("Game Actions")
        }
    }

    private func gameDetailsItem(placement: ToolbarItemPlacement) -> some ToolbarContent {
        ToolbarItem(placement: placement) {
            let title = showInspector ? "Hide Game Details" : "Show Game Details"
            Button(title, systemImage: "sidebar.right") {
                showInspector.toggle()
            }
            .labelStyle(.iconOnly)
            .tint(.primary)
            .help(title)
        }
    }

    private func updateGames() {
        let games = store.catalog.shelf(currentShelf, favoritesOnly: favoritesOnly)
        visible = searchTerm.isEmpty ? games : games.filter { $0.name.localizedStandardContains(searchTerm) }
        if !visible.contains(where: { $0.id == selection }) { selection = visible.first?.id }
    }
}

private struct ToolbarSearchField: NSViewRepresentable {
    @Binding var text: String
    var focusRequest: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, focusRequest: focusRequest)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.setAccessibilityLabel("Search")
        field.controlSize = .large
        field.sendsSearchStringImmediately = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text {
            field.stringValue = text
        }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            field.window?.makeFirstResponder(field)
        }
    }

    final class Coordinator: NSObject {
        let text: Binding<String>
        var focusRequest: Int

        init(text: Binding<String>, focusRequest: Int) {
            self.text = text
            self.focusRequest = focusRequest
        }

        @objc func searchChanged(_ field: NSSearchField) {
            text.wrappedValue = field.stringValue
        }
    }
}

