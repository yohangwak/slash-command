import Foundation
import XCTest
@testable import SlashCommandCore

final class WhiteboxAudit2027JanTests: XCTestCase {
    // MARK: - ProcessTable overflow & negative pgrp

    #if os(macOS)
    func testProcessTableHandlesDetachedForegroundGroupWithoutOverflow() {
        var info = proc_bsdinfo()
        info.pbi_ppid = UInt32.max
        info.pbi_pgid = UInt32.max
        info.e_tpgid = UInt32.max
        info.e_tdev = 16
        info.pbi_start_tvsec = 100
        info.pbi_start_tvusec = 250

        let entry = ProcessTable.makeEntry(pid: 42, info: info, arguments: ["claude"], environment: [], executable: "/usr/local/bin/claude")
        XCTAssertEqual(entry.parent, -1)
        XCTAssertEqual(entry.processGroup, -1)
        XCTAssertEqual(entry.foregroundGroup, -1)
        XCTAssertFalse(entry.isForeground, "Negative process group (-1 / NO_PID) must never be treated as foreground")
        XCTAssertEqual(entry.started, 100_000_250)

        var normal = proc_bsdinfo()
        normal.pbi_ppid = 10
        normal.pbi_pgid = 42
        normal.e_tpgid = 42
        normal.e_tdev = 16
        let foreground = ProcessTable.makeEntry(pid: 42, info: normal, arguments: ["claude"], environment: [], executable: "/usr/local/bin/claude")
        XCTAssertTrue(foreground.isForeground)

        normal.e_tpgid = UInt32.max
        let detached = ProcessTable.makeEntry(pid: 42, info: normal, arguments: ["claude"], environment: [], executable: "/usr/local/bin/claude")
        XCTAssertFalse(detached.isForeground)
    }
    #endif

    // MARK: - Proc.locate directory skip & empty name

    #if !os(Windows)
    func testProcLocateSkipsDirectoriesAndEmptyName() throws {
        XCTAssertNil(Proc.locate(""))

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("locate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let dirWithSubdir = root.appendingPathComponent("first")
        let dirWithDirSymlink = root.appendingPathComponent("second")
        let dirWithBinary = root.appendingPathComponent("third")
        let dirWithBinSymlink = root.appendingPathComponent("fourth")
        let toolName = "sc-audit-tool-\(UUID().uuidString)"

        try FileManager.default.createDirectory(at: dirWithSubdir.appendingPathComponent(toolName), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirWithDirSymlink, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dirWithDirSymlink.appendingPathComponent(toolName).path,
                                                   withDestinationPath: dirWithSubdir.appendingPathComponent(toolName).path)
        try FileManager.default.createDirectory(at: dirWithBinary, withIntermediateDirectories: true)
        let binary = dirWithBinary.appendingPathComponent(toolName)
        try Data("#!/bin/sh\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let located = Proc.locate(toolName, extra: [dirWithSubdir.path, dirWithDirSymlink.path, dirWithBinary.path])
        XCTAssertEqual(located, binary.path)

        try FileManager.default.createDirectory(at: dirWithBinSymlink, withIntermediateDirectories: true)
        let binLink = dirWithBinSymlink.appendingPathComponent(toolName)
        try FileManager.default.createSymbolicLink(atPath: binLink.path, withDestinationPath: binary.path)
        let locatedLink = Proc.locate(toolName, extra: [dirWithSubdir.path, dirWithBinSymlink.path])
        XCTAssertEqual(locatedLink, binLink.path)
    }
    #endif

    // MARK: - Proc.batchArguments control characters in exe path

    func testBatchArgumentsRejectsControlCharactersInExecutablePath() {
        for bad in [
            "C:\\x\\a\nb.cmd",
            "C:\\x\\a\rb.cmd",
            "C:\\x\\a\tb.cmd",
            "C:\\x\\a\0b.cmd",
            "C:\\x\\a\u{7F}b.bat",
        ] {
            XCTAssertNil(Proc.batchArguments(bad, ["--version"]), bad.debugDescription)
        }
        XCTAssertEqual(Proc.batchArguments(#"C:\Program Files\x\tool.cmd"#, ["--version"]),
                       ["/d", "/c", #"C:\Program Files\x\tool.cmd"#, "--version"])
    }

    // MARK: - Launch.currentTerminal env edge cases

    func testCurrentTerminalRejectsMalformedITermAndTmuxVariables() {
        XCTAssertNil(Launch.currentTerminal(environment: ["ITERM_SESSION_ID": "w0t1p0:"]))
        XCTAssertNil(Launch.currentTerminal(environment: ["ITERM_SESSION_ID": ":"]))
        XCTAssertNil(Launch.currentTerminal(environment: ["ITERM_SESSION_ID": "w0t1p0"]))
        XCTAssertEqual(Launch.currentTerminal(environment: ["ITERM_SESSION_ID": "w0t1p0:ABC-123"]),
                       .iterm(sessionID: "ABC-123"))
        XCTAssertEqual(Launch.currentTerminal(environment: ["ITERM_SESSION_ID": "w0t1p0:a:b"]),
                       .iterm(sessionID: "a:b"))

        XCTAssertNil(Launch.currentTerminal(environment: ["TMUX": ",/tmp/fake,0", "TMUX_PANE": "%1"]))
        XCTAssertNil(Launch.currentTerminal(environment: ["TMUX": "relative,123,0", "TMUX_PANE": "%1"]))
        XCTAssertEqual(Launch.currentTerminal(environment: ["TMUX": "/tmp/tmux-501/default,123,0", "TMUX_PANE": "%3"]),
                       .tmux(socket: "/tmp/tmux-501/default", pane: "%3"))
    }

    // MARK: - TmuxFront clustered flags, --, and tab in session name

    func testTmuxSocketParsesClusteredFlagsAndEndOfOptions() {
        XCTAssertEqual(TmuxFront.socket(clientArguments: ["tmux", "-uL", "work", "attach"]), "work")
        XCTAssertEqual(TmuxFront.socket(clientArguments: ["tmux", "-uLwork", "attach"]), "work")
        XCTAssertEqual(TmuxFront.socket(clientArguments: ["tmux", "-2uS", "/tmp/my.sock", "new"]), "/tmp/my.sock")
        XCTAssertEqual(TmuxFront.socket(clientArguments: ["tmux", "-uf", "/tmp/-L.conf", "-L", "two"]), "two")
        XCTAssertEqual(TmuxFront.socket(clientArguments: ["tmux", "-f/tmp/-L.conf", "-L", "two"]), "two")
        XCTAssertEqual(TmuxFront.socket(clientArguments: ["tmux", "-L", "first", "-L", "second", "attach"]), "second")
        XCTAssertEqual(TmuxFront.socket(clientArguments: ["tmux", "-S", "/tmp/a", "-L", "b", "attach"]), "/tmp/a", "-S takes precedence over -L regardless of order")
        XCTAssertEqual(TmuxFront.socket(clientArguments: ["tmux", "-L", "b", "-S", "/tmp/a", "attach"]), "/tmp/a")
        XCTAssertNil(TmuxFront.socket(clientArguments: ["tmux", "--", "-L", "ignored"]))
        XCTAssertNil(TmuxFront.socket(clientArguments: ["tmux", "-L", ""]))
        XCTAssertNil(TmuxFront.socket(clientArguments: ["tmux", "-uL"]))
    }

    func testTmuxClientsPreservesTabsInSessionName() {
        let output = "53911\t%1\t/dev/ttys005\tmy\tsession:0.1\n"
        XCTAssertEqual(TmuxFront.clients(listOutput: output), [
            TmuxFront.Client(pid: 53911, pane: "%1", paneTTY: "/dev/ttys005", name: "my\tsession:0.1"),
        ])
    }

    // MARK: - OrcaChatOptions null current fields

    func testOrcaChatOptionsTreatsNullCurrentFieldsAsUnset() throws {
        let models: [[String: Any]] = [
            ["id": "opus", "label": "Opus", "efforts": [["value": "high", "label": "High"]]],
        ]
        let parsed = try XCTUnwrap(OrcaChatOptions.parse([
            "models": models,
            "current": ["model": "opus", "effort": NSNull(), "acceptedInputSources": ["model": "saved"]],
        ]))
        XCTAssertEqual(parsed.currentModel, "opus")
        XCTAssertNil(parsed.currentEffort)

        let bothNull = try XCTUnwrap(OrcaChatOptions.parse([
            "models": models,
            "current": ["model": NSNull(), "effort": NSNull()],
        ]))
        XCTAssertNil(bothNull.currentModel)
        XCTAssertNil(bothNull.currentEffort)

        // Non-string, non-null values remain rejected.
        XCTAssertNil(OrcaChatOptions.parse(["models": models, "current": ["model": "opus", "effort": 42]]))
        XCTAssertNil(OrcaChatOptions.parse(["models": models, "current": ["model": true]]))
    }

    // MARK: - ClaudeDefaults JSON escaping on partial restore

    func testClaudeDefaultsPartialRestoreEscapesSpecialCharacters() throws {
        let original = """
        {
          "model": "custom\\"quoted\\\\model",
          "theme": "dark"
        }
        """
        let current = """
        {
          "model": "claude-opus-5-6",
          "theme": "light"
        }
        """
        let decision = ClaudeDefaults.restoredContents(original: Data(original.utf8), current: Data(current.utf8))
        guard case .write(let restoredData) = decision else {
            return XCTFail("Expected .write, got \(decision)")
        }
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: restoredData) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "custom\"quoted\\model")
        XCTAssertEqual(json["theme"] as? String, "light")

        // Also handles restoring when the current file itself holds an escaped quote/backslash.
        let currentEscaped = """
        {
          "model": "other\\"val\\\\x",
          "theme": "light"
        }
        """
        let decision2 = ClaudeDefaults.restoredContents(original: Data(original.utf8), current: Data(currentEscaped.utf8))
        guard case .write(let restoredData2) = decision2 else {
            return XCTFail("Expected .write, got \(decision2)")
        }
        let json2 = try XCTUnwrap(try JSONSerialization.jsonObject(with: restoredData2) as? [String: Any])
        XCTAssertEqual(json2["model"] as? String, "custom\"quoted\\model")
        XCTAssertEqual(json2["theme"] as? String, "light")
    }

    // MARK: - OrcaState SQLite URI escaping & profile ID validation

    func testOrcaStateSQLiteURIEscapesSpecialCharacters() {
        XCTAssertEqual(OrcaState.sqliteReadOnlyURI(path: "/Users/me/Library/Application Support/orca/profile-state.db"),
                       "file:/Users/me/Library/Application Support/orca/profile-state.db?mode=ro")
        XCTAssertEqual(OrcaState.sqliteReadOnlyURI(path: "/Users/a#b/dir?x/100%/state.db"),
                       "file:/Users/a%23b/dir%3Fx/100%25/state.db?mode=ro")
    }

    func testOrcaStateDatabaseURLRejectsUnsafeProfileIDs() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("orca-profile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let indexURL = dir.appendingPathComponent("orca-profile-index.json")
        for unsafe in ["..", ".", "../escape", "a/b", "a\\b", ""] {
            let payload = try JSONSerialization.data(withJSONObject: ["activeProfileId": unsafe])
            try payload.write(to: indexURL)
            let url = OrcaState.databaseURL(in: dir)
            XCTAssertEqual(url.path, dir.appendingPathComponent("profiles/local-default/profile-state.db").path, unsafe)
        }

        let valid = try JSONSerialization.data(withJSONObject: ["activeProfileId": "work-1"])
        try valid.write(to: indexURL)
        XCTAssertEqual(OrcaState.databaseURL(in: dir).path,
                       dir.appendingPathComponent("profiles/work-1/profile-state.db").path)
    }

    // MARK: - LogFile concurrent atomic append

    func testLogFileConcurrentAppendsLoseNoLines() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lograce-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("logs/app.log")
        let writers = 4
        let perWriter = 40
        DispatchQueue.concurrentPerform(iterations: writers) { writer in
            for i in 0..<perWriter {
                LogFile.append("w\(writer)-\(i)\n", to: url, limit: 10_000_000)
            }
        }
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, writers * perWriter)
        #if !os(Windows)
        let mode = (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o600)
        #endif
    }

    // MARK: - OrcaRuntime deadline & response size cap

    func testOrcaRuntimeDeadlineHandlesNonFiniteTimeoutsAndResponseCapsSize() {
        let now: UInt64 = 1_000_000
        for bad in [Double.infinity, -Double.infinity, Double.nan, -5.0] {
            let deadline = OrcaRuntime.Deadline(seconds: bad, now: { now })
            XCTAssertNil(deadline.remaining, "\(bad)")
        }

        let deadline = OrcaRuntime.Deadline(seconds: 5, now: { now })
        let chunk = [UInt8](repeating: UInt8(ascii: "a"), count: 65536)
        var calls = 0
        let result = OrcaRuntime.response(expectingID: "id-1", runtimeID: nil, deadline: deadline) { buffer in
            calls += 1
            buffer = chunk
            return chunk.count
        }
        guard case .failure(.failed) = result else {
            return XCTFail("Expected .failure(.failed) for oversized response, got \(result)")
        }
        XCTAssertLessThanOrEqual(calls, (OrcaRuntime.maxPendingBytes / chunk.count) + 2)
    }

    // MARK: - ModelLists.save & ConfigStore.save preserve existing and dangling symlinks

    #if !os(Windows)
    func testModelListsAndConfigStoreSavePreserveDanglingAndExistingSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("symlinks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // Dangling symlink (target does not exist yet), then overwrite existing symlink.
        let modelTarget = root.appendingPathComponent("nested/real-model-lists.json")
        let modelLink = root.appendingPathComponent("model-lists.json")
        try FileManager.default.createSymbolicLink(atPath: modelLink.path, withDestinationPath: modelTarget.path)
        let saved = try ModelLists.save([.antigravity: .names(["Gemini 4 Neon"])], to: modelLink)
        XCTAssertEqual(saved[.antigravity], ["Gemini 4 Neon"])
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: modelLink.path), modelTarget.path)
        XCTAssertEqual(ModelLists.load(from: modelTarget)[.antigravity], ["Gemini 4 Neon"])

        let savedAgain = try ModelLists.save([.antigravity: .names(["Gemini 4 Carbon"])], to: modelLink)
        XCTAssertEqual(savedAgain[.antigravity], ["Gemini 4 Carbon"])
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: modelLink.path), modelTarget.path)
        XCTAssertEqual(ModelLists.load(from: modelTarget)[.antigravity], ["Gemini 4 Carbon"])

        // Relative dangling symlink for presets.json.
        let configDir = root.appendingPathComponent("cfg")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let presetsLink = configDir.appendingPathComponent("presets.json")
        try FileManager.default.createSymbolicLink(atPath: presetsLink.path, withDestinationPath: "../dotfiles/presets.json")
        let store = ConfigStore(url: presetsLink)
        _ = try store.load()
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: presetsLink.path), "../dotfiles/presets.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("dotfiles/presets.json").path))

        // Symlinked parent directory + relative `..` symlink (both dangling and existing targets) must follow the real parent, not fold lexically.
        let realDotfiles = root.appendingPathComponent("real-dotfiles")
        let realConfigDir = realDotfiles.appendingPathComponent("slashcommand")
        try FileManager.default.createDirectory(at: realConfigDir, withIntermediateDirectories: true)
        let linkedConfigDir = root.appendingPathComponent("home-config/slashcommand")
        try FileManager.default.createDirectory(at: linkedConfigDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: linkedConfigDir.path, withDestinationPath: realConfigDir.path)

        let parentRelLink = realConfigDir.appendingPathComponent("presets.json")
        try FileManager.default.createSymbolicLink(atPath: parentRelLink.path, withDestinationPath: "../shared/presets.json")
        let expectedRealTarget = realDotfiles.appendingPathComponent("shared/presets.json")
        let wrongLexicalTarget = root.appendingPathComponent("home-config/shared/presets.json")

        let linkedStore = ConfigStore(url: linkedConfigDir.appendingPathComponent("presets.json"))
        _ = try linkedStore.load()
        XCTAssertTrue(FileManager.default.fileExists(atPath: expectedRealTarget.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: wrongLexicalTarget.path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: parentRelLink.path), "../shared/presets.json")

        // Saving again after the target exists keeps writing to the same real target.
        var updated = try linkedStore.load()
        updated.successNotice = true
        try linkedStore.save(updated)
        XCTAssertTrue(try ConfigStore(url: expectedRealTarget).load().successNotice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: wrongLexicalTarget.path))
    }

    func testLogFileConcurrentRotationKeepsLatestAndArchiveConsistent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("logrot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("logs/app.log")
        DispatchQueue.concurrentPerform(iterations: 4) { writer in
            for i in 0..<25 {
                LogFile.append("w\(writer)-line-\(i)-padding\n", to: url, limit: 200)
            }
        }
        let current = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let archive = (try? String(contentsOf: url.appendingPathExtension("1"), encoding: .utf8)) ?? ""
        let allLines = (current + archive).split(separator: "\n")
        XCTAssertFalse(allLines.isEmpty)
        XCTAssertTrue(allLines.allSatisfy { $0.hasPrefix("w") && $0.hasSuffix("-padding") }, "No interleaved/corrupted log lines")
    }
    #endif
}
