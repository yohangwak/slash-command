import XCTest
@testable import SlashCommandCore

/// Regression tests for the 1.0.1 fixes.
final class Release101Tests: XCTestCase {
    override func setUp() {
        super.setUp()
        L10n.use(language: "en", directory: nil)
    }

    // MARK: Cursor prefix confirmation & Thinking parsing

    func testCursorParseStripsThinkingSuffix() {
        let parsed = CursorScreen.parse(status: "Claude Opus 5 1M High Thinking")
        XCTAssertEqual(parsed.name, "Claude Opus 5")
        XCTAssertEqual(parsed.effort, "High")
        let noThinking = CursorScreen.parse(status: "Claude Opus 5 1M No Thinking")
        XCTAssertEqual(noThinking.name, "Claude Opus 5")
        XCTAssertNil(noThinking.effort)
    }

    func testCursorConfirmationDoesNotAcceptPrefixMatch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cursor-prefix-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{}".utf8).write(to: url)

        /// Fake Cursor where Enter never actually switches away from Claude Opus 5.5.
        final class StuckCursor: TerminalIO {
            let inner: FakeCursor
            init(url: URL) {
                inner = FakeCursor(configURL: url)
                inner.models = [
                    FakeCursor.Model(name: "Claude Opus 5.5", contexts: ["1M"], efforts: ["Low", "Medium", "High"], context: "1M", effort: "High"),
                    FakeCursor.Model(name: "Claude Opus 5", contexts: ["1M"], efforts: ["Low", "Medium", "High"], context: "1M", effort: "High"),
                ]
                inner.current = 0
            }
            func type(_ text: String) throws { try inner.type(text) }
            func press(_ key: Key) throws {
                if key == .enter, inner.mode == .list {
                    // Close list without changing `current`, leaving status on "Claude Opus 5.5 1M High".
                    inner.mode = .idle
                    inner.input = ""
                    inner.filter = ""
                    return
                }
                try inner.press(key)
            }
            func screen() -> [String]? { inner.screen() }
        }

        let io = StuckCursor(url: url)
        let driver = CursorDriver(io: io, sleep: { _ in }, defaults: CursorDefaults(url: url), keepDefaults: false)
        XCTAssertThrowsError(try driver.apply(AgentPreset(model: "Claude Opus 5", effort: "high")),
                             "Claude Opus 5.5 1M High must not satisfy a switch to Claude Opus 5")
    }

    // MARK: Grok 2.0 speed picker polling

    func testGrok20SpeedPickerPollsUntilCursorMoves() throws {
        /// Delays reflecting `.down` in `screen()` by two reads so an immediate single `read()` would see the old cursor.
        final class LaggySpeedGrok: TerminalIO {
            let inner = FakeGrok20()
            private var pendingDown = 0
            init() { inner.fast = true }
            func type(_ text: String) throws { try inner.type(text) }
            func press(_ key: Key) throws {
                if key == .down, inner.speedFor != nil {
                    pendingDown = 2
                    return
                }
                try inner.press(key)
            }
            func screen() -> [String]? {
                if pendingDown > 0 {
                    pendingDown -= 1
                    if pendingDown == 0 { inner.speedCursor = 1 }
                }
                return inner.screen()
            }
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grok-speed-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: url) }
        let io = LaggySpeedGrok()
        let models = GrokModels(models: [.init(id: "grok-4.6", name: "Grok 4.6", efforts: ["low", "medium", "high", "xhigh"])])
        let driver = GrokDriver(io: io, sleep: { _ in }, models: models, defaults: GrokDefaults(url: url), keepDefaults: false)
        let outcome = try driver.apply(AgentPreset(model: "grok-4.6", effort: "low"))
        XCTAssertEqual(outcome.confirmations, ["Using Grok 4.6 (low)"])
        XCTAssertTrue(io.inner.fast, "Fast mode must be preserved after polling")
    }

    // MARK: Antigravity wrapped picker, multi-word slider & summary

    func testAntigravityPickerRecognizesWrappedStatusBlock() {
        let screen = [
            "Switch Model",
            "────────────────────",
            "> Gemini 4 Neon (current)",
            "  Gemini 4 Carbon",
            "  Effort  ◂      ●━━━━━━━━━━●━━━━━━━━━━◉──────────○      ▸",
            "                low      medium      high       Extra High",
            "Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back",
            "",
            "╭─ ● READY [auto] ╱ Gemini 4 Neon (High)",
            "│  ╱ very-long-workspace-folder-name (main)",
            "╰─ ctx ·········· 2.2% · 5h 5%",
            "   7d 29% ↻12/08",
        ]
        let picker = AgyScreen.picker(screen)
        XCTAssertNotNil(picker, "Wrapped status block below Keyboard: hint must still be recognized")
        XCTAssertEqual(picker?.slider?.labels, ["low", "medium", "high", "Extra High"], "Multi-word slider labels stay together")
        XCTAssertEqual(picker?.slider?.selected, 2)
    }

    func testSwitchResultSummaryPreservesAntigravityModelParensAndEffortlessModels() {
        let target = Target(host: .orca(handle: "term_a"), agent: .antigravity, label: "a")
        let orchestrator = SwitchResult(target: target, slotName: "", preset: AgentPreset(model: "Orchestrator (Neon)", effort: "high"),
                                        warning: nil, confirmations: ["Model set to Orchestrator (Neon)"], pendingRestore: nil)
        XCTAssertEqual(orchestrator.summary, "Orchestrator (Neon)")

        let plain = SwitchResult(target: target, slotName: "", preset: AgentPreset(model: "Composer 1", effort: "high"),
                                 warning: nil, confirmations: ["Model set to Composer 1"], pendingRestore: nil)
        XCTAssertEqual(plain.summary, "Composer 1")

        let withEffort = SwitchResult(target: target, slotName: "", preset: AgentPreset(model: "Gemini 4 Neon", effort: "xhigh"),
                                      warning: nil, confirmations: ["Model set to Gemini 4 Neon (XHigh)"], pendingRestore: nil)
        XCTAssertEqual(withEffort.summary, "Gemini 4 Neon · XHigh")
    }

    // MARK: Claude Code non-wrapping stepEffort

    func testClaudeNonWrappingPickerReportsAlreadyAtEndForShortEffortModel() {
        let claude = FakeClaude()
        claude.efforts = ["low", "medium", "high"]
        claude.effort = "high"
        claude.effortWraps = false
        let target = Target(host: .orca(handle: "term_c"), agent: .claude, label: "c")
        let switcher = Switcher(config: SlashCommandConfig(keepDefaults: true, acceptSwitchPrompt: false, slots: []),
                                claudeDefaults: ClaudeDefaults(url: URL(fileURLWithPath: "/nonexistent/settings.json")),
                                codexModels: { CodexModels(models: []) }, makeIO: { _ in claude }, sleep: { _ in })
        XCTAssertThrowsError(try switcher.stepEffort(up: true, on: target)) { error in
            let err = error as? SlashCommandError
            XCTAssertEqual(err?.nothingToDo, true, "Non-wrapping picker at model edge must report nothingToDo, not failure")
            XCTAssertTrue(err?.message.contains("Already at the highest level") == true, "\(error)")
        }
        XCTAssertEqual(claude.stage, .prompt)
        XCTAssertNil(claude.confirmedBy)
    }

    // MARK: OrcaChat xhigh & ambiguous model

    func testOrcaChatEffortMatchesExtraHighAliasAndReportsAmbiguousModel() {
        let model = OrcaChatOptions.Model(id: "gpt-6.2-astra", label: "GPT-6.2 Astra",
                                          efforts: [.init(value: "extra-high", label: "Extra High"), .init(value: "high", label: "High")])
        XCTAssertEqual(OrcaChatOptions.effort("xhigh", in: model), "extra-high")
        XCTAssertEqual(OrcaChatOptions.effort("Extra High", in: model), "extra-high")

        let duplicate: [String: Any] = [
            "models": [
                ["id": "m1", "label": "Same Name", "efforts": [["value": "high", "label": "High"]]],
                ["id": "m2", "label": "Same Name", "efforts": [["value": "high", "label": "High"]]],
            ],
            "current": ["model": "m1", "effort": "high", "acceptedInputSources": ["model": "saved", "effort": "saved"]],
        ]
        let driver = OrcaChatDriver(sessionID: "s1", call: { method, _ in
            method == "agentSession.options" ? .success(duplicate) : .failure(.unavailable("unexpected"))
        })
        XCTAssertThrowsError(try driver.apply(AgentPreset(model: "Same Name", effort: "high"))) { error in
            XCTAssertTrue("\(error)".contains("more than one model matching"), "\(error)")
        }
    }

    // MARK: Codex case-insensitive matching

    func testCodexSelectionIsCaseInsensitive() throws {
        let models = CodexModels(models: [.init(slug: "gpt-6.2-astra", displayName: "GPT-6.2 Astra", efforts: ["low", "high", "xhigh"])])
        let selection = try models.selection(of: AgentPreset(model: "GPT-6.2-Astra", effort: "XHIGH"))
        XCTAssertEqual(selection.modelIndex, 1)
        XCTAssertEqual(selection.effortLabel, "Extra high")
    }

    // MARK: ModelLists header skip & no empty file

    func testModelListsSkipsListingHeadersAndDoesNotCreateEmptyFile() throws {
        let agyError = ModelLists.ask([.antigravity], locate: { _ in "/x/agy" }, run: { _, _ in
            ProcResult(status: 1, out: "Fetching available models...\nNot signed in\n", err: "", timedOut: false)
        })
        XCTAssertEqual(agyError[.antigravity], .failed("Not signed in"))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("empty-lists-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = try ModelLists.save([.cursor: .notInstalled, .antigravity: .failed("offline")], to: url)
        XCTAssertTrue(saved.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Do not create an empty model-lists.json when nothing succeeded")
    }

    // MARK: Live-verification fixes (Codex 0.174, Antigravity 1.5.24 tabs & Orchestrator, Cursor non-git)

    func testCodex0174BorderedComposerVisible() {
        let screen = [
            "  /model - choose what model and reasoning effort to use",
            "────────────────────────────────────────────────────────────────────────────────",
            "› Ask Codex to do anything",
            "────────────────────────────────────────────────────────────────────────────────",
            "  GPT-6.2-Sol high · /tmp/project",
            "  ← for agents · ? for shortcuts",
        ]
        XCTAssertTrue(Readiness.inputVisible(agent: .codex, screen: screen))

        // A numbered approval choice followed by a rule must still be refused.
        let approval = [
            "  Allow command?",
            "› 1. Yes",
            "  2. No",
            "────────────────────────────────────────────────────────────────────────────────",
            "  enter select · esc cancel",
        ]
        XCTAssertFalse(Readiness.inputVisible(agent: .codex, screen: approval))

        // An earlier conversation prompt above a horizontal rule (without a matching opening rule) must not count as the input box.
        let conversationWithRule = [
            "› Earlier user message",
            "────────────────────────────────────────────────────────────────────────────────",
            "  indented tool output",
        ]
        XCTAssertFalse(Readiness.inputVisible(agent: .codex, screen: conversationWithRule))
    }

    func testAntigravityPickerRejectsPickerLookalikeAboveLiveInputBox() {
        let screen = [
            "Switch Model",
            "────────────────────",
            "> Gemini 4 Neon (current)",
            "Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back",
            "────────────────────────────────────────────────────────────────────────────────",
            "> ",
            "────────────────────────────────────────────────────────────────────────────────",
            "╭─ ● READY [auto] ╱ Gemini 4 Neon (High) ╱ project",
            "╰─ ctx ·········· 0.0%",
        ]
        XCTAssertNil(AgyScreen.picker(screen), "Conversation text resembling a picker above a live input box must not be read as open")

        let arbitraryLine = [
            "Switch Model",
            "────────────────────",
            "> Gemini 4 Neon (current)",
            "Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back",
            "Some conversation line below the quoted picker",
        ]
        XCTAssertNil(AgyScreen.picker(arbitraryLine), "An arbitrary conversation line below Keyboard: is not a 1.4 model footer")

        let fakeBox = [
            "Switch Model",
            "────────────────────",
            "> Gemini 4 Neon (current)",
            "Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back",
            "╭─ Sample output",
            "╰─ done",
        ]
        XCTAssertNil(AgyScreen.picker(fakeBox), "A generic box without the ` ╱ ` status separator is not a 1.5 status block")

        let dottedSummary = [
            "Switch Model",
            "────────────────────",
            "> Gemini 4 Neon (current)",
            "Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back",
            "Summary · 2 files changed",
        ]
        XCTAssertNil(AgyScreen.picker(dottedSummary), "Conversation text with ` · ` that does not end in an effort is not a 1.4 footer")

        let slashedBox = [
            "Switch Model",
            "────────────────────",
            "> Gemini 4 Neon (current)",
            "Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back",
            "╭─ Sample output ╱ stderr",
            "╰─ done",
        ]
        XCTAssertNil(AgyScreen.picker(slashedBox), "A box header without an uppercase status glyph is not a 1.5 status block")
    }

    func testAntigravityLaunchResolvesPlainOrchestratorToDefaultId() throws {
        let listing = """
        Fetching available models...
        gemini-pro-orchestrator-neon\tOrchestrator (Neon)
        gemini-pro-orchestrator\tOrchestrator (Carbon)
        gemini-pro-orchestrator-argon\tOrchestrator (Argon)
        """
        let resolved = try Launch.resolve(agent: .antigravity, preset: AgentPreset(model: "Orchestrator", effort: "high"), listing: listing)
        XCTAssertEqual(resolved.model, "gemini-pro-orchestrator")
    }

    func testGrokEmptyEffortWithoutCacheDoesNotConfirmStaleModel() throws {
        /// Fake Grok where `/model grok-4.6` clears the input box after Enter but leaves the border label stuck on `Grok 4.7 (high)`.
        final class StaleGrok: TerminalIO {
            var draft = ""
            var sentEnter = false
            func type(_ text: String) throws { draft += text }
            func press(_ key: Key) throws {
                if key == .enter {
                    sentEnter = true
                    draft = ""
                }
            }
            func screen() -> [String]? {
                [
                    "╭──────────────────────────────────────────────────────╮",
                    "│ ❯ \(draft)                                           │",
                    "╰────────────────────────────────── Grok 4.7 (high) ──╯",
                    "  Ctrl+x:shortcuts",
                ]
            }
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grok-stale-\(UUID().uuidString).toml")
        defer { try? FileManager.default.removeItem(at: url) }
        let io = StaleGrok()
        let driver = GrokDriver(io: io, sleep: { _ in }, models: GrokModels(models: []), defaults: GrokDefaults(url: url), keepDefaults: false)
        XCTAssertThrowsError(try driver.apply(AgentPreset(model: "grok-4.6", effort: "")),
                             "Stale Grok 4.7 label must not confirm a switch to grok-4.6 when cache is missing and effort is empty") { error in
            XCTAssertFalse("\(error)".contains("working"), "Must reach Enter and fail post-command verification, got: \(error)")
        }
        XCTAssertTrue(io.sentEnter, "Command must actually be submitted before confirming mismatch")
    }

    func testAntigravitySliderExpandsLeadingTabsAndRejectsDuplicates() {
        // Captured on an 80-column tmux pane where leading spaces before `low` are compressed to `\t        `.
        let screen = [
            "Switch Model",
            "────────────────────",
            "> Gemini 4 Neon",
            "  Gemini 4 Carbon   (current)",
            "  Effort  ◂      ●━━━━━━━━━━●━━━━━━━━━━◉──────────○      ▸",
            "\t        low      medium      high       xhigh",
            "Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back",
        ]
        let picker = AgyScreen.picker(screen)
        XCTAssertEqual(picker?.slider?.labels, ["low", "medium", "high", "xhigh"])
        XCTAssertEqual(picker?.slider?.selected, 2)

        // If labels are severely misaligned and collapse onto duplicate names, refuse the slider.
        let misaligned = [
            "  Effort  ◂      ●━━━━━━━━━━●━━━━━━━━━━◉──────────○      ▸",
            "  low medium",
        ]
        XCTAssertNil(AgyScreen.slider(misaligned))
    }

    func testAntigravityPickerStopsBeforeOrchestratorControls() {
        let screen = [
            "Switch Model",
            "────────────────────",
            "  Gemini 4 Neon",
            "  Gemini 4 Carbon   (current)",
            "  Gemini 4 Hydrogen",
            "> Orchestrator",
            "  Claude Opus 5.5",
            "  Claude Sonnet 5.5",
            "",
            "▸ Planner   ◂ [Gemini 4 Neon] ▸      1 of 3    Effort    ●━━━━━━━●━━━━━━━◉───────○    high",
            "  Executor     Gemini 4 Hydrogen     1 of 3    Effort    ●━━━━━━━●━━━━━━━◉───────○    high",
            "",
            "Keyboard: ↑/↓ Navigate  ←/→ Planner  tab Next Field  enter Select  esc Go Back",
        ]
        let picker = AgyScreen.picker(screen)
        XCTAssertEqual(picker?.rows.map(\.name), [
            "Gemini 4 Neon", "Gemini 4 Carbon", "Gemini 4 Hydrogen",
            "Orchestrator", "Claude Opus 5.5", "Claude Sonnet 5.5",
        ])
        XCTAssertNil(picker?.slider)
    }

    func testCursorIdleRecognizesNonGitDirectoryPath() {
        let screen = [
            "  Cursor Agent",
            "  v2026.12.02-8b70b6c",
            "  → Plan, search, build anything",
            "  Auto",
            "  /tmp/my-folder",
        ]
        XCTAssertTrue(CursorScreen.idle(screen))
        XCTAssertEqual(CursorScreen.status(screen), "Auto")

        let homeScreen = [
            "  → Plan, search, build anything",
            "  Claude Opus 5.5 300K High",
            "  ~/notes",
        ]
        XCTAssertTrue(CursorScreen.idle(homeScreen))
        XCTAssertEqual(CursorScreen.status(homeScreen), "Claude Opus 5.5 300K High")
    }
}
