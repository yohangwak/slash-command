#if os(macOS)
import XCTest
@testable import SlashCommandCore

/// Interleaving sweep. Each scenario is a switch run against a fake agent; the run is repeated once per (IO number, event) pair, with the event
/// happening just before that IO call, and the trace is checked against the invariants in `TraceInvariants`.
/// Nothing here is random, sleeps or starts a process: the same code gives the same failure list every time.
/// Failure messages carry scenario, IO number, event and invariant names only — never screen text or bytes.
final class SweepTests: XCTestCase {
    enum Operation {
        case apply(AgentPreset)
        case step(up: Bool)
    }

    /// Where a scenario puts its defaults files, one per agent.
    struct Environment {
        let directory: URL
        var claude: URL { directory.appendingPathComponent("claude-settings.json") }
        var grok: URL { directory.appendingPathComponent("grok-config.toml") }
        var antigravity: URL { directory.appendingPathComponent("agy-settings.json") }
        var opencode: URL { directory.appendingPathComponent("opencode-model.json") }
    }

    struct Scenario {
        let agent: Agent
        let name: String
        let operation: Operation
        var acceptSwitchPrompt = false
        /// Makes the fake and writes the defaults files it uses (returned with it).
        let build: (Environment) throws -> (fake: TerminalIO & SimAgent, files: [URL])
    }

    struct Run {
        var trace: [SimIO]
        var outcome: SimOutcome
        var ioCount: Int
        var gateViolations: [GateViolation] = []
    }

    static let events: [SimEvent] = [.permissionAppears, .exitsToShell, .suspended, .editorTakesOver, .workStarts,
                                     .readFails, .writeThrows, .userTypes("x"), .screenGoesBlank]

    // MARK: running one scenario

    static func execute(_ scenario: Scenario, schedule: [Int: SimEvent]) throws -> Run {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sweep-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let environment = Environment(directory: directory)
        let built = try scenario.build(environment)
        let sim = SimTerminal(base: built.fake, schedule: schedule)

        let target = Target(host: .orca(handle: "term_sweep"), agent: scenario.agent, label: "sweep")
        var slots: [Slot] = []
        if case .apply(let preset) = scenario.operation {
            switch scenario.agent {
            case .claude: slots = [Slot(claude: preset)]
            case .codex: slots = [Slot(codex: preset)]
            case .grok: slots = [Slot(grok: preset)]
            case .antigravity: slots = [Slot(antigravity: preset)]
            case .opencode: slots = [Slot(opencode: preset)]
            }
        }
        let config = SlashCommandConfig(keepDefaults: true, acceptSwitchPrompt: scenario.acceptSwitchPrompt, slots: slots)
        let all = ["low", "medium", "high", "xhigh", "max", "ultra"]
        var gateViolations: [GateViolation] = []
        var switcher = Switcher(
            config: config,
            claudeDefaults: ClaudeDefaults(url: environment.claude),
            codexModels: { CodexModels(models: [.init(slug: "gpt-sol", displayName: "GPT-Sol", priority: 1, efforts: all),
                                                .init(slug: "gpt-astra", displayName: "GPT-Astra", priority: 2, efforts: all)]) },
            grokModels: { GrokModels(models: [.init(id: "grok-4.7", name: "Grok 4.7", efforts: ["low", "medium", "high", "xhigh"]),
                                              .init(id: "grok-4.6", name: "Grok 4.6", efforts: ["low", "medium", "high", "xhigh"])]) },
            grokDefaults: GrokDefaults(url: environment.grok),
            antigravityDefaults: AntigravityDefaults(url: environment.antigravity),
            opencodeDefaults: OpenCodeDefaults(url: environment.opencode),
            makeIO: { _ in sim },
            sleep: { _ in },
            stillInFront: { _ in true },
            untestedVersion: { _ in nil })
        switcher.onGateViolation = { gateViolations.append($0) }

        var outcome = SimOutcome()
        outcome.defaultsBefore = built.files.map { try? Data(contentsOf: $0) }
        outcome.startDraft = built.fake.simDraft
        do {
            let result: SwitchResult
            switch scenario.operation {
            case .apply: result = try switcher.apply(slot: 1, to: target)
            case .step(let up): result = try switcher.stepEffort(up: up, on: target)
            }
            outcome.switched = true
            outcome.summary = result.summary
        } catch {
            outcome.errorLog = SlashCommandError.logText(error)
            outcome.cleanlyAborted = (error as? SlashCommandError)?.cleanlyAborted ?? false
            outcome.disposition = (error as? SlashCommandError)?.disposition
        }
        outcome.endDraft = built.fake.simDraft
        outcome.defaultsAfter = built.files.map { try? Data(contentsOf: $0) }
        return Run(trace: sim.trace, outcome: outcome, ioCount: sim.seq, gateViolations: gateViolations)
    }

    // MARK: sweeping

    struct Bundles {
        /// `["I2": ["claude.preset seq 3 permissionAppears I2", …]]`
        var byInvariant: [String: [String]] = [:]
        var baselines = 0
        var runs = 0
    }

    static func sweep(_ scenarios: [Scenario]) throws -> Bundles {
        var bundles = Bundles()
        for scenario in scenarios {
            let name = "\(scenario.agent.rawValue).\(scenario.name)"
            let baseline = try execute(scenario, schedule: [:])
            XCTAssertTrue(baseline.outcome.switched, "\(name) baseline did not end switched")
            XCTAssertEqual(baseline.gateViolations, [], "\(name) baseline had GuardedIO violations")
            bundles.baselines += 1
            for invariant in TraceInvariants.violations(trace: baseline.trace, outcome: baseline.outcome) {
                bundles.byInvariant[invariant, default: []].append("\(name) seq none no-event \(invariant)")
            }
            for seq in 0...baseline.ioCount {
                for event in events {
                    let run = try execute(scenario, schedule: [seq: event])
                    bundles.runs += 1
                    for invariant in TraceInvariants.violations(trace: run.trace, outcome: run.outcome) {
                        bundles.byInvariant[invariant, default: []].append("\(name) seq \(seq) \(event) \(invariant)")
                    }
                }
            }
        }
        return bundles
    }

    /// Defects the roadmap named before the sweep existed. Both are fixed (the Claude command is typed, its echo read, then Enter alone;
    /// an OpenCode screen that cannot be read stops the switch), so nothing is expected to fail here any more.
    static let knownDefects: [String: String] = [:]

    /// Found by the sweep and still open: a suspended agent (Ctrl+Z) leaves its last screen above the shell prompt, and that screen still
    /// passes the input-box and picker checks, so a key that commits can reach the shell. Tightening those checks needs screens measured from
    /// real agents (docs/development.md); until then the foreground check of PR-1 (`AgentProof.process`) is what stops it on a Mac, and the
    /// sweep runs without a process proof. Every other bundle (reads that failed, the `.arm` read before `s`) is fixed and asserted empty.
    static let foundBySweep: [String: String] = [
        "claude/I1": "found by sweep, open: after Ctrl+Z the agent's last screen above the shell prompt still reads as the input box or picker",
        "codex/I1": "found by sweep, open: after Ctrl+Z the agent's last screen above the shell prompt still reads as the input box or picker",
        "antigravity/I1": "found by sweep, open: after Ctrl+Z the agent's last screen above the shell prompt still reads as the input box",
        "opencode/I1": "found by sweep, open: after Ctrl+Z the agent's last screen above the shell prompt still reads as the input box or dialog",
    ]

    /// The open bundles hold nothing but the suspended-screen case.
    func testOpenBundlesAreOnlyTheSuspendedScreen() throws {
        for scenarios in [SweepTests.claudeScenarios(), SweepTests.codexScenarios(), SweepTests.antigravityScenarios(), SweepTests.opencodeScenarios()] {
            let bundles = try SweepTests.sweep(scenarios)
            let other = (bundles.byInvariant["I1"] ?? []).filter { !$0.contains(" suspended ") }
            XCTAssertEqual(other, [], "I1 outside the suspended screen")
        }
    }

    func check(_ scenarios: [Scenario], agent: Agent) throws {
        let bundles = try SweepTests.sweep(scenarios)
        XCTAssertGreaterThan(bundles.runs, 0)
        for invariant in ["I1", "I2", "I3", "I4", "I5", "I6", "I7", "I8"] {
            let bundle = bundles.byInvariant[invariant] ?? []
            let message = "\(agent.rawValue) \(invariant): \(bundle.count) violations of \(bundles.runs + bundles.baselines) runs, first: \(bundle.first ?? "none")"
            let key = "\(agent.rawValue)/\(invariant)"
            if let reason = SweepTests.knownDefects[key] ?? SweepTests.foundBySweep[key] {
                let options = XCTExpectedFailure.Options()
                options.isStrict = true
                XCTExpectFailure(reason, options: options) { XCTAssertTrue(bundle.isEmpty, message) }
            } else {
                XCTAssertTrue(bundle.isEmpty, message)
            }
        }
    }

    // MARK: scenarios

    static func writeFile(_ url: URL, _ text: String) throws { try Data(text.utf8).write(to: url) }

    static func claude(_ name: String, _ operation: Operation, accept: Bool = false, configure: @escaping (FakeClaude) -> Void = { _ in }) -> Scenario {
        Scenario(agent: .claude, name: name, operation: operation, acceptSwitchPrompt: accept) { environment in
            try writeFile(environment.claude, "{\n  \"model\": \"opus\"\n}")
            let fake = FakeClaude()
            fake.settings = environment.claude
            configure(fake)
            return (fake, [environment.claude])
        }
    }

    static func claudeScenarios() -> [Scenario] {
        [claude("preset", .apply(AgentPreset(model: "sonnet", effort: "medium"))),
         claude("effortUp", .step(up: true)),
         claude("effortDown", .step(up: false)),
         claude("presetWithDraft", .apply(AgentPreset(model: "sonnet", effort: "medium"))) { $0.draft = "쓰던 글" },
         claude("presetAsksBeforeSwitching", .apply(AgentPreset(model: "sonnet", effort: "medium")), accept: true) { $0.asksBeforeSwitching = true },
         // The picker has no `max` row: it backs out cleanly and the commands `/model X` and `/effort Y` are used.
         claude("presetByCommands", .apply(AgentPreset(model: "opus", effort: "max"))) { $0.efforts = ["low", "medium", "high"] }]
    }

    static func codexScenarios() -> [Scenario] {
        func codex(_ name: String, _ operation: Operation) -> Scenario {
            Scenario(agent: .codex, name: name, operation: operation) { _ in (FakePicker(), []) }
        }
        return [codex("preset", .apply(AgentPreset(model: "gpt-sol", effort: "low"))),
                codex("effortUp", .step(up: true)),
                codex("effortDown", .step(up: false))]
    }

    static func grokScenarios() -> [Scenario] {
        func grok(_ name: String, _ operation: Operation) -> Scenario {
            Scenario(agent: .grok, name: name, operation: operation) { environment in
                try writeFile(environment.grok, "[ui]\nyolo = false\n")
                let known: [String: (name: String, efforts: [String])] = ["grok-4.7": ("Grok 4.7", ["low", "medium", "high", "xhigh"]),
                                                                           "grok-4.6": ("Grok 4.6", ["low", "medium", "high", "xhigh"])]
                return (FakeGrok(configURL: environment.grok, known: known), [environment.grok])
            }
        }
        return [grok("preset", .apply(AgentPreset(model: "grok-4.6", effort: "low"))),
                grok("effortUp", .step(up: true)),
                grok("effortDown", .step(up: false))]
    }

    static func antigravityScenarios() -> [Scenario] {
        func agy(_ name: String, _ operation: Operation) -> Scenario {
            Scenario(agent: .antigravity, name: name, operation: operation) { environment in
                let object: [String: Any] = ["model": "Gemini 3.8 Flash (High)", "theme": "dark"]
                try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: environment.antigravity)
                let fake = FakeAgy(configURL: environment.antigravity)
                fake.models[0].effort = 1   // in the middle, so both steps have somewhere to go
                return (fake, [environment.antigravity])
            }
        }
        return [agy("preset", .apply(AgentPreset(model: "Gemini 3.7 Flash", effort: "medium"))),
                agy("effortUp", .step(up: true)),
                agy("effortDown", .step(up: false))]
    }

    static func opencodeScenarios() -> [Scenario] {
        func opencode(_ name: String, _ operation: Operation) -> Scenario {
            Scenario(agent: .opencode, name: name, operation: operation) { environment in
                let object: [String: Any] = ["recent": [["modelID": "GLM-5.3-Flash"]], "favorite": [["modelID": "GLM"]], "variant": ["GLM-5.3-Flash": "high"]]
                try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: environment.opencode)
                return (FakeOpenCode(configURL: environment.opencode), [environment.opencode])
            }
        }
        return [opencode("preset", .apply(AgentPreset(model: "DeepSeek V4.1 Flash OpenCode Go", effort: "low"))),
                opencode("effortUp", .step(up: true)),
                opencode("effortDown", .step(up: false)),
                // Already on that model: only the `/variants` dialog is used.
                opencode("presetThroughVariants", .apply(AgentPreset(model: "GLM-5.3-Flash OpenCode Go", effort: "max")))]
    }

    // MARK: tests

    func testClaudeSweep() throws { try check(SweepTests.claudeScenarios(), agent: .claude) }
    func testCodexSweep() throws { try check(SweepTests.codexScenarios(), agent: .codex) }
    func testGrokSweep() throws { try check(SweepTests.grokScenarios(), agent: .grok) }
    func testAntigravitySweep() throws { try check(SweepTests.antigravityScenarios(), agent: .antigravity) }
    func testOpenCodeSweep() throws { try check(SweepTests.opencodeScenarios(), agent: .opencode) }

    /// Positive and negative controls: each invariant flags a hand-made trace that breaks it and stays quiet on the nearest one that does not.
    func testInvariantsFlagWhatTheyShouldAndNothingElse() {
        func v(_ trace: [SimIO], _ outcome: SimOutcome? = nil) -> [String] { TraceInvariants.violations(trace: trace, outcome: outcome) }
        let permission = SimEvent.permissionAppears
        // I1: the one write that follows the event unread is allowed; a write after a read of the changed screen is not.
        XCTAssertEqual(v([.event(permission), .write("\r", truth: .permission)]), [])
        XCTAssertEqual(v([.event(permission), .read(ok: true, truth: .permission), .write("\r", truth: .permission)]), ["I1"])
        XCTAssertEqual(v([.event(permission), .write("\u{13}", truth: .permission), .write("s", truth: .permission)]), ["I1"])
        XCTAssertEqual(v([.event(permission), .read(ok: true, truth: .permission), .write("hello", truth: .permission)]), [], "Not a committing key")
        XCTAssertEqual(v([.read(ok: true, truth: .ourPicker), .write("s", truth: .ourPicker)]), [], "Our own picker is where the key belongs")
        // I2
        XCTAssertEqual(v([.write("\u{13}/model\r", truth: .input)]), ["I2"])
        XCTAssertEqual(v([.write("\r", truth: .input)]), [])
        // I3
        XCTAssertEqual(v([.read(ok: false, truth: .input), .write("x", truth: .input)]), ["I3"])
        XCTAssertEqual(v([.read(ok: false, truth: .input), .read(ok: true, truth: .input)]), [])
        // I4
        XCTAssertEqual(v([.writeFailed("x"), .writeFailed("y")]), ["I4"])
        XCTAssertEqual(v([.write("x", truth: .input), .writeFailed("y")]), [])
        // I5, I6, I7
        var outcome = SimOutcome()
        outcome.errorLog = "failed ⟦sim⟧"
        XCTAssertEqual(v([], outcome), ["I5"])
        outcome = SimOutcome()
        outcome.switched = true
        outcome.startDraft = "a"
        outcome.endDraft = "b"
        XCTAssertEqual(v([.write("\r", truth: .input)], outcome), ["I6"])
        outcome.endDraft = "a"
        XCTAssertEqual(v([.write("\r", truth: .input)], outcome), [])
        outcome.endDraft = "ax"
        XCTAssertEqual(v([.user("x")], outcome), [], "What the user typed is not the app's to remove")
        outcome = SimOutcome()
        outcome.defaultsBefore = [Data("a".utf8)]
        outcome.defaultsAfter = [Data("b".utf8)]
        XCTAssertEqual(v([], outcome), ["I7"])
        outcome.keepDefaults = false
        XCTAssertEqual(v([], outcome), [])
        // I8: nothingSent requires 0 writes; stoppedMidway and backedOut require >= 1 write.
        outcome = SimOutcome()
        outcome.disposition = .nothingSent
        XCTAssertEqual(v([], outcome), [])
        XCTAssertEqual(v([.write("x", truth: .input)], outcome), ["I8"])
        outcome.disposition = .stoppedMidway
        XCTAssertEqual(v([], outcome), ["I8"])
        XCTAssertEqual(v([.write("x", truth: .input)], outcome), [])
        outcome.disposition = .backedOut
        XCTAssertEqual(v([], outcome), ["I8"])
        XCTAssertEqual(v([.write("x", truth: .input)], outcome), [])
    }

    /// `workStarts` only does something in a fake with a busy knob; this says which ones those are, so a no-op is not mistaken for a pass.
    func testWorkStartsIsANoOpOnlyWhereTheFakeHasNoBusyKnob() {
        XCTAssertTrue(FakeClaude().simStartWork())
        XCTAssertTrue(FakeGrok(configURL: URL(fileURLWithPath: "/nonexistent")).simStartWork())
        XCTAssertTrue(FakeAgy(configURL: URL(fileURLWithPath: "/nonexistent")).simStartWork())
        XCTAssertTrue(FakeOpenCode(configURL: URL(fileURLWithPath: "/nonexistent")).simStartWork())
        XCTAssertFalse(FakePicker().simStartWork(), "FakePicker (codex) has no busy knob: workStarts is a no-op there")
    }
}
#endif
