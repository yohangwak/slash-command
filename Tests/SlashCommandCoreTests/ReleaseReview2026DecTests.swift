import XCTest
@testable import SlashCommandCore

/// Findings of the 1.0.0 pre-release review (2026-12-03), each with the screen or process list that showed it.
final class ReleaseReview2026DecTests: XCTestCase {
    struct Fixture: Decodable { let tail: [String] }

    func screen(_ name: String) throws -> [String] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).tail
    }

    // MARK: Grok speed picker

    func testGrokSpeedPickerIsOnlyTheRowsDirectlyAboveTheBox() throws {
        let picker = try screen("grok-20-speed")
        // The same words in the conversation above, with the cursor on the other row, are not read.
        let quoted = ["  Standard", "  ❯ Fast"] + picker
        XCTAssertEqual(GrokScreen.speedPicker(quoted)?.cursor, "Standard")
        let quotedOnly = try screen("grok-20-idle").enumerated().map { $0.offset == 2 ? "    ❯ Standard" : ($0.offset == 3 ? "      Fast" : $0.element) }
        XCTAssertNil(GrokScreen.speedPicker(quotedOnly))
    }

    func testGrokSeesAListAboveTheBoxEvenWhenItsRowsAreCutOff() throws {
        let picker = try screen("grok-20-speed")
        let start = try XCTUnwrap(picker.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "Fast" }))
        let cut = Array(picker[start...])   // only `Fast`, the rule and the box are left
        XCTAssertNil(GrokScreen.speedPicker(cut))
        XCTAssertTrue(GrokScreen.listAboveBox(cut))
        XCTAssertFalse(GrokScreen.listAboveBox(try screen("grok-20-idle")), "positive control: an idle box")
    }

    func testGrokSendsNoEscapeWhenTheScreenCannotBeReadAfterThePicker() {
        let io = UnreadableAfterSpeedPick()
        io.inner.fast = true
        let models = GrokModels(models: [GrokModels.Model(id: "grok-4.6", name: "Grok 4.6", efforts: ["low", "medium", "high", "xhigh"])])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grok-esc-\(UUID().uuidString).toml")
        let driver = GrokDriver(io: io, sleep: { _ in }, models: models, defaults: GrokDefaults(url: url), keepDefaults: false)
        XCTAssertThrowsError(try driver.apply(AgentPreset(model: "grok-4.6", effort: "low")))
        XCTAssertTrue(io.pressed.contains(.down), "the speed was being chosen")
        XCTAssertFalse(io.pressed.contains(.escape), "nothing is sent to a screen that cannot be read")
        XCTAssertFalse(io.pressed.contains(.enter) && io.pressed.last == .enter, "the speed is not confirmed blind")
    }

    // MARK: Antigravity mode notices

    func testAntigravityModeNoticesAreTheMeasuredSentencesOnly() {
        XCTAssertTrue(AgyScreen.isModeNotice("Auto mode: edits & safe commands auto-approved (shift+tab to cycle)"))
        XCTAssertTrue(AgyScreen.isModeNotice("Plan mode: research & plan only (shift+tab to cycle)"))
        XCTAssertTrue(AgyScreen.isModeNotice("Accept-edits mode: file edits auto-approved (shift+tab to cycle)"))
        XCTAssertFalse(AgyScreen.isModeNotice("Debug mode: verify this (shift+tab to cycle)"), "a draft that looks like a notice is a draft")
    }

    // MARK: OpenCode 2.4

    /// Wide characters in the conversation to the left of the floating dialog (two cells each) do not move its columns.
    func testOpenCode24DialogColumnsCountCellsNotCharacters() throws {
        let plain = try screen("oc-24-filtered")
        let korean = plain.map { $0.hasPrefix("        ") ? "한글" + $0.dropFirst(4) : $0 }
        XCTAssertNotEqual(korean, plain)
        let expected = try XCTUnwrap(OpenCodeScreen.dialog(plain))
        let read = try XCTUnwrap(OpenCodeScreen.dialog(korean))
        XCTAssertEqual(read.rows.map(\.text), expected.rows.map(\.text))
        XCTAssertEqual(read.rows.firstIndex(where: \.cursor), expected.rows.firstIndex(where: \.cursor))
        XCTAssertEqual(read.search, expected.search)
    }

    /// The 2.4 layout is known without its cursor mark, so a dialog whose cursor cannot be seen is never confirmed by counting rows.
    func testOpenCode24LayoutIsKnownWithoutTheCursor() throws {
        let io = NoCursorOpenCode24()
        io.inner.dialog = "model"
        io.inner.search = "GLM-5.3"
        let hidden = try XCTUnwrap(io.screen())
        XCTAssertFalse(try XCTUnwrap(OpenCodeScreen.dialog(hidden)).rows.contains(where: \.cursor))
        XCTAssertTrue(OpenCodeScreen.layout24(hidden))
        io.inner.dialog = "variant"
        XCTAssertTrue(OpenCodeScreen.layout24(try XCTUnwrap(io.screen())), "the current variant's ▪ still shows 2.4")
        XCTAssertTrue(OpenCodeScreen.layout24(try screen("oc-24-variants")))
        XCTAssertFalse(OpenCodeScreen.layout24(try screen("oc-variants")), "OpenCode 2.0's variant dialog counts rows as before")
    }

    func testOpenCode24NoResultsIsNotARow() throws {
        let io = FakeOpenCode24()
        io.dialog = "model"
        io.search = "zzz"
        var lines = try XCTUnwrap(io.screen())
        let blank = try XCTUnwrap(lines.firstIndex(where: { $0.contains("zzz") })) + 1
        lines.insert(String(repeating: " ", count: 34) + "No results found", at: blank + 1)
        let dialog = try XCTUnwrap(OpenCodeScreen.dialog(lines))
        XCTAssertEqual(dialog.rows, [])
    }

    // MARK: Antigravity in a wide window

    func testAntigravity15OneLineStatusInAWideWindow() throws {
        let wide = try screen("agy-15-wide")
        XCTAssertEqual(AgyScreen.bottom(wide)?.state, "READY")
        XCTAssertTrue(AgyScreen.idle(wide))
        let working = wide.map { $0.replacingOccurrences(of: "● READY", with: "⚙ WORKING") }
        XCTAssertFalse(AgyScreen.idle(working))
        XCTAssertFalse(AgyScreen.isStatusLine("I think the READY ╱ thing is fine"), "a sentence is not the status line")
    }

    // MARK: OpenCode keeps the variant a switch chose

    func testOpenCodePutsBackOnlyTheModelNewSessionsStartOnWith24Dialogs() {
        XCTAssertEqual(OpenCodeDefaults.keys24, ["recent"])
        XCTAssertEqual(OpenCodeDefaults.keys, ["recent", "variant"], "earlier versions keep both put back")
    }

    func testOpenCodeSwitchThatDoesNotHoldIsAFailure() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oc24-revert-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"recent":[],"variant":{}}"#.utf8).write(to: url)
        let io = RevertingOpenCode24()
        let driver = OpenCodeDriver(io: io, sleep: { _ in }, defaults: OpenCodeDefaults(url: url), keepDefaults: true)
        XCTAssertThrowsError(try driver.stepEffort(up: false), "the session went back to high after the switch")
        let plain = FakeOpenCode24()
        let ok = OpenCodeDriver(io: plain, sleep: { _ in }, defaults: OpenCodeDefaults(url: url), keepDefaults: true)
        XCTAssertNoThrow(try ok.stepEffort(up: false), "positive control")
        XCTAssertEqual(plain.variant, "low")
    }

    // MARK: processes

    #if os(macOS)
    private func entry(_ pid: Int32, parent: Int32 = 1, device: UInt32 = 7, foreground: Bool = true, executable: String = "", _ arguments: String...) -> ProcessTable.Entry {
        ProcessTable.Entry(pid: pid, parent: parent, hasTerminal: true, terminalDevice: device,
                           processGroup: pid, foregroundGroup: foreground ? pid : pid + 1000,
                           arguments: arguments, environment: [], executable: executable)
    }

    func testCursorAgentIsToldApartByTheFileRunning() {
        XCTAssertEqual(AgentProcesses.agent(of: entry(10, executable: "/Users/me/.grok/downloads/agent-host-2.0.9-macos-aarch64", "cursor-agent")), .grok)
        XCTAssertNil(AgentProcesses.agent(of: entry(11, executable: "/Users/me/.local/share/cursor-agent/versions/2026.12.02-8b70b6c/cursor-agent", "cursor-agent")))
        XCTAssertEqual(AgentProcesses.agent(of: entry(13, executable: "/Users/me/.grok/downloads/agent-host-2.0.9-macos-aarch64", "agent")), .grok)
        XCTAssertNil(AgentProcesses.agent(of: entry(14, executable: "/Users/me/.local/share/cursor-agent/versions/2026.12.02-8b70b6c/agent", "agent")))
        XCTAssertEqual(AgentProcesses.agent(of: entry(12, executable: "/opt/homebrew/bin/claude", "claude")), .claude)
    }

    func testAStoppedAgentOnTheSameTTYDoesNotHideTheOneInFront() {
        let stoppedCodex = entry(20, foreground: false, "codex")
        let claude = entry(21, "claude")
        XCTAssertEqual(TTYProcesses.agent(in: [stoppedCodex, claude], parents: [20: 1, 21: 1]), .claude)
        // Positive control: two agents in front are still ambiguous or the outer one, as before.
        XCTAssertNil(TTYProcesses.agent(in: [stoppedCodex], parents: [20: 1]), "a stopped agent alone is not the target: the screen shows the shell")
    }
    #endif
}

/// Grok 2.0 whose screen can no longer be read once the speed cursor has been moved.
final class UnreadableAfterSpeedPick: TerminalIO {
    let inner = FakeGrok20()
    var pressed: [Key] = []
    func type(_ text: String) throws { try inner.type(text) }
    func press(_ key: Key) throws { pressed.append(key); try inner.press(key) }
    func screen() -> [String]? { pressed.contains(.down) ? nil : inner.screen() }
}

/// OpenCode 2.4 whose cursor mark cannot be seen (as when something covers that column).
final class NoCursorOpenCode24: TerminalIO {
    let inner = FakeOpenCode24()
    func type(_ text: String) throws { try inner.type(text) }
    func press(_ key: Key) throws { try inner.press(key) }
    func screen() -> [String]? {
        inner.screen()?.map { line in
            var chars = Array(line)
            if chars.count > 30, chars[30] == "┃" { chars[30] = " " }
            return String(chars)
        }
    }
}

/// OpenCode 2.4 whose session goes back to the old variant once the switch is done (as when its file is put back).
final class RevertingOpenCode24: TerminalIO {
    let inner = FakeOpenCode24()
    var reads = 0
    var switched = false
    func type(_ text: String) throws { try inner.type(text) }
    func press(_ key: Key) throws {
        let before = inner.variant
        try inner.press(key)
        if inner.variant != before { switched = true; reads = 0 }
    }
    func screen() -> [String]? {
        if switched { reads += 1; if reads > 1 { inner.variant = "high" } }
        return inner.screen()
    }
}
