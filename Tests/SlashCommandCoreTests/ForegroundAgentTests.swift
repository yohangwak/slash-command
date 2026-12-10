import XCTest
@testable import SlashCommandCore

/// The target is the agent that is the terminal's foreground job, and only while it still is.
/// An agent stopped with Ctrl+Z, or started with `&`, stays on the same tty with the same Orca handle, but the screen shows the shell.
final class ForegroundAgentTests: KoreanMessagesTestCase {
    #if os(macOS)
    /// A process on tty 7. `group` is its process group; the terminal's foreground group is `front`.
    private func process(_ pid: Int32, parent: Int32 = 1, group: Int32? = nil, front: Int32, handle: String? = nil,
                         _ arguments: String...) -> ProcessTable.Entry {
        ProcessTable.Entry(pid: pid, parent: parent, hasTerminal: true, terminalDevice: 7,
                           processGroup: group ?? pid, foregroundGroup: front,
                           arguments: arguments, environment: handle.map { ["ORCA_TERMINAL_HANDLE=\($0)"] } ?? [],
                           executable: "", started: UInt64(pid) * 10)
    }

    // MARK: negative controls (these failed before the foreground rule: the stopped agent was taken)

    func testStoppedAgentBehindAShellIsNotTheTarget() {
        let shell = process(10, front: 10, "-zsh")
        let claude = process(11, parent: 10, front: 10, "claude")
        XCTAssertNil(TTYProcesses.agent(in: [shell, claude], parents: [10: 1, 11: 10]))
    }

    func testOrcaHandleWithStoppedAgentIsNotTheTarget() {
        let shell = process(10, front: 10, handle: "term_a", "-zsh")
        let claude = process(11, parent: 10, front: 10, handle: "term_a", "claude")
        XCTAssertNil(AgentProcesses.agent(orcaHandle: "term_a", entries: [shell, claude], parents: [10: 1, 11: 10], isTmux: { _ in false }))
    }

    func testBackgroundAgentIsNotTheTarget() {
        // `claude &`: its own process group, while the shell keeps the terminal.
        let shell = process(10, front: 10, "-zsh")
        let claude = process(11, parent: 10, group: 11, front: 10, "claude")
        XCTAssertNil(TTYProcesses.agentProcess(in: [shell, claude], parents: [10: 1, 11: 10]))
    }

    // MARK: positive controls

    func testForegroundAgentIsTheTargetWithItsProcess() {
        let shell = process(10, front: 11, "-zsh")
        let claude = process(11, parent: 10, front: 11, "claude")
        XCTAssertEqual(TTYProcesses.agentProcess(in: [shell, claude], parents: [10: 1, 11: 10]),
                       AgentProcess(agent: .claude, pid: 11, started: 110))
    }

    func testWrapperAndAgentInOneGroupAreTheAgent() {
        // `node …/claude` starting the native `claude`: one process group, in front.
        let shell = process(10, front: 11, "-zsh")
        let node = process(11, parent: 10, front: 11, "node", "/usr/local/lib/node_modules/x/cli.js")
        let claude = process(12, parent: 11, group: 11, front: 11, "claude")
        XCTAssertEqual(TTYProcesses.agent(in: [shell, node, claude], parents: [10: 1, 11: 10, 12: 11]), .claude)
    }

    func testStoppedCodexDoesNotHideClaudeInFront() {
        let shell = process(10, front: 12, "-zsh")
        let codex = process(11, parent: 10, front: 12, "codex")
        let claude = process(12, parent: 10, front: 12, "claude")
        XCTAssertEqual(TTYProcesses.agent(in: [shell, codex, claude], parents: [10: 1, 11: 10, 12: 10]), .claude)
    }

    func testOrcaForegroundAgentCarriesItsProcess() {
        let shell = process(10, front: 11, handle: "term_a", "-zsh")
        let claude = process(11, parent: 10, front: 11, handle: "term_a", "claude")
        XCTAssertEqual(AgentProcesses.agentProcess(orcaHandle: "term_a", entries: [shell, claude], parents: [10: 1, 11: 10], isTmux: { _ in false }),
                       AgentProcess(agent: .claude, pid: 11, started: 110))
    }

    // MARK: Ghostty 1.3 (no tty): title and folder only name candidates

    private let shellScreen = ["Last login: Thu Dec 10 09:00:00 on ttys003", "me@mac proj % "]

    func testGhosttyTitleSayingClaudeOverAShellIsRefused() {
        XCTAssertThrowsError(try Detector.ghosttyWithoutTTY(id: "1", name: "claude-notes", candidates: [.claude], screen: shellScreen))
    }

    func testGhosttyClaudeInAnotherWindowOfTheSameFolderIsRefused() {
        // `kinds(inDirectory:)` finds the claude of another window in the same folder; this window shows a shell.
        XCTAssertThrowsError(try Detector.ghosttyWithoutTTY(id: "1", name: "proj", candidates: [.claude], screen: shellScreen))
        XCTAssertThrowsError(try Detector.ghosttyWithoutTTY(id: "1", name: "proj", candidates: [.claude, .codex], screen: shellScreen))
    }

    func testGhosttyCandidateShownOnScreenIsTakenWithoutLocalDefaults() throws {
        let screen = try XCTUnwrap(FakeClaude().screen())
        let target = try Detector.ghosttyWithoutTTY(id: "1", name: "proj", candidates: [.claude], screen: screen)
        XCTAssertEqual(target.agent, .claude)
        XCTAssertEqual(target.proof, .screenOnly)
        XCTAssertFalse(target.defaultsAreLocal, "Over ssh the agent's defaults file is not this computer's")
        XCTAssertThrowsError(try Detector.ghosttyWithoutTTY(id: "1", name: "proj", candidates: [.codex], screen: screen),
                             "Another agent's input box does not stand in for the candidate")
    }
    #endif

    // MARK: checked again before keys

    private func config() -> SlashCommandConfig {
        SlashCommandConfig(keepDefaults: true, acceptSwitchPrompt: false,
                           slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "medium"),
                                        grok: AgentPreset(model: "grok-4", effort: "high"))])
    }

    func testAgentThatLeftTheForegroundGetsNoKeys() throws {
        for agent in [Agent.claude, .grok] {
            let claude = FakeClaude()
            var target = Target(host: .orca(handle: "term_x"), agent: agent, label: "x")
            target.proof = .process(pid: 11, started: 110)
            let switcher = Switcher(config: config(), codexModels: { CodexModels(models: []) }, makeIO: { _ in claude },
                                    sleep: { _ in }, stillInFront: { _ in false })
            XCTAssertThrowsError(try switcher.apply(slot: 1, to: target)) {
                XCTAssertEqual(String(describing: $0), Switcher.notInFront(agent))
            }
            XCTAssertEqual(claude.sent, [], "\(agent)")
            XCTAssertThrowsError(try switcher.stepEffort(up: true, on: target))
            XCTAssertEqual(claude.sent, [], "\(agent)")
        }
    }

    func testAgentStillInFrontIsSwitched() throws {
        let claude = FakeClaude()
        var target = Target(host: .orca(handle: "term_x"), agent: .claude, label: "x")
        target.proof = .process(pid: 11, started: 110)
        var checked: [Target] = []
        let switcher = Switcher(config: config(), codexModels: { CodexModels(models: []) }, makeIO: { _ in claude },
                                sleep: { _ in }, stillInFront: { checked.append($0); return true })
        _ = try switcher.apply(slot: 1, to: target)
        XCTAssertEqual(claude.model, "Sonnet 5.5")
        XCTAssertEqual(checked.first, target)
    }

    func testKeysAfterWaitingForTheUserNeedTheAgentStillInFront() throws {
        // Claude Code asks "Switch model?" after /model; the app leaves it to the user. The user answers, and meanwhile the agent left the front.
        let claude = FakeClaude()
        claude.asksBeforeSwitching = true
        var answered = false
        var runner = Runner(io: claude, sleep: { _ in
            if claude.stage == .confirm, !answered { answered = true; try? claude.type("\r") }
        })
        runner.stillInFront = { !answered }
        XCTAssertThrowsError(try runner.run(Plans.claude(AgentPreset(model: "sonnet", effort: "low")))) {
            XCTAssertEqual(String(describing: $0), loc("Stopped: the agent is no longer running in front in this terminal, so nothing more was sent."))
        }
        XCTAssertTrue(answered)
        XCTAssertEqual(claude.model, "Sonnet 5.5")
        XCTAssertFalse(claude.sent.joined().contains("/effort"), "The second command must not be typed")
        // Positive control: with the agent still in front the second command goes on.
        let again = FakeClaude()
        again.asksBeforeSwitching = true
        var done = false
        var ok = Runner(io: again, sleep: { _ in
            if again.stage == .confirm, !done { done = true; try? again.type("\r") }
        })
        ok.stillInFront = { true }
        _ = try ok.run(Plans.claude(AgentPreset(model: "sonnet", effort: "low")))
        XCTAssertEqual(again.effort, "low")
    }
}
