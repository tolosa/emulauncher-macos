import Foundation
import Testing
@testable import EmuLauncher

// Opt-in, read-only integration check against an installed ES-DE library.
@Test(.enabled(if: ProcessInfo.processInfo.environment["CHECK_LOCAL_ESDE"] == "1"))
func readsInstalledMacLibrary() throws {
    let location = Location(home: URL(fileURLWithPath: NSHomeDirectory() + "/ES-DE"),
                            application: URL(fileURLWithPath: "/Applications/ES-DE.app"))
    let c = try CatalogReader.load(location)
    #expect(!c.games.isEmpty)
    #expect(c.issues.isEmpty)
    print("Loaded \(c.games.count) games on \(c.byPlatform.count) populated platforms from \(c.systems.count) system definitions.")
    var ready: [String] = []
    for system in c.systems {
        guard let game = c.byPlatform[system.id]?.first else { continue }
        if let plan = try? LaunchResolver.plan(game, system: system, catalog: c, location: location) {
            ready.append("\(system.id) → \(plan.executable.lastPathComponent)")
        }
    }
    print("Resolved local launch commands: " + ready.joined(separator: ", "))
}
