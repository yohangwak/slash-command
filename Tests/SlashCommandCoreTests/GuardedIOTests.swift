import XCTest
@testable import SlashCommandCore

final class GuardedIOTests: XCTestCase {
    private final class StubIO: TerminalIO {
        var lines: [String]?
        var sent: [String] = []
        var screenLagMs: Int = 0

        init(lines: [String]? = nil) { self.lines = lines }

        func type(_ text: String) throws { sent.append(text) }
        func press(_ key: Key) throws { sent.append(key.bytes) }
        func screen() -> [String]? { lines }
    }

    private struct FixedGrammar: AgentGrammar {
        let state: AgentScreenState
        func classify(_ lines: [String], draft: String?) -> AgentScreenState { state }
    }

    func testAuditModeRecordsAllFiveViolationTypesAndEnforceBlocksWrites() throws {
        // 1. Commit with no witness
        let stub1 = StubIO(lines: ["prompt"])
        let gate1 = GuardedIO(base: stub1, mode: .audit)
        try gate1.send(.enter, kind: .commit, witness: nil, expect: { $0.isInput })
        XCTAssertEqual(gate1.violations.map(\.rule), ["no-witness"])
        XCTAssertEqual(stub1.sent, ["\r"], "audit mode forwards the write")

        // 2. Read -> write -> commit with same witness (stale)
        let stub2 = StubIO(lines: ["prompt"])
        let gate2 = GuardedIO(base: stub2, mode: .audit)
        let (_, witness2) = try XCTUnwrap(gate2.observe(FixedGrammar(state: .input(draft: "/model", working: false))))
        try gate2.sendText("x")
        try gate2.send(.enter, kind: .commit, witness: witness2, expect: { $0.isInput })
        XCTAssertEqual(gate2.violations.map(\.rule), ["stale-witness"])

        // 3. Joined Enter in a single write
        let stub3 = StubIO(lines: ["prompt"])
        let gate3 = GuardedIO(base: stub3, mode: .audit)
        let (_, witness3) = try XCTUnwrap(gate3.observe(FixedGrammar(state: .input(draft: "/model", working: false))))
        try gate3.send("/model\r", kind: .commit, witness: witness3, expect: { $0.isInput })
        XCTAssertEqual(gate3.violations.map(\.rule), ["joined-enter"])

        // 4. Witness whose state fails expect
        let stub4 = StubIO(lines: ["permission"])
        let gate4 = GuardedIO(base: stub4, mode: .audit)
        let (_, witness4) = try XCTUnwrap(gate4.observe(FixedGrammar(state: .foreign)))
        try gate4.send(.enter, kind: .commit, witness: witness4, expect: { $0.isInput })
        XCTAssertEqual(gate4.violations.map(\.rule), ["unexpected-state"])

        // 5. Expired witness
        var clockNs: UInt64 = 1_000_000_000
        let stub5 = StubIO(lines: ["prompt"])
        let gate5 = GuardedIO(base: stub5, mode: .audit, now: { DispatchTime(uptimeNanoseconds: clockNs) })
        let (_, witness5) = try XCTUnwrap(gate5.observe(FixedGrammar(state: .input(draft: "/model", working: false))))
        clockNs += 500_000_000 // 500 ms > 250 ms budget
        try gate5.send(.enter, kind: .commit, witness: witness5, expect: { $0.isInput })
        XCTAssertEqual(gate5.violations.map(\.rule), ["expired-witness"])
        XCTAssertEqual(gate5.violations.first?.ageMs, 500)

        // 6. Enforce mode throws and sends 0 bytes to base
        let stub6 = StubIO(lines: ["permission"])
        let gate6 = GuardedIO(base: stub6, mode: .enforce)
        let (_, witness6) = try XCTUnwrap(gate6.observe(FixedGrammar(state: .foreign)))
        XCTAssertThrowsError(try gate6.send(.enter, kind: .commit, witness: witness6, expect: { $0.isInput }))
        XCTAssertTrue(stub6.sent.isEmpty)
        XCTAssertEqual(gate6.violations.count, 1)
    }

    func testGateViolationLogNeverContainsScreenText() throws {
        let secret = "⟦SECRET-PROMPT-TEXT-42⟧"
        let stub = StubIO(lines: [secret])
        var logged: [String] = []
        let gate = GuardedIO(base: stub, mode: .audit, onViolation: { logged.append($0.logLine) })
        let (_, witness) = try XCTUnwrap(gate.observe(FixedGrammar(state: .foreign)))
        try gate.send(.enter, kind: .commit, witness: witness, expect: { $0.isInput })
        XCTAssertEqual(logged.count, 1)
        XCTAssertTrue(logged[0].hasPrefix("gate: commit unexpected-state "))
        XCTAssertFalse(logged[0].contains(secret))
    }

    func testValidObserveThenCommitPassesWithZeroViolationsAndRecordsGapInTrace() throws {
        var clockNs: UInt64 = 1_000_000_000
        let stub = StubIO(lines: ["prompt"])
        let trace = Trace()
        let gate = GuardedIO(base: stub, mode: .enforce, trace: trace, now: { DispatchTime(uptimeNanoseconds: clockNs) })
        let (_, witness) = try XCTUnwrap(gate.observe(FixedGrammar(state: .input(draft: "/model", working: false))))
        clockNs += 15_000_000 // 15 ms
        try gate.send(.enter, kind: .commit, witness: witness, expect: { $0.isInput })
        XCTAssertTrue(gate.violations.isEmpty)
        XCTAssertEqual(stub.sent, ["\r"])
        XCTAssertTrue(trace.report.contains("gap 15ms"), trace.report)
    }

    func testAllFiveAgentsPassWithZeroGateViolationsAndGoldenBytes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("guarded-golden-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        func written(_ sim: SimTerminal) -> [String] {
            sim.trace.compactMap { if case .write(let bytes, _) = $0 { return bytes }; return nil }
        }

        // Claude
        let claudeSim = SimTerminal(base: FakeClaude())
        var violations: [GateViolation] = []
        let claudeTrace = Trace()
        var claudeSwitcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(claude: AgentPreset(model: "sonnet", effort: "medium"))]),
            makeIO: { _ in claudeSim }, sleep: { _ in }, stillInFront: { _ in true }, untestedVersion: { _ in nil })
        claudeSwitcher.trace = claudeTrace
        claudeSwitcher.onGateViolation = { violations.append($0) }
        _ = try claudeSwitcher.apply(slot: 1, to: Target(host: .orca(handle: "t1"), agent: .claude, label: "t"))
        XCTAssertEqual(violations, [], "Claude violations: \(violations)")
        XCTAssertTrue(claudeTrace.report.contains("gap "), claudeTrace.report)
        XCTAssertEqual(written(claudeSim), ["\u{13}/model", "\r", "\u{1B}[B\u{1B}[B", "\u{1B}[D", "s"])

        // Codex
        let codexSim = SimTerminal(base: FakePicker())
        let all = ["low", "medium", "high", "xhigh", "max", "ultra"]
        var codexSwitcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(codex: AgentPreset(model: "gpt-sol", effort: "low"))]),
            codexModels: { CodexModels(models: [.init(slug: "gpt-sol", displayName: "GPT-Sol", priority: 1, efforts: all)]) },
            makeIO: { _ in codexSim }, sleep: { _ in }, stillInFront: { _ in true }, untestedVersion: { _ in nil })
        codexSwitcher.onGateViolation = { violations.append($0) }
        _ = try codexSwitcher.apply(slot: 1, to: Target(host: .orca(handle: "t1"), agent: .codex, label: "t"))
        XCTAssertEqual(violations, [], "Codex violations: \(violations)")
        XCTAssertEqual(written(codexSim), ["\u{05} \u{01}\u{0B}/model", "\r", "1", "\u{1B}[A\u{1B}[A", "s", "\u{19}\u{7F}"])

        // Grok
        let grokURL = dir.appendingPathComponent("grok.toml")
        try Data("[ui]\nyolo = false\n".utf8).write(to: grokURL)
        let grokSim = SimTerminal(base: FakeGrok(configURL: grokURL, known: ["grok-4.6": ("Grok 4.6", ["low", "medium", "high", "xhigh"])]))
        var grokSwitcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(grok: AgentPreset(model: "grok-4.6", effort: "low"))]),
            grokModels: { GrokModels(models: [.init(id: "grok-4.6", name: "Grok 4.6", efforts: ["low", "medium", "high", "xhigh"])]) },
            grokDefaults: GrokDefaults(url: grokURL),
            makeIO: { _ in grokSim }, sleep: { _ in }, stillInFront: { _ in true }, untestedVersion: { _ in nil })
        grokSwitcher.onGateViolation = { violations.append($0) }
        _ = try grokSwitcher.apply(slot: 1, to: Target(host: .orca(handle: "t1"), agent: .grok, label: "t"))
        XCTAssertEqual(violations, [], "Grok violations: \(violations)")
        XCTAssertEqual(written(grokSim), ["/model grok-4.6 low", "\r"])

        // Antigravity
        let agyURL = dir.appendingPathComponent("agy.json")
        try Data("{\"model\":\"Gemini 3.8 Flash (High)\"}\n".utf8).write(to: agyURL)
        let agySim = SimTerminal(base: FakeAgy(configURL: agyURL))
        var agySwitcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(antigravity: AgentPreset(model: "Gemini 3.7 Flash", effort: "medium"))]),
            antigravityDefaults: AntigravityDefaults(url: agyURL),
            makeIO: { _ in agySim }, sleep: { _ in }, stillInFront: { _ in true }, untestedVersion: { _ in nil })
        agySwitcher.onGateViolation = { violations.append($0) }
        _ = try agySwitcher.apply(slot: 1, to: Target(host: .orca(handle: "t1"), agent: .antigravity, label: "t"))
        XCTAssertEqual(violations, [], "Antigravity violations: \(violations)")
        XCTAssertEqual(written(agySim), ["/model", "\r", "\u{1B}[B", "\r"])

        // OpenCode
        let ocURL = dir.appendingPathComponent("oc.json")
        try Data("{\"recent\":[{\"modelID\":\"GLM-5.3-Flash\"}],\"variant\":{\"GLM-5.3-Flash\":\"high\"}}\n".utf8).write(to: ocURL)
        let ocSim = SimTerminal(base: FakeOpenCode(configURL: ocURL))
        var ocSwitcher = Switcher(
            config: SlashCommandConfig(slots: [Slot(opencode: AgentPreset(model: "DeepSeek V4.1 Flash OpenCode Go", effort: "low"))]),
            opencodeDefaults: OpenCodeDefaults(url: ocURL),
            makeIO: { _ in ocSim }, sleep: { _ in }, stillInFront: { _ in true }, untestedVersion: { _ in nil })
        ocSwitcher.onGateViolation = { violations.append($0) }
        _ = try ocSwitcher.apply(slot: 1, to: Target(host: .orca(handle: "t1"), agent: .opencode, label: "t"))
        XCTAssertEqual(violations, [], "OpenCode violations: \(violations)")
        XCTAssertEqual(written(ocSim), ["/models", "\r", "DeepSeek V4.1 Flash OpenCode Go", "\r", "low", "\r"])
    }
}
