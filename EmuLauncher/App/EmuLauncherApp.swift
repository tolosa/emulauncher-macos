import SwiftUI

extension FocusedValues {
    @Entry var focusLibrarySearch: (() -> Void)?
    @Entry var gameDetailsVisibility: Binding<Bool>?
    @Entry var selectedGame: Game?
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var library: LibraryStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { sender.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let library else { return .terminateNow }
        if library.saving || library.savingFavorite { return .terminateCancel }
        if library.activeGame != nil {
            let alert = NSAlert()
            alert.messageText = "A game session is running"
            alert.informativeText = "Keep EmuLauncher open to record the full session. You can close its window while playing."
            alert.addButton(withTitle: "Keep Tracking")
            alert.addButton(withTitle: "Quit Without Saving")
            return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
        }
        if library.pending != nil {
            let alert = NSAlert()
            alert.messageText = "A session still needs to be saved"
            alert.informativeText = "Return to EmuLauncher to retry saving your play history."
            alert.addButton(withTitle: "Return")
            alert.addButton(withTitle: "Discard and Quit")
            return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
        }
        return .terminateNow
    }
}

@main
struct EmuLauncherApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = LibraryStore()

    var body: some Scene {
        Window("EmuLauncher", id: "library") {
            ContentView(store: store)
                .preferredColorScheme(.dark)
                .tint(.libraryAccent)
                .task { delegate.library = store; await store.start() }
        }
        .defaultSize(width: 1370, height: 850)
        .commands {
            SidebarCommands()
            LibrarySearchCommands()
            GameDetailsCommands()
            GameCommands(store: store)
            CommandGroup(after: .newItem) {
                Button("Reload Library") { Task { await store.reload() } }
                    .keyboardShortcut("r").disabled(store.busy)
                Divider()
                Button("Choose ES-DE Data Folder…") { store.choose(application: false) }.disabled(store.busy)
                Button("Choose ES-DE Application…") { store.choose(application: true) }.disabled(store.busy)
            }
        }
    }
}

private struct GameCommands: Commands {
    let store: LibraryStore
    @FocusedValue(\.selectedGame) private var game

    var body: some Commands {
        CommandMenu("Game") {
            Button("Reveal in Finder") {
                if let game { store.revealInFinder(game) }
            }
            .disabled(game == nil)
        }
    }
}

private struct LibrarySearchCommands: Commands {
    @FocusedValue(\.focusLibrarySearch) private var focusLibrarySearch

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Search Games") { focusLibrarySearch?() }
                .keyboardShortcut("f")
                .disabled(focusLibrarySearch == nil)
        }
    }
}

private struct GameDetailsCommands: Commands {
    @FocusedValue(\.gameDetailsVisibility) private var gameDetailsVisibility

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button(gameDetailsVisibility?.wrappedValue == true ? "Hide Game Details" : "Show Game Details") {
                gameDetailsVisibility?.wrappedValue.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(gameDetailsVisibility == nil)
        }
    }
}

