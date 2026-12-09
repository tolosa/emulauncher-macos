import Foundation
import Testing
@testable import EmuLauncher

private struct Fixture {
    let root: URL
    let location: Location
    let roms: URL
    let gamelist: URL
    let title = "It's 100% & good $(test) 日本.zip"

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        location = Location(home: root.appendingPathComponent("ES-DE"), application: root.appendingPathComponent("ES-DE.app"))
        roms = root.appendingPathComponent("ROMs/nes")
        gamelist = location.home.appendingPathComponent("gamelists/nes/gamelist.xml")
        let systems = """
        <systemList><system><name>nes</name><fullname>Nintendo NES</fullname><path>%ROMPATH%/nes</path><extension>.zip .m3u</extension>
        <command label="First">/usr/bin/false %ROM%</command><command label="Per system">%EMULATOR_TEST% system %ROM%</command>
        <command label="Per game">%EMULATOR_TEST% game %ROM%</command></system>
        <system><name>empty</name><fullname>Empty</fullname><path>%ROMPATH%/empty</path><extension>.bin</extension></system></systemList>
        """
        try write(systems, location.definitions.appendingPathComponent("es_systems.xml"))
        try write("<ruleList><emulator name=\"TEST\"><rule type=\"staticpath\"><entry>/usr/bin/false</entry></rule></emulator></ruleList>",
                  location.definitions.appendingPathComponent("es_find_rules.xml"))
        try write("<ruleList><emulator name=\"TEST\"><rule type=\"staticpath\"><entry>/bin/echo</entry></rule></emulator></ruleList>",
                  location.custom.appendingPathComponent("es_find_rules.xml"))
        try write("<?xml version=\"1.0\"?>\n<string name=\"ROMDirectory\" value=\"\(roms.deletingLastPathComponent().path)\"/><bool name=\"AlternativeEmulatorPerGame\" value=\"true\"/>",
                  location.home.appendingPathComponent("settings/es_settings.xml"))
        try write("", roms.appendingPathComponent(title))
        try write("", roms.appendingPathComponent("discs.m3u/discs.m3u"))
        let xml = """
        <?xml version="1.0"?>
        <alternativeEmulator><label>Per system</label></alternativeEmulator>
        <gameList><!-- preserve this comment -->
        <game><path>./It's 100% &amp; good $(test) 日本.zip</path><name>Pokémon 日本</name>
        <unknown attr='a'><![CDATA[ a&b ]]></unknown><altemulator>Per game</altemulator><playcount>7</playcount><playtime>10</playtime><lastplayed>20201011T121314</lastplayed></game>
        </gameList>
        """
        try write(xml, gamelist)
    }

    func write(_ text: String, _ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Test func loadsLocalLibraryAndLaunchesLiteralArguments() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let c = try CatalogReader.load(f.location)
    #expect(c.issues.isEmpty)
    #expect(c.systems.count == 2)
    #expect(c.games.count == 2)
    #expect(c.platformsWithGames.map(\.id) == ["nes"])
    let system = try #require(c.systems.first { $0.id == "nes" })
    let game = try #require(c.recent.first)
    #expect(game.name == "Pokémon 日本")
    #expect(game.fields["unknown"] == " a&b ")
    let plan = try LaunchResolver.plan(game, system: system, catalog: c, location: f.location)
    #expect(plan.executable.path == "/bin/echo")
    #expect(plan.arguments == ["game", game.rom.path])
    let process = plan.process()
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    let directory = try #require(c.games.first { !$0.listed })
    let dirPlan = try LaunchResolver.plan(directory, system: system, catalog: c, location: f.location)
    #expect(dirPlan.arguments == ["system", directory.rom.appendingPathComponent("discs.m3u").path])
    #expect(directory.mediaPath == "discs.m3u")
}

@Test func mergesOnlyHistoryBytesIntoLatestGamelist() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let c = try CatalogReader.load(f.location)
    let game = try #require(c.recent.first)
    let system = try #require(c.systems.first { $0.id == "nes" })
    var original = try String(contentsOf: f.gamelist, encoding: .utf8)
    original = original.replacingOccurrences(of: "<playcount>7", with: "<playcount>11")
        .replacingOccurrences(of: "<name>Pokémon", with: "<name>New Name Pokémon")
    try f.write(original, f.gamelist)
    let end = Date()
    let values = try PlayHistory.save(.init(game: game, platform: system, ended: end, seconds: 37, maxHours: 8))
    let expected = original.replacingOccurrences(of: "<playcount>11", with: "<playcount>12")
        .replacingOccurrences(of: "<playtime>10", with: "<playtime>47")
        .replacingOccurrences(of: "20201011T121314", with: PlayHistory.timestampFormatter().string(from: end))
    #expect(values["playcount"] == "12")
    #expect(try String(contentsOf: f.gamelist, encoding: .utf8) == expected)
}

@Test func createsMinimalEntryAndRespectsTimeLimit() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let c = try CatalogReader.load(f.location)
    let game = try #require(c.games.first { !$0.listed })
    let system = try #require(c.systems.first { $0.id == "nes" })
    try f.write("<?xml version=\"1.0\"?><gameList/>", f.gamelist)
    let values = try PlayHistory.save(.init(game: game, platform: system, ended: .now, seconds: 4000, maxHours: 1))
    #expect(values["playtime"] == nil)
    let updated = try CatalogReader.load(f.location)
    #expect(updated.issues.isEmpty)
    #expect(updated.recent.first?.id == game.id)
    #expect(updated.recent.first?.fields["path"] == "./discs.m3u")
    #expect(updated.recent.first?.fields["name"] == nil)
}

@Test @MainActor func platformPinsSurviveReloadAndReopening() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let suite = "EmuLauncherTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let originalGamelist = try Data(contentsOf: f.gamelist)
    let store = LibraryStore(location: f.location, defaults: defaults)
    await store.start()

    #expect(store.pinnedPlatformIDs.isEmpty)
    let platform = try #require(store.catalog.platformsWithGames.first)
    store.togglePlatformPin(platform.id)
    await store.reload()
    #expect(store.pinnedPlatformIDs == [platform.id])

    let reopened = LibraryStore(location: f.location, defaults: defaults)
    #expect(reopened.pinnedPlatformIDs == [platform.id])
    reopened.togglePlatformPin(platform.id)
    #expect(LibraryStore(location: f.location, defaults: defaults).pinnedPlatformIDs.isEmpty)
    #expect(try Data(contentsOf: f.gamelist) == originalGamelist)
}

@Test @MainActor func loadsAndClearsESDEFavorites() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let original = try String(contentsOf: f.gamelist, encoding: .utf8)
        .replacingOccurrences(of: "<playcount>", with: "<favorite>true</favorite><playcount>")
    try f.write(original, f.gamelist)
    let store = LibraryStore(location: f.location)
    await store.start()

    let game = try #require(store.catalog.shelf(.favorites).first)
    #expect(game.isFavorite)
    #expect(store.catalog.shelf(.all, favoritesOnly: true).map(\.id) == [game.id])
    #expect(store.catalog.shelf(.platform("nes"), favoritesOnly: true).map(\.id) == [game.id])
    #expect(store.catalog.shelf(.recent, favoritesOnly: true).map(\.id) == [game.id])

    await store.toggleFavorite(game.id)

    #expect(store.errorMessage == nil)
    #expect(store.catalog.shelf(.favorites).isEmpty)
    #expect(store.catalog.shelf(.recent).first?.isFavorite == false)
    let expected = original.replacingOccurrences(of: "<favorite>true</favorite>", with: "<favorite>false</favorite>")
    #expect(try String(contentsOf: f.gamelist, encoding: .utf8) == expected)
    #expect(try CatalogReader.load(f.location).shelf(.favorites).isEmpty)
}

@Test @MainActor func favoritingAnUnlistedGameCreatesAnESDEEntry() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    try FileManager.default.removeItem(at: f.gamelist)
    let store = LibraryStore(location: f.location)
    await store.start()
    let game = try #require(store.catalog.games.first { $0.id.path == f.title })
    #expect(!game.listed)
    #expect(!game.isFavorite)

    await store.toggleFavorite(game.id)

    #expect(store.errorMessage == nil)
    #expect(store.catalog.shelf(.favorites).map(\.id) == [game.id])
    let reloaded = try CatalogReader.load(f.location)
    let favorite = try #require(reloaded.shelf(.favorites).first)
    #expect(reloaded.issues.isEmpty)
    #expect(favorite.id == game.id)
    #expect(favorite.fields == ["path": "./" + f.title, "favorite": "true"])
}

@Test func followsLinkedROMsSkipsExcludedDirectoriesAndCycles() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let external = f.root.appendingPathComponent("External")
    try f.write("", external.appendingPathComponent("A.zip"))
    try f.write("", external.appendingPathComponent("exclude/noload.txt"))
    try f.write("", external.appendingPathComponent("exclude/B.zip"))
    try FileManager.default.createSymbolicLink(at: external.appendingPathComponent("cycle"), withDestinationURL: f.roms)
    try FileManager.default.createSymbolicLink(at: f.roms.appendingPathComponent("link"), withDestinationURL: external)
    let c = try CatalogReader.load(f.location)
    #expect(c.games.count == 3)
    #expect(c.games.contains { $0.id.path == "link/A.zip" && $0.mediaPath == "link/A" })
}

@Test func totalsPlatformROMFilesIncludingGroupedAndLinkedDiscs() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let external = f.root.appendingPathComponent("External")
    let disc = f.roms.appendingPathComponent("discs.m3u/disc.bin")
    try f.write("ROM", f.roms.appendingPathComponent(f.title))
    try f.write("disc", disc)
    try f.write("disc 2", external.appendingPathComponent("disc2.bin"))
    let fm = FileManager.default
    try fm.createSymbolicLink(at: f.roms.appendingPathComponent("linked-disc.bin"), withDestinationURL: disc)
    try fm.createSymbolicLink(at: f.roms.appendingPathComponent("linked-folder"), withDestinationURL: external)
    try fm.createSymbolicLink(at: external.appendingPathComponent("cycle"), withDestinationURL: f.roms)

    let catalog = try CatalogReader.load(f.location)
    #expect(catalog.romBytesByPlatform == ["nes": 13])
}

@Test func recentlyPlayedIsLimitedAndNewestFirst() {
    var c = Catalog()
    let formatter = PlayHistory.timestampFormatter()
    for i in 0...107 {
        let name = String(i)
        let date = formatter.string(from: Date(timeIntervalSince1970: Double(1_650_000_000 + i)))
        c.games.append(Game(id: .init(system: "p", path: name), name: name, rom: URL(filePath: name),
                            mediaPath: name, listed: true, fields: i == 107 ? [:] : ["lastplayed": date]))
    }
    c.index()
    #expect(c.recent.count == 100)
    #expect(c.recent.first?.name == "106")
    #expect(c.recent.last?.name == "7")
}


@Test @MainActor func completingAProcessRecordsExactlyOneSession() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let emulator = f.root.appendingPathComponent("Test Emulator")
    try f.write("#!/bin/sh\n/bin/sleep 1\n", emulator)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: emulator.path)
    try f.write("<ruleList><emulator name=\"TEST\"><rule type=\"staticpath\"><entry>\(emulator.path)</entry></rule></emulator></ruleList>",
                f.location.custom.appendingPathComponent("es_find_rules.xml"))
    let store = LibraryStore(location: f.location)
    await store.start()
    let game = try #require(store.catalog.recent.first)
    store.launch(game)
    store.launch(game)
    #expect(store.activeGame == game.id)
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while store.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(30)) }
    #expect(store.errorMessage == nil)
    #expect(store.catalog.recent.first?.fields["playcount"] == "8")
    #expect(Int(store.catalog.recent.first?.fields["playtime"] ?? "") ?? 0 >= 11)
    #expect(try CatalogReader.load(f.location).recent.first?.fields["playcount"] == "8")
}

@Test func invalidOrDisappearingGamelistIsNeverOverwritten() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let c = try CatalogReader.load(f.location)
    let session = try FinishedSession(game: #require(c.recent.first), platform: #require(c.systems.first { $0.id == "nes" }),
                                      ended: .now, seconds: 10, maxHours: 8)
    let invalid = "<gameList><game>"
    try f.write(invalid, f.gamelist)
    #expect(throws: (any Error).self) { try PlayHistory.save(session) }
    #expect(try String(contentsOf: f.gamelist, encoding: .utf8) == invalid)
    try FileManager.default.removeItem(at: f.gamelist)
    #expect(throws: (any Error).self) { try PlayHistory.save(session) }
    #expect(!FileManager.default.fileExists(atPath: f.gamelist.path))
}
