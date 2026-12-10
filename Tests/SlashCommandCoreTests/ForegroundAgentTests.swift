import XCTest
@testable import SlashCommandCore

/// The target is the agent that is the terminal's foreground job, and only while it still is.
/// An agent stopped with Ctrl+Z, or started with `&`, stays on the same tty with the same Orca handle, but the screen shows the shell.
final class ForegroundAgentTests: KoreanMessagesTestCase {
    #if os(macOS)
    /// A process on `tty` (default 7). `group` is its process group; the terminal's foreground group is `front`.
    private func process(_ pid: Int32, parent: Int32 = 1, tty: UInt32 = 7, group: Int32? = nil, front: Int32, handle: String? = nil,
                         _ arguments: String...) -> ProcessTable.Entry {
        ProcessTable.Entry(pid: pid, parent: parent, hasTerminal: true, terminalDevice: tty,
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

    func testOrcaSessionOnAnotherTTYDoesNotStandInForAStoppedAgent() {
        let shell = process(10, parent: 2, tty: 7, front: 10, handle: "term_a", "-zsh")
        let stoppedClaude = process(11, parent: 10, tty: 7, front: 10, handle: "term_a", "claude")
        let otherTTYClaude = process(5, parent: 3, tty: 9, front: 5, handle: "term_a", "claude")
        let parents: [Int32: Int32] = [10: 2, 11: 10, 5: 3, 3: 1, 2: 1]
        let envs: [Int32: [String]] = [2: ["PATH=/usr/bin"], 3: ["ORCA_TERMINAL_HANDLE=term_a"]]
        XCTAssertNil(AgentProcesses.agentProcess(orcaHandle: "term_a",
                                                 entries: [shell, stoppedClaude, otherTTYClaude],
                                                 parents: parents,
                                                 isTmux: { _ in false },
                                                 environment: { envs[$0] },
                                                 device: { _ in nil }))
    }

    func testOrcaTerminalAgentIsPickedOverASessionOnAnotherTTY() {
        let shell = process(10, parent: 2, tty: 7, front: 11, handle: "term_a", "-zsh")
        let activeClaude = process(11, parent: 10, tty: 7, front: 11, handle: "term_a", "claude")
        let otherTTYClaude = process(5, parent: 3, tty: 9, front: 5, handle: "term_a", "claude")
        let parents: [Int32: Int32] = [10: 2, 11: 10, 5: 3, 3: 1, 2: 1]
        let envs: [Int32: [String]] = [2: ["PATH=/usr/bin"], 3: ["ORCA_TERMINAL_HANDLE=term_a"]]
        XCTAssertEqual(AgentProcesses.agentProcess(orcaHandle: "term_a",
                                                   entries: [shell, activeClaude, otherTTYClaude],
                                                   parents: parents,
                                                   isTmux: { _ in false },
                                                   environment: { envs[$0] },
                                                   device: { _ in nil }),
                       AgentProcess(agent: .claude, pid: 11, started: 110))
    }

    func testOrcaTerminalClimbsPastUnreadableLoginOnSameTTY() {
        // On macOS, `/usr/bin/login` sits between Orca's pty host (pid 2) and `-zsh` (pid 10) on the same tty,
        // and is omitted from `entries` because it runs as root.
        let shell = process(10, parent: 9, tty: 7, front: 11, handle: "term_a", "-zsh")
        let activeClaude = process(11, parent: 10, tty: 7, front: 11, handle: "term_a", "claude")
        let otherTTYClaude = process(5, parent: 3, tty: 9, front: 5, handle: "term_a", "claude")
        let parents: [Int32: Int32] = [9: 2, 10: 9, 11: 10, 5: 3, 3: 1, 2: 1]
        let envs: [Int32: [String]] = [2: ["PATH=/usr/bin"], 3: ["ORCA_TERMINAL_HANDLE=term_a"]]
        XCTAssertEqual(AgentProcesses.agentProcess(orcaHandle: "term_a",
                                                   entries: [shell, activeClaude, otherTTYClaude],
                                                   parents: parents,
                                                   isTmux: { _ in false },
                                                   environment: { envs[$0] },
                                                   device: { $0 == 9 ? 7 : nil }),
                       AgentProcess(agent: .claude, pid: 11, started: 110))
    }

    func testOrcaMultipleTTYsRefusedWhenParentEnvironmentUnreadable() {
        let shell = process(10, parent: 2, tty: 7, front: 11, handle: "term_a", "-zsh")
        let activeClaude = process(11, parent: 10, tty: 7, front: 11, handle: "term_a", "claude")
        let otherTTYClaude = process(5, parent: 3, tty: 9, front: 5, handle: "term_a", "claude")
        let parents: [Int32: Int32] = [10: 2, 11: 10, 5: 3, 3: 1, 2: 1]
        XCTAssertNil(AgentProcesses.agentProcess(orcaHandle: "term_a",
                                                 entries: [shell, activeClaude, otherTTYClaude],
                                                 parents: parents,
                                                 isTmux: { _ in false },
                                                 environment: { _ in nil },
                                                 device: { _ in nil }))
    }

    func testOrcaNestedTerminalRefused() {
        // nvim on tty 7 opens a :terminal on tty 9 with claude running inside; tty 9's parent (nvim) already carries the handle.
        let shell = process(10, parent: 2, tty: 7, front: 12, handle: "term_a", "-zsh")
        let nvim = process(12, parent: 10, tty: 7, front: 12, handle: "term_a", "nvim")
        let innerShell = process(13, parent: 12, tty: 9, front: 14, handle: "term_a", "-zsh")
        let innerClaude = process(14, parent: 13, tty: 9, front: 14, handle: "term_a", "claude")
        let parents: [Int32: Int32] = [10: 2, 12: 10, 13: 12, 14: 13, 2: 1]
        let envs: [Int32: [String]] = [2: ["PATH=/usr/bin"]]
        XCTAssertNil(AgentProcesses.agentProcess(orcaHandle: "term_a",
                                                 entries: [shell, nvim, innerShell, innerClaude],
                                                 parents: parents,
                                                 isTmux: { _ in false },
                                                 environment: { envs[$0] },
                                                 device: { _ in nil }))
    }

    func testOrcaSoleInheritedTTYIsRefused() {
        // Even if the outer tty's processes are missing from the snapshot, a lone tty whose parent already carries the handle
        // (forked background session or nested screen/zellij pane) is refused.
        let otherTTYClaude = process(5, parent: 3, tty: 9, front: 5, handle: "term_a", "claude")
        let parents: [Int32: Int32] = [5: 3, 3: 1]
        let envs: [Int32: [String]] = [3: ["ORCA_TERMINAL_HANDLE=term_a"]]
        XCTAssertNil(AgentProcesses.agentProcess(orcaHandle: "term_a",
                                                 entries: [otherTTYClaude],
                                                 parents: parents,
                                                 isTmux: { _ in false },
                                                 environment: { envs[$0] },
                                                 device: { _ in nil }))
    }

    func testSinglePIDForegroundCheckRejectsMismatchedStartMissingPIDOrDifferentProgram() {
        let pid = getpid()
        XCTAssertFalse(ProcessTable.isForeground(pid: pid, started: 0))
        if let started = ProcessTable.startTime(of: pid) {
            // The test runner process is not Claude Code, so even if it has a foreground tty, agent identity must not match.
            XCTAssertFalse(ProcessTable.isForeground(pid: pid, started: started, agent: .claude))
        }
        XCTAssertFalse(ProcessTable.isForeground(pid: -1, started: 1))
        XCTAssertFalse(ProcessTable.isForeground(pid: 999_999_999, started: 1))
    }

    func testOrcaPsFallbackRefusesHandleSpanningMultipleTTYs() {
        let ps = """
          10     2    10    10 ttys007 /bin/zsh ORCA_TERMINAL_HANDLE=term_a
          11    10    11    10 ttys007 claude ORCA_TERMINAL_HANDLE=term_a
           5     3     5     5 ttys009 claude ORCA_TERMINAL_HANDLE=term_a
        """
        XCTAssertNil(AgentProcesses.agentProcess(orcaHandle: "term_a", psOutput: ps, startTime: { UInt64($0) * 10 }))

        // An unrelated variable ending with ORCA_TERMINAL_HANDLE on another tty must not poison the single valid tty.
        let withUnrelatedVar = """
          10     2    10    11 ttys007 /bin/zsh ORCA_TERMINAL_HANDLE=term_a
          11    10    11    11 ttys007 claude ORCA_TERMINAL_HANDLE=term_a
          20     1    20    20 ttys008 /bin/zsh SAVED_ORCA_TERMINAL_HANDLE=term_a
        """
        XCTAssertEqual(AgentProcesses.agentProcess(orcaHandle: "term_a", psOutput: withUnrelatedVar, startTime: { UInt64($0) * 10 }),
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

    func testMidSwitchForegroundLossStopsRunnerBeforeCommitWithoutUserWait() throws {
        // Without waiting for the user: the agent leaves the foreground after /model is typed, before Enter.
        let claude = FakeClaude()
        var runner = Runner(io: claude, sleep: { _ in })
        runner.stillInFront = { claude.sent.isEmpty }
        XCTAssertThrowsError(try runner.run(Plans.claude(AgentPreset(model: "sonnet", effort: "low")))) {
            XCTAssertEqual(String(describing: $0), loc("Stopped: the agent is no longer running in front in this terminal, so nothing more was sent."))
            XCTAssertEqual(($0 as? SlashCommandError)?.reason, .targetMoved)
        }
        XCTAssertEqual(claude.sent, ["\u{13}/model sonnet"], "Only the command text before leaving foreground should be sent; Enter must not follow")
    }

    func testMidSwitchForegroundLossStopsDriversBeforeCommit() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("midswitch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        func written(_ sim: SimTerminal) -> [String] {
            sim.trace.compactMap { if case .write(let bytes, _) = $0 { return bytes }; return nil }
        }

        // Grok: leaves foreground after typing /model, before Enter.
        let grokURL = dir.appendingPathComponent("grok.toml")
        try Data("[ui]\nyolo = false\n".utf8).write(to: grokURL)
        let grokSim = SimTerminal(base: FakeGrok(configURL: grokURL, known: ["grok-4.6": ("Grok 4.6", ["low", "high"])]))
        var grokTarget = Target(host: .orca(handle: "t1"), agent: .grok, label: "g")
        grokTarget.proof = .process(pid: 11, started: 110)
        let grokSwitcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(grok: AgentPreset(model: "grok-4.6", effort: "low"))]),
            grokModels: { GrokModels(models: [.init(id: "grok-4.6", name: "Grok 4.6", efforts: ["low", "high"])]) },
            grokDefaults: GrokDefaults(url: grokURL),
            makeIO: { _ in grokSim }, sleep: { _ in },
            stillInFront: { _ in written(grokSim).isEmpty }, untestedVersion: { _ in nil })
        XCTAssertThrowsError(try grokSwitcher.apply(slot: 1, to: grokTarget)) {
            XCTAssertEqual(($0 as? SlashCommandError)?.reason, .targetMoved)
        }
        XCTAssertEqual(written(grokSim), ["/model grok-4.6 low"], "Grok must send only the command text and stop before Enter")

        // Antigravity: leaves foreground after typing /model, before Enter.
        let agyURL = dir.appendingPathComponent("agy.json")
        try Data("{\"model\":\"Gemini 3.8 Flash (High)\"}\n".utf8).write(to: agyURL)
        let agySim = SimTerminal(base: FakeAgy(configURL: agyURL))
        var agyTarget = Target(host: .orca(handle: "t1"), agent: .antigravity, label: "a")
        agyTarget.proof = .process(pid: 12, started: 120)
        let agySwitcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(antigravity: AgentPreset(model: "Gemini 3.7 Flash", effort: "medium"))]),
            antigravityDefaults: AntigravityDefaults(url: agyURL),
            makeIO: { _ in agySim }, sleep: { _ in },
            stillInFront: { _ in written(agySim).isEmpty }, untestedVersion: { _ in nil })
        XCTAssertThrowsError(try agySwitcher.apply(slot: 1, to: agyTarget)) {
            XCTAssertEqual(($0 as? SlashCommandError)?.reason, .targetMoved)
        }
        XCTAssertEqual(written(agySim), ["/model"], "Antigravity must send only /model and stop before Enter")

        // OpenCode: leaves foreground after typing /models, before Enter.
        let ocURL = dir.appendingPathComponent("oc.json")
        try Data("{\"recent\":[{\"modelID\":\"GLM-5.3-Flash\"}],\"variant\":{\"GLM-5.3-Flash\":\"high\"}}\n".utf8).write(to: ocURL)
        let ocSim = SimTerminal(base: FakeOpenCode(configURL: ocURL))
        var ocTarget = Target(host: .orca(handle: "t1"), agent: .opencode, label: "o")
        ocTarget.proof = .process(pid: 13, started: 130)
        let ocSwitcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(opencode: AgentPreset(model: "DeepSeek V4.1 Flash OpenCode Go", effort: "low"))]),
            opencodeDefaults: OpenCodeDefaults(url: ocURL),
            makeIO: { _ in ocSim }, sleep: { _ in },
            stillInFront: { _ in written(ocSim).isEmpty }, untestedVersion: { _ in nil })
        XCTAssertThrowsError(try ocSwitcher.apply(slot: 1, to: ocTarget)) {
            XCTAssertEqual(($0 as? SlashCommandError)?.reason, .targetMoved)
        }
        XCTAssertEqual(written(ocSim), ["/models"], "OpenCode must send only /models and stop before Enter")
    }
}
