import SwiftUI

struct Sidebar: View {
    let catalog: Catalog
    @Binding var shelf: Shelf?

    var body: some View {
        List(selection: $shelf) {
            Section {
                ForEach([Shelf.all, .recent, .favorites], id: \.self) { item in
                    Label(item.title, systemImage: item.symbolName).tag(item)
                }
            }
            Section("Platforms") {
                ForEach(catalog.platformsWithGames) { system in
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
                    .help(system.name)
                    .tag(Shelf.platform(system.id))
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 195, ideal: 245, max: 330)
    }
}

