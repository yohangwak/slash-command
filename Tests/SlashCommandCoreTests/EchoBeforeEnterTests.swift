import XCTest
@testable import SlashCommandCore

/// Claude Code gets Enter only after the command it belongs to shows in the input box, as a write of its own.
final class EchoBeforeEnterTests: KoreanMessagesTestCase {
    private let target = Target(host: .orca(handle: "term_x"), agent: .claude, label: "x")

    private func switcher(_ claude: FakeClaude, settings: URL) -> Switcher {
        Switcher(config: SlashCommandConfig(keepDefaults: true, acceptSwitchPrompt: false,
                                            slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "medium"))]),
                 claudeDefaults: ClaudeDefaults(url: settings), codexModels: { CodexModels(models: []) },
                 makeIO: { _ in claude }, sleep: { _ in })
    }

    private func settings() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("echo-\(UUID().uuidString).json")
        try Data("{\n  \"model\": \"opus\"\n}".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testEnterIsItsOwnWriteAfterTheCommandShows() throws {
        let claude = FakeClaude()
        _ = try switcher(claude, settings: settings()).apply(slot: 1, to: target)
        XCTAssertEqual(claude.sent[0], "\u{13}/model")
        XCTAssertEqual(claude.sent[1], "\r")
        XCTAssertFalse(claude.sent.contains { $0.contains("\r") && $0 != "\r" }, "Enter is never joined to text")
        XCTAssertEqual(claude.model, "Sonnet 5.5")
    }

    func testInputBoxThatDoesNotTakeTheKeysGetsNoEnter() throws {
        // Vim editing mode in NORMAL state: the box is drawn, the characters do not go in. Enter there would send the draft as a prompt.
        let claude = FakeClaude()
        claude.vimNormal = true
        claude.draft = "쓰던 글"
        XCTAssertThrowsError(try switcher(claude, settings: settings()).apply(slot: 1, to: target)) {
            XCTAssertEqual(String(describing: $0), loc("Nothing was run: the command did not appear in the Claude Code input box. Check the terminal, then press again."))
        }
        XCTAssertFalse(claude.sent.contains { $0.contains("\r") })
        XCTAssertEqual(claude.submitted, [])
        XCTAssertEqual(claude.draft, "쓰던 글")
    }

    func testDraftThatWasNotStashedLosesOnlyTheCommand() throws {
        let claude = FakeClaude()
        claude.stashFails = true
        claude.draft = "쓰던 글"
        XCTAssertThrowsError(try switcher(claude, settings: settings()).apply(slot: 1, to: target))
        XCTAssertFalse(claude.sent.contains { $0.contains("\r") })
        XCTAssertEqual(claude.box, "쓰던 글", "Only the command's characters are erased")
        XCTAssertEqual(claude.sent.last, String(repeating: "\u{7F}", count: "/model".count))
    }

    /// A Claude screen whose input box shows `❯ /model` on its first line, with `more` below it inside the box.
    private final class BoxIO: TerminalIO {
        let more: [String]
        private(set) var sent: [String] = []
        init(more: [String]) { self.more = more }
        func type(_ text: String) throws { sent.append(text) }
        func press(_ key: Key) throws { sent.append(key.bytes) }
        func screen() -> [String]? {
            let rule = String(repeating: "─", count: 30)
            return ["❯ 이전 질문", "  ⎿  답", rule, "❯ /model"] + more + [rule, "  /model   Set the AI model for Claude Code"]
        }
    }

    private let expectModel: [Step] = [
        .expectDraft(text: "/model", timeoutMs: 30, failure: "not shown"),
        .key(.enter),
    ]

    func testCommandOnTheFirstLineOfAMultilineDraftGetsNoEnter() throws {
        // Pullfrog on #86: the first line matched while the rest of a draft that was not stashed stayed in the box; Enter would send it all.
        let io = BoxIO(more: ["  쓰던 글의 둘째 줄"])
        XCTAssertThrowsError(try Runner(io: io, sleep: { _ in }).run(expectModel)) {
            XCTAssertEqual(String(describing: $0), "not shown")
        }
        XCTAssertFalse(io.sent.contains { $0.contains("\r") })
        XCTAssertFalse(ClaudeScreen.promptIsSingleLine(io.screen()!))
    }

    func testDraftLineOfOnlySpacesBelowTheCommandGetsNoEnter() throws {
        let io = BoxIO(more: ["  "])
        XCTAssertThrowsError(try Runner(io: io, sleep: { _ in }).run(expectModel))
        XCTAssertFalse(io.sent.contains { $0.contains("\r") })
    }

    func testCommandAloneInTheBoxGetsEnter() throws {
        let io = BoxIO(more: [])
        XCTAssertTrue(ClaudeScreen.promptIsSingleLine(io.screen()!))
        _ = try Runner(io: io, sleep: { _ in }).run(expectModel)
        XCTAssertEqual(io.sent, ["\r"])
    }

    func testCommandFormWaitsForEachCommandToShow() throws {
        let claude = FakeClaude()
        claude.asksBeforeSwitching = false
        let runner = Runner(io: claude, sleep: { _ in })
        _ = try runner.run(Plans.claude(AgentPreset(model: "sonnet", effort: "low")))
        XCTAssertEqual(claude.sent, ["\u{13}/model sonnet", "\r", "\u{13}/effort low", "\r"])
        XCTAssertEqual(claude.effort, "low")
    }
}
