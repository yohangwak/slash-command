import XCTest
@testable import SlashCommandCore

final class T3CodeChatTests: XCTestCase {
    // MARK: - Registration & Host

    func testT3CodeRegisteredAsSupportedHost() {
        XCTAssertTrue(Detector.supportedBundleIDs.contains(Detector.t3CodeBundleID))
        XCTAssertEqual(Detector.t3CodeBundleID, "com.t3tools.t3code")
        XCTAssertEqual(TerminalHost.t3CodeChat(pid: 42).appName, "T3 Code")
    }

    func testT3CodeChatRejectsTerminalIOAndLaunchTargetArgs() {
        let target = Target(host: .t3CodeChat(pid: 42), agent: .claude, label: "chat")
        XCTAssertThrowsError(try Switcher.terminalIO(for: target)) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .unsupportedApp)
        }
        XCTAssertThrowsError(try Launch.targetArguments(host: .t3CodeChat(pid: 42), agent: .claude)) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .unsupportedApp)
        }
    }

    func testSwitchResultLogSummaryNeverLeaksModelTextForT3CodeChat() {
        let target = Target(host: .t3CodeChat(pid: 42), agent: .codex, label: "chat")
        let result = SwitchResult(
            target: target,
            slotName: "Fast",
            preset: AgentPreset(model: "gpt-6.2-astra", effort: "high"),
            warning: nil,
            confirmations: ["GPT-6.2-Astra · High"],
            pendingRestore: nil,
            chatOutcome: OrcaChatDriver.Outcome(modelLabel: "GPT-6.2-Astra", effortLabel: "High")
        )
        XCTAssertEqual(result.logSummary, "T3 Code chat options verified")
        XCTAssertEqual(result.summary, "GPT-6.2-Astra · High")
    }

    // MARK: - Pure Parsing & Matching

    func testIsThreadRoute() {
        XCTAssertTrue(T3CodeChat.isThreadRoute(url: "t3code://app/#/draft/abc-123"))
        XCTAssertTrue(T3CodeChat.isThreadRoute(url: "t3code://app/#/local/thread-99"))
        XCTAssertTrue(T3CodeChat.isThreadRoute(url: "t3code://app/#/env-1/t-2?tab=chat"))
        XCTAssertTrue(T3CodeChat.isThreadRoute(url: "http://127.0.0.1:3773/#/local/thread-1"))

        XCTAssertFalse(T3CodeChat.isThreadRoute(url: ""))
        XCTAssertFalse(T3CodeChat.isThreadRoute(url: "t3code://app/#/"))
        XCTAssertFalse(T3CodeChat.isThreadRoute(url: "t3code://app/#/welcome"))
        XCTAssertFalse(T3CodeChat.isThreadRoute(url: "t3code://app/#/settings"))
        XCTAssertFalse(T3CodeChat.isThreadRoute(url: "t3code://app/#/settings/general"))
        XCTAssertFalse(T3CodeChat.isThreadRoute(url: "t3code://app/#/prs/42"))
        XCTAssertFalse(T3CodeChat.isThreadRoute(url: "t3code://app/#/issues/7"))
        XCTAssertFalse(T3CodeChat.isThreadRoute(url: "t3code://app/#/usage"))
        XCTAssertFalse(T3CodeChat.isThreadRoute(url: "t3code://app/#/single"))
    }

    func testParseTriggerDescription() {
        XCTAssertEqual(
            T3CodeChat.parseTriggerDescription("GPT-6.2-Astra, High · Standard"),
            T3CodeChat.TriggerInfo(modelDisplay: "GPT-6.2-Astra", detail: "High · Standard")
        )
        XCTAssertEqual(
            T3CodeChat.parseTriggerDescription("Claude Opus 5.5, Medium"),
            T3CodeChat.TriggerInfo(modelDisplay: "Claude Opus 5.5", detail: "Medium")
        )
        XCTAssertEqual(
            T3CodeChat.parseTriggerDescription("Gemini 4 Neon"),
            T3CodeChat.TriggerInfo(modelDisplay: "Gemini 4 Neon", detail: nil)
        )
        XCTAssertNil(T3CodeChat.parseTriggerDescription(""))
        XCTAssertNil(T3CodeChat.parseTriggerDescription("Choose models"))
    }

    func testAgentForProviderLabel() {
        XCTAssertEqual(T3CodeChat.agent(forProviderLabel: "Claude"), .claude)
        XCTAssertEqual(T3CodeChat.agent(forProviderLabel: "Claude Code"), .claude)
        XCTAssertEqual(T3CodeChat.agent(forProviderLabel: "Claude Work"), .claude)
        XCTAssertEqual(T3CodeChat.agent(forProviderLabel: "Codex"), .codex)
        XCTAssertEqual(T3CodeChat.agent(forProviderLabel: "Codex (Personal)"), .codex)
        XCTAssertEqual(T3CodeChat.agent(forProviderLabel: "Grok Build"), .grok)
        XCTAssertEqual(T3CodeChat.agent(forProviderLabel: "Grok"), .grok)
        XCTAssertEqual(T3CodeChat.agent(forProviderLabel: "Antigravity"), .antigravity)
        XCTAssertEqual(T3CodeChat.agent(forProviderLabel: "OpenCode"), .opencode)

        XCTAssertNil(T3CodeChat.agent(forProviderLabel: "Favorites"))
        XCTAssertNil(T3CodeChat.agent(forProviderLabel: "Pi"))
        XCTAssertNil(T3CodeChat.agent(forProviderLabel: "Muse"))
        XCTAssertNil(T3CodeChat.agent(forProviderLabel: "Kiro"))
        XCTAssertNil(T3CodeChat.agent(forProviderLabel: ""))
    }

    func testInferAgentFromTriggerModel() {
        XCTAssertEqual(T3CodeChat.inferAgent(fromTriggerModel: "Claude Opus 5.5"), .claude)
        XCTAssertEqual(T3CodeChat.inferAgent(fromTriggerModel: "GPT-6.2-Astra"), .codex)
        XCTAssertEqual(T3CodeChat.inferAgent(fromTriggerModel: "o3-pro"), .codex)
        XCTAssertEqual(T3CodeChat.inferAgent(fromTriggerModel: "Grok 4.7"), .grok)
        XCTAssertEqual(T3CodeChat.inferAgent(fromTriggerModel: "Gemini 4 Neon"), .antigravity)
        XCTAssertEqual(T3CodeChat.inferAgent(fromTriggerModel: "Orchestrator (Neon)"), .antigravity)
        XCTAssertEqual(T3CodeChat.inferAgent(fromTriggerModel: "DeepSeek V4.1"), .opencode)
    }

    func testParseModelRow() {
        let fav = T3CodeChat.parseModelRow(rawValue: "Claude Opus 5.5 , Claude Add to favorites ⌘1", selected: true)
        XCTAssertEqual(fav.displayName, "Claude Opus 5.5")
        XCTAssertEqual(fav.providerLabel, "Claude")
        XCTAssertTrue(fav.selected)
        XCTAssertFalse(fav.isShowMore)
        XCTAssertFalse(fav.unavailable)

        let plain = T3CodeChat.parseModelRow(rawValue: "GPT-6.2-Astra Remove from favorites ⌘2", selected: false)
        XCTAssertEqual(plain.displayName, "GPT-6.2-Astra")
        XCTAssertNil(plain.providerLabel)
        XCTAssertFalse(plain.selected)

        let showMore = T3CodeChat.parseModelRow(rawValue: "Show more", selected: false)
        XCTAssertTrue(showMore.isShowMore)

        let unavail = T3CodeChat.parseModelRow(rawValue: "Old Model Unavailable Add to favorites", selected: false)
        XCTAssertEqual(unavail.displayName, "Old Model")
        XCTAssertTrue(unavail.unavailable)
    }

    func testMatchModelHandlesExactSlugClaudeAliasAndOpenCodeSlash() {
        let claudeRows = [
            T3CodeChat.parseModelRow(rawValue: "Claude Opus 4.6 Add to favorites", selected: false),
            T3CodeChat.parseModelRow(rawValue: "Claude Opus 5.5 Add to favorites", selected: true),
            T3CodeChat.parseModelRow(rawValue: "Claude Opus 5.5 1M Add to favorites", selected: false),
            T3CodeChat.parseModelRow(rawValue: "Claude Sonnet 5.5 Add to favorites", selected: false),
            T3CodeChat.parseModelRow(rawValue: "Show more", selected: false),
        ]
        XCTAssertEqual(T3CodeChat.matchModel("Claude Sonnet 5.5", in: claudeRows, agent: .claude), .found(3))
        XCTAssertEqual(T3CodeChat.matchModel("claude-opus-5-5", in: claudeRows, agent: .claude), .found(1))
        XCTAssertEqual(T3CodeChat.matchModel("opus", in: claudeRows, agent: .claude), .found(1))
        XCTAssertEqual(T3CodeChat.matchModel("opus[1m]", in: claudeRows, agent: .claude), .found(2))
        XCTAssertEqual(T3CodeChat.matchModel("sonnet", in: claudeRows, agent: .claude), .found(3))
        XCTAssertEqual(T3CodeChat.matchModel("nonexistent", in: claudeRows, agent: .claude), .missing)

        let opencodeRows = [
            T3CodeChat.parseModelRow(rawValue: "DeepSeek V4.1", selected: true),
            T3CodeChat.parseModelRow(rawValue: "Kimi K2.5", selected: false),
        ]
        XCTAssertEqual(T3CodeChat.matchModel("deepseek/deepseek-v4.1", in: opencodeRows, agent: .opencode), .found(0))
    }

    func testEffortMatchingAndStepping() {
        let efforts = [
            T3CodeChat.EffortOption(rawTitle: "Low", label: "Low", selected: false, enabled: true),
            T3CodeChat.EffortOption(rawTitle: "Medium Default", label: "Medium", selected: true, enabled: true),
            T3CodeChat.EffortOption(rawTitle: "High", label: "High", selected: false, enabled: true),
            T3CodeChat.EffortOption(rawTitle: "Extra High", label: "Extra High", selected: false, enabled: true),
        ]
        XCTAssertEqual(T3CodeChat.cleanEffortLabel("Medium Default"), "Medium")
        XCTAssertEqual(T3CodeChat.matchEffort("xhigh", in: efforts), 3)
        XCTAssertEqual(T3CodeChat.matchEffort("extra high", in: efforts), 3)
        XCTAssertEqual(T3CodeChat.matchEffort("medium", in: efforts), 1)
        XCTAssertNil(T3CodeChat.matchEffort("ultra", in: efforts))

        XCTAssertEqual(T3CodeChat.neighborEffort(up: true, in: efforts), .success(2))
        XCTAssertEqual(T3CodeChat.neighborEffort(up: false, in: efforts), .success(0))

        let atTop = [
            T3CodeChat.EffortOption(rawTitle: "Low", label: "Low", selected: false, enabled: true),
            T3CodeChat.EffortOption(rawTitle: "Extra High", label: "Extra High", selected: true, enabled: true),
        ]
        XCTAssertEqual(T3CodeChat.neighborEffort(up: true, in: atTop), .failure(.atEdge("Extra High")))
    }

    func testTriggerReflectsAndTerminalFocus() {
        XCTAssertTrue(T3CodeChat.triggerReflects(description: "GPT-6.2-Astra, High · Standard", modelDisplay: "GPT-6.2-Astra", effortLabel: "High"))
        XCTAssertTrue(T3CodeChat.triggerReflects(description: "Claude Opus 5.5, Extra High", modelDisplay: "Claude Opus 5.5", effortLabel: "xhigh"))
        XCTAssertFalse(T3CodeChat.triggerReflects(description: "GPT-6-Astra, Medium · Standard", modelDisplay: "GPT-6.2-Astra", effortLabel: "High"))

        XCTAssertTrue(T3CodeChat.isTerminalFocus(ancestors: [
            (role: "AXGroup", subrole: "", description: "", classes: ["relative", "bg-(--terminal-background)"]),
        ]))
        XCTAssertTrue(T3CodeChat.isTerminalFocus(ancestors: [
            (role: "AXGroup", subrole: "AXLandmarkComplementary", description: "Terminal", classes: []),
        ]))
        XCTAssertFalse(T3CodeChat.isTerminalFocus(ancestors: [
            (role: "AXTextArea", subrole: "", description: "Message", classes: ["composer-input"]),
        ]))
    }

    // MARK: - Driver State Machine (Mock Bridge)

    private final class FakeBridge: T3CodeChatBridge {
        var url: String? = "t3code://app/#/draft/123"
        var focusedInTerminal = false
        var triggerCount = 1
        var triggerEnabled = true
        var expanded = false
        var preExistingDialog = false

        var activeTabIndex = 0
        var providerTabs: [(label: String, enabled: Bool)] = [
            ("Favorites", true),
            ("Codex", true),
            ("Claude", true),
        ]
        var rowsByTab: [String: [T3CodeChat.ModelRow]] = [:]
        var hiddenRowsByTab: [String: [T3CodeChat.ModelRow]] = [:]
        var effortsByModel: [String: [T3CodeChat.EffortOption]] = [:]

        var currentProvider = "Codex"
        var currentModel = "GPT-6-Astra"
        var currentEffort: String? = "Medium"
        var detailSuffix: String? = "Standard"

        var pressTriggerCount = 0
        /// Simulates BaseUI's closing fade-out where `AXApplicationDialog` stays mounted for N reads after `expanded` flips to false.
        var lingeringOnClose = 0
        var lingeringDialogReads = 0

        func triggerDescription() -> String {
            let detailParts = [currentEffort, detailSuffix].compactMap { $0 }
            if detailParts.isEmpty { return currentModel }
            return "\(currentModel), \(detailParts.joined(separator: " · "))"
        }

        func readTrigger() -> T3CodeChat.TriggerSnapshot? {
            let lingering: Bool
            if !expanded && lingeringDialogReads > 0 {
                lingeringDialogReads -= 1
                lingering = true
            } else {
                lingering = false
            }
            return T3CodeChat.TriggerSnapshot(
                description: triggerDescription(),
                expanded: expanded,
                enabled: triggerEnabled,
                url: url,
                focusedInTerminal: focusedInTerminal,
                triggerCount: triggerCount,
                hasOpenDialog: preExistingDialog || expanded || lingering
            )
        }

        func pressTrigger() -> Bool {
            pressTriggerCount += 1
            expanded.toggle()
            if !expanded { lingeringDialogReads = lingeringOnClose }
            return true
        }

        func readDialog() -> T3CodeChat.DialogSnapshot? {
            guard expanded else { return nil }
            let tabs = providerTabs.enumerated().map {
                T3CodeChat.ProviderTab(label: $0.element.label, selected: $0.offset == activeTabIndex, enabled: $0.element.enabled)
            }
            let activeLabel = providerTabs[activeTabIndex].label
            let rows = (rowsByTab[activeLabel] ?? []).map { row in
                if row.isShowMore { return row }
                let isSelected = row.displayName == currentModel && (row.providerLabel == nil || row.providerLabel == currentProvider)
                return T3CodeChat.ModelRow(rawValue: row.rawValue, displayName: row.displayName,
                                           providerLabel: row.providerLabel, selected: isSelected,
                                           isShowMore: false, unavailable: row.unavailable)
            }
            let efforts = (effortsByModel[currentModel] ?? []).map { opt in
                T3CodeChat.EffortOption(rawTitle: opt.rawTitle, label: opt.label,
                                        selected: opt.label == currentEffort, enabled: opt.enabled)
            }
            return T3CodeChat.DialogSnapshot(providers: tabs, rows: rows, efforts: efforts, hasEffortGroup: !efforts.isEmpty)
        }

        func pressProvider(index: Int) -> Bool {
            guard providerTabs.indices.contains(index), providerTabs[index].enabled else { return false }
            activeTabIndex = index
            return true
        }

        func pressRow(index: Int) -> Bool {
            let activeLabel = providerTabs[activeTabIndex].label
            guard var list = rowsByTab[activeLabel], list.indices.contains(index) else { return false }
            let row = list[index]
            if row.isShowMore {
                list.remove(at: index)
                list.append(contentsOf: hiddenRowsByTab[activeLabel] ?? [])
                rowsByTab[activeLabel] = list
                return true
            }
            currentModel = row.displayName
            currentProvider = row.providerLabel ?? activeLabel
            if let nextEfforts = effortsByModel[currentModel], !nextEfforts.contains(where: { $0.label == currentEffort }) {
                currentEffort = nextEfforts.first?.label
            }
            return true
        }

        func pressEffort(index: Int) -> Bool {
            guard let list = effortsByModel[currentModel], list.indices.contains(index), list[index].enabled else { return false }
            currentEffort = list[index].label
            return true
        }
    }

    private func makeStandardBridge() -> FakeBridge {
        let bridge = FakeBridge()
        bridge.activeTabIndex = 1 // Codex
        bridge.rowsByTab = [
            "Favorites": [
                T3CodeChat.parseModelRow(rawValue: "Claude Opus 5.5 , Claude Remove from favorites ⌘1", selected: false),
            ],
            "Codex": [
                T3CodeChat.parseModelRow(rawValue: "GPT-6-Astra Add to favorites", selected: true),
                T3CodeChat.parseModelRow(rawValue: "GPT-6.2-Astra Add to favorites", selected: false),
                T3CodeChat.parseModelRow(rawValue: "Show more", selected: false),
            ],
            "Claude": [
                T3CodeChat.parseModelRow(rawValue: "Claude Opus 5.5 Add to favorites", selected: false),
                T3CodeChat.parseModelRow(rawValue: "Claude Sonnet 5.5 Add to favorites", selected: false),
            ],
        ]
        bridge.hiddenRowsByTab = [
            "Codex": [
                T3CodeChat.parseModelRow(rawValue: "GPT-6.3-Mini Add to favorites", selected: false),
            ],
        ]
        bridge.effortsByModel = [
            "GPT-6-Astra": [
                T3CodeChat.EffortOption(rawTitle: "Low", label: "Low", selected: false, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "Medium Default", label: "Medium", selected: true, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "High", label: "High", selected: false, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "Extra High", label: "Extra High", selected: false, enabled: true),
            ],
            "GPT-6.2-Astra": [
                T3CodeChat.EffortOption(rawTitle: "Low", label: "Low", selected: false, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "Medium Default", label: "Medium", selected: true, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "High", label: "High", selected: false, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "Extra High", label: "Extra High", selected: false, enabled: true),
            ],
            "GPT-6.3-Mini": [
                T3CodeChat.EffortOption(rawTitle: "Low", label: "Low", selected: false, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "High", label: "High", selected: false, enabled: true),
            ],
            "Claude Opus 5.5": [
                T3CodeChat.EffortOption(rawTitle: "Low", label: "Low", selected: false, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "Medium Default", label: "Medium", selected: true, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "High", label: "High", selected: false, enabled: true),
            ],
            "Claude Sonnet 5.5": [
                T3CodeChat.EffortOption(rawTitle: "Low", label: "Low", selected: false, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "High", label: "High", selected: false, enabled: true),
            ],
        ]
        return bridge
    }

    func testDriverAppliesModelAndEffortAndClosesPopover() throws {
        let bridge = makeStandardBridge()
        let driver = T3CodeChatDriver(bridge: bridge, sleep: { _ in })

        let switched = try driver.apply { agent in
            XCTAssertEqual(agent, .codex)
            return AgentPreset(model: "gpt-6.2-astra", effort: "xhigh")
        }
        XCTAssertEqual(switched.agent, .codex)
        XCTAssertEqual(switched.outcome.modelLabel, "GPT-6.2-Astra")
        XCTAssertEqual(switched.outcome.effortLabel, "Extra High")
        XCTAssertFalse(bridge.expanded, "Popover must be closed after switching")
    }

    func testDriverResolvesAuthoritativeProviderFromFavoritesSelectedRow() throws {
        let bridge = makeStandardBridge()
        bridge.activeTabIndex = 0 // Favorites tab opened by default
        bridge.currentProvider = "Claude"
        bridge.currentModel = "Claude Opus 5.5"
        bridge.currentEffort = "Medium"
        bridge.detailSuffix = nil

        let driver = T3CodeChatDriver(bridge: bridge, sleep: { _ in })
        let switched = try driver.apply { agent in
            XCTAssertEqual(agent, .claude)
            return AgentPreset(model: "sonnet", effort: "high")
        }
        XCTAssertEqual(switched.agent, .claude)
        XCTAssertEqual(switched.outcome.modelLabel, "Claude Sonnet 5.5")
        XCTAssertEqual(switched.outcome.effortLabel, "High")
        XCTAssertFalse(bridge.expanded)
    }

    func testDriverResolvesAuthoritativeProviderWhenFavoritesDoesNotContainActiveModel() throws {
        let bridge = makeStandardBridge()
        bridge.activeTabIndex = 0 // Favorites tab has only Claude Opus 5.5, while active model is Codex GPT-6-Astra
        bridge.currentProvider = "Codex"
        bridge.currentModel = "GPT-6-Astra"
        bridge.currentEffort = "Medium"

        let driver = T3CodeChatDriver(bridge: bridge, sleep: { _ in })
        let switched = try driver.apply { agent in
            XCTAssertEqual(agent, .codex)
            return AgentPreset(model: "gpt-6.2-astra", effort: "high")
        }
        XCTAssertEqual(switched.agent, .codex)
        XCTAssertEqual(switched.outcome.modelLabel, "GPT-6.2-Astra")
        XCTAssertEqual(switched.outcome.effortLabel, "High")
        XCTAssertFalse(bridge.expanded)
    }

    func testDriverExpandsShowMoreWhenModelInitiallyHidden() throws {
        let bridge = makeStandardBridge()
        let driver = T3CodeChatDriver(bridge: bridge, sleep: { _ in })

        let switched = try driver.apply { _ in
            AgentPreset(model: "gpt-6.3-mini", effort: "high")
        }
        XCTAssertEqual(switched.outcome.modelLabel, "GPT-6.3-Mini")
        XCTAssertEqual(switched.outcome.effortLabel, "High")
        XCTAssertFalse(bridge.expanded)
    }

    func testDriverRefusesUnsupportedProviderAndClosesPopover() {
        let bridge = makeStandardBridge()
        bridge.providerTabs = [("Pi", true)]
        bridge.activeTabIndex = 0
        bridge.rowsByTab = ["Pi": [T3CodeChat.parseModelRow(rawValue: "Pi Model", selected: true)]]
        bridge.currentProvider = "Pi"
        bridge.currentModel = "Pi Model"

        let driver = T3CodeChatDriver(bridge: bridge, sleep: { _ in })
        XCTAssertThrowsError(try driver.apply { _ in AgentPreset(model: "x", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertFalse(bridge.expanded, "defer must close the popover even on refusal")
    }

    func testDriverFailClosedPreflightChecks() {
        // Non-thread route (Settings)
        let settingsBridge = makeStandardBridge()
        settingsBridge.url = "t3code://app/#/settings/general"
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: settingsBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertEqual(settingsBridge.pressTriggerCount, 0)

        // Focused in embedded terminal
        let termBridge = makeStandardBridge()
        termBridge.focusedInTerminal = true
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: termBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertEqual(termBridge.pressTriggerCount, 0)

        // Pre-existing dialog open
        let dialogBridge = makeStandardBridge()
        dialogBridge.preExistingDialog = true
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: dialogBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .agentNotReady)
        }
        XCTAssertEqual(dialogBridge.pressTriggerCount, 0)
    }

    func testDriverStepEffortUpAndEdge() throws {
        let bridge = makeStandardBridge()
        let driver = T3CodeChatDriver(bridge: bridge, sleep: { _ in })

        let up = try driver.stepEffort(up: true)
        XCTAssertEqual(up.agent, .codex)
        XCTAssertEqual(up.outcome.effortLabel, "High")
        XCTAssertFalse(bridge.expanded)

        // Move to Extra High, then assert another step up reports nothingToDo and closes popover.
        _ = try driver.stepEffort(up: true)
        XCTAssertEqual(bridge.currentEffort, "Extra High")
        XCTAssertThrowsError(try driver.stepEffort(up: true)) { error in
            let sc = error as? SlashCommandError
            XCTAssertEqual(sc?.reason, .agentRefused)
            XCTAssertEqual(sc?.disposition, .nothingToDo)
            XCTAssertTrue(sc?.nothingToDo == true)
        }
        XCTAssertFalse(bridge.expanded)
    }

    func testDriverWaitsForLingeringClosingDialogBeforeReturning() throws {
        let bridge = makeStandardBridge()
        bridge.lingeringOnClose = 3
        let driver = T3CodeChatDriver(bridge: bridge, sleep: { _ in })

        _ = try driver.stepEffort(up: true)
        XCTAssertEqual(bridge.lingeringDialogReads, 0, "Should wait until closing popover portal unmounts so back-to-back presses succeed")
        let next = try driver.stepEffort(up: true)
        XCTAssertEqual(next.outcome.effortLabel, "Extra High")
    }
}
