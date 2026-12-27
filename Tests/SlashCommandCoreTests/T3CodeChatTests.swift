import XCTest
@testable import SlashCommandCore

final class T3CodeChatTests: XCTestCase {
    // MARK: - Registration & Host

    func testT3CodeRegisteredAsSupportedHost() {
        XCTAssertTrue(Detector.supportedBundleIDs.contains(Detector.t3CodeBundleID))
        XCTAssertEqual(Detector.t3CodeBundleID, "com.t3tools.t3code")
        XCTAssertEqual(TerminalHost.t3CodeChat(pid: 42, route: "draft/123").appName, "T3 Code")
    }

    func testT3CodeChatRejectsTerminalIOAndLaunchTargetArgs() {
        let target = Target(host: .t3CodeChat(pid: 42, route: "draft/123"), agent: .claude, label: "chat")
        XCTAssertThrowsError(try Switcher.terminalIO(for: target)) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .unsupportedApp)
        }
        XCTAssertThrowsError(try Launch.targetArguments(host: .t3CodeChat(pid: 42, route: "draft/123"), agent: .claude)) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .unsupportedApp)
        }
    }

    func testSwitchResultLogSummaryNeverLeaksModelTextForT3CodeChat() {
        let target = Target(host: .t3CodeChat(pid: 42, route: "draft/123"), agent: .codex, label: "chat")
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
        XCTAssertEqual(T3CodeChat.normalizedRoute(url: "t3code://app/#/draft/abc-123"), "draft/abc-123")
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

    func testMatchModelHandlesExactSlugClaudeAliasAndProviderQualifiedOpenCode() {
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

        // OpenCode real ModelListRow representation: `"<Model> , <InstanceName> <subProvider> Add to favorites ⌘N"`.
        let opencodeRows = [
            T3CodeChat.parseModelRow(rawValue: "DeepSeek V4.1 , OpenCode DeepSeek Add to favorites ⌘1", selected: true, activeProviderLabel: "OpenCode"),
            T3CodeChat.parseModelRow(rawValue: "DeepSeek V4.1 , OpenCode OpenRouter Add to favorites ⌘2", selected: false, activeProviderLabel: "OpenCode"),
            T3CodeChat.parseModelRow(rawValue: "Kimi K2.5 , OpenCode Add to favorites", selected: false, activeProviderLabel: "OpenCode"),
            T3CodeChat.parseModelRow(rawValue: "Provider A Foo , OpenCode Provider B Add to favorites", selected: false, activeProviderLabel: "OpenCode"),
        ]
        XCTAssertEqual(opencodeRows[0].providerLabel, "OpenCode")
        XCTAssertEqual(opencodeRows[0].backendLabel, "DeepSeek")
        XCTAssertEqual(opencodeRows[1].providerLabel, "OpenCode")
        XCTAssertEqual(opencodeRows[1].backendLabel, "OpenRouter")
        XCTAssertEqual(T3CodeChat.matchModel("deepseek/deepseek-v4.1", in: opencodeRows, agent: .opencode), .found(0))
        XCTAssertEqual(T3CodeChat.matchModel("openrouter/deepseek-v4.1", in: opencodeRows, agent: .opencode), .found(1))
        XCTAssertEqual(T3CodeChat.matchModel("other-provider/deepseek-v4.1", in: opencodeRows, agent: .opencode), .missing)
        XCTAssertEqual(T3CodeChat.matchModel("moonshot/kimi-k2.5", in: opencodeRows, agent: .opencode), .missing)
        XCTAssertEqual(T3CodeChat.matchModel("provider-a/foo", in: opencodeRows, agent: .opencode), .missing)
        XCTAssertEqual(T3CodeChat.matchModel("Kimi K2.5", in: opencodeRows, agent: .opencode), .found(2))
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

        // Unreadable AXEnabled (nil) on the next intermediate level must abort instead of skipping over it.
        let unreadableMiddle = [
            T3CodeChat.EffortOption(rawTitle: "Medium", label: "Medium", selected: true, enabled: true),
            T3CodeChat.EffortOption(rawTitle: "High", label: "High", selected: false, enabled: nil),
            T3CodeChat.EffortOption(rawTitle: "Extra High", label: "Extra High", selected: false, enabled: true),
        ]
        XCTAssertEqual(T3CodeChat.neighborEffort(up: true, in: unreadableMiddle), .failure(.unknownCurrent))
    }

    func testTriggerReflectsRequiresExactModelAndEffortTokens() {
        XCTAssertTrue(T3CodeChat.triggerReflects(description: "GPT-6.2-Astra, High · Standard", modelDisplay: "GPT-6.2-Astra", effortLabel: "High"))
        XCTAssertTrue(T3CodeChat.triggerReflects(description: "Claude Opus 5.5, Extra High", modelDisplay: "Claude Opus 5.5", effortLabel: "xhigh"))
        // Substrings must NEVER pass verification.
        XCTAssertFalse(T3CodeChat.triggerReflects(description: "Claude Opus 5.5, Extra High", modelDisplay: "Claude Opus 5.5", effortLabel: "High"))
        XCTAssertFalse(T3CodeChat.triggerReflects(description: "Claude Opus 5.5 1M, High", modelDisplay: "Claude Opus 5.5", effortLabel: "High"))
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
        var visibleLabel: String? = nil
        var focusState: T3CodeChat.FocusState = .chat
        var triggerCount = 1
        var triggerEnabled: Bool? = true
        var expanded: Bool? = false
        var preExistingDialog = false
        var scanCut = false
        var windowChanged = false
        var dialogUnreadable = false
        var autoCloseOnModelSelect = false
        var reopenOnFavoritesTab = false
        var failOpenOnSecondCall = false
        var focusTerminalAfterModelSelect = false
        var skipModelUpdateOnRowPress = false
        var failRowPress = false
        var failEffortPress = false
        var switchWindowAfterOpen = false
        /// Optional second selected model on another provider tab to simulate a compare draft.
        var compareExtraSelection: (provider: String, model: String)? = nil
        var pressRowCount = 0
        var pressEffortCount = 0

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
        var currentBackend: String? = nil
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
            let isExpanded = expanded == true
            let lingering: Bool
            if !isExpanded && lingeringDialogReads > 0 {
                lingeringDialogReads -= 1
                lingering = true
            } else {
                lingering = false
            }
            return T3CodeChat.TriggerSnapshot(
                description: triggerDescription(),
                visibleLabel: visibleLabel,
                expanded: expanded,
                enabled: triggerEnabled,
                url: url,
                focusState: focusState,
                triggerCount: triggerCount,
                hasOpenDialog: preExistingDialog || isExpanded || lingering,
                scanCut: scanCut,
                windowChanged: windowChanged
            )
        }

        func pressTrigger() -> Bool {
            pressTriggerCount += 1
            if failOpenOnSecondCall && pressTriggerCount >= 2 {
                return false
            }
            let next = !(expanded ?? false)
            expanded = next
            if next && reopenOnFavoritesTab && pressTriggerCount > 1 {
                activeTabIndex = 0 // Favorites tab
            }
            if next && switchWindowAfterOpen {
                windowChanged = true
                dialogUnreadable = true
            }
            if !next { lingeringDialogReads = lingeringOnClose }
            return true
        }

        func readDialog() -> T3CodeChat.DialogSnapshot? {
            guard expanded == true, !dialogUnreadable else { return nil }
            let tabs = providerTabs.enumerated().map {
                T3CodeChat.ProviderTab(label: $0.element.label, selected: $0.offset == activeTabIndex, enabled: $0.element.enabled)
            }
            let activeLabel = providerTabs[activeTabIndex].label
            let rows = (rowsByTab[activeLabel] ?? []).map { row in
                if row.isShowMore { return row }
                let matchesPrimary = row.displayName == currentModel
                    && (row.providerLabel == nil || row.providerLabel == currentProvider)
                    && (currentBackend == nil || row.backendLabel == currentBackend)
                let matchesCompare = compareExtraSelection.map { extra in
                    row.displayName == extra.model && (activeLabel == extra.provider || row.providerLabel == extra.provider)
                } ?? false
                return T3CodeChat.ModelRow(rawValue: row.rawValue, displayName: row.displayName,
                                           providerLabel: row.providerLabel, backendLabel: row.backendLabel,
                                           selected: matchesPrimary || matchesCompare,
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
            pressRowCount += 1
            if failRowPress { return false }
            let activeLabel = providerTabs[activeTabIndex].label
            guard var list = rowsByTab[activeLabel], list.indices.contains(index) else { return false }
            let row = list[index]
            if row.isShowMore {
                list.remove(at: index)
                list.append(contentsOf: hiddenRowsByTab[activeLabel] ?? [])
                rowsByTab[activeLabel] = list
                return true
            }
            if !skipModelUpdateOnRowPress {
                currentModel = row.displayName
                currentProvider = row.providerLabel ?? activeLabel
                currentBackend = row.backendLabel
                if let nextEfforts = effortsByModel[currentModel], !nextEfforts.contains(where: { $0.label == currentEffort }) {
                    currentEffort = nextEfforts.first?.label
                }
            }
            if autoCloseOnModelSelect { expanded = false }
            if focusTerminalAfterModelSelect { focusState = .terminal }
            return true
        }

        func pressEffort(index: Int) -> Bool {
            pressEffortCount += 1
            if failEffortPress { return false }
            guard let list = effortsByModel[currentModel], list.indices.contains(index), list[index].enabled == true else { return false }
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
        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })

        let switched = try driver.apply { agent in
            XCTAssertEqual(agent, .codex)
            return AgentPreset(model: "gpt-6.2-astra", effort: "xhigh")
        }
        XCTAssertEqual(switched.agent, .codex)
        XCTAssertEqual(switched.outcome.modelLabel, "GPT-6.2-Astra")
        XCTAssertEqual(switched.outcome.effortLabel, "Extra High")
        XCTAssertEqual(bridge.expanded, false, "Popover must be closed after switching")
    }

    func testDriverResolvesAuthoritativeProviderFromFavoritesSelectedRow() throws {
        let bridge = makeStandardBridge()
        bridge.activeTabIndex = 0 // Favorites tab opened by default
        bridge.currentProvider = "Claude"
        bridge.currentModel = "Claude Opus 5.5"
        bridge.currentEffort = "Medium"
        bridge.detailSuffix = nil

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        let switched = try driver.apply { agent in
            XCTAssertEqual(agent, .claude)
            return AgentPreset(model: "sonnet", effort: "high")
        }
        XCTAssertEqual(switched.agent, .claude)
        XCTAssertEqual(switched.outcome.modelLabel, "Claude Sonnet 5.5")
        XCTAssertEqual(switched.outcome.effortLabel, "High")
        XCTAssertEqual(bridge.expanded, false)
    }

    func testDriverResolvesAuthoritativeProviderWhenFavoritesDoesNotContainActiveModel() throws {
        let bridge = makeStandardBridge()
        bridge.activeTabIndex = 0 // Favorites tab has only Claude Opus 5.5, while active model is Codex GPT-6-Astra
        bridge.currentProvider = "Codex"
        bridge.currentModel = "GPT-6-Astra"
        bridge.currentEffort = "Medium"

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        let switched = try driver.apply { agent in
            XCTAssertEqual(agent, .codex)
            return AgentPreset(model: "gpt-6.2-astra", effort: "high")
        }
        XCTAssertEqual(switched.agent, .codex)
        XCTAssertEqual(switched.outcome.modelLabel, "GPT-6.2-Astra")
        XCTAssertEqual(switched.outcome.effortLabel, "High")
        XCTAssertEqual(bridge.expanded, false)
    }

    func testDriverExpandsShowMoreWhenModelInitiallyHidden() throws {
        let bridge = makeStandardBridge()
        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })

        let switched = try driver.apply { _ in
            AgentPreset(model: "gpt-6.3-mini", effort: "high")
        }
        XCTAssertEqual(switched.outcome.modelLabel, "GPT-6.3-Mini")
        XCTAssertEqual(switched.outcome.effortLabel, "High")
        XCTAssertEqual(bridge.expanded, false)
    }

    func testDriverRefusesUnsupportedProviderAndClosesPopover() {
        let bridge = makeStandardBridge()
        bridge.providerTabs = [("Pi", true)]
        bridge.activeTabIndex = 0
        bridge.rowsByTab = ["Pi": [T3CodeChat.parseModelRow(rawValue: "Pi Model", selected: true)]]
        bridge.currentProvider = "Pi"
        bridge.currentModel = "Pi Model"

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        XCTAssertThrowsError(try driver.apply { _ in AgentPreset(model: "x", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertEqual(bridge.expanded, false, "defer must close the popover even on refusal")
    }

    func testDriverClosesPopoverWhenOpenDialogTimesOut() {
        let bridge = makeStandardBridge()
        bridge.dialogUnreadable = true
        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        XCTAssertThrowsError(try driver.apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .agentUIChanged)
        }
        XCTAssertEqual(bridge.expanded, false, "defer must close popover even when openDialog() times out")
        XCTAssertEqual(bridge.pressTriggerCount, 2)
    }

    func testDriverDoesNotCloseDifferentWindowsPickerOnTimeout() {
        let bridge = makeStandardBridge()
        bridge.switchWindowAfterOpen = true
        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        XCTAssertThrowsError(try driver.apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .agentUIChanged)
        }
        XCTAssertEqual(bridge.pressTriggerCount, 1, "Must NOT press trigger in window B after focus moved away from window A")
    }

    func testDriverFailClosedPreflightAndUnreadableSafetyChecks() {
        // Non-thread route (Settings)
        let settingsBridge = makeStandardBridge()
        settingsBridge.url = "t3code://app/#/settings/general"
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: settingsBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertEqual(settingsBridge.pressTriggerCount, 0)

        // Unreadable URL (nil) must fail closed
        let nilURLBridge = makeStandardBridge()
        nilURLBridge.url = nil
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: nilURLBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .screenUnreadable)
        }
        XCTAssertEqual(nilURLBridge.pressTriggerCount, 0)

        // Unreadable focus must fail closed
        let unreadableFocusBridge = makeStandardBridge()
        unreadableFocusBridge.focusState = .unreadable
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: unreadableFocusBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .screenUnreadable)
        }
        XCTAssertEqual(unreadableFocusBridge.pressTriggerCount, 0)

        // Focused in embedded terminal
        let termBridge = makeStandardBridge()
        termBridge.focusState = .terminal
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: termBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertEqual(termBridge.pressTriggerCount, 0)

        // Unreadable enabled/expanded or scanCut
        let cutBridge = makeStandardBridge()
        cutBridge.scanCut = true
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: cutBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .screenUnreadable)
        }
        XCTAssertEqual(cutBridge.pressTriggerCount, 0)

        let nilEnabledBridge = makeStandardBridge()
        nilEnabledBridge.triggerEnabled = nil
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: nilEnabledBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .screenUnreadable)
        }
        XCTAssertEqual(nilEnabledBridge.pressTriggerCount, 0)

        // Pre-existing dialog open
        let dialogBridge = makeStandardBridge()
        dialogBridge.preExistingDialog = true
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: dialogBridge, sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .agentNotReady)
        }
        XCTAssertEqual(dialogBridge.pressTriggerCount, 0)
    }

    func testDriverRefusesWhenThreadRouteOrWindowMoved() {
        let routeMoved = makeStandardBridge()
        routeMoved.url = "t3code://app/#/draft/other-thread"
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: routeMoved, expectedRoute: "draft/123", sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .targetMoved)
        }
        XCTAssertEqual(routeMoved.pressTriggerCount, 0)

        let windowMoved = makeStandardBridge()
        windowMoved.windowChanged = true
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: windowMoved, expectedRoute: "draft/123", sleep: { _ in }).apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .targetMoved)
        }
        XCTAssertEqual(windowMoved.pressTriggerCount, 0)
    }

    func testDriverRedactsScreenTextFromErrorLogs() {
        let bridge = makeStandardBridge()
        bridge.failRowPress = true
        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        XCTAssertThrowsError(try driver.apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            let log = SlashCommandError.logText(error)
            XCTAssertFalse(log.contains("GPT-6.2-Astra"), "AX-read model name must not leak into logText: \(log)")
        }

        let effortBridge = makeStandardBridge()
        effortBridge.failEffortPress = true
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: effortBridge, expectedRoute: "draft/123", sleep: { _ in }).stepEffort(up: true)) { error in
            let log = SlashCommandError.logText(error)
            XCTAssertFalse(log.contains("High"), "AX-read effort name must not leak into logText: \(log)")
        }
    }

    func testDriverReopensUndockedPickerWhenModelSelectAutoCloses() throws {
        let bridge = makeStandardBridge()
        bridge.autoCloseOnModelSelect = true
        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        let switched = try driver.apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "xhigh") }
        XCTAssertEqual(switched.outcome.modelLabel, "GPT-6.2-Astra")
        XCTAssertEqual(switched.outcome.effortLabel, "Extra High")
        XCTAssertEqual(bridge.expanded, false)
        // Opened once for model, auto-closed, reopened for effort, closed after effort.
        XCTAssertEqual(bridge.pressTriggerCount, 3)

        // If focus moves to the embedded terminal before reopening, refuse without reopening.
        let termBridge = makeStandardBridge()
        termBridge.autoCloseOnModelSelect = true
        termBridge.focusTerminalAfterModelSelect = true
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: termBridge, expectedRoute: "draft/123", sleep: { _ in }).apply { _ in
            AgentPreset(model: "gpt-6.2-astra", effort: "xhigh")
        }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertEqual(termBridge.pressTriggerCount, 1)

        // If auto-close happened without actually switching the model, refuse before touching effort.
        let staleBridge = makeStandardBridge()
        staleBridge.autoCloseOnModelSelect = true
        staleBridge.skipModelUpdateOnRowPress = true
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: staleBridge, expectedRoute: "draft/123", sleep: { _ in }).apply { _ in
            AgentPreset(model: "gpt-6.2-astra", effort: "xhigh")
        }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .ioFailed)
        }
        XCTAssertEqual(staleBridge.currentEffort, "Medium", "Must not mutate effort on the previous model")

        // Reopening on Favorites tab when the newly selected model is not in Favorites still resolves Codex and applies effort.
        let favReopenBridge = makeStandardBridge()
        favReopenBridge.autoCloseOnModelSelect = true
        favReopenBridge.reopenOnFavoritesTab = true
        let favSwitched = try T3CodeChatDriver(bridge: favReopenBridge, expectedRoute: "draft/123", sleep: { _ in }).apply { _ in
            AgentPreset(model: "gpt-6.2-astra", effort: "xhigh")
        }
        XCTAssertEqual(favSwitched.outcome.modelLabel, "GPT-6.2-Astra")
        XCTAssertEqual(favSwitched.outcome.effortLabel, "Extra High")

        // Same-named OpenCode model under two real backends (`", OpenCode DeepSeek"` vs `", OpenCode OpenRouter"`):
        // if selection stayed on DeepSeek, switching to OpenRouter must fail without mutating effort.
        let dupProviderBridge = makeStandardBridge()
        dupProviderBridge.providerTabs = [("OpenCode", true)]
        dupProviderBridge.activeTabIndex = 0
        dupProviderBridge.rowsByTab = [
            "OpenCode": [
                T3CodeChat.parseModelRow(rawValue: "DeepSeek V4.1 , OpenCode DeepSeek Add to favorites ⌘1", selected: true, activeProviderLabel: "OpenCode"),
                T3CodeChat.parseModelRow(rawValue: "DeepSeek V4.1 , OpenCode OpenRouter Add to favorites ⌘2", selected: false, activeProviderLabel: "OpenCode"),
            ],
        ]
        dupProviderBridge.effortsByModel = [
            "DeepSeek V4.1": [
                T3CodeChat.EffortOption(rawTitle: "Medium", label: "Medium", selected: true, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "High", label: "High", selected: false, enabled: true),
            ],
        ]
        dupProviderBridge.currentProvider = "OpenCode"
        dupProviderBridge.currentBackend = "DeepSeek"
        dupProviderBridge.currentModel = "DeepSeek V4.1"
        dupProviderBridge.currentEffort = "Medium"
        dupProviderBridge.detailSuffix = nil
        dupProviderBridge.skipModelUpdateOnRowPress = true
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: dupProviderBridge, expectedRoute: "draft/123", sleep: { _ in }).apply { _ in
            AgentPreset(model: "openrouter/deepseek-v4.1", effort: "high")
        }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .ioFailed)
        }
        XCTAssertEqual(dupProviderBridge.currentEffort, "Medium")

        // When the row switch succeeds on OpenRouter backend, it succeeds and updates effort.
        dupProviderBridge.skipModelUpdateOnRowPress = false
        let ocSwitched = try T3CodeChatDriver(bridge: dupProviderBridge, expectedRoute: "draft/123", sleep: { _ in }).apply { _ in
            AgentPreset(model: "openrouter/deepseek-v4.1", effort: "high")
        }
        XCTAssertEqual(ocSwitched.agent, .opencode)
        XCTAssertEqual(dupProviderBridge.currentBackend, "OpenRouter")
        XCTAssertEqual(ocSwitched.outcome.effortLabel, "High")
    }

    func testDriverRefusesCompareDraftAcrossTwoProviderTabsWithoutClearingSelection() {
        // 1. Trigger visible label with comma-separated models refuses before opening picker.
        let triggerCompare = makeStandardBridge()
        triggerCompare.visibleLabel = "6 Astra, Opus 5.5"
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: triggerCompare, expectedRoute: "draft/123", sleep: { _ in }).apply { _ in
            AgentPreset(model: "gpt-6.2-astra", effort: "high")
        }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertEqual(triggerCompare.pressTriggerCount, 0)

        // 2. Even without visibleLabel, a compare draft with 1 model in Codex and 1 in Claude is caught across tabs
        //    before any row or effort button is pressed, and the picker is closed.
        let crossTabCompare = makeStandardBridge()
        crossTabCompare.currentProvider = "Codex"
        crossTabCompare.currentModel = "GPT-6-Astra"
        crossTabCompare.compareExtraSelection = (provider: "Claude", model: "Claude Opus 5.5")
        XCTAssertThrowsError(try T3CodeChatDriver(bridge: crossTabCompare, expectedRoute: "draft/123", sleep: { _ in }).apply { _ in
            AgentPreset(model: "gpt-6.2-astra", effort: "high")
        }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertEqual(crossTabCompare.pressRowCount, 0, "Must never press a model row in compare mode")
        XCTAssertEqual(crossTabCompare.pressEffortCount, 0, "Must never press an effort option in compare mode")
        XCTAssertEqual(crossTabCompare.expanded, false, "Popover must be closed cleanly")
    }

    func testDriverWorksInLocalizedJapaneseT3CodePicker() throws {
        let bridge = FakeBridge()
        bridge.providerTabs = [
            ("お気に入り", true),
            ("Codex", true),
            ("Claude", true),
        ]
        bridge.activeTabIndex = 0 // Opens on localized Favorites
        bridge.rowsByTab = [
            "お気に入り": [
                T3CodeChat.parseModelRow(rawValue: "Claude Opus 5.5 , Claude お気に入りから削除 ⌘1", selected: true, favoriteButtonLabel: "お気に入りから削除", activeProviderLabel: "お気に入り"),
            ],
            "Codex": [
                T3CodeChat.parseModelRow(rawValue: "GPT-6.2-Astra , Codex お気に入りに追加", selected: false, favoriteButtonLabel: "お気に入りに追加", activeProviderLabel: "Codex"),
            ],
            "Claude": [
                T3CodeChat.parseModelRow(rawValue: "Claude Opus 5.5 , Claude お気に入りから削除 ⌘1", selected: true, favoriteButtonLabel: "お気に入りから削除", activeProviderLabel: "Claude"),
                T3CodeChat.parseModelRow(rawValue: "さらに表示", selected: false, isExpandable: true),
            ],
        ]
        bridge.hiddenRowsByTab = [
            "Claude": [
                T3CodeChat.parseModelRow(rawValue: "Claude Sonnet 5.5 , Claude お気に入りに追加", selected: false, favoriteButtonLabel: "お気に入りに追加", activeProviderLabel: "Claude"),
            ],
        ]
        let jaEfforts = [
            T3CodeChat.EffortOption(rawTitle: "低", label: T3CodeChat.cleanEffortLabel("低"), selected: false, enabled: true),
            T3CodeChat.EffortOption(rawTitle: "中 デフォルト", label: T3CodeChat.cleanEffortLabel("中 デフォルト"), selected: true, enabled: true),
            T3CodeChat.EffortOption(rawTitle: "高", label: T3CodeChat.cleanEffortLabel("高"), selected: false, enabled: true),
            T3CodeChat.EffortOption(rawTitle: "超高", label: T3CodeChat.cleanEffortLabel("超高"), selected: false, enabled: true),
        ]
        bridge.effortsByModel = [
            "Claude Opus 5.5": jaEfforts,
            "Claude Sonnet 5.5": jaEfforts,
        ]
        bridge.currentProvider = "Claude"
        bridge.currentModel = "Claude Opus 5.5"
        bridge.currentEffort = "中"
        bridge.detailSuffix = nil

        XCTAssertTrue(T3CodeChat.isEffortRadioGroup(label: "推論レベル"))
        XCTAssertTrue(T3CodeChat.looksLikeEffortOptions(jaEfforts))
        XCTAssertEqual(T3CodeChat.cleanEffortLabel("中 デフォルト"), "中")

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        let switched = try driver.apply { agent in
            XCTAssertEqual(agent, .claude)
            return AgentPreset(model: "sonnet", effort: "xhigh")
        }
        XCTAssertEqual(switched.agent, .claude)
        XCTAssertEqual(switched.outcome.modelLabel, "Claude Sonnet 5.5")
        XCTAssertEqual(switched.outcome.effortLabel, "超高")
        XCTAssertEqual(bridge.expanded, false)

        // Step effort down from 超高 → 高 in localized UI
        let stepped = try driver.stepEffort(up: false)
        XCTAssertEqual(stepped.agent, .claude)
        XCTAssertEqual(stepped.outcome.effortLabel, "高")
        XCTAssertEqual(bridge.expanded, false)
    }

    func testDriverStepEffortUpAndEdge() throws {
        let bridge = makeStandardBridge()
        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })

        let up = try driver.stepEffort(up: true)
        XCTAssertEqual(up.agent, .codex)
        XCTAssertEqual(up.outcome.effortLabel, "High")
        XCTAssertEqual(bridge.expanded, false)

        // Move to Extra High, then assert another step up reports nothingToDo, redacts log, and closes popover.
        _ = try driver.stepEffort(up: true)
        XCTAssertEqual(bridge.currentEffort, "Extra High")
        XCTAssertThrowsError(try driver.stepEffort(up: true)) { error in
            let sc = error as? SlashCommandError
            XCTAssertEqual(sc?.reason, .agentRefused)
            XCTAssertEqual(sc?.disposition, .nothingToDo)
            XCTAssertTrue(sc?.nothingToDo == true)
            XCTAssertFalse(SlashCommandError.logText(error).contains("Extra High"))
        }
        XCTAssertEqual(bridge.expanded, false)
    }

    func testDriverWaitsForLingeringClosingDialogBeforeReturning() throws {
        let bridge = makeStandardBridge()
        bridge.lingeringOnClose = 3
        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })

        _ = try driver.stepEffort(up: true)
        XCTAssertEqual(bridge.lingeringDialogReads, 0, "Should wait until closing popover portal unmounts so back-to-back presses succeed")
        let next = try driver.stepEffort(up: true)
        XCTAssertEqual(next.outcome.effortLabel, "Extra High")
    }

    func testDriverSwitchesAndStepsEffortWhenActiveModelIsOffscreenInVirtualizedList() throws {
        let bridge = makeStandardBridge()
        bridge.activeTabIndex = 1 // Opens directly on Codex (real provider tab)
        bridge.currentProvider = "Codex"
        bridge.currentModel = "GPT-5.6-Sol" // Virtualized offscreen — not in the rendered rows of Codex
        bridge.currentEffort = "Medium"
        bridge.effortsByModel["GPT-5.6-Sol"] = bridge.effortsByModel["GPT-6-Astra"]
        bridge.rowsByTab["Codex"] = [
            T3CodeChat.parseModelRow(rawValue: "GPT-6.2-Astra , Codex", selected: false),
            T3CodeChat.parseModelRow(rawValue: "GPT-6-Astra , Codex", selected: false),
        ]

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })

        // 1. Stepping effort works even when the active model row is offscreen
        let stepped = try driver.stepEffort(up: true)
        XCTAssertEqual(stepped.agent, .codex)
        XCTAssertEqual(stepped.outcome.modelLabel, "GPT-5.6-Sol")
        XCTAssertEqual(stepped.outcome.effortLabel, "High")
        XCTAssertEqual(bridge.expanded, false)

        // 2. Applying a preset to a visible target row works when the active model row is offscreen
        let switched = try driver.apply { agent in
            XCTAssertEqual(agent, .codex)
            return AgentPreset(model: "gpt-6.2-astra", effort: "xhigh")
        }
        XCTAssertEqual(switched.agent, .codex)
        XCTAssertEqual(switched.outcome.modelLabel, "GPT-6.2-Astra")
        XCTAssertEqual(switched.outcome.effortLabel, "Extra High")
        XCTAssertEqual(bridge.expanded, false)
    }

    func testDriverRefusesCompareWhenActiveTabModelIsOffscreenAndAnotherTabHasSelection() throws {
        let bridge = makeStandardBridge()
        bridge.activeTabIndex = 1 // Opens on Codex whose selected model is offscreen
        bridge.currentProvider = "Codex"
        bridge.currentModel = "GPT-5.6-Sol"
        bridge.rowsByTab["Codex"] = [
            T3CodeChat.parseModelRow(rawValue: "GPT-6.2-Astra , Codex", selected: false),
        ]
        // Meanwhile Claude tab has a selected model (cross-tab compare draft!)
        bridge.compareExtraSelection = (provider: "Claude", model: "Claude Opus 5.5")

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        XCTAssertThrowsError(try driver.apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .noAgent)
        }
        XCTAssertEqual(bridge.pressRowCount, 0)
        XCTAssertEqual(bridge.pressEffortCount, 0)
        XCTAssertEqual(bridge.expanded, false)
    }

    func testDriverRefusesAmbiguousWhenFavoritesOpenedWithNoSelectedRowsAnywhere() throws {
        let bridge = makeStandardBridge()
        bridge.activeTabIndex = 0 // Opened on Favorites, not a real provider tab
        bridge.currentProvider = "Codex"
        bridge.currentModel = "GPT-5.6-Sol"
        bridge.rowsByTab["Favorites"] = []
        bridge.rowsByTab["Codex"] = [
            T3CodeChat.parseModelRow(rawValue: "GPT-6.2-Astra , Codex", selected: false),
        ]

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        XCTAssertThrowsError(try driver.apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            XCTAssertEqual((error as? SlashCommandError)?.reason, .targetAmbiguous)
        }
        XCTAssertEqual(bridge.pressRowCount, 0)
        XCTAssertEqual(bridge.expanded, false)
    }

    func testDriverAppliesEffortWhenPresetMatchesOffscreenActiveModel() throws {
        let bridge = makeStandardBridge()
        bridge.activeTabIndex = 1
        bridge.currentProvider = "Codex"
        bridge.currentModel = "GPT-5.6-Sol" // Offscreen (not in rendered rows)
        bridge.currentEffort = "Medium"
        bridge.effortsByModel["GPT-5.6-Sol"] = bridge.effortsByModel["GPT-6-Astra"]
        bridge.rowsByTab["Codex"] = [
            T3CodeChat.parseModelRow(rawValue: "GPT-6.2-Astra , Codex", selected: false),
        ]

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        let switched = try driver.apply { _ in AgentPreset(model: "gpt-5.6-sol", effort: "high") }
        XCTAssertEqual(switched.agent, .codex)
        XCTAssertEqual(switched.outcome.modelLabel, "GPT-5.6-Sol")
        XCTAssertEqual(switched.outcome.effortLabel, "High")
        XCTAssertEqual(bridge.pressRowCount, 0, "Already on the offscreen active model; only effort should be pressed")
        XCTAssertEqual(bridge.pressEffortCount, 1)
    }

    func testDriverReportsStoppedMidwayWhenReopenAfterAutoCloseFails() {
        let bridge = makeStandardBridge()
        bridge.autoCloseOnModelSelect = true
        bridge.currentProvider = "Codex"
        bridge.currentModel = "GPT-6-Astra"
        bridge.currentEffort = "Medium"
        // After model select closes the picker, fail reopening by hiding the dialog
        bridge.failOpenOnSecondCall = true

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        XCTAssertThrowsError(try driver.apply { _ in AgentPreset(model: "gpt-6.2-astra", effort: "high") }) { error in
            let sc = error as? SlashCommandError
            XCTAssertEqual(sc?.disposition, .stoppedMidway, "Model already changed before reopen failed; must never report nothingSent")
        }
    }

    func testTriggerWithoutVisibleLabelRejectsTwoModelCompareDescription() {
        XCTAssertNil(T3CodeChat.parseTriggerDescription("GPT-6-Astra, Claude Opus 5.5", visibleLabel: nil))
        XCTAssertNotNil(T3CodeChat.parseTriggerDescription("GPT-6-Astra, High", visibleLabel: nil))
        XCTAssertNotNil(T3CodeChat.parseTriggerDescription("GPT-6-Astra, High Fast", visibleLabel: nil))
        XCTAssertNotNil(T3CodeChat.parseTriggerDescription("GPT-6-Astra, Medium · Standard", visibleLabel: nil))
        XCTAssertTrue(T3CodeChat.triggerReflects(description: "GPT-6-Astra, High Fast", visibleLabel: nil, modelDisplay: "GPT-6-Astra", effortLabel: "High"))
        XCTAssertTrue(T3CodeChat.triggerReflects(description: "GPT-6-Astra, High Ultrafast", visibleLabel: nil, modelDisplay: "GPT-6-Astra", effortLabel: "High"))
        XCTAssertFalse(T3CodeChat.triggerReflects(description: "GPT-6-Astra, Extra High Fast", visibleLabel: nil, modelDisplay: "GPT-6-Astra", effortLabel: "High"))
    }

    func testOpenCodeRowMatchesCommaWithoutLeadingSpaceAndNestedBackendId() {
        let rows = [
            T3CodeChat.parseModelRow(rawValue: "Claude Opus 5.5, OpenCode OpenRouter Add to favorites", selected: false, activeProviderLabel: "OpenCode"),
            T3CodeChat.parseModelRow(rawValue: "Claude Opus 5.5, OpenCode DeepSeek Add to favorites", selected: false, activeProviderLabel: "OpenCode"),
            T3CodeChat.parseModelRow(rawValue: "Big Pickle, OpenCode Add to favorites", selected: false, activeProviderLabel: "OpenCode"),
            T3CodeChat.parseModelRow(rawValue: "GLM-5.3-Flash, OpenCode OpenCode Go Add to favorites", selected: false, activeProviderLabel: "OpenCode"),
            T3CodeChat.parseModelRow(rawValue: "Step 5 Preview Free, OpenCode OpenCode Zen Add to favorites", selected: false, activeProviderLabel: "OpenCode"),
            T3CodeChat.parseModelRow(rawValue: "Step 5 Preview Free, OpenCode OpenCode Go Add to favorites", selected: false, activeProviderLabel: "OpenCode"),
        ]
        XCTAssertEqual(rows[0].providerLabel, "OpenCode")
        XCTAssertEqual(rows[0].backendLabel, "OpenRouter")
        XCTAssertEqual(rows[3].providerLabel, "OpenCode")
        XCTAssertEqual(rows[3].backendLabel, "OpenCode Go")
        XCTAssertEqual(rows[4].backendLabel, "OpenCode Zen")
        XCTAssertEqual(T3CodeChat.matchModel("openrouter/anthropic/claude-opus-5-5", in: rows, agent: .opencode), .found(0))
        XCTAssertEqual(T3CodeChat.matchModel("deepseek/claude-opus-5-5", in: rows, agent: .opencode), .found(1))
        XCTAssertEqual(T3CodeChat.matchModel("opencode/big-pickle", in: rows, agent: .opencode), .found(2))
        XCTAssertEqual(T3CodeChat.matchModel("opencode/claude-opus-5-5", in: rows, agent: .opencode), .missing)
        XCTAssertEqual(T3CodeChat.matchModel("opencode/step-5-preview-free", in: rows, agent: .opencode), .found(4))
        XCTAssertEqual(T3CodeChat.matchModel("opencode-go/step-5-preview-free", in: rows, agent: .opencode), .found(5))
        // Documented `<model> <provider>` format (same saved preset used in OpenCode TUI)
        XCTAssertEqual(T3CodeChat.matchModel("Claude Opus 5.5 OpenRouter", in: rows, agent: .opencode), .found(0))
        XCTAssertEqual(T3CodeChat.matchModel("Claude Opus 5.5 DeepSeek", in: rows, agent: .opencode), .found(1))
        XCTAssertEqual(T3CodeChat.matchModel("Big Pickle OpenCode", in: rows, agent: .opencode), .found(2))
        XCTAssertEqual(T3CodeChat.matchModel("GLM-5.3-Flash OpenCode Go", in: rows, agent: .opencode), .found(3))
        XCTAssertEqual(T3CodeChat.matchModel("opencode-go/glm-5.3-flash", in: rows, agent: .opencode), .found(3))
    }

    func testDriverAppliesDocumentedModelPlusProviderOpenCodePresetAcrossDuplicateBackends() throws {
        let bridge = FakeBridge()
        bridge.providerTabs = [("OpenCode", true)]
        bridge.activeTabIndex = 0
        bridge.rowsByTab = [
            "OpenCode": [
                T3CodeChat.parseModelRow(rawValue: "DeepSeek V4.1 , OpenCode DeepSeek Add to favorites ⌘1", selected: true, activeProviderLabel: "OpenCode"),
                T3CodeChat.parseModelRow(rawValue: "DeepSeek V4.1 , OpenCode OpenRouter Add to favorites ⌘2", selected: false, activeProviderLabel: "OpenCode"),
            ],
        ]
        bridge.effortsByModel = [
            "DeepSeek V4.1": [
                T3CodeChat.EffortOption(rawTitle: "Medium", label: "Medium", selected: true, enabled: true),
                T3CodeChat.EffortOption(rawTitle: "High", label: "High", selected: false, enabled: true),
            ],
        ]
        bridge.currentProvider = "OpenCode"
        bridge.currentBackend = "DeepSeek"
        bridge.currentModel = "DeepSeek V4.1"
        bridge.currentEffort = "Medium"
        bridge.detailSuffix = nil

        let driver = T3CodeChatDriver(bridge: bridge, expectedRoute: "draft/123", sleep: { _ in })
        let switched = try driver.apply { agent in
            XCTAssertEqual(agent, .opencode)
            return AgentPreset(model: "DeepSeek V4.1 OpenRouter", effort: "high")
        }
        XCTAssertEqual(switched.agent, .opencode)
        XCTAssertEqual(bridge.currentBackend, "OpenRouter")
        XCTAssertEqual(switched.outcome.modelLabel, "DeepSeek V4.1")
        XCTAssertEqual(switched.outcome.effortLabel, "High")
        XCTAssertEqual(bridge.expanded, false)
    }
}
