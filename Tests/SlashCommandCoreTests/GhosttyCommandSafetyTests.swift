import Foundation
import XCTest
@testable import SlashCommandCore

final class GhosttyCommandSafetyTests: KoreanMessagesTestCase {
    private let target = Target(host: .ghostty(terminalID: "T"), agent: .claude, label: "test")

    #if os(macOS)
    func testSplitWindowNeedsExactlyOneFocusedTextArea() {
        let panes = [1, 2]
        XCTAssertNil(GhosttyScreen.focusedArea(in: panes) { _ in false })
        XCTAssertNil(GhosttyScreen.focusedArea(in: panes) { _ in true })
        XCTAssertEqual(GhosttyScreen.focusedArea(in: panes) { $0 == 2 }, 2)
        XCTAssertEqual(GhosttyScreen.focusedArea(in: [1]) { _ in false }, 1)
    }
    #endif

    private func settingsFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ghostty-command-\(UUID().uuidString).json")
        try Data("{\"model\":\"opus\"}".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testAnotherSessionsStampCannotSendEffortIntoASwitchDialog() throws {
        let settings = try settingsFile()
        let claude = FakeClaude()
        claude.settings = settings
        claude.asksBeforeSwitching = true
        var clock = 0
        var touched = false
        let io = LaggingIO(base: claude, lagMs: 500)
        io.now = { clock }
        let switcher = Switcher(
            config: SlashCommandConfig(acceptSwitchPrompt: false, slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "medium"))]),
            claudeDefaults: ClaudeDefaults(url: settings), codexModels: { CodexModels(models: []) },
            makeIO: { _ in io }, sleep: { ms in
                clock += ms
                if !touched, claude.stage == .confirm {
                    touched = true
                    try? Data("{\"model\":\"fable\"}".utf8).write(to: settings)
                    try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 3_000_000)], ofItemAtPath: settings.path)
                }
            })

        XCTAssertThrowsError(try switcher.apply(slot: 1, to: target))
        XCTAssertTrue(touched)
        XCTAssertEqual(claude.stage, .confirm)
        XCTAssertFalse(claude.sent.contains { $0.contains("/effort") }, "Never send the second command into the confirmation dialog")
    }

    func testNormalCommandsSucceedWithTheRestoredDraft() throws {
        let settings = try settingsFile()
        let claude = FakeClaude()
        claude.settings = settings
        claude.draft = "unfinished draft"
        var clock = 0
        let io = LaggingIO(base: claude, lagMs: 500)
        io.now = { clock }
        let switcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "medium"))]),
            claudeDefaults: ClaudeDefaults(url: settings), codexModels: { CodexModels(models: []) },
            // The effort reply can still be cached when the runner estimates that the cache has expired.
            makeIO: { _ in io }, sleep: { ms in
                clock += claude.sent.count == 2 ? max(0, ms - 1) : ms
            })

        let result = try switcher.apply(slot: 1, to: target)
        XCTAssertEqual(result.summary, "Sonnet 5.5 · medium")
        XCTAssertEqual(claude.sent, ["\u{13}/model sonnet", "\r", "\u{13}/effort medium", "\r"])
        XCTAssertEqual(claude.draft, "unfinished draft")
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), "{\"model\":\"opus\"}")
    }

    func testSettingsFileCreatedBySwitchingIsRemovedAgain() throws {
        let settings = FileManager.default.temporaryDirectory.appendingPathComponent("ghostty-absent-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: settings) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: settings.path))
        let claude = FakeClaude()
        claude.settings = settings
        var clock = 0
        let io = LaggingIO(base: claude, lagMs: 500)
        io.now = { clock }
        let switcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "medium"))]),
            claudeDefaults: ClaudeDefaults(url: settings), codexModels: { CodexModels(models: []) },
            makeIO: { _ in io }, sleep: { clock += $0 })

        _ = try switcher.apply(slot: 1, to: target)
        XCTAssertEqual(claude.sent, ["\u{13}/model sonnet", "\r", "\u{13}/effort medium", "\r"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: settings.path), "The file claude created for the switch is gone again")
    }

    func testUnparsableSettingsFileStopsBeforeSendingAnything() throws {
        let settings = try settingsFile()
        try Data("not json".utf8).write(to: settings)
        let claude = FakeClaude()
        claude.settings = settings
        var clock = 0
        let io = LaggingIO(base: claude, lagMs: 500)
        io.now = { clock }
        let switcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "medium"))]),
            claudeDefaults: ClaudeDefaults(url: settings), codexModels: { CodexModels(models: []) },
            makeIO: { _ in io }, sleep: { clock += $0 })

        XCTAssertThrowsError(try switcher.apply(slot: 1, to: target))
        XCTAssertEqual(claude.sent, [])
        XCTAssertEqual(try String(contentsOf: settings, encoding: .utf8), "not json")
    }
}
