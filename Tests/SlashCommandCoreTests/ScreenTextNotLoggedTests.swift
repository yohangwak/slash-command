import XCTest
@testable import SlashCommandCore

/// A marker placed in rows of the fake screen shows in the notification (`message`) but never in what goes to the log file (audit SC-019).
final class ScreenTextNotLoggedTests: KoreanMessagesTestCase {
    private func assertLogHasNoScreenText(_ error: Error, marker: String, sentence: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        guard let error = error as? SlashCommandError else { return XCTFail("Unexpected error type: \(error)", file: file, line: line) }
        XCTAssertTrue(error.message.contains(marker), "The notification keeps the row: \(error.message)", file: file, line: line)
        XCTAssertFalse(error.logDescription.contains(marker), "log: \(error.logDescription)", file: file, line: line)
        XCTAssertFalse(SlashCommandError.logText(error).contains(marker), file: file, line: line)
        if let sentence { XCTAssertEqual(SlashCommandError.logText(error), sentence, file: file, line: line) }
    }

    private func tempFile(_ name: String, _ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)")
        try text.write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Claude Code · Codex

    private func switcher(io: TerminalIO) -> Switcher {
        Switcher(config: SlashCommandConfig(keepDefaults: true, acceptSwitchPrompt: false, slots: []),
                 claudeDefaults: ClaudeDefaults(url: URL(fileURLWithPath: "/nonexistent/settings.json")),
                 codexModels: { CodexModels(models: []) }, makeIO: { _ in io }, sleep: { _ in })
    }

    func testClaudeEdgeSentenceHasNoLevelInTheLog() {
        for (start, up, sentence) in [("max", true, "Already at the highest level."), ("low", false, "Already at the lowest level.")] {
            let claude = FakeClaude()
            claude.effort = start
            let target = Target(host: .orca(handle: "term_x"), agent: .claude, label: "x")
            XCTAssertThrowsError(try switcher(io: claude).stepEffort(up: up, on: target)) {
                guard let error = $0 as? SlashCommandError else { return XCTFail("\($0)") }
                XCTAssertTrue(error.message.contains(start), error.message)
                XCTAssertEqual(SlashCommandError.logText(error), sentence)
                XCTAssertTrue(error.nothingToDo)
            }
        }
    }

    func testCodexEdgeRowIsInTheNotificationButNotInTheLog() {
        let codex = Target(host: .orca(handle: "term_c"), agent: .codex, label: "c")
        for (efforts, current, up, sentence) in [(["Low", "Medium", "MARKCX"], "markcx", true, "Already at the highest level."),
                                                 (["MARKCL", "Medium", "High"], "markcl", false, "Already at the lowest level.")] {
            let picker = FakePicker()
            picker.efforts = efforts
            picker.advanced = []
            picker.current = current
            XCTAssertThrowsError(try switcher(io: picker).stepEffort(up: up, on: codex)) {
                assertLogHasNoScreenText($0, marker: "MARKC", sentence: sentence)
                XCTAssertTrue(($0 as? SlashCommandError)?.nothingToDo == true)
            }
        }
    }

    // MARK: Grok

    func testGrokEdgeLevelIsInTheNotificationButNotInTheLog() throws {
        let config = try tempFile("grok-log", "[ui]\nyolo = false\n")
        let models = GrokModels(models: [.init(id: "grok-4.7", name: "Grok 4.7", efforts: ["MARKGK", "medium", "MARKGH"])])
        for (label, up, sentence) in [("Grok 4.7 (MARKGH)", true, "Already at the highest level."),
                                      ("Grok 4.7 (MARKGK)", false, "Already at the lowest level.")] {
            let io = FakeGrok(label: label, configURL: config)
            let driver = GrokDriver(io: io, sleep: { _ in }, models: models, defaults: GrokDefaults(url: config), keepDefaults: true)
            XCTAssertThrowsError(try driver.stepEffort(up: up)) {
                assertLogHasNoScreenText($0, marker: "MARKG", sentence: sentence)
                XCTAssertTrue(($0 as? SlashCommandError)?.nothingToDo == true)
            }
            XCTAssertEqual(io.typed, [], "Nothing is sent at the end")
        }
    }

    // MARK: OpenCode

    private func openCode(_ io: FakeOpenCode, config: URL) -> OpenCodeDriver {
        OpenCodeDriver(io: io, sleep: { _ in }, defaults: OpenCodeDefaults(url: config), keepDefaults: true)
    }

    private func openCodeConfig() throws -> URL {
        try tempFile("oc-log", #"{"favorite":[{"modelID":"GLM"}],"recent":[{"modelID":"GLM-5.3-Flash"}],"variant":{"GLM-5.3-Flash":"high"}}"#)
    }

    func testOpenCodeEdgeVariantIsInTheNotificationButNotInTheLog() throws {
        let config = try openCodeConfig()
        for (variants, current, up, sentence) in [(["Default", "low", "MARKOC-HI"], "MARKOC-HI", true, "Already at the highest level."),
                                                  (["MARKOC-LO", "low", "high"], "MARKOC-LO", false, "Already at the lowest level.")] {
            let io = FakeOpenCode(configURL: config)
            io.models[0] = .init(name: "GLM-5.3-Flash", provider: "OpenCode Go", variants: variants, variant: current)
            XCTAssertThrowsError(try openCode(io, config: config).stepEffort(up: up)) {
                assertLogHasNoScreenText($0, marker: "MARKOC", sentence: sentence)
                XCTAssertTrue(($0 as? SlashCommandError)?.nothingToDo == true)
            }
        }
    }

    /// The log says which preset name was not found and among how many rows, but never the row read from the screen.
    func testOpenCodeNoRowLogHasThePresetAndTheRowCountButNotTheRow() throws {
        let config = try openCodeConfig()
        let io = FakeOpenCode(configURL: config)
        io.models[0] = .init(name: "SCREENROW-Model", provider: "OpenCode Go", variants: [], variant: nil)
        XCTAssertThrowsError(try openCode(io, config: config).apply(AgentPreset(model: "SCREE-Mod", effort: ""))) {
            assertLogHasNoScreenText($0, marker: "SCREENROW-Model")
            let log = SlashCommandError.logText($0)
            XCTAssertTrue(log.contains("'SCREE-Mod'"), "The configured preset name is logged: \(log)")
            XCTAssertTrue(log.contains("among 1 rows"), log)
        }
    }
}
