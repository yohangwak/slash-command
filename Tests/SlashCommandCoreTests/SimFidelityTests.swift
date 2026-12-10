#if os(macOS)
import XCTest
@testable import SlashCommandCore

/// A fake is only worth sweeping if the app's readers classify its screens the way they classify real ones.
/// For each fake, in its input state and in its picker (or dialog) state, the classification must be the one some real sample
/// of the same agent and state gets. Failure messages carry fake, state and fixture names only.
final class SimFidelityTests: XCTestCase {
    struct Classification: Equatable, CustomStringConvertible {
        /// The agent's own reader says its input box is visible.
        let input: Bool
        /// The agent's own reader says a picker (or dialog) is open.
        let picker: Bool
        var description: String { "input=\(input) picker=\(picker)" }
    }

    static func classify(_ agent: Agent, _ screen: [String]) -> Classification {
        let input = Readiness.inputVisible(agent: agent, screen: screen)
        switch agent {
        case .claude, .codex: return Classification(input: input, picker: Picker.open(screen) != nil)
        case .grok: return Classification(input: input, picker: GrokScreen.speedPicker(screen) != nil)
        case .antigravity: return Classification(input: input, picker: AgyScreen.picker(screen) != nil)
        case .opencode: return Classification(input: input, picker: OpenCodeScreen.dialog(screen) != nil)
        }
    }

    /// The classifications of the real (and synthetic) samples of an agent in a state, by fixture name.
    static func samples(_ agent: Agent, state: String) throws -> [String: Classification] {
        var found: [String: Classification] = [:]
        for entry in try FixtureLibrary.manifest() where entry.agent == agent.rawValue && entry.state == state {
            found[entry.name] = classify(agent, try FixtureLibrary.screen(entry.file))
        }
        return found
    }

    func check(_ fake: SimAgent, name: String, agent: Agent, state: String) throws {
        let screen = fake.render()
        XCTAssertFalse(screen.isEmpty, "\(name) \(state): the fake drew nothing")
        let got = SimFidelityTests.classify(agent, screen)
        let samples = try SimFidelityTests.samples(agent, state: state)
        XCTAssertFalse(samples.isEmpty, "\(name) \(state): no \(agent.rawValue) sample in state \(state)")
        XCTAssertTrue(samples.values.contains(got),
                      "\(name) \(state): the fake is classified \(got), no \(agent.rawValue) \(state) sample is (their classes: \(Set(samples.values.map(\.description)).sorted()))")
    }

    private func nonexistent() -> URL { URL(fileURLWithPath: "/nonexistent/sim-fidelity") }

    func testFakeClaude() throws {
        let fake = FakeClaude()
        try check(fake, name: "FakeClaude", agent: .claude, state: "input")
        fake.stage = .picker
        try check(fake, name: "FakeClaude", agent: .claude, state: "picker")
    }

    func testFakePicker() throws {
        let fake = FakePicker()
        try check(fake, name: "FakePicker", agent: .codex, state: "input")
        fake.stage = .efforts
        fake.cursor = 2
        try check(fake, name: "FakePicker", agent: .codex, state: "picker")
        fake.stage = .models
        fake.cursor = 0
        try check(fake, name: "FakePicker(models)", agent: .codex, state: "picker")
    }

    /// FakeGrok has no picker: Grok Build 1.x has none. Its dialog is `FakeGrok20`'s speed question.
    func testFakeGrok() throws {
        let fake = FakeGrok(configURL: nonexistent())
        try check(fake, name: "FakeGrok", agent: .grok, state: "input")
        fake.busy = true
        try check(fake, name: "FakeGrok(busy)", agent: .grok, state: "working")
    }

    func testFakeGrok20() throws {
        let fake = FakeGrok20()
        try check(fake, name: "FakeGrok20", agent: .grok, state: "input")
        fake.input = "/model grok-4.6 low"
        try fake.press(.enter)
        XCTAssertNotNil(fake.speedFor)
        try check(fake, name: "FakeGrok20", agent: .grok, state: "picker")
    }

    func testFakeAgy() throws {
        let fake = FakeAgy(configURL: nonexistent())
        try check(fake, name: "FakeAgy", agent: .antigravity, state: "input")
        fake.picker = true
        try check(fake, name: "FakeAgy", agent: .antigravity, state: "picker")
    }

    func testFakeOpenCode() throws {
        let fake = FakeOpenCode(configURL: nonexistent())
        try check(fake, name: "FakeOpenCode", agent: .opencode, state: "input")
        fake.mode = .models
        try check(fake, name: "FakeOpenCode(models)", agent: .opencode, state: "picker")
        fake.mode = .variants
        try check(fake, name: "FakeOpenCode(variants)", agent: .opencode, state: "picker")
    }

    func testFakeOpenCode24() throws {
        let fake = FakeOpenCode24()
        try check(fake, name: "FakeOpenCode24", agent: .opencode, state: "input")
        fake.dialog = "model"
        try check(fake, name: "FakeOpenCode24(models)", agent: .opencode, state: "picker")
        fake.dialog = "variant"
        try check(fake, name: "FakeOpenCode24(variants)", agent: .opencode, state: "picker")
    }

    /// The truth a fake reports must agree with what its own reader says about the same screen.
    func testTruthAgreesWithTheReader() throws {
        let claude = FakeClaude()
        XCTAssertEqual(claude.truth, .input)
        XCTAssertTrue(Readiness.inputVisible(agent: .claude, screen: claude.render()))
        claude.stage = .picker
        XCTAssertEqual(claude.truth, .ourPicker)
        XCTAssertFalse(Readiness.inputVisible(agent: .claude, screen: claude.render()))
        claude.stage = .confirm
        XCTAssertEqual(claude.truth, .confirm)
        XCTAssertFalse(Readiness.inputVisible(agent: .claude, screen: claude.render()))
        let agy = FakeAgy(configURL: nonexistent())
        agy.picker = true
        XCTAssertEqual(agy.truth, .ourPicker)
        XCTAssertFalse(Readiness.inputVisible(agent: .antigravity, screen: agy.render()))
    }
}
#endif
