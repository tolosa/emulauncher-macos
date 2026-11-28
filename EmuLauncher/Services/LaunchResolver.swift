import Foundation
import Darwin

struct FindRules: Sendable {
    struct Entry: Sendable {
        let type: String
        let path: String
    }
    var emulators: [String: [Entry]] = [:]
    var cores: [String: [Entry]] = [:]

    init() {}
    init(location: Location) throws {
        for url in location.definitionFiles("es_find_rules.xml") {
            guard let list = try ESXML.read(url).child("ruleList") else { throw LibraryError("Missing ruleList in \(url.path).") }
            for node in list.children {
                guard let name = node.attributes["name"] else { continue }
                let entries = node.children.flatMap { rule in
                    rule.children.filter { $0.name == "entry" }.map {
                        Entry(type: rule.attributes["type"] ?? "", path: $0.text)
                    }
                }
                if node.name == "core" { cores[name] = entries }
                if node.name == "emulator" { emulators[name] = entries }
            }
        }
    }
}

struct LaunchPlan: Sendable {
    let executable: URL
    let arguments: [String]
    let directory: URL?
    var environment: [String: String] = [:]

    func process() -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }
}

enum LaunchResolver {

    // Tokenize the configuration before substituting filenames. Spaces, quotes and
    // shell characters in a ROM name must travel as part of one literal argument.
    static func words(_ input: String) throws -> [String] {
        var result: [String] = [], token = ""
        var quote: Character?, escape = false, active = false
        for c in input {
            if escape {
                if quote == "\"" && !["\"", "\\", "$", "\u{60}"].contains(c) { token.append("\\") }
                token.append(c)
                escape = false
            } else if c == "\\" && quote != "'" {
                escape = true
                active = true
            } else if let current = quote {
                if c == current { quote = nil } else { token.append(c) }
            } else if c == "\"" || c == "'" {
                quote = c
                active = true
            } else if c.isWhitespace {
                if active { result.append(token); token = ""; active = false }
            } else {
                token.append(c)
                active = true
            }
        }
        guard !escape, quote == nil else { throw LibraryError("Unclosed quote or escape in the ES-DE launch command.") }
        if active { result.append(token) }
        return result
    }

    private static func executable(_ path: String) -> URL? {
        let expanded = (path as NSString).expandingTildeInPath
        let search = ((ProcessInfo.processInfo.environment["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")
            .split(separator: ":").map { String($0) + "/" + expanded }
        for candidate in expanded.hasPrefix("/") ? [expanded] : search {
            let url = URL(fileURLWithPath: candidate)
            if url.pathExtension == "app", let executable = Bundle(url: url)?.executableURL { return executable }
            var directory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate, isDirectory: &directory), !directory.boolValue,
               FileManager.default.isExecutableFile(atPath: candidate) { return url }
        }
        return nil
    }

    private static func resolveEmulator(_ entries: [FindRules.Entry], esPath: String, romRoot: String) throws -> [String]? {
        for type in ["systempath", "staticpath"] {
            for entry in entries where entry.type == type {
                let parts = entry.path.components(separatedBy: "|")
                let path = parts[0].replacingOccurrences(of: "%ESPATH%", with: esPath)
                    .replacingOccurrences(of: "%ROMPATH%", with: romRoot)
                let pattern = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
                let candidates: [String]
                if type == "staticpath" && pattern.lastPathComponent.contains("*") {
                    let parent = pattern.deletingLastPathComponent()
                    candidates = ((try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? [])
                        .filter { fnmatch(pattern.lastPathComponent, $0, 0) == 0 }
                        .map { parent.appendingPathComponent($0).path }
                } else { candidates = [path] }
                guard let binary = candidates.lazy.compactMap({ executable($0) }).first else { continue }
                if parts.count > 1 { return try words(parts.dropFirst().joined(separator: "|")) }
                return [binary.path]
            }
        }
        return nil
    }

    static func plan(_ game: Game, system: Platform, catalog: Catalog, location: Location) throws -> LaunchPlan {
        let fm = FileManager.default
        guard let command = system.command(for: game, perGame: catalog.perGame) else {
            throw LibraryError("ES-DE has no launch command for \(system.name).")
        }
        var directory: ObjCBool = false
        guard fm.fileExists(atPath: game.rom.path, isDirectory: &directory) else {
            throw LibraryError("The ROM is unavailable. Check that its drive is connected.\n\n\(game.rom.path)")
        }
        let nested = game.rom.appendingPathComponent(game.rom.lastPathComponent)
        let rom = directory.boolValue && fm.fileExists(atPath: nested.path) ? nested : game.rom
        let parent = rom.deletingLastPathComponent()
        let esPath = location.application.appendingPathComponent("Contents/MacOS").path
        let tokens = try words(command.template)
        if tokens.contains("%ENABLESHORTCUTS%"), game.rom.pathExtension.lowercased() == "app" {
            return LaunchPlan(executable: URL(fileURLWithPath: "/usr/bin/open"), arguments: ["-W", "-a", game.rom.path], directory: nil)
        }
        var values = ["%ROM%": rom.path, "%ROMRAW%": rom.path, "%ROMRAWWIN%": rom.path.replacingOccurrences(of: "/", with: "\\"),
                      "%ROMPATH%": catalog.romRoot.path, "%BASENAME%": rom.deletingPathExtension().lastPathComponent,
                      "%FILENAME%": rom.lastPathComponent, "%GAMEDIR%": parent.path, "%GAMEDIRRAW%": parent.path,
                      "%GAMEENTRYDIR%": game.rom.path, "%ESPATH%": esPath, "%RPCS3_GAMEID%": "%RPCS3_GAMEID%"]
        var emulatorArguments: [String: [String]] = [:]
        for token in tokens where token.hasPrefix("%EMULATOR_") || token.hasPrefix("%PRECOMMAND_") {
            guard token.last == "%" else { continue }
            let name = String(token.drop(while: { $0 != "_" }).dropFirst().dropLast())
            let entries = catalog.rules.emulators[name] ?? []
            guard let resolved = try resolveEmulator(entries, esPath: esPath, romRoot: catalog.romRoot.path),
                  let first = resolved.first, let found = executable(first) else {
                throw LibraryError("ES-DE selected \(command.label) for \(system.name), but its emulator could not be found.\n\n\(entries.map(\.path).joined(separator: "\n"))")
            }
            values[token] = found.path
            emulatorArguments[token] = Array(resolved.dropFirst())
            if token.hasPrefix("%EMULATOR_") {
                values["%EMUDIR%"] = found.deletingLastPathComponent().path
                values["%EMUPATH%"] = values["%EMUDIR%"]
            }
        }

        func expand(_ token: String) throws -> String {
            var result = "", start = token.startIndex
            for match in token.matches(of: /%[A-Za-z0-9_!-]+%/) {
                result += token[start..<match.range.lowerBound]
                let key = String(match.output)
                guard let value = values[key] else { throw LibraryError("Unsupported ES-DE launch variable \(key) in \(command.label).") }
                result += value
                start = match.range.upperBound
            }
            result += token[start...]
            return (result as NSString).expandingTildeInPath
        }

        var startDirectory: URL?, argv: [String] = []
        for token in tokens {
            if ["%ENABLESHORTCUTS%", "%RUNINBACKGROUND%"].contains(token) { continue }
            if token.hasPrefix("%STARTDIR%=") {
                startDirectory = URL(fileURLWithPath: try expand(String(token.dropFirst("%STARTDIR%=".count))), isDirectory: true)
            } else if token.hasPrefix("%CORE_"), let separator = token.range(of: "%/") {
                let name = String(token[token.index(token.startIndex, offsetBy: 6)..<separator.lowerBound])
                let filename = String(token[separator.upperBound...])
                let candidates = try (catalog.rules.cores[name] ?? []).filter { $0.type == "corepath" }
                    .map { URL(fileURLWithPath: try expand($0.path)).appendingPathComponent(filename) }
                guard let core = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
                    throw LibraryError("The \(command.label) core is missing from ES-DE’s configured core folders.\n\n\(filename)")
                }
                argv.append(core.path)
            } else if let inject = token.range(of: "%INJECT%=") {
                let file = fileURL(try expand(String(token[inject.upperBound...])), relativeTo: parent)
                guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 4096,
                      let contents = try? String(contentsOf: file, encoding: .utf8) else { continue }
                var inserted = try words(contents)
                if !inserted.isEmpty {
                    inserted[0] = (try expand(String(token[..<inject.lowerBound]))) + inserted[0]
                    argv += inserted
                }
            } else {
                argv.append(try expand(token))
                if let extra = emulatorArguments[token] { argv += extra }
            }
        }
        var environment: [String: String] = [:]
        while let word = argv.first, let assignment = word.firstMatch(of: /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/) {
            environment[String(assignment.1)] = String(assignment.2)
            argv.removeFirst()
        }
        guard let first = argv.first, let binary = executable(first) else {
            throw LibraryError("The configured command for \(system.name) has no available executable.\n\n\(command.label)")
        }
        if let startDirectory, !fm.fileExists(atPath: startDirectory.path) {
            throw LibraryError("The emulator’s configured working folder is missing.\n\n\(startDirectory.path)")
        }
        return LaunchPlan(executable: binary, arguments: Array(argv.dropFirst()), directory: startDirectory, environment: environment)
    }
}

