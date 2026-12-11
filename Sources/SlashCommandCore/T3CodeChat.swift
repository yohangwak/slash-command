import Foundation

/// Pure logic for identifying and switching the model and effort in a T3 Code chat composer.
/// Kept platform-independent so all parsing, matching, provider resolution, and safety rules run in cross-platform unit tests.
public enum T3CodeChat {
    /// Keyboard focus state read via Accessibility; `.unreadable` fails closed so an unreadable focus check never looks clear.
    public enum FocusState: Equatable, Sendable {
        case chat
        case terminal
        case unreadable
    }

    /// Snapshot of the composer model picker trigger and window state, read passively through Accessibility.
    public struct TriggerSnapshot: Equatable, Sendable {
        public let description: String
        /// `nil` when `AXExpanded` could not be read (treated as unreadable, fail closed).
        public let expanded: Bool?
        /// `nil` when `AXEnabled` could not be read (treated as unreadable, fail closed).
        public let enabled: Bool?
        /// `nil` when `AXURL` could not be read (treated as unreadable, fail closed).
        public let url: String?
        public let focusState: FocusState
        public let triggerCount: Int
        public let hasOpenDialog: Bool
        /// True when the AX walk hit its node budget before completing (fail closed).
        public let scanCut: Bool
        /// True when the pinned window is no longer the frontmost/main window.
        public let windowChanged: Bool

        public init(description: String, expanded: Bool?, enabled: Bool?, url: String?,
                    focusState: FocusState, triggerCount: Int, hasOpenDialog: Bool,
                    scanCut: Bool = false, windowChanged: Bool = false) {
            self.description = description
            self.expanded = expanded
            self.enabled = enabled
            self.url = url
            self.focusState = focusState
            self.triggerCount = triggerCount
            self.hasOpenDialog = hasOpenDialog
            self.scanCut = scanCut
            self.windowChanged = windowChanged
        }
    }

    public struct TriggerInfo: Equatable, Sendable {
        public let modelDisplay: String
        public let detail: String?
    }

    public struct ProviderTab: Equatable, Sendable {
        public let label: String
        public let selected: Bool
        public let enabled: Bool

        public init(label: String, selected: Bool, enabled: Bool) {
            self.label = label
            self.selected = selected
            self.enabled = enabled
        }
    }

    public struct ModelRow: Equatable, Sendable {
        public let rawValue: String
        public let displayName: String
        public let providerLabel: String?
        public let selected: Bool
        public let isShowMore: Bool
        public let unavailable: Bool

        public init(rawValue: String, displayName: String, providerLabel: String?,
                    selected: Bool, isShowMore: Bool, unavailable: Bool = false) {
            self.rawValue = rawValue
            self.displayName = displayName
            self.providerLabel = providerLabel
            self.selected = selected
            self.isShowMore = isShowMore
            self.unavailable = unavailable
        }
    }

    public struct EffortOption: Equatable, Sendable {
        public let rawTitle: String
        public let label: String
        public let selected: Bool
        /// `nil` when `AXEnabled` could not be read (fail closed rather than skipping an intermediate level).
        public let enabled: Bool?

        public init(rawTitle: String, label: String, selected: Bool, enabled: Bool?) {
            self.rawTitle = rawTitle
            self.label = label
            self.selected = selected
            self.enabled = enabled
        }
    }

    public struct DialogSnapshot: Equatable, Sendable {
        public let providers: [ProviderTab]
        public let rows: [ModelRow]
        public let efforts: [EffortOption]
        public let hasEffortGroup: Bool

        public init(providers: [ProviderTab], rows: [ModelRow], efforts: [EffortOption], hasEffortGroup: Bool) {
            self.providers = providers
            self.rows = rows
            self.efforts = efforts
            self.hasEffortGroup = hasEffortGroup
        }
    }

    public enum ModelMatch: Equatable, Sendable {
        case found(Int)
        case missing
        case ambiguous
    }

    public enum EffortStepError: Error, Equatable, Sendable {
        case unknownCurrent
        case atEdge(String)
    }

    /// Non-chat routes in T3 Code that may still contain a `ProviderModelPicker` (such as settings) or no chat composer.
    private static let nonThreadFirstSegments: Set<String> = [
        "welcome", "settings", "prs", "issues", "usage", "projects", "onboarding", "login", "auth",
    ]

    /// Extracts a normalized route identifier (`segment0/segment1/...`) when `url` points to a chat thread or draft view.
    /// Returns `nil` for empty/unparseable URLs and non-chat routes (welcome/home/settings/PRs/issues/usage).
    public static func normalizedRoute(url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pathPart: String
        if let hash = trimmed.firstIndex(of: "#") {
            pathPart = String(trimmed[trimmed.index(after: hash)...])
        } else if let components = URLComponents(string: trimmed) {
            pathPart = components.path
        } else {
            return nil
        }
        let withoutQuery = pathPart.split(separator: "?", maxSplits: 1).first.map(String.init) ?? pathPart
        let segments = withoutQuery.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard segments.count >= 2 else { return nil }
        if nonThreadFirstSegments.contains(segments[0].lowercased()) { return nil }
        return segments.joined(separator: "/")
    }

    /// Whether a T3 Code `AXWebArea` URL points to a chat thread or draft view (`t3code://app/#/draft/<id>` or `#/<envId>/<threadId>`).
    public static func isThreadRoute(url: String) -> Bool {
        normalizedRoute(url: url) != nil
    }

    /// Parses the composer trigger button's `AXDescription` (e.g. `"GPT-6.2-Astra, High · Standard"` or `"Claude Opus 5.5, Medium"`).
    /// Rejects empty labels and T3 Code's multi-model `"Choose models"` trigger.
    public static func parseTriggerDescription(_ description: String) -> TriggerInfo? {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased() == "choose models" { return nil }
        if let comma = trimmed.range(of: ", ") {
            let model = trimmed[..<comma.lowerBound].trimmingCharacters(in: .whitespaces)
            let detail = trimmed[comma.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !model.isEmpty else { return nil }
            return TriggerInfo(modelDisplay: model, detail: detail.isEmpty ? nil : detail)
        }
        return TriggerInfo(modelDisplay: trimmed, detail: nil)
    }

    public static func isFavoritesTab(_ label: String) -> Bool {
        label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "favorites"
    }

    /// Maps a T3 Code `Providers` toolbar tab name or row provider label to a Slash Command agent.
    /// Supports both standard names (`"Claude"`, `"Codex"`, `"Grok Build"`, `"Antigravity"`, `"OpenCode"`)
    /// and user-named instances whose display name starts with that provider name (e.g. `"Codex Work"`).
    /// Returns `nil` for `"Favorites"` and unsupported providers (such as `"Pi"`, `"Muse"`, `"Kiro"`).
    public static func agent(forProviderLabel label: String) -> Agent? {
        let normalized = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, normalized != "favorites" else { return nil }
        let rules: [(prefixes: [String], agent: Agent)] = [
            (["claude code", "claude"], .claude),
            (["codex"], .codex),
            (["grok build", "grok"], .grok),
            (["antigravity"], .antigravity),
            (["opencode"], .opencode),
        ]
        for rule in rules {
            for prefix in rule.prefixes {
                if normalized == prefix || normalized.hasPrefix(prefix + " ")
                    || normalized.hasPrefix(prefix + "-") || normalized.hasPrefix(prefix + "(") {
                    return rule.agent
                }
            }
        }
        return nil
    }

    /// Best-effort passive agent guess from the composer trigger's model name alone (used for `where` and `doctor`
    /// without popping open the picker). Active switching always uses the authoritative provider tab inside the picker.
    public static func inferAgent(fromTriggerModel model: String) -> Agent {
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("claude") || lower.contains("opus") || lower.contains("sonnet")
            || lower.contains("haiku") || lower.contains("fable") {
            return .claude
        }
        if lower.hasPrefix("gpt-") || lower.hasPrefix("gpt ") || lower.contains("codex")
            || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") {
            return .codex
        }
        if lower.hasPrefix("grok") {
            return .grok
        }
        if lower.hasPrefix("gemini") || lower.hasPrefix("orchestrator") {
            return .antigravity
        }
        return .opencode
    }

    /// Parses one model row's `AXValue` inside T3 Code's `AXList`, e.g. `"Claude Opus 5.5 , Claude Add to favorites ⌘1"` or `"Show more"`.
    public static func parseModelRow(rawValue: String, selected: Bool) -> ModelRow {
        var text = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if lower.hasPrefix("show more") || lower.hasPrefix("show fewer") || lower.hasPrefix("show less") {
            return ModelRow(rawValue: rawValue, displayName: text, providerLabel: nil,
                            selected: selected, isShowMore: lower.hasPrefix("show more"))
        }
        // Strip trailing favorite action and keyboard shortcut badges (`Add to favorites ⌘1`, `Remove from favorites ⌘2`).
        let actionMarkers = [
            " Add to favorites", " Remove from favorites",
            " Favorite", " Unfavorite",
        ]
        for marker in actionMarkers {
            if let range = text.range(of: marker, options: [.caseInsensitive]) {
                text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        // Strip trailing shortcut glyphs like `⌘1` or `Ctrl+1` if a row omits the favorite text.
        text = text.replacingOccurrences(of: #"\s+(?:⌘|Ctrl\+)\d+\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        var unavailable = false
        if let range = text.range(of: #"\s+Unavailable$"#, options: [.regularExpression, .caseInsensitive]) {
            unavailable = true
            text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if let range = text.range(of: #"\s+New$"#, options: [.regularExpression, .caseInsensitive]) {
            text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }

        // In Favorites or provider-qualified rows, T3 Code renders `"<Model Name> , <Provider Name>"`.
        var displayName = text
        var providerLabel: String?
        if let sep = text.range(of: " , ") {
            displayName = String(text[..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(text[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !right.isEmpty { providerLabel = right }
        }
        return ModelRow(rawValue: rawValue, displayName: displayName, providerLabel: providerLabel,
                        selected: selected, isShowMore: false, unavailable: unavailable)
    }

    static func normalizedKey(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Matches a preset's model string against the visible rows of T3 Code's model list.
    /// Handles exact display names (`"Claude Opus 5.5"`), CLI slugs (`"claude-opus-5-5"`, `"gpt-6.2-astra"`, `"grok-4.7"`),
    /// OpenCode `"provider/model"` ids (only when the row verifies the requested provider — never silently dropping the provider),
    /// and Claude family aliases (`"opus"`, `"sonnet"`, `"haiku"`, `"fable"`, `"default"`).
    public static func matchModel(_ wanted: String, in rows: [ModelRow], agent: Agent) -> ModelMatch {
        let trimmed = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .missing }
        let candidates = rows.enumerated().filter { !$0.element.isShowMore && !$0.element.displayName.isEmpty && !$0.element.unavailable }
        guard !candidates.isEmpty else { return .missing }

        // OpenCode `provider/model` form: exclusively verified by BOTH provider and model (never bypass via plain name normalization).
        if agent == .opencode, let slash = trimmed.firstIndex(of: "/") {
            let wantedProvider = normalizedKey(String(trimmed[..<slash]))
            let wantedModel = normalizedKey(String(trimmed[trimmed.index(after: slash)...]))
            guard !wantedProvider.isEmpty, !wantedModel.isEmpty else { return .missing }
            let providerQualified = candidates.filter { row in
                guard normalizedKey(row.element.displayName) == wantedModel,
                      let rowProvider = row.element.providerLabel else { return false }
                return normalizedKey(rowProvider) == wantedProvider
            }
            if providerQualified.count == 1 { return .found(providerQualified[0].offset) }
            if providerQualified.count > 1 { return .ambiguous }
            return .missing
        }

        // 1. Exact case-insensitive display name match.
        let lowerWanted = trimmed.lowercased()
        let exact = candidates.filter { $0.element.displayName.lowercased() == lowerWanted }
        if exact.count == 1 { return .found(exact[0].offset) }
        if exact.count > 1 { return .ambiguous }

        // 2. Normalized alphanumeric key match (`claude-opus-5-5` == `Claude Opus 5.5`, `gpt-6.2-astra` == `GPT-6.2-Astra`).
        let wantedKey = normalizedKey(trimmed)
        let byKey = candidates.filter { normalizedKey($0.element.displayName) == wantedKey }
        if byKey.count == 1 { return .found(byKey[0].offset) }
        if byKey.count > 1 { return .ambiguous }

        // 3. Claude aliases (`opus`, `sonnet`, `haiku`, `fable`, `opus[1m]`, `default`).
        if agent == .claude {
            let alias = claudeAlias(trimmed)
            if let family = alias.family {
                let familyMatches = candidates.filter { row in
                    let words = row.element.displayName.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
                    guard words.contains(family) else { return false }
                    let rowIs1M = row.element.displayName.lowercased().contains("1m")
                    return alias.wants1M ? rowIs1M : !rowIs1M
                }
                if familyMatches.count == 1 { return .found(familyMatches[0].offset) }
                if familyMatches.count > 1 {
                    let scored = familyMatches.map { (offset: $0.offset, version: semanticVersion(in: $0.element.displayName)) }
                    if let best = scored.max(by: { compareVersions($0.version, $1.version) < 0 }) {
                        let ties = scored.filter { compareVersions($0.version, best.version) == 0 }
                        if ties.count == 1 { return .found(best.offset) }
                    }
                    return .ambiguous
                }
            }
        }

        return .missing
    }

    private static func claudeAlias(_ raw: String) -> (family: String?, wants1M: Bool) {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let wants1M = lower.hasSuffix("[1m]") || lower.contains(" 1m")
        let base = lower
            .replacingOccurrences(of: "[1m]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch base {
        case "opus", "sonnet", "haiku", "fable":
            return (base, wants1M)
        case "default":
            return ("opus", wants1M)
        default:
            return (nil, wants1M)
        }
    }

    private static func semanticVersion(in text: String) -> [Int] {
        guard let range = text.range(of: #"\b\d+(?:\.\d+)*\b"#, options: .regularExpression) else { return [0] }
        return text[range].split(separator: ".").compactMap { Int($0) }
    }

    private static func compareVersions(_ lhs: [Int], _ rhs: [Int]) -> Int {
        let count = max(lhs.count, rhs.count)
        for index in 0..<count {
            let a = index < lhs.count ? lhs[index] : 0
            let b = index < rhs.count ? rhs[index] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        return 0
    }

    /// Whether an `AXRadioGroup`'s label identifies the reasoning/effort selector in T3 Code (`TraitsPicker.tsx`).
    public static func isEffortRadioGroup(label: String) -> Bool {
        let normalized = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["reasoning", "reasoning effort", "effort", "thinking", "thought level"].contains(normalized)
    }

    /// Strips T3 Code's `" Default"` badge suffix from a radio button title (e.g. `"Medium Default"` → `"Medium"`).
    public static func cleanEffortLabel(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: #"\s+Default$"#, options: [.regularExpression, .caseInsensitive]) {
            text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    public static func canonicalEffort(_ raw: String) -> String {
        let key = normalizedKey(cleanEffortLabel(raw))
        switch key {
        case "extrahigh", "xhigh", "xh":
            return "xhigh"
        default:
            return key
        }
    }

    /// Finds the unique enabled effort option matching `wanted`.
    public static func matchEffort(_ wanted: String, in options: [EffortOption]) -> Int? {
        let target = canonicalEffort(wanted)
        guard !target.isEmpty else { return nil }
        let matches = options.enumerated().filter { $0.element.enabled == true && canonicalEffort($0.element.label) == target }
        return matches.count == 1 ? matches[0].offset : nil
    }

    /// Steps one level up or down in T3 Code's effort radio list (ordered lowest → highest), without wrapping.
    /// Fails closed if an intermediate option's enabled state could not be read (`nil`) instead of skipping over it.
    public static func neighborEffort(up: Bool, in options: [EffortOption]) -> Result<Int, EffortStepError> {
        let selected = options.enumerated().filter(\.element.selected)
        guard selected.count == 1, let current = selected.first else { return .failure(.unknownCurrent) }
        let step = up ? 1 : -1
        var index = current.offset + step
        while index >= 0 && index < options.count {
            guard let enabled = options[index].enabled else { return .failure(.unknownCurrent) }
            if enabled { return .success(index) }
            index += step
        }
        return .failure(.atEdge(current.element.label))
    }

    /// Verifies that the composer trigger's post-close `AXDescription` matches the exact expected model and (when set) effort token.
    /// Never uses substring matching (`"High"` never matches `"Extra High"`, `"Claude Opus 5.5"` never matches `"Claude Opus 5.5 1M"`).
    public static func triggerReflects(description: String, modelDisplay: String, effortLabel: String?) -> Bool {
        guard let info = parseTriggerDescription(description) else { return false }
        let actualModel = normalizedKey(info.modelDisplay)
        let expectedModel = normalizedKey(modelDisplay)
        guard !actualModel.isEmpty, actualModel == expectedModel else {
            return false
        }
        guard let effortLabel, !effortLabel.isEmpty else { return true }
        guard let detail = info.detail else { return false }
        let expectedEffort = canonicalEffort(effortLabel)
        guard !expectedEffort.isEmpty else { return false }
        let parts = detail.components(separatedBy: "·").map { canonicalEffort($0) }
        return parts.contains(expectedEffort)
    }

    /// Whether the focused element's ancestor chain is inside T3 Code's embedded terminal drawer/panel (`ThreadTerminalDrawer.tsx`).
    public static func isTerminalFocus(ancestors: [(role: String, subrole: String, description: String, classes: [String])]) -> Bool {
        for node in ancestors {
            if node.classes.contains(where: {
                $0 == "bg-(--terminal-background)" || $0 == "xterm-helper-textarea" || $0 == "xterm"
            }) {
                return true
            }
            if node.subrole == "AXLandmarkComplementary",
               node.description.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "terminal" {
                return true
            }
        }
        return false
    }
}

/// Platform-independent bridge used by `T3CodeChatDriver` so the entire state machine is unit-testable without a live Electron window.
protocol T3CodeChatBridge {
    func readTrigger() -> T3CodeChat.TriggerSnapshot?
    func pressTrigger() -> Bool
    func readDialog() -> T3CodeChat.DialogSnapshot?
    func pressProvider(index: Int) -> Bool
    func pressRow(index: Int) -> Bool
    func pressEffort(index: Int) -> Bool
}

/// Drives T3 Code's composer model/effort popover through Accessibility actions (zero keystrokes, zero network).
struct T3CodeChatDriver {
    struct Switched: Equatable, Sendable {
        let agent: Agent
        let preset: AgentPreset
        let outcome: OrcaChatDriver.Outcome
    }

    struct Stepped: Equatable, Sendable {
        let agent: Agent
        let outcome: OrcaChatDriver.Outcome
    }

    private let bridge: T3CodeChatBridge
    private let expectedRoute: String?
    private let sleep: (Int) -> Void

    init(bridge: T3CodeChatBridge, expectedRoute: String? = nil,
         sleep: @escaping (Int) -> Void = { Thread.sleep(forTimeInterval: Double($0) / 1000) }) {
        self.bridge = bridge
        self.expectedRoute = expectedRoute
        self.sleep = sleep
    }

    func apply(resolvePreset: (Agent) throws -> AgentPreset) throws -> Switched {
        let initial = try requireReadyTrigger()
        let activeRoute = expectedRoute ?? initial.url.flatMap(T3CodeChat.normalizedRoute(url:))

        var openedPicker = false
        defer { if openedPicker { closeDialogIfOpen(route: activeRoute) } }
        try openDialog(markOpened: { openedPicker = true })

        let (agent, dialog) = try resolveAuthoritativeProvider()
        let preset = try resolvePreset(agent)

        let changeModel = !preset.model.trimmingCharacters(in: .whitespaces).isEmpty
        var currentDialog = dialog
        var chosenModelDisplay: String
        var chosenModelProvider: String?
        var modelWasChanged = false
        var dialogAutoClosedOnModelSelect = false

        func rowMatchesChosen(_ candidate: T3CodeChat.ModelRow) -> Bool {
            guard candidate.selected,
                  T3CodeChat.normalizedKey(candidate.displayName) == T3CodeChat.normalizedKey(chosenModelDisplay) else {
                return false
            }
            if let wantedProvider = chosenModelProvider {
                guard let actualProvider = candidate.providerLabel else { return false }
                return T3CodeChat.normalizedKey(actualProvider) == T3CodeChat.normalizedKey(wantedProvider)
            }
            return true
        }

        if changeModel {
            let (matchedIndex, refreshedDialog) = try findModelRow(wanted: preset.model, agent: agent, dialog: currentDialog)
            currentDialog = refreshedDialog
            let row = currentDialog.rows[matchedIndex]
            chosenModelDisplay = row.displayName
            chosenModelProvider = row.providerLabel
            if !row.selected {
                try requireSameTarget(route: activeRoute, duringSwitch: false)
                guard bridge.pressRow(index: matchedIndex) else {
                    throw SlashCommandError(loc("Could not select %@ in T3 Code's model picker.", row.displayName),
                                            reason: .ioFailed, disposition: .stoppedMidway)
                        .logging("Could not select the model in T3 Code's model picker.")
                }
                modelWasChanged = true
                // Wait for either the docked dialog to mark the row selected or an undocked dialog to close.
                var verifiedInDialog = false
                for _ in 0..<40 {
                    sleep(20)
                    if let updated = bridge.readDialog() {
                        currentDialog = updated
                        let matches = currentDialog.rows.filter(rowMatchesChosen)
                        if matches.count == 1 {
                            chosenModelDisplay = matches[0].displayName
                            verifiedInDialog = true
                            break
                        }
                    } else if let closedTrigger = bridge.readTrigger(),
                              closedTrigger.expanded == false,
                              !closedTrigger.scanCut, !closedTrigger.windowChanged,
                              chosenModelProvider == nil,
                              T3CodeChat.triggerReflects(description: closedTrigger.description, modelDisplay: chosenModelDisplay, effortLabel: nil) {
                        dialogAutoClosedOnModelSelect = true
                        verifiedInDialog = true
                        break
                    } else if let closedTrigger = bridge.readTrigger(),
                              closedTrigger.expanded == false,
                              !closedTrigger.scanCut, !closedTrigger.windowChanged,
                              chosenModelProvider != nil {
                        // Provider-qualified model on an undocked picker: reopen below to confirm both model and provider.
                        dialogAutoClosedOnModelSelect = true
                        verifiedInDialog = true
                        break
                    }
                }
                guard verifiedInDialog else {
                    throw SlashCommandError(loc("Could not confirm the model change in T3 Code."), reason: .ioFailed, disposition: .stoppedMidway)
                }
            }
        } else {
            let selectedRows = currentDialog.rows.filter(\.selected)
            if selectedRows.count == 1 {
                chosenModelDisplay = selectedRows[0].displayName
            } else if let info = T3CodeChat.parseTriggerDescription(initial.description) {
                chosenModelDisplay = info.modelDisplay
            } else {
                throw SlashCommandError(loc("Not switched: the current model of this T3 Code chat is unknown."), reason: .agentNotReady)
            }
        }

        let wantEffort = !preset.effort.trimmingCharacters(in: .whitespaces).isEmpty
        var chosenEffortLabel: String?

        if wantEffort || (dialogAutoClosedOnModelSelect && chosenModelProvider != nil) {
            // If an undocked picker auto-closed after model selection, run full preflight (route, window, terminal focus, trigger state),
            // reopen, resolve the active provider tab (including when Favorites opens first), and confirm both model and provider.
            if dialogAutoClosedOnModelSelect {
                closeDialogIfOpen(route: activeRoute)
                _ = try requireReadyTrigger(expectedRoute: activeRoute, duringSwitch: true)
                try openDialog(markOpened: { openedPicker = true })
                let (reopenedAgent, fresh) = try resolveAuthoritativeProvider()
                let matches = fresh.rows.filter(rowMatchesChosen)
                guard reopenedAgent == agent, matches.count == 1 else {
                    throw SlashCommandError(loc("Could not confirm the model change in T3 Code."), reason: .ioFailed, disposition: .stoppedMidway)
                }
                currentDialog = fresh
            } else if modelWasChanged {
                for _ in 0..<15 {
                    if let updated = bridge.readDialog(), updated.hasEffortGroup, !updated.efforts.isEmpty {
                        currentDialog = updated
                        break
                    }
                    sleep(20)
                }
            }
        }

        if wantEffort {
            guard currentDialog.hasEffortGroup,
                  let effortIndex = T3CodeChat.matchEffort(preset.effort, in: currentDialog.efforts) else {
                if modelWasChanged {
                    throw SlashCommandError(loc("T3 Code set the model to %@, but that model does not offer the effort %@.", chosenModelDisplay, preset.effort),
                                            reason: .presetInvalid, disposition: .stoppedMidway)
                        .logging("T3 Code set the model, but that model does not offer the preset effort.")
                }
                throw SlashCommandError(loc("Not switched: this T3 Code model does not offer the effort %@.", preset.effort), reason: .presetInvalid)
            }
            let targetEffort = currentDialog.efforts[effortIndex]
            chosenEffortLabel = targetEffort.label
            if !targetEffort.selected {
                try requireSameTarget(route: activeRoute, duringSwitch: modelWasChanged)
                guard bridge.pressEffort(index: effortIndex) else {
                    throw SlashCommandError(loc("Could not select the effort %@ in T3 Code.", targetEffort.label),
                                            reason: .ioFailed, disposition: .stoppedMidway)
                        .logging("Could not select the effort in T3 Code.")
                }
                var verifiedEffort = false
                for _ in 0..<40 {
                    sleep(20)
                    if let updated = bridge.readDialog(),
                       let nowSelected = updated.efforts.first(where: \.selected),
                       T3CodeChat.canonicalEffort(nowSelected.label) == T3CodeChat.canonicalEffort(targetEffort.label) {
                        chosenEffortLabel = nowSelected.label
                        verifiedEffort = true
                        break
                    }
                }
                guard verifiedEffort else {
                    throw SlashCommandError(loc("Could not confirm the effort change in T3 Code."),
                                            reason: .ioFailed, disposition: .stoppedMidway)
                }
            }
        } else if !dialogAutoClosedOnModelSelect, let selectedEffort = currentDialog.efforts.first(where: \.selected) {
            chosenEffortLabel = selectedEffort.label
        }

        try closeAndVerify(route: activeRoute, modelDisplay: chosenModelDisplay, effortLabel: wantEffort ? chosenEffortLabel : nil)
        return Switched(agent: agent, preset: preset,
                        outcome: OrcaChatDriver.Outcome(modelLabel: chosenModelDisplay, effortLabel: chosenEffortLabel))
    }

    func stepEffort(up: Bool) throws -> Stepped {
        let initial = try requireReadyTrigger()
        let activeRoute = expectedRoute ?? initial.url.flatMap(T3CodeChat.normalizedRoute(url:))

        var openedPicker = false
        defer { if openedPicker { closeDialogIfOpen(route: activeRoute) } }
        try openDialog(markOpened: { openedPicker = true })

        let (agent, dialog) = try resolveAuthoritativeProvider()
        guard dialog.hasEffortGroup, !dialog.efforts.isEmpty else {
            throw SlashCommandError(loc("Not switched: this T3 Code model has no effort levels to step."), reason: .agentRefused)
        }
        let nextIndex: Int
        switch T3CodeChat.neighborEffort(up: up, in: dialog.efforts) {
        case .success(let index):
            nextIndex = index
        case .failure(.unknownCurrent):
            throw SlashCommandError(loc("Not switched: the current effort of this T3 Code chat is unknown."), reason: .agentNotReady)
        case .failure(.atEdge(let label)):
            var error = SlashCommandError(up ? loc("Already at the highest level (%@).", label)
                                             : loc("Already at the lowest level (%@).", label),
                                          reason: .agentRefused, disposition: .nothingToDo)
                .logging(up ? "Already at the highest level." : "Already at the lowest level.")
            error.nothingToDo = true
            throw error
        }

        let targetEffort = dialog.efforts[nextIndex]
        try requireSameTarget(route: activeRoute, duringSwitch: false)
        guard bridge.pressEffort(index: nextIndex) else {
            throw SlashCommandError(loc("Could not select the effort %@ in T3 Code.", targetEffort.label),
                                    reason: .ioFailed, disposition: .stoppedMidway)
                .logging("Could not select the effort in T3 Code.")
        }
        var confirmedLabel = targetEffort.label
        var verified = false
        for _ in 0..<40 {
            sleep(20)
            if let updated = bridge.readDialog(),
               let selected = updated.efforts.first(where: \.selected),
               T3CodeChat.canonicalEffort(selected.label) == T3CodeChat.canonicalEffort(targetEffort.label) {
                confirmedLabel = selected.label
                verified = true
                break
            }
        }
        guard verified else {
            throw SlashCommandError(loc("Could not confirm the effort change in T3 Code."),
                                    reason: .ioFailed, disposition: .stoppedMidway)
        }

        let modelDisplay = dialog.rows.first(where: \.selected)?.displayName
            ?? T3CodeChat.parseTriggerDescription(initial.description)?.modelDisplay
            ?? agent.displayName
        try closeAndVerify(route: activeRoute, modelDisplay: modelDisplay, effortLabel: confirmedLabel)
        return Stepped(agent: agent, outcome: OrcaChatDriver.Outcome(modelLabel: modelDisplay, effortLabel: confirmedLabel))
    }

    // MARK: - Helpers

    private func requireReadyTrigger(expectedRoute routeOverride: String? = nil, duringSwitch: Bool = false) throws -> T3CodeChat.TriggerSnapshot {
        let disposition: SlashCommandError.Disposition = duringSwitch ? .stoppedMidway : .nothingSent
        let targetRoute = routeOverride ?? expectedRoute
        guard let trigger = bridge.readTrigger(), !trigger.scanCut else {
            throw SlashCommandError(loc("Not switched: could not read the T3 Code window."), reason: .screenUnreadable, disposition: disposition)
        }
        if trigger.windowChanged {
            throw SlashCommandError(loc("The target terminal is no longer in front"), reason: .targetMoved, disposition: disposition)
        }
        guard let url = trigger.url else {
            throw SlashCommandError(loc("Not switched: could not read the T3 Code window."), reason: .screenUnreadable, disposition: disposition)
        }
        guard let route = T3CodeChat.normalizedRoute(url: url) else {
            throw SlashCommandError(loc("The frontmost T3 Code view is not a chat."), reason: .noAgent, disposition: disposition)
        }
        if let targetRoute, route != targetRoute {
            throw SlashCommandError(loc("The target terminal is no longer in front"), reason: .targetMoved, disposition: disposition)
        }
        switch trigger.focusState {
        case .terminal:
            throw SlashCommandError(loc("Not switched: T3 Code's built-in terminal is not supported. Click the chat composer to switch the chat model, or use Ghostty, Orca, iTerm2, WezTerm or kitty for terminal agents."), reason: .noAgent, disposition: disposition)
        case .unreadable:
            throw SlashCommandError(loc("Not switched: could not read the T3 Code window."), reason: .screenUnreadable, disposition: disposition)
        case .chat:
            break
        }
        if trigger.triggerCount == 0 {
            throw SlashCommandError(loc("The frontmost T3 Code view is not a chat."), reason: .noAgent, disposition: disposition)
        }
        if trigger.triggerCount > 1 {
            throw SlashCommandError(loc("Not switched: T3 Code shows more than one model picker, so the active chat cannot be told apart."), reason: .targetAmbiguous, disposition: disposition)
        }
        guard T3CodeChat.parseTriggerDescription(trigger.description) != nil else {
            throw SlashCommandError(loc("Not switched: T3 Code's model picker is not on a single-model chat."), reason: .noAgent, disposition: disposition)
        }
        guard let enabled = trigger.enabled, let expanded = trigger.expanded else {
            throw SlashCommandError(loc("Not switched: could not read the T3 Code window."), reason: .screenUnreadable, disposition: disposition)
        }
        guard enabled else {
            throw SlashCommandError(loc("Not switched: T3 Code's model picker is currently disabled."), reason: .agentNotReady, disposition: disposition)
        }
        guard !expanded, !trigger.hasOpenDialog else {
            throw SlashCommandError(loc("Not switched: a picker or dialog is already open in T3 Code. Close it first, then press again."), reason: .agentNotReady, disposition: disposition)
        }
        return trigger
    }

    private func requireSameTarget(route: String?, duringSwitch: Bool) throws {
        guard let current = bridge.readTrigger(), !current.scanCut, !current.windowChanged,
              let url = current.url, let currentRoute = T3CodeChat.normalizedRoute(url: url),
              route == nil || currentRoute == route else {
            throw SlashCommandError(loc("The target terminal is no longer in front"),
                                    reason: .targetMoved,
                                    disposition: duringSwitch ? .stoppedMidway : .nothingSent)
        }
    }

    private func openDialog(markOpened: () -> Void) throws {
        guard bridge.pressTrigger() else {
            throw SlashCommandError(loc("Could not open T3 Code's model picker."), reason: .ioFailed)
        }
        markOpened()
        for _ in 0..<50 {
            sleep(20)
            if let dialog = bridge.readDialog(), !dialog.providers.isEmpty || !dialog.rows.isEmpty {
                return
            }
        }
        throw SlashCommandError(loc("T3 Code's model picker did not open."), reason: .agentUIChanged)
    }

    /// Closes ONLY the picker we opened on the pinned window and route — never presses a trigger in another window or chat.
    private func closeDialogIfOpen(route: String?) {
        guard let state = bridge.readTrigger(), !state.scanCut, !state.windowChanged,
              let url = state.url, let currentRoute = T3CodeChat.normalizedRoute(url: url),
              route == nil || currentRoute == route else { return }
        if state.expanded == true {
            _ = bridge.pressTrigger()
        }
        for _ in 0..<25 {
            guard let next = bridge.readTrigger(), !next.scanCut, !next.windowChanged,
                  let nextURL = next.url, let nextRoute = T3CodeChat.normalizedRoute(url: nextURL),
                  route == nil || nextRoute == route else { return }
            if next.expanded == false, !next.hasOpenDialog { return }
            sleep(20)
        }
    }

    private func closeAndVerify(route: String?, modelDisplay: String, effortLabel: String?) throws {
        closeDialogIfOpen(route: route)
        for _ in 0..<20 {
            if let after = bridge.readTrigger(), !after.scanCut, !after.windowChanged,
               let url = after.url, let currentRoute = T3CodeChat.normalizedRoute(url: url),
               route == nil || currentRoute == route,
               after.expanded == false, !after.hasOpenDialog,
               T3CodeChat.triggerReflects(description: after.description, modelDisplay: modelDisplay, effortLabel: effortLabel) {
                return
            }
            sleep(20)
        }
        throw SlashCommandError(loc("T3 Code accepted the chat changes, but the updated model and effort could not be verified."),
                                reason: .ioFailed, disposition: .stoppedMidway)
    }

    /// Resolves the authoritative provider tab inside the open dialog, handling T3 Code's `Favorites` default tab
    /// by inspecting the `AXSelected` row's provider suffix or scanning enabled provider tabs without modifying the thread's model.
    private func resolveAuthoritativeProvider() throws -> (Agent, T3CodeChat.DialogSnapshot) {
        guard var dialog = bridge.readDialog() else {
            throw SlashCommandError(loc("T3 Code's model picker closed unexpectedly."), reason: .agentUIChanged)
        }
        let selectedRows = dialog.rows.filter(\.selected)
        if selectedRows.count > 1 {
            throw SlashCommandError(loc("Not switched: T3 Code's model picker is not on a single-model chat."), reason: .noAgent)
        }

        let activeTabs = dialog.providers.enumerated().filter(\.element.selected)
        guard activeTabs.count == 1, let activeTab = activeTabs.first else {
            throw SlashCommandError(loc("Not switched: could not tell which provider is active in T3 Code."), reason: .targetAmbiguous)
        }

        var authoritativeLabel = activeTab.element.label

        if T3CodeChat.isFavoritesTab(authoritativeLabel) {
            var resolvedTabIndex: Int?
            if selectedRows.count == 1, let rowProvider = selectedRows[0].providerLabel {
                let targetKey = T3CodeChat.normalizedKey(rowProvider)
                let matches = dialog.providers.enumerated().filter {
                    $0.element.enabled && !T3CodeChat.isFavoritesTab($0.element.label)
                        && T3CodeChat.normalizedKey($0.element.label) == targetKey
                }
                if matches.count == 1 { resolvedTabIndex = matches[0].offset }
            }
            if let tabIndex = resolvedTabIndex {
                let targetLabel = dialog.providers[tabIndex].label
                dialog = try selectProviderTab(index: tabIndex, expectedLabel: targetLabel)
                authoritativeLabel = targetLabel
            } else {
                // Active model is not in Favorites: probe enabled provider tabs (UI-only tab switch) to locate the active row.
                var found: (label: String, snapshot: T3CodeChat.DialogSnapshot)?
                for (index, tab) in dialog.providers.enumerated() where tab.enabled && !T3CodeChat.isFavoritesTab(tab.label) {
                    let candidate = try selectProviderTab(index: index, expectedLabel: tab.label)
                    let activeInTab = candidate.rows.filter(\.selected)
                    if activeInTab.count == 1 {
                        found = (tab.label, candidate)
                        break
                    }
                }
                guard let found else {
                    throw SlashCommandError(loc("Not switched: could not tell which provider is active in T3 Code."), reason: .targetAmbiguous)
                }
                authoritativeLabel = found.label
                dialog = found.snapshot
            }
        }

        guard let agent = T3CodeChat.agent(forProviderLabel: authoritativeLabel) else {
            throw SlashCommandError(loc("Not switched: Slash Command does not support this provider in T3 Code."), reason: .noAgent)
        }
        return (agent, dialog)
    }

    private func selectProviderTab(index: Int, expectedLabel: String) throws -> T3CodeChat.DialogSnapshot {
        guard bridge.pressProvider(index: index) else {
            throw SlashCommandError(loc("Could not switch provider tab in T3 Code's model picker."), reason: .ioFailed)
        }
        let wantedKey = T3CodeChat.normalizedKey(expectedLabel)
        for _ in 0..<30 {
            sleep(20)
            if let updated = bridge.readDialog(),
               let selected = updated.providers.first(where: \.selected),
               T3CodeChat.normalizedKey(selected.label) == wantedKey {
                return updated
            }
        }
        throw SlashCommandError(loc("Could not confirm the provider tab in T3 Code's model picker."), reason: .agentUIChanged)
    }

    private func findModelRow(wanted: String, agent: Agent, dialog: T3CodeChat.DialogSnapshot) throws -> (Int, T3CodeChat.DialogSnapshot) {
        switch T3CodeChat.matchModel(wanted, in: dialog.rows, agent: agent) {
        case .found(let index):
            return (index, dialog)
        case .ambiguous:
            throw SlashCommandError(loc("Not switched: this T3 Code chat has more than one model matching %@.", wanted), reason: .presetInvalid)
        case .missing:
            guard let showMoreIndex = dialog.rows.firstIndex(where: \.isShowMore) else {
                throw SlashCommandError(loc("Not switched: this T3 Code chat does not offer the model %@.", wanted), reason: .presetInvalid)
            }
            guard bridge.pressRow(index: showMoreIndex) else {
                throw SlashCommandError(loc("Not switched: this T3 Code chat does not offer the model %@.", wanted), reason: .presetInvalid)
            }
            var expanded = dialog
            for _ in 0..<25 {
                sleep(20)
                if let updated = bridge.readDialog(),
                   updated.rows.count != dialog.rows.count || !updated.rows.contains(where: \.isShowMore) {
                    expanded = updated
                    break
                }
            }
            switch T3CodeChat.matchModel(wanted, in: expanded.rows, agent: agent) {
            case .found(let index):
                return (index, expanded)
            case .ambiguous:
                throw SlashCommandError(loc("Not switched: this T3 Code chat has more than one model matching %@.", wanted), reason: .presetInvalid)
            case .missing:
                throw SlashCommandError(loc("Not switched: this T3 Code chat does not offer the model %@.", wanted), reason: .presetInvalid)
            }
        }
    }
}
