import XCTest
@testable import SlashCommandCore

/// Fixes from the second full audit (`audit/slash-command.md`): SC-007, SC-012, SC-016, SC-020, SC-021, SC-023, SC-028, SC-029.
/// SC-003 (Grok's TOML) is in `GrokDefaultsTOMLTests`.
final class AuditWave4BTests: KoreanMessagesTestCase {
    private let rule = String(repeating: "─", count: 40)

    // MARK: SC-007 — the Orca process in front is the one read

    #if os(macOS)
    private let chat = Target(host: .orcaChat(sessionID: "s1"), agent: .claude, label: "chat")

    func testOrcaReadsTheProcessThatWasInFront() throws {
        var readPID: pid_t?? = .none
        let found = try Detector.orca(pid: 4242, runtimePID: { 4242 }, active: { pid in
            readPID = .some(pid)
            return .chat(self.chat)
        })
        XCTAssertEqual(readPID, .some(4242), "The tab strip of the hotkey's front process is read, not the first Orca running")
        XCTAssertEqual(found.host, chat.host)
    }

    func testOrcaWhoseRuntimeIsAnotherProcessIsRefusedBeforeReading() {
        var read = false
        XCTAssertThrowsError(try Detector.orca(pid: 4242, runtimePID: { 777 }, active: { _ in
            read = true
            return .chat(self.chat)
        })) { error in
            XCTAssertEqual((error as? SlashCommandError)?.message,
                           loc("Not sent: another Orca is running and Slash Command reads that one's tabs, not this one's. Quit one of them and press again."))
        }
        XCTAssertFalse(read, "Neither the strip nor the lists are read, and nothing is sent")
    }

    func testOrcaWithoutAKnownFrontProcessOrRuntimeReadsAsBefore() throws {
        var readPIDs: [pid_t?] = []
        let active: (pid_t?) throws -> Detector.OrcaActive = { pid in readPIDs.append(pid); return .chat(self.chat) }
        _ = try Detector.orca(pid: nil, runtimePID: { 777 }, active: active)
        _ = try Detector.orca(pid: 4242, runtimePID: { nil }, active: active)
        XCTAssertEqual(readPIDs, [nil, 4242])
    }

    func testFrontProcessPrefersThePIDTheHotkeySaw() {
        XCTAssertEqual(Detector.frontProcess(known: 4242, bundleID: Detector.orcaBundleID, active: { _ in 1 }), 4242)
        XCTAssertEqual(Detector.frontProcess(known: nil, bundleID: Detector.orcaBundleID, active: { _ in 1 }), 1)
    }
    #endif

    // MARK: SC-012 — one deadline for the whole Orca call

    private final class Clock {
        var nanos: UInt64 = 1_000
    }

    private func answer(_ id: String) -> [UInt8] {
        Array("{\"id\":\"\(id)\",\"ok\":true,\"result\":{\"saved\":true}}\n".utf8)
    }

    private func failure(_ result: Result<[String: Any], OrcaRuntime.Failure>) -> OrcaRuntime.Failure? {
        if case .failure(let failure) = result { return failure }
        return nil
    }

    private let keepalive = Array("{\"_keepalive\":true}\n".utf8)

    func testKeepalivesDoNotExtendTheDeadline() {
        let clock = Clock()
        let deadline = OrcaRuntime.Deadline(seconds: 5, now: { clock.nanos })
        var reads = 0
        let result = OrcaRuntime.response(expectingID: "a", runtimeID: nil, deadline: deadline) { buffer in
            reads += 1
            clock.nanos += 1_000_000_000 // Each keepalive arrives a second later, inside each read's own timeout.
            buffer.replaceSubrange(0..<self.keepalive.count, with: self.keepalive)
            return self.keepalive.count
        }
        XCTAssertEqual(failure(result), .failed(loc("The Orca app did not respond")))
        XCTAssertEqual(reads, 5, "Stops once five seconds have passed, however many keepalives keep coming")
    }

    func testAnswerAfterKeepalivesWithinTheDeadlineIsTaken() {
        let clock = Clock()
        let deadline = OrcaRuntime.Deadline(seconds: 5, now: { clock.nanos })
        var lines = [keepalive, keepalive, answer("a")]
        let result = OrcaRuntime.response(expectingID: "a", runtimeID: nil, deadline: deadline) { buffer in
            clock.nanos += 1_000_000_000
            let line = lines.removeFirst()
            buffer.replaceSubrange(0..<line.count, with: line)
            return line.count
        }
        guard case .success(let value) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(value["saved"] as? Bool, true)
    }

    func testClosedOrTimedOutReadFails() {
        let deadline = OrcaRuntime.Deadline(seconds: 5)
        let result = OrcaRuntime.response(expectingID: "a", runtimeID: nil, deadline: deadline) { _ in 0 }
        XCTAssertEqual(failure(result), .failed(loc("The Orca app did not respond")))
    }

    func testDeadlineRemaining() {
        let clock = Clock()
        let deadline = OrcaRuntime.Deadline(seconds: 0.5, now: { clock.nanos })
        XCTAssertEqual(deadline.remaining ?? 0, 0.5, accuracy: 0.0001)
        clock.nanos += 499_000_000
        XCTAssertEqual(deadline.remaining ?? 0, 0.001, accuracy: 0.0001)
        #if os(macOS)
        let limit = deadline.remainingTimeval()
        XCTAssertEqual(limit?.tv_sec, 0)
        XCTAssertEqual(limit?.tv_usec, 1000, "Never zero, which would mean no timeout at all")
        #endif
        clock.nanos += 1_000_000
        XCTAssertNil(deadline.remaining)
        #if os(macOS)
        XCTAssertNil(deadline.remainingTimeval())
        #endif
    }

    // MARK: SC-016 — `probe-orca --seconds` is shown as given

    func testSecondsAreShownAsGiven() {
        XCTAssertEqual(CommandLineCheck.secondsText(0.5), "0.5")
        XCTAssertEqual(CommandLineCheck.secondsText(2.25), "2.25")
        XCTAssertEqual(CommandLineCheck.secondsText(30), "30")
        XCTAssertEqual(CommandLineCheck.secondsText(1e300), "1e+300", "A huge value does not trap")
    }

    // MARK: SC-020 — Claude Code's input box is the one at the bottom

    func testPromptTextReadsTheBottomInputBox() {
        let screen = [rule, "❯ 지난번에 보낸 질문", "", "● 답변", rule, "❯ ", rule, "  ? for shortcuts"]
        XCTAssertEqual(ClaudeScreen.promptText(screen), "", "A past prompt higher up is not the draft")
        XCTAssertEqual(ClaudeScreen.promptText([rule, "❯ 지난번에 보낸 질문", "● 답변", rule, "❯ 쓰던 글"]), "쓰던 글")
        XCTAssertEqual(ClaudeScreen.promptText([rule, "❯ "]), "")
        XCTAssertNil(ClaudeScreen.promptText(["❯ 1. Yes"]))
    }

    func testPromptTextOnARealScreenWithAPastPromptAbove() throws {
        struct Fixture: Decodable { let tail: [String] }
        func tail(_ name: String) throws -> [String] {
            let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
            return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).tail
        }
        let pastPrompt = [rule, "❯ 이전에 보낸 질문", "", "● 답변 한 줄", ""]
        XCTAssertEqual(ClaudeScreen.promptText(pastPrompt + (try tail("claude-draft"))), "쓰던 글 한 줄")
        XCTAssertEqual(ClaudeScreen.promptText(pastPrompt + (try tail("claude-idle"))), ClaudeScreen.promptText(try tail("claude-idle")))
    }

    func testDraftWaitIsNotEndedByAPastPromptAbove() throws {
        // Ghostty gives no draft: the runner waits until the draft is back in the box at the bottom, not in a past prompt above.
        let past = [rule, "❯ 이전에 보낸 질문", "● 답변"]
        let io = FakeIO()
        io.screens = [past + ["  ⎿  Set model to X", rule, "❯ "], past + ["  ⎿  Set model to X", rule, "❯ "], past + ["  ⎿  Set model to X", rule, "❯ 쓰던 글"]]
        let runner = Runner(io: io, sleep: { _ in }, initial: ScreenSnapshot(lines: past + [rule, "❯ 쓰던 글"], draft: nil))
        try runner.run([.expectResult(prefix: "Set model to", timeoutMs: 1000, failure: "f"), .text("next")])
        XCTAssertEqual(io.readCount, 3)
    }

    // MARK: SC-021 — a cancelled "Change effort level?" is not reported as a change

    private let claudeTarget = Target(host: .orca(handle: "term_x"), agent: .claude, label: "x")

    private func switcher(_ claude: FakeClaude) -> Switcher {
        Switcher(config: SlashCommandConfig(keepDefaults: true, acceptSwitchPrompt: false, slots: []),
                 claudeDefaults: ClaudeDefaults(url: URL(fileURLWithPath: "/nonexistent/settings.json")),
                 codexModels: { CodexModels(models: []) }, makeIO: { _ in claude }, sleep: { _ in })
    }

    func testCancelledEffortConfirmationIsNotASuccess() {
        let claude = FakeClaude()
        claude.asksBeforeEffortChange = true
        var switcher = switcher(claude)
        // The user answers No, then leaves the picker with Esc: Claude Code is back at its input box with "Kept model as …".
        switcher.onAwaitingUser = { _ in try? claude.type("2"); try? claude.type("\u{1B}") }
        XCTAssertThrowsError(try switcher.stepEffort(up: true, on: claudeTarget)) {
            XCTAssertEqual(($0 as? SlashCommandError)?.nothingToDo, true, "\($0)")
            XCTAssertEqual(($0 as? SlashCommandError)?.message, loc("Nothing was changed: the confirmation was cancelled."))
        }
        XCTAssertEqual(claude.effort, "high", "Nothing changed")
        XCTAssertEqual(claude.stage, .prompt)
    }

    func testAcceptedEffortConfirmationIsStillASuccess() throws {
        let claude = FakeClaude()
        claude.asksBeforeEffortChange = true
        var switcher = switcher(claude)
        switcher.onAwaitingUser = { _ in try? claude.type("\r") }
        let result = try switcher.stepEffort(up: true, on: claudeTarget)
        XCTAssertEqual(claude.effort, "xhigh")
        XCTAssertEqual(result.summary, "Opus 5.5 · xhigh")
    }

    // MARK: SC-023 — Windows version output ends lines with CRLF

    func testVersionOutputWithCRLF() {
        XCTAssertEqual(AgentVersions.parse(versionOutput: "codex-cli 0.162.0\r\n"), "0.162.0")
        XCTAssertEqual(AgentVersions.parse(versionOutput: "2.0.25\r\n"), "2.0.25")
        XCTAssertEqual(AgentVersions.parse(versionOutput: "\r\nv1.5.23\r\n"), "1.5.23")
        XCTAssertEqual(AgentVersions.parse(versionOutput: "2.1.302 (Claude Code)\r\n"), "2.1.302")
        XCTAssertEqual(AgentVersions.parse(versionOutput: "grok\t2.0.9\n"), "2.0.9", "LF and tabs as before")
    }

    // MARK: SC-028 — the reason a model list failed skips blank CRLF lines

    func testFailureReasonSkipsLeadingCRLFBlankLines() {
        let outcome = ModelLists.ask([.antigravity], locate: { _ in "/x/agy" }, run: { _, _ in
            ProcResult(status: 1, out: "\r\n \r\nNot signed in.\r\n", err: "\r\n\r\n", timedOut: false)
        })
        XCTAssertEqual(outcome[.antigravity], .failed("Not signed in."))
        let err = ModelLists.ask([.antigravity], locate: { _ in "/x/agy" }, run: { _, _ in
            ProcResult(status: 1, out: "", err: "\r\n\r\nPlease sign in first.\r\n", timedOut: false)
        })
        XCTAssertEqual(err[.antigravity], .failed("Please sign in first."))
    }

    // MARK: SC-029 — Settings reads the model lists again when it opens

    /// The Settings window lives in the app target, which the tests cannot import; its source is checked instead.
    func testSettingsReloadsTheCatalogWhenItOpensAgain() throws {
        let url = L10nTests.root.appendingPathComponent("Sources/SlashCommandApp/Settings.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        func body(of signature: String) throws -> String {
            let start = try XCTUnwrap(source.range(of: signature), signature)
            let rest = source[start.upperBound...]
            // Up to the next declaration at the same indentation.
            let end = rest.range(of: "\n    }\n")?.upperBound ?? rest.endIndex
            return String(rest[..<end])
        }
        XCTAssertTrue(try body(of: "    func reload() {").contains("catalog = AgentCatalog.load()"),
                      "Reopening Settings without unsaved edits reloads the Codex, Grok and saved model lists")
        let present = try body(of: "    func present() {")
        XCTAssertTrue(present.contains("model.refreshCatalog()"), "With unsaved edits, the lists are still read again")
        XCTAssertTrue(present.contains("model.reload()"))
        XCTAssertTrue(try body(of: "    func refreshCatalog() {").contains("catalog = AgentCatalog.load()"))
    }
}
