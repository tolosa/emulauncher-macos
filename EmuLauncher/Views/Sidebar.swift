import SwiftUI

struct Sidebar: View {
    let catalog: Catalog
    let pinnedPlatformIDs: Set<Platform.ID>
    @Binding var shelf: Shelf?
    let togglePlatformPin: (Platform.ID) -> Void

    var body: some View {
        let platforms = catalog.platformsWithGames
        let pinned = platforms.filter { pinnedPlatformIDs.contains($0.id) }
        List(selection: $shelf) {
            Section {
                ForEach([Shelf.all, .recent, .favorites], id: \.self) { item in
                    Label(item.title, systemImage: item.symbolName).tag(item)
                }
            }
            if !pinned.isEmpty {
                Section("Pinned") {
                    platformRows(pinned)
                }
            }
            Section("Platforms") {
                platformRows(platforms.filter { !pinnedPlatformIDs.contains($0.id) })
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 195, ideal: 245, max: 330)
    }

    private func platformRows(_ platforms: [Platform]) -> some View {
        ForEach(platforms) { system in
            let isPinned = pinnedPlatformIDs.contains(system.id)
            HStack(spacing: 3) {
                Color.clear.frame(width: 36, height: 23)
                    .overlay {
                        Artwork(request: .platform(system.artwork), fallbackSize: 17)
                            .frame(width: 36, height: 32)
                    }
                Text(system.name).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 3)
                Text((catalog.byPlatform[system.id]?.count ?? 0).formatted())
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.leading, -5)
            .contentShape(.rect)
            .contextMenu {
                Button(isPinned ? "Unpin Platform" : "Pin Platform", systemImage: isPinned ? "pin.slash" : "pin") {
                    togglePlatformPin(system.id)
                }
            }
            .help(system.name)
            .tag(Shelf.platform(system.id))
        }
    }
}

