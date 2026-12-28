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
        /// Visible label text inside the trigger button (`<span data-chat-provider-model-picker-label>`).
        /// In compare drafts this holds comma-separated models (`"Model A, Model B"` or `"Model A, Model B, 1 more"`).
        public let visibleLabel: String?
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

        public init(description: String, visibleLabel: String? = nil, expanded: Bool?, enabled: Bool?, url: String?,
                    focusState: FocusState, triggerCount: Int, hasOpenDialog: Bool,
                    scanCut: Bool = false, windowChanged: Bool = false) {
            self.description = description
            self.visibleLabel = visibleLabel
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
        /// Provider instance name rendered after the comma (`", OpenCode"`, `", Claude"`, `", Codex"`).
        public let providerLabel: String?
        /// Optional backend / sub-provider badge rendered after the provider name (e.g. `"DeepSeek"` or `"OpenRouter"` under OpenCode).
        public let backendLabel: String?
        public let selected: Bool
        public let isShowMore: Bool
        public let unavailable: Bool

        public init(rawValue: String, displayName: String, providerLabel: String?,
                    backendLabel: String? = nil, selected: Bool, isShowMore: Bool, unavailable: Bool = false) {
            self.rawValue = rawValue
            self.displayName = displayName
            self.providerLabel = providerLabel
            self.backendLabel = backendLabel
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

    // MARK: - T3 Code 0.1.15 Localized Labels (all 11 shipped locales: de, en, es, fr, ja, ko, pl, pt-BR, ru, sv, zh)

    private static let chooseModelsLabels: Set<String> = [
        "choose models", "choisir des modèles", "elegir modelos", "escolher modelos",
        "modelle wählen", "välj modeller", "wybierz modele", "выберите модели",
        "モデルを選択", "选择模型", "모델 선택",
    ]

    private static let favoritesLabels: Set<String> = [
        "favorites", "favoris", "favoriten", "favoriter", "favoritos", "ulubione",
        "избранное", "お気に入り", "收藏", "즐겨찾기",
    ]

    private static let showMoreLabels: Set<String> = [
        "show more", "afficher plus", "mehr anzeigen", "mostrar mais", "mostrar más",
        "pokaż więcej", "visa fler", "visa mer", "показать больше", "показать ещё",
        "さらに表示", "显示更多", "더 보기",
    ]

    private static let showLessLabels: Set<String> = [
        "show less", "show fewer", "afficher moins", "mostrar menos", "pokaż mniej",
        "visa färre", "visa mindre", "weniger anzeigen", "показать меньше", "свернуть",
        "收起", "表示を減らす", "간략히 보기",
    ]

    private static let effortGroupLabels: Set<String> = [
        "reasoning", "reasoning effort", "effort", "thinking", "thought level",
        // de
        "denken", "denkaufwand", "aufwand", "denkmodus",
        // es
        "razonamiento", "esfuerzo de razonamiento", "esfuerzo",
        // fr
        "raisonnement", "effort de raisonnement", "réflexion",
        // ja
        "推論", "推論レベル", "思考",
        // ko
        "추론", "추론 수준", "사고",
        // pl
        "rozumowanie", "wysiłek rozumowania", "wysiłek", "myślenie",
        // pt-BR
        "raciocínio", "esforço de raciocínio", "esforço",
        // ru
        "рассуждение", "усилие рассуждения", "усилие",
        // sv
        "resonemang", "resonemangsnivå", "ansträngning", "tänkande",
        // zh
        "推理", "推理强度", "思考",
    ]

    private static let defaultBadgeSuffixes: [String] = [
        "Default", "Domyślne", "Domyślny", "Padrão", "Par défaut",
        "Predeterminada", "Predeterminado", "Standard", "По умолчанию",
        "デフォルト", "默认", "기본값", "기본",
    ]

    private static let unavailableBadgeSuffixes: [String] = [
        "Unavailable", "Indisponible", "Indisponível", "Inte tillgänglig", "Inte tillgängligt",
        "Nicht verfügbar", "Niedostępne", "Niedostępny", "No disponible",
        "Недоступен", "Недоступна", "Недоступно", "不可用", "利用不可", "사용할 수 없음", "이용 불가",
    ]

    private static let newBadgeSuffixes: [String] = [
        "New", "Neu", "Nouveau", "Novo", "Nowy", "Nuevo", "Ny", "Новая", "新", "新規", "신규",
    ]

    private static let canonicalEffortAliases: [String: String] = {
        var map: [String: String] = [:]
        func register(_ canonical: String, _ labels: [String]) {
            for label in labels {
                map[normalizedKey(label)] = canonical
            }
        }
        register("none", ["None", "Aucun", "Aucune", "Brak", "Inga", "Ingen", "Keine", "Keins", "Nadie", "Nenhum", "Nenhuma", "Niemand", "Ninguna", "Ninguno", "Ninguém", "Personne", "Нет", "Ничего", "なし", "无", "없음"])
        register("off", ["Off", "Aus", "Av", "Desactivado", "Desativadas", "Desativado", "Desligado", "Désactivé", "Wył.", "Wyłączona", "Wyłączone", "Wyłączony", "Éteint", "Выкл.", "オフ", "关闭", "꺼짐", "끔"])
        register("minimal", ["Minimal", "Minimalny", "Mínimo", "Минимальный", "最低", "最小", "최소"])
        register("low", ["Low", "Baixo", "Bajo", "Faible", "Låg", "Niedrig", "Niski", "Низкий", "低", "낮음"])
        register("medium", ["Medium", "Medel", "Medio", "Mittel", "Moyen", "Médio", "Średni", "Средний", "中", "보통"])
        register("high", ["High", "Alto", "Hoch", "Hög", "Wysoki", "Élevé", "Высокий", "高", "높음"])
        register("xhigh", ["Extra High", "xhigh", "xh", "extrahigh", "Bardzo wysoki", "Extra hög", "Muito alto", "Muy alto", "Sehr hoch", "Très élevé", "Очень высокий", "极高", "超高", "매우 높음"])
        register("max", ["Max", "Max.", "Maks", "Maks.", "Máx.", "Máximo", "Макс.", "Максимальный", "最大", "최대"])
        register("ultra", ["Ultra"])
        return map
    }()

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
    /// Rejects empty labels, localized `"Choose models"` labels, and multi-model compare triggers (whose visible label joins models with `", "`).
    public static func parseTriggerDescription(_ description: String, visibleLabel: String? = nil) -> TriggerInfo? {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if chooseModelsLabels.contains(trimmed.lowercased()) { return nil }
        if let visible = visibleLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !visible.isEmpty {
            if chooseModelsLabels.contains(visible.lowercased()) { return nil }
            // In compare mode (`ProviderModelPicker.tsx:261-283`), `multipleLabel` joins 2+ model names with `", "`.
            if visible.contains(", ") { return nil }
        }
        if let comma = trimmed.range(of: ", ") {
            let model = trimmed[..<comma.lowerBound].trimmingCharacters(in: .whitespaces)
            let detail = trimmed[comma.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !model.isEmpty else { return nil }
            // A compare draft with 3+ models has multiple `", "` separators in `allModelNames`.
            if detail.contains(", ") { return nil }
            // When visibleLabel is absent, guard against a 2-model compare description (`"GPT-6-Astra, Claude Opus 5.5"`):
            // a single-model trigger detail is an effort level, tier (`High · Fast`), or shortcut, not a second model name.
            if visibleLabel == nil, !detail.isEmpty, !looksLikeTriggerDetail(detail) { return nil }
            return TriggerInfo(modelDisplay: model, detail: detail.isEmpty ? nil : detail)
        }
        return TriggerInfo(modelDisplay: trimmed, detail: nil)
    }

    private static let speedBadgeSuffixes = [
        "Ultrafast", "Fast", "Standard", "Flex", "Priority",
        "빠름", "高速", "快速", "Schnell", "Rápido", "Rapide", "Szybki", "Быстро", "Snabb",
    ]

    /// Strips a trailing T3 Code service-tier/speed badge from an effort token (`"High Fast"` → `"High"`, `modelTraits.ts:189`).
    private static func stripTrailingSpeedBadge(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in speedBadgeSuffixes {
            if let range = trimmed.range(of: " " + suffix, options: [.caseInsensitive, .anchored, .backwards]) {
                let head = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !head.isEmpty { return head }
            }
        }
        return trimmed
    }

    private static func looksLikeTriggerDetail(_ detail: String) -> Bool {
        if detail.contains("·") || detail.contains("⌘") || detail.contains("Ctrl+") || detail.contains("Alt+") || detail.contains("Shift+") {
            return true
        }
        let cleaned = cleanEffortLabel(detail)
        if canonicalEffortAliases[normalizedKey(cleaned)] != nil { return true }
        let withoutSpeed = stripTrailingSpeedBadge(cleaned)
        if withoutSpeed != cleaned, canonicalEffortAliases[normalizedKey(withoutSpeed)] != nil { return true }
        let lower = detail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return speedBadgeSuffixes.contains { $0.lowercased() == lower } || lower == "default"
    }

    public static func isFavoritesTab(_ label: String) -> Bool {
        favoritesLabels.contains(label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Maps a T3 Code `Providers` toolbar tab name or row provider label to a Slash Command agent.
    /// Supports both standard names (`"Claude"`, `"Codex"`, `"Grok Build"`, `"Antigravity"`, `"OpenCode"`)
    /// and user-named instances whose display name starts with that provider name (e.g. `"Codex Work"`).
    /// Returns `nil` for Favorites and unsupported providers (such as `"Pi"`, `"Muse"`, `"Kiro"`).
    public static func agent(forProviderLabel label: String) -> Agent? {
        let normalized = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, !favoritesLabels.contains(normalized) else { return nil }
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

    /// Parses one model row's `AXValue` inside T3 Code's `AXList`.
    /// Real T3 Code markup (`ModelListRow.tsx:79-120`) renders:
    /// `"{displayName} , {providerDisplayName} [{subProvider}] [New] [Unavailable] [{favoriteButtonLabel}] [⌘N]"`.
    /// - `isExpandable`: `true` when the AX row is a collapsed disclosure row (`Show more` in any locale).
    /// - `favoriteButtonLabel`: exact localized label of the child favorite `AXButton`, when read from AX.
    /// - `activeProviderLabel`: the currently selected provider tab's display name (e.g. `"OpenCode"` or `"OpenCode Work"`),
    ///   used to separate `providerLabel` from OpenCode's trailing `backendLabel` (`subProvider`).
    public static func parseModelRow(rawValue: String, selected: Bool,
                                     isExpandable: Bool = false,
                                     isCollapsible: Bool = false,
                                     favoriteButtonLabel: String? = nil,
                                     activeProviderLabel: String? = nil) -> ModelRow {
        var text = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if isExpandable || showMoreLabels.contains(lower) || lower.hasPrefix("show more") {
            return ModelRow(rawValue: rawValue, displayName: text, providerLabel: nil,
                            backendLabel: nil, selected: selected, isShowMore: true)
        }
        if isCollapsible || showLessLabels.contains(lower) || lower.hasPrefix("show less") || lower.hasPrefix("show fewer") {
            return ModelRow(rawValue: rawValue, displayName: "", providerLabel: nil,
                            backendLabel: nil, selected: false, isShowMore: false)
        }

        // Strip trailing shortcut glyphs like `⌘1` or `Ctrl+1`.
        text = text.replacingOccurrences(of: #"\s+(?:⌘|Ctrl\+)\d+\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        // Strip exact localized favorite toggle label captured from the row's child AXButton (works in all locales).
        if let fav = favoriteButtonLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !fav.isEmpty,
           let range = text.range(of: " " + fav, options: [.caseInsensitive, .backwards]) {
            text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }

        // Strip English favorite action markers for text-only fixtures / snapshots.
        for marker in [" Add to favorites", " Remove from favorites", " Favorite", " Unfavorite"] {
            if let range = text.range(of: marker, options: [.caseInsensitive]) {
                text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        // Re-strip trailing shortcut glyphs in case a favorite marker preceded them in synthetic text.
        text = text.replacingOccurrences(of: #"\s+(?:⌘|Ctrl\+)\d+\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        var unavailable = false
        for suffix in unavailableBadgeSuffixes {
            if let range = text.range(of: " " + suffix, options: [.caseInsensitive, .anchored, .backwards]) {
                unavailable = true
                text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        for suffix in newBadgeSuffixes {
            if let range = text.range(of: " " + suffix, options: [.caseInsensitive, .anchored, .backwards]) {
                text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        var displayName = text
        var providerLabel: String?
        var backendLabel: String?
        if let sep = text.range(of: " , ") ?? text.range(of: ", ") {
            displayName = String(text[..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(text[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !right.isEmpty {
                let split = splitProviderAndBackend(right, activeProviderLabel: activeProviderLabel)
                providerLabel = split.provider
                backendLabel = split.backend
            }
        }
        return ModelRow(rawValue: rawValue, displayName: displayName, providerLabel: providerLabel,
                        backendLabel: backendLabel, selected: selected, isShowMore: false, unavailable: unavailable)
    }

    /// Separates T3 Code's `"{providerDisplayName} {subProvider}"` (e.g. `"OpenCode DeepSeek"` or `"OpenCode Work OpenRouter"`)
    /// into `(provider, backend)`.
    private static func splitProviderAndBackend(_ text: String, activeProviderLabel: String?) -> (provider: String?, backend: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil) }

        var prefixes: [String] = []
        if let active = activeProviderLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !active.isEmpty, !isFavoritesTab(active) {
            prefixes.append(active)
        }
        prefixes += ["OpenCode", "Claude Code", "Claude", "Codex", "Grok Build", "Grok", "Antigravity"]

        let lower = trimmed.lowercased()
        for prefix in prefixes {
            let pLower = prefix.lowercased()
            if lower == pLower {
                return (trimmed, nil)
            }
            if lower.hasPrefix(pLower + " ") {
                let provider = String(trimmed.prefix(prefix.count))
                let rest = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty {
                    return (provider, rest)
                }
            }
        }
        return (trimmed, nil)
    }

    static func normalizedKey(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Maps OpenCode `providerID` slugs (normalized) whose display badge in T3 Code differs from the slug itself
    /// (e.g. `opencode/step-5-preview-free` renders with badge `OpenCode Zen`, `google-vertex/...` with `Vertex`).
    private static let openCodeBackendAliases: [String: Set<String>] = [
        "opencode": ["opencode", "opencodezen"],
        "googlevertex": ["googlevertex", "vertex", "vertexai"],
        "amazonbedrock": ["amazonbedrock", "bedrock"],
        "azure": ["azure", "azureopenai"],
        "togetherai": ["togetherai", "together"],
        "fireworksai": ["fireworksai", "fireworks"],
        "zai": ["zai", "zhipuai"],
        "zhipuai": ["zhipuai", "zai"],
        "moonshotai": ["moonshotai", "moonshot"],
    ]

    private static func openCodeBackendMatches(wantedKey: String, label: String) -> Bool {
        let actual = normalizedKey(label)
        if actual == wantedKey { return true }
        if let aliases = openCodeBackendAliases[wantedKey], aliases.contains(actual) { return true }
        return false
    }

    /// Matches a preset's model string against the visible rows of T3 Code's model list.
    /// Handles exact display names (`"Claude Opus 5.5"`), CLI slugs (`"claude-opus-5-5"`, `"gpt-6.2-astra"`, `"grok-4.7"`),
    /// OpenCode `"backend/model"` ids (matched against `row.backendLabel` — the real `subProvider` badge rendered after `", OpenCode"`),
    /// and Claude family aliases (`"opus"`, `"sonnet"`, `"haiku"`, `"fable"`, `"default"`).
    public static func matchModel(_ wanted: String, in rows: [ModelRow], agent: Agent) -> ModelMatch {
        let trimmed = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .missing }
        let candidates = rows.enumerated().filter { !$0.element.isShowMore && !$0.element.displayName.isEmpty && !$0.element.unavailable }
        guard !candidates.isEmpty else { return .missing }

        // OpenCode `backend/model` (or `backend/org/model`) form: exclusively verified by BOTH backend (`subProvider`) and model.
        if agent == .opencode, let slash = trimmed.firstIndex(of: "/") {
            let wantedBackend = normalizedKey(String(trimmed[..<slash]))
            let rest = String(trimmed[trimmed.index(after: slash)...])
            let wantedModelFull = normalizedKey(rest)
            let wantedModelLeaf = rest.lastIndex(of: "/").map { normalizedKey(String(rest[rest.index(after: $0)...])) }
            guard !wantedBackend.isEmpty, !wantedModelFull.isEmpty else { return .missing }
            let qualified = candidates.filter { row in
                let rowKey = normalizedKey(row.element.displayName)
                guard rowKey == wantedModelFull || (wantedModelLeaf != nil && rowKey == wantedModelLeaf) else { return false }
                if let backend = row.element.backendLabel {
                    return openCodeBackendMatches(wantedKey: wantedBackend, label: backend)
                }
                // When T3 Code omits a separate subProvider badge (e.g. built-in OpenCode models or single-backend rows),
                // match against the provider label itself.
                if let prov = row.element.providerLabel {
                    return openCodeBackendMatches(wantedKey: wantedBackend, label: prov)
                }
                return false
            }
            if qualified.count == 1 { return .found(qualified[0].offset) }
            if qualified.count > 1 { return .ambiguous }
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

        // 2b. Antigravity 1.5 ↔ 1.6.4 Gemini label rename compatibility (`Gemini 4 Neon` ↔ `Gemini Neon`, etc.).
        if agent == .antigravity, let alias = AgyScreen.renamedModelAliases[wantedKey] {
            let aliased = candidates.filter { normalizedKey($0.element.displayName) == alias }
            if aliased.count == 1 { return .found(aliased[0].offset) }
            if aliased.count > 1 { return .ambiguous }
        }

        // 2c. OpenCode documented `<model> <provider>` format (docs/presets.md, e.g. `"GLM-5.3-Flash OpenCode Go"`,
        // `"DeepSeek V4.1 OpenRouter"`, `"Big Pickle OpenCode"`), matched against model + backend together so the same
        // saved preset works in both OpenCode TUI and T3 Code Chat UI.
        if agent == .opencode {
            let byModelAndBackend = candidates.filter { row in
                guard let backend = row.element.backendLabel ?? row.element.providerLabel else { return false }
                return normalizedKey(row.element.displayName) + normalizedKey(backend) == wantedKey
            }
            if byModelAndBackend.count == 1 { return .found(byModelAndBackend[0].offset) }
            if byModelAndBackend.count > 1 { return .ambiguous }
        }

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

    /// Whether an `AXRadioGroup`'s label identifies the reasoning/effort selector in T3 Code (`TraitsPicker.tsx`, all 11 locales).
    public static func isEffortRadioGroup(label: String) -> Bool {
        effortGroupLabels.contains(label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Whether a list of radio button titles looks like T3 Code's effort levels (in any of T3 Code's 11 locales) rather than another option such as Service Tier.
    public static func looksLikeEffortOptions(_ options: [EffortOption]) -> Bool {
        let known: Set<String> = ["none", "off", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]
        let hits = options.filter { known.contains(canonicalEffort($0.label)) }.count
        return hits >= 2
    }

    /// Strips T3 Code's localized `"Default"` badge suffix from a radio button title (e.g. `"Medium Default"` → `"Medium"`, `"中 デフォルト"` → `"中"`).
    public static func cleanEffortLabel(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in defaultBadgeSuffixes {
            if let range = text.range(of: " " + suffix, options: [.caseInsensitive, .anchored, .backwards]) {
                text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        return text
    }

    /// Normalizes an effort label (in English or any of T3 Code's 11 shipped locales) to a canonical key (`low`, `medium`, `high`, `xhigh`, `max`, `ultra`, `minimal`, `none`, `off`).
    public static func canonicalEffort(_ raw: String) -> String {
        let key = normalizedKey(cleanEffortLabel(raw))
        return canonicalEffortAliases[key] ?? key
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
    public static func triggerReflects(description: String, visibleLabel: String? = nil,
                                       modelDisplay: String, effortLabel: String?) -> Bool {
        guard let info = parseTriggerDescription(description, visibleLabel: visibleLabel) else { return false }
        let actualModel = normalizedKey(info.modelDisplay)
        let expectedModel = normalizedKey(modelDisplay)
        guard !actualModel.isEmpty, actualModel == expectedModel else {
            return false
        }
        guard let effortLabel, !effortLabel.isEmpty else { return true }
        guard let detail = info.detail else { return false }
        let expectedEffort = canonicalEffort(effortLabel)
        guard !expectedEffort.isEmpty else { return false }
        let parts = detail.components(separatedBy: "·").map { canonicalEffort(stripTrailingSpeedBadge($0)) }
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
        var chosenModelBackend: String?
        var modelWasChanged = false
        var dialogAutoClosedOnModelSelect = false

        func rowMatchesChosen(_ candidate: T3CodeChat.ModelRow) -> Bool {
            guard candidate.selected,
                  T3CodeChat.normalizedKey(candidate.displayName) == T3CodeChat.normalizedKey(chosenModelDisplay) else {
                return false
            }
            if let wantedBackend = chosenModelBackend {
                guard let actualBackend = candidate.backendLabel else { return false }
                guard T3CodeChat.normalizedKey(actualBackend) == T3CodeChat.normalizedKey(wantedBackend) else { return false }
            }
            if let wantedProvider = chosenModelProvider {
                guard let actualProvider = candidate.providerLabel else { return false }
                guard T3CodeChat.normalizedKey(actualProvider) == T3CodeChat.normalizedKey(wantedProvider) else { return false }
            }
            return true
        }

        if changeModel {
            if let (matchedIndex, refreshedDialog) = try findModelRowOrOffscreenCurrent(
                wanted: preset.model, agent: agent, dialog: currentDialog, initialTrigger: initial
            ) {
                currentDialog = refreshedDialog
                let row = currentDialog.rows[matchedIndex]
                chosenModelDisplay = row.displayName
                chosenModelProvider = row.providerLabel
                chosenModelBackend = row.backendLabel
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
                                  chosenModelBackend == nil && chosenModelProvider == nil,
                                  T3CodeChat.triggerReflects(description: closedTrigger.description, visibleLabel: closedTrigger.visibleLabel,
                                                             modelDisplay: chosenModelDisplay, effortLabel: nil) {
                            dialogAutoClosedOnModelSelect = true
                            verifiedInDialog = true
                            break
                        } else if let closedTrigger = bridge.readTrigger(),
                                  closedTrigger.expanded == false,
                                  !closedTrigger.scanCut, !closedTrigger.windowChanged,
                                  chosenModelBackend != nil || chosenModelProvider != nil {
                            // Provider/backend-qualified model on an undocked picker: reopen below to confirm both model and backend.
                            dialogAutoClosedOnModelSelect = true
                            verifiedInDialog = true
                            break
                        }
                    }
                    guard verifiedInDialog else {
                        throw SlashCommandError(loc("Could not confirm the model change in T3 Code."), reason: .ioFailed, disposition: .stoppedMidway)
                    }
                }
            } else if let info = T3CodeChat.parseTriggerDescription(initial.description, visibleLabel: initial.visibleLabel) {
                // Active model is virtualized offscreen and already matches the preset's model; keep it and proceed to effort.
                chosenModelDisplay = info.modelDisplay
            } else {
                throw SlashCommandError(loc("Not switched: this T3 Code chat does not offer the model %@.", preset.model), reason: .presetInvalid)
            }
        } else {
            let selectedRows = currentDialog.rows.filter(\.selected)
            if selectedRows.count == 1 {
                chosenModelDisplay = selectedRows[0].displayName
                chosenModelProvider = selectedRows[0].providerLabel
                chosenModelBackend = selectedRows[0].backendLabel
            } else if let info = T3CodeChat.parseTriggerDescription(initial.description, visibleLabel: initial.visibleLabel) {
                chosenModelDisplay = info.modelDisplay
            } else {
                throw SlashCommandError(loc("Not switched: the current model of this T3 Code chat is unknown."), reason: .agentNotReady)
            }
        }

        let wantEffort = !preset.effort.trimmingCharacters(in: .whitespaces).isEmpty
        var chosenEffortLabel: String?

        if wantEffort || (dialogAutoClosedOnModelSelect && (chosenModelBackend != nil || chosenModelProvider != nil)) {
            if dialogAutoClosedOnModelSelect {
                closeDialogIfOpen(route: activeRoute)
                let reopenedTrigger = try requireReadyTrigger(expectedRoute: activeRoute, duringSwitch: true)
                let reopenedAgent: Agent
                let fresh: T3CodeChat.DialogSnapshot
                do {
                    try openDialog(markOpened: { openedPicker = true })
                    (reopenedAgent, fresh) = try resolveAuthoritativeProvider()
                } catch var error as SlashCommandError {
                    error.disposition = .stoppedMidway
                    throw error
                }
                let matches = fresh.rows.filter(rowMatchesChosen)
                let confirmedByTrigger = matches.isEmpty
                    && chosenModelBackend == nil && chosenModelProvider == nil
                    && T3CodeChat.triggerReflects(description: reopenedTrigger.description, visibleLabel: reopenedTrigger.visibleLabel,
                                                  modelDisplay: chosenModelDisplay, effortLabel: nil)
                guard reopenedAgent == agent, matches.count == 1 || confirmedByTrigger else {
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
            ?? T3CodeChat.parseTriggerDescription(initial.description, visibleLabel: initial.visibleLabel)?.modelDisplay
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
        guard T3CodeChat.parseTriggerDescription(trigger.description, visibleLabel: trigger.visibleLabel) != nil else {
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
               T3CodeChat.triggerReflects(description: after.description, visibleLabel: after.visibleLabel,
                                          modelDisplay: modelDisplay, effortLabel: effortLabel) {
                return
            }
            sleep(20)
        }
        throw SlashCommandError(loc("T3 Code accepted the chat changes, but the updated model and effort could not be verified."),
                                reason: .ioFailed, disposition: .stoppedMidway)
    }

    /// Resolves the authoritative provider tab inside the open dialog, verifying single-model mode across ALL enabled provider tabs
    /// (catching compare drafts whose 2+ selected models sit on different provider tabs!) and handling localized Favorites tabs.
    private func resolveAuthoritativeProvider() throws -> (Agent, T3CodeChat.DialogSnapshot) {
        guard let initialDialog = bridge.readDialog() else {
            throw SlashCommandError(loc("T3 Code's model picker closed unexpectedly."), reason: .agentUIChanged)
        }
        if initialDialog.rows.filter(\.selected).count > 1 {
            throw SlashCommandError(loc("Not switched: T3 Code's model picker is not on a single-model chat."), reason: .noAgent)
        }

        let activeTabs = initialDialog.providers.enumerated().filter(\.element.selected)
        guard activeTabs.count == 1, let initialActive = activeTabs.first else {
            throw SlashCommandError(loc("Not switched: could not tell which provider is active in T3 Code."), reason: .targetAmbiguous)
        }

        // Identify all enabled non-Favorites tabs. When tab 0 has a localized Favorites label not in our table,
        // it is still excluded if real provider tabs at index >= 1 hold the active selection.
        let nonFavoriteIndices = initialDialog.providers.enumerated().compactMap { index, tab -> Int? in
            guard tab.enabled else { return nil }
            if T3CodeChat.isFavoritesTab(tab.label) { return nil }
            return index
        }

        // Fast path: locked/started thread where only 1 real provider tab is enabled (compare mode is impossible).
        if nonFavoriteIndices.count == 1, let onlyIndex = nonFavoriteIndices.first {
            let targetLabel = initialDialog.providers[onlyIndex].label
            let dialog: T3CodeChat.DialogSnapshot
            if initialActive.offset == onlyIndex {
                dialog = initialDialog
            } else {
                dialog = try selectProviderTab(index: onlyIndex, expectedLabel: targetLabel)
            }
            if dialog.rows.filter(\.selected).count > 1 {
                throw SlashCommandError(loc("Not switched: T3 Code's model picker is not on a single-model chat."), reason: .noAgent)
            }
            guard let agent = T3CodeChat.agent(forProviderLabel: targetLabel) else {
                throw SlashCommandError(loc("Not switched: Slash Command does not support this provider in T3 Code."), reason: .noAgent)
            }
            return (agent, dialog)
        }

        // Unlocked draft (2+ enabled provider tabs): inspect every enabled non-Favorites tab (UI-only tab switches,
        // never mutating the draft) to guarantee single-model mode before acting.
        // If tab 0 was an unrecognized localized Favorites tab (index 0, unknown provider) and tabs >= 1 hold a selection,
        // ignore tab 0's duplicate virtual selection so localized Favorites never false-triggers compare refusal.
        let tab0MightBeUnknownFavorites = initialDialog.providers.indices.contains(0)
            && !T3CodeChat.isFavoritesTab(initialDialog.providers[0].label)
            && T3CodeChat.agent(forProviderLabel: initialDialog.providers[0].label) == nil
        let initialIsRealProviderTab = nonFavoriteIndices.contains(initialActive.offset)
            && !(initialActive.offset == 0 && tab0MightBeUnknownFavorites)
            && T3CodeChat.agent(forProviderLabel: initialActive.element.label) != nil

        var selectedPerTab: [(index: Int, label: String, count: Int, snapshot: T3CodeChat.DialogSnapshot)] = []
        var currentIndex = initialActive.offset
        var currentSnapshot = initialDialog

        for index in nonFavoriteIndices {
            let label = initialDialog.providers[index].label
            let snapshot: T3CodeChat.DialogSnapshot
            if index == currentIndex {
                snapshot = currentSnapshot
            } else {
                snapshot = try selectProviderTab(index: index, expectedLabel: label)
                currentIndex = index
                currentSnapshot = snapshot
            }
            let count = snapshot.rows.filter(\.selected).count
            if count > 0 {
                selectedPerTab.append((index, label, count, snapshot))
            }
        }

        // Filter out an unknown-locale Favorites tab at index 0 if a real provider tab at index >= 1 owns the selection.
        let realSelections: [(index: Int, label: String, count: Int, snapshot: T3CodeChat.DialogSnapshot)]
        if tab0MightBeUnknownFavorites, selectedPerTab.contains(where: { $0.index > 0 }) {
            realSelections = selectedPerTab.filter { $0.index > 0 }
        } else {
            realSelections = selectedPerTab
        }

        let totalSelected = realSelections.reduce(0) { $0 + $1.count }
        if totalSelected > 1 {
            throw SlashCommandError(loc("Not switched: T3 Code's model picker is not on a single-model chat."), reason: .noAgent)
        }

        let ownerIndex: Int
        let ownerLabel: String
        if realSelections.count == 1, let owner = realSelections.first {
            // If the picker opened directly on a real non-Favorites provider tab (whose selected model may be
            // virtualized offscreen), a mounted selection on a *different* real provider tab indicates a cross-tab compare draft.
            if initialIsRealProviderTab && owner.index != initialActive.offset {
                throw SlashCommandError(loc("Not switched: T3 Code's model picker is not on a single-model chat."), reason: .noAgent)
            }
            ownerIndex = owner.index
            ownerLabel = owner.label
        } else if realSelections.isEmpty, initialIsRealProviderTab {
            // T3 Code virtualizes long model lists and switching provider tabs does not scroll to the selected model.
            // Because `requireReadyTrigger` already ruled out a compare trigger and no other provider tab holds a
            // selected row, the real provider tab that T3 Code opened on owns this single-model draft.
            ownerIndex = initialActive.offset
            ownerLabel = initialActive.element.label
        } else {
            throw SlashCommandError(loc("Not switched: could not tell which provider is active in T3 Code."), reason: .targetAmbiguous)
        }

        guard let agent = T3CodeChat.agent(forProviderLabel: ownerLabel) else {
            throw SlashCommandError(loc("Not switched: Slash Command does not support this provider in T3 Code."), reason: .noAgent)
        }

        let finalDialog: T3CodeChat.DialogSnapshot
        if currentIndex == ownerIndex {
            finalDialog = currentSnapshot
        } else {
            finalDialog = try selectProviderTab(index: ownerIndex, expectedLabel: ownerLabel)
        }
        return (agent, finalDialog)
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

    /// Finds `wanted` in `dialog.rows` (expanding `Show more` if needed).
    /// Returns `nil` only when no row is rendered for `wanted` AND the active model is virtualized offscreen
    /// (no mounted selected row in the current tab) AND the composer trigger already reflects `wanted`.
    private func findModelRowOrOffscreenCurrent(wanted: String, agent: Agent,
                                                dialog: T3CodeChat.DialogSnapshot,
                                                initialTrigger: T3CodeChat.TriggerSnapshot) throws -> (Int, T3CodeChat.DialogSnapshot)? {
        do {
            return try findModelRow(wanted: wanted, agent: agent, dialog: dialog)
        } catch let error as SlashCommandError where error.reason == .presetInvalid {
            let trimmed = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasBackendQualifier = agent == .opencode && trimmed.contains("/")
            if !hasBackendQualifier,
               dialog.rows.filter(\.selected).isEmpty,
               let info = T3CodeChat.parseTriggerDescription(initialTrigger.description, visibleLabel: initialTrigger.visibleLabel),
               T3CodeChat.normalizedKey(info.modelDisplay) == T3CodeChat.normalizedKey(trimmed) {
                return nil
            }
            throw error
        }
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
