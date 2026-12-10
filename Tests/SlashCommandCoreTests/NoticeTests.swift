import XCTest
@testable import SlashCommandCore

final class NoticeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        L10n.use(language: "en", directory: nil)
    }

    override func tearDown() {
        L10n.use(language: "en", directory: nil)
        super.tearDown()
    }

    func testAllReasonTitlesAndDispositionLines() {
        let target = Target(host: .orca(handle: "t1"), agent: .claude, label: "work")
        let expectedTitles: [SlashCommandError.Reason: String] = [
            .unsupportedApp: "Not a supported terminal",
            .noAgent: "No agent in this terminal",
            .targetAmbiguous: "Can't tell which tab",
            .needsAccessibility: "Permission needed",
            .needsAutomation: "Permission needed",
            .screenUnreadable: "Can't read the screen",
            .agentNotReady: "The agent is asking something",
            .draftBlocks: "Draft in the input box",
            .presetInvalid: "Preset needs fixing",
            .agentRefused: "The agent said no",
            .agentUIChanged: "The agent's screen changed",
            .targetMoved: "The terminal moved away",
            .ioFailed: "Couldn't reach the terminal",
            .defaultsAtRisk: "Can't protect your default",
            .remoteHost: "Runs on another computer",
            .appBusy: "Still switching",
            .unclassified: "Switch didn't finish",
        ]
        let expectedDispositionLines: [SlashCommandError.Disposition: String] = [
            .nothingSent: "No keys were sent.",
            .backedOut: "Nothing was changed.",
            .stoppedMidway: "Stopped midway — check the terminal.",
        ]

        for reason in SlashCommandError.Reason.allCases {
            XCTAssertEqual(Notice.reasonTitle(for: reason), expectedTitles[reason], "title mismatch for \(reason)")
            for (disposition, expectedLine) in expectedDispositionLines {
                var error = SlashCommandError("detail text", reason: reason, disposition: disposition)
                error.target = target
                let notice = Notice.make(error: error)
                XCTAssertEqual(notice.title, expectedTitles[reason], "\(reason)/\(disposition)")
                XCTAssertEqual(notice.lines.first, expectedLine, "\(reason)/\(disposition)")
                XCTAssertTrue(notice.lines.contains("Claude Code · Orca · work"), "\(reason)/\(disposition)")
                XCTAssertEqual(notice.lines.last, "detail text", "\(reason)/\(disposition)")
                if disposition == .stoppedMidway {
                    XCTAssertEqual(notice.seconds, 8, "\(reason)/\(disposition)")
                } else if reason == .needsAccessibility || reason == .needsAutomation {
                    XCTAssertEqual(notice.seconds, 6, "\(reason)/\(disposition)")
                } else {
                    XCTAssertEqual(notice.seconds, 4, "\(reason)/\(disposition)")
                }
            }
        }
    }

    func testSwitchedWithWarningShowsForAtLeastFourSecondsEvenWhenUnnamed() {
        let target = Target(host: .orca(handle: "t1"), agent: .claude, label: "tab")
        let preset = AgentPreset(model: "opus", effort: "high")
        let result = SwitchResult(target: target, slotName: "", preset: preset, warning: "Could not restore default.", confirmations: ["Set model to Opus 5.5"], pendingRestore: nil)
        let notice = Notice.make(result: result, successNotice: false)
        XCTAssertNotNil(notice)
        XCTAssertGreaterThanOrEqual(notice?.seconds ?? 0, 4)
        XCTAssertEqual(notice?.lines.first, "⚠️ Could not restore default.")
        XCTAssertTrue(notice?.lines.contains("Claude Code · Orca · tab") == true)
    }

    func testCleanSuccessHiddenWhenSuccessNoticeOff() {
        let target = Target(host: .orca(handle: "t1"), agent: .claude, label: "tab")
        let preset = AgentPreset(model: "opus", effort: "high")
        let result = SwitchResult(target: target, slotName: "", preset: preset, warning: nil, confirmations: ["Set model to Opus 5.5"], pendingRestore: nil)
        XCTAssertNil(Notice.make(result: result, successNotice: false))
        let shown = Notice.make(result: result, successNotice: true)
        XCTAssertEqual(shown?.seconds, 1.6)
    }

    func testProgressNoticeStaysUntilReplaced() {
        let target = Target(host: .ghostty(terminalID: "g1"), agent: .codex, label: "dev")
        let notice = Notice.progress(target: target)
        XCTAssertEqual(notice.title, "Switching…")
        XCTAssertEqual(notice.lines, ["Codex · Ghostty · dev", "Don't type until it finishes."])
        XCTAssertNil(notice.seconds)
    }

    func testPermissionPromptGateOpensOncePerKind() {
        var gate = PermissionPromptGate()
        XCTAssertTrue(gate.shouldAutoOpen(.accessibility))
        XCTAssertFalse(gate.shouldAutoOpen(.accessibility))
        XCTAssertTrue(gate.shouldAutoOpen(.automation))
        XCTAssertFalse(gate.shouldAutoOpen(.automation))
    }

    func testControlLetterOnlyRejectedAsTerminalKey() throws {
        let c = try XCTUnwrap(HotkeyKey.named("c"))
        let z = try XCTUnwrap(HotkeyKey.named("z"))
        let one = try XCTUnwrap(HotkeyKey.named("1"))
        XCTAssertTrue(Hotkey.isControlLetterOnly(key: c, modifiers: ["control"]))
        XCTAssertTrue(Hotkey.isControlLetterOnly(key: z, modifiers: ["control"]))
        XCTAssertFalse(Hotkey.isControlLetterOnly(key: c, modifiers: ["control", "option"]))
        XCTAssertFalse(Hotkey.isControlLetterOnly(key: c, modifiers: ["command"]))
        XCTAssertFalse(Hotkey.isControlLetterOnly(key: one, modifiers: ["control"]))
    }

    func testLastSwitchRecordMenuLine() {
        let error = SlashCommandError("blocked", reason: .agentNotReady, disposition: .nothingSent)
        let start = Date(timeIntervalSince1970: 1000)
        let record = LastSwitchRecord.failed(error, at: start)
        XCTAssertEqual(record.menuLine(now: start.addingTimeInterval(12)), "12s ago: No keys were sent. — The agent is asking something")
        XCTAssertEqual(record.menuLine(now: start.addingTimeInterval(125)), "2m ago: No keys were sent. — The agent is asking something")
    }
}
