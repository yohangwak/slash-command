import XCTest
@testable import SlashCommandCore

final class Release108Tests: XCTestCase {
    // MARK: - Codex 0.180.0 `/model` autocomplete wording

    func testCodex0180AutocompleteWithoutWhatPassesPlan() throws {
        let rule = String(repeating: "─", count: 80)
        let io = ScriptedCodex0180IO(rule: rule)
        // Codex 0.180.0's models_cache.json has hyphenated display_name ("GPT-6.3-Astra")
        // while the picker header renders spaces ("Select Reasoning Level for GPT-6.3 Astra").
        let steps = Plans.codex(modelIndex: 1, displayName: "GPT-6.3-Astra", effortLabel: "High")
        let runner = Runner(io: io, sleep: { _ in })
        let confirmations = try runner.run(steps)
        XCTAssertEqual(confirmations, ["Model changed to gpt-6.3-astra high for this session only"])
    }

    func testCodex0180HeaderMatchesHyphenSpaceVariantsWithoutPrefixCollision() {
        XCTAssertTrue(Picker.header("Select Reasoning Level for GPT-6.3 Astra", matches: "Select Reasoning Level for GPT-6.3-Astra"))
        XCTAssertTrue(Picker.header("Select Reasoning Level for GPT-6.3 Astra Choose how much", matches: "Select Reasoning Level for GPT-6.3-Astra"))
        XCTAssertFalse(Picker.header("Select Reasoning Level for GPT-6.1-Sol-Mini", matches: "Select Reasoning Level for GPT-6.1-Sol"))
    }

    func testCodex0180WrappedAutocompleteLineMatches() {
        let wrapped = [
            "› /model  GPT-6.2 Sol · choose model and",
            "          reasoning effort",
            "────────────────────────────────────────",
            "› /model",
            "────────────────────────────────────────",
            "  GPT-6.2 Sol high · ~/project",
        ]
        XCTAssertTrue(Runner.contains("choose model and reasoning effort", in: wrapped))
    }

    // MARK: - Grok 2.0.25 fresh-session workspace footer

    func testGrok2025FreshSessionFooterRecognisedAndSafe() {
        let idle = [
            "   Tip: Run /compact [context] when chat gets long.",
            "  ╭──────────────────────────────────────────────────────────────────────────────────╮",
            "  │ ❯                                                                                │",
            "  ╰──────────────────────────────────────────────────────────────── Grok 4.7 (high) ─╯",
            "",
            "  example-app ▾  Local ▾                                                     [unified]",
        ]
        XCTAssertTrue(GrokScreen.idle(idle))
        XCTAssertEqual(GrokScreen.box(idle)?.label, "Grok 4.7 (high)")
        XCTAssertEqual(GrokScreen.draft(idle), "")

        let shortWindow = [
            " ╭──────────────────────────────────────────────────────────────────────────────╮",
            " │ ❯                                                                            │",
            " ╰──────────────────────────────────────────────────────────── Grok 4.7 (high) ─╯",
            "",
            " example-app ▾  Local ▾                               Grok Build  2.0.25 [unified]",
        ]
        XCTAssertTrue(GrokScreen.idle(shortWindow))

        let withDraft = [
            "  ╭──────────────────────────────────────────────────────────────────────────────────╮",
            "  │ ❯ hello draft                                                                    │",
            "  ╰──────────────────────────────────────────────────────────────── Grok 4.7 (high) ─╯",
            "  example-app ▾  Local ▾                                                     [unified]",
        ]
        XCTAssertFalse(GrokScreen.idle(withDraft))
        XCTAssertEqual(GrokScreen.draft(withDraft), "hello draft")

        let withPopupAboveBox = [
            "  ──────────────────────────────────────────────────────────────────────────────────1─",
            "   ❯ Medium",
            "  ────────────────────────────────────────────────────────────────────────────────────",
            "  ╭──────────────────────────────────────────────────────────────────────────────────╮",
            "  │ ❯                                                                                │",
            "  ╰──────────────────────────────────────────────────────────────── Grok 4.7 (high) ─╯",
            "  example-app ▾  Local ▾                                                     [unified]",
        ]
        XCTAssertFalse(GrokScreen.idle(withPopupAboveBox), "Must not treat an open list above the box as idle")

        let workingWithCancel = [
            "  ╭──────────────────────────────────────────────────────────────────────────────────╮",
            "  │ ❯                                                                                │",
            "  ╰──────────────────────────────────────────────────────────────── Grok 4.7 (high) ─╯",
            "  example-app ▾  Ctrl+c:cancel                                               [unified]",
        ]
        XCTAssertFalse(GrokScreen.idle(workingWithCancel))

        let workspaceNamedCancel = [
            "  ╭──────────────────────────────────────────────────────────────────────────────────╮",
            "  │ ❯                                                                                │",
            "  ╰──────────────────────────────────────────────────────────────── Grok 4.7 (high) ─╯",
            "  cancellation-service ▾  Local ▾                                            [unified]",
        ]
        XCTAssertTrue(GrokScreen.idle(workspaceNamedCancel), "Workspace folder containing 'cancel' must not be rejected as working")

        let speedPickerWith2025Footer = [
            "  ──────────────────────────────────────────────────────────────────────────────────2─",
            "   ❯ Standard",
            "     Fast",
            "  ────────────────────────────────────────────────────────────────────────────────────",
            "  ╭──────────────────────────────────────────────────────────────────────────────────╮",
            "  │ ❯ /model grok-4.6 medium                                                         │",
            "  ╰──────────────────────────────────────────────────────────────── Grok 4.7 (high) ─╯",
            "  example-app ▾  Local ▾                                                     [unified]",
        ]
        XCTAssertEqual(GrokScreen.speedPicker(speedPickerWith2025Footer)?.cursor, "Standard")
    }

    // MARK: - TerminalIO preflight reports nothingSent (exit code 10) before any write

    func testPreflightFailureReportsNothingSentInApplyAndStepEffort() {
        let io = FailingPreflightIO()
        let config = SlashCommandConfig(
            version: 1, keepDefaults: true, acceptSwitchPrompt: true,
            effortKeys: true, modifiers: ["option", "command"],
            slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "high"))]
        )
        let target = Target(host: .iterm(sessionID: "sess-1"), agent: .claude, label: "iTerm2 · claude")
        let switcher = Switcher(config: config, makeIO: { _ in io }, sleep: { _ in }, stillInFront: { _ in true })

        XCTAssertThrowsError(try switcher.apply(slot: 1, to: target)) { error in
            let sc = error as? SlashCommandError
            XCTAssertEqual(sc?.disposition, .nothingSent)
            XCTAssertEqual(sc?.reason, .ioFailed)
        }
        XCTAssertThrowsError(try switcher.stepEffort(up: true, on: target)) { error in
            let sc = error as? SlashCommandError
            XCTAssertEqual(sc?.disposition, .nothingSent)
            XCTAssertEqual(sc?.reason, .ioFailed)
        }
        XCTAssertEqual(io.writes, 0)
    }
}

private final class FailingPreflightIO: TerminalIO {
    var writes = 0
    func preflight() throws {
        throw SlashCommandError("Not sent: broadcast unknown", reason: .ioFailed)
    }
    func type(_ text: String) throws { writes += 1 }
    func press(_ key: Key) throws { writes += 1 }
    func screen() -> [String]? { ["────────────────────", "❯ ", "────────────────────"] }
}

private final class ScriptedCodex0180IO: TerminalIO {
    enum Stage { case idle, slashModel, modelPicker, effortPicker, switched }
    let rule: String
    var stage: Stage = .idle

    init(rule: String) { self.rule = rule }

    func type(_ text: String) throws {
        if text.contains("/model") {
            stage = .slashModel
        } else if text == "1", stage == .modelPicker {
            stage = .effortPicker
        } else if text == "s", stage == .effortPicker {
            stage = .switched
        }
    }

    func press(_ key: Key) throws {
        if key == .enter, stage == .slashModel {
            stage = .modelPicker
        } else if key == .down, stage == .effortPicker {
            // Cursor moves from 2. Medium to 3. High
            effortOnHigh = true
        }
    }

    private var effortOnHigh = false

    func screen() -> [String]? {
        switch stage {
        case .idle:
            return [
                rule,
                "› Ask Codex to do anything",
                rule,
                "  GPT-6.2 Sol high · ~/project",
                "  ← for agents · ? for shortcuts",
            ]
        case .slashModel:
            return [
                "› /model  GPT-6.2 Sol · choose model and reasoning effort",
                rule,
                "› /model",
                rule,
                "  GPT-6.2 Sol high · ~/project",
            ]
        case .modelPicker:
            return [
                "  Select Model and Effort",
                "  1. GPT-6.3 Astra          Our most capable model.",
                "› 2. GPT-6.2 Sol (current)  Fast model.",
                "  enter select · esc back",
            ]
        case .effortPicker:
            return [
                "  Select Reasoning Level for GPT-6.3 Astra",
                "  1. Low",
                effortOnHigh ? "  2. Medium (default)" : "› 2. Medium (default)",
                effortOnHigh ? "› 3. High" : "  3. High",
                "  enter default · s session · esc back",
            ]
        case .switched:
            return [
                "• Model changed to gpt-6.3-astra high for this session only",
                rule,
                "› Ask Codex to do anything",
                rule,
                "  GPT-6.3 Astra high · ~/project",
            ]
        }
    }
}
