import Foundation

public enum Agent: String, Codable, CaseIterable, Sendable {
    case claude
    case codex
    case grok
    case antigravity
    case opencode

    /// Name of the installed executable (used when calling `--version`).
    public var executable: String {
        switch self {
        case .antigravity: return "agy"
        default: return rawValue
        }
    }

    /// Name shown to people (a product name, so not translated). The file's keys and the command line use `rawValue`.
    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .grok: return "Grok"
        case .antigravity: return "Antigravity"
        case .opencode: return "OpenCode"
        }
    }

    /// An agent driven by a dedicated driver that watches the screen, rather than by a list of steps (`Step`).
    public var usesDriver: Bool { self != .claude && self != .codex }
}

/// A JSON value this version does not know. It is read from a key a later version wrote in the preset file and held so it can be handed back on save
/// (previously, saving from the settings window dropped unknown keys).
public enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    /// An unsigned integer that does not fit in `Int64` (a `UInt64` value) — reading it as a floating-point number would change the value (PR #28 review).
    case unsigned(UInt64)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(Int64.self) { self = .integer(value) }
        else if let value = try? c.decode(UInt64.self) { self = .unsigned(value) }
        else if let value = try? c.decode(Double.self) { self = .number(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .integer(let value): try c.encode(value)
        case .unsigned(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }
}

/// A JSON key whose name is decided at run time.
struct DynamicKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init(_ name: String) { self.stringValue = name }
    init?(intValue: Int) { nil }

    /// The values of the keys at that position that are not in `known`.
    static func unknown(in decoder: Decoder, known: Set<String>) throws -> [String: JSONValue] {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        var extra: [String: JSONValue] = [:]
        for key in c.allKeys where !known.contains(key.stringValue) {
            extra[key.stringValue] = try c.decode(JSONValue.self, forKey: key)
        }
        return extra
    }

    static func write(_ extra: [String: JSONValue], to encoder: Encoder, known: Set<String>) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        for (name, value) in extra where !known.contains(name) { try c.encode(value, forKey: DynamicKey(name)) }
    }
}

public struct AgentPreset: Codable, Equatable, Sendable {
    public var model: String
    public var effort: String
    /// Keys this version does not know (written back exactly as read).
    public var extra: [String: JSONValue] = [:]

    public init(model: String, effort: String) {
        self.model = model
        self.effort = effort
    }

    private static let known: Set<String> = ["model", "effort"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        model = try c.decode(String.self, forKey: DynamicKey("model"))
        effort = try c.decode(String.self, forKey: DynamicKey("effort"))
        extra = try DynamicKey.unknown(in: decoder, known: AgentPreset.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encode(model, forKey: DynamicKey("model"))
        try c.encode(effort, forKey: DynamicKey("effort"))
        try DynamicKey.write(extra, to: encoder, known: AgentPreset.known)
    }
}

public struct Slot: Codable, Equatable, Sendable {
    /// A name used only when you want to attach one. When empty, the entry is called by its model and effort.
    public var name: String
    /// Optional per-preset shortcut overriding the default `modifiers + slot number`.
    public var shortcut: Hotkey?
    /// Raw JSON value kept verbatim when a file's `shortcut` could not be used by this version (e.g. a future key or malformed object), so saving unrelated settings does not drop it.
    public var preservedShortcut: JSONValue? = nil
    /// Per-agent settings. An agent that is absent does nothing for that number.
    public var presets: [Agent: AgentPreset]
    /// Keys this version does not know (agents of a later version, etc. — written back exactly as read).
    public var extra: [String: JSONValue] = [:]

    public var claude: AgentPreset? {
        get { presets[.claude] }
        set { presets[.claude] = newValue }
    }
    public var codex: AgentPreset? {
        get { presets[.codex] }
        set { presets[.codex] = newValue }
    }
    public var grok: AgentPreset? {
        get { presets[.grok] }
        set { presets[.grok] = newValue }
    }
    public var antigravity: AgentPreset? {
        get { presets[.antigravity] }
        set { presets[.antigravity] = newValue }
    }
    public var opencode: AgentPreset? {
        get { presets[.opencode] }
        set { presets[.opencode] = newValue }
    }

    public init(name: String = "", shortcut: Hotkey? = nil, claude: AgentPreset? = nil, codex: AgentPreset? = nil, grok: AgentPreset? = nil, antigravity: AgentPreset? = nil, opencode: AgentPreset? = nil) {
        self.name = name
        self.shortcut = shortcut
        self.presets = [:]
        self.claude = claude
        self.codex = codex
        self.grok = grok
        self.antigravity = antigravity
        self.opencode = opencode
    }

    /// The keys in the file are `name`, `shortcut` and the agent names (`claude`, `codex`, `grok` …). Unknown keys are not written but are held and written back as they were
    /// (so reading a file written by a later version and saving keeps that version's values).
    private static let known = Set(["name", "shortcut"] + Agent.allCases.map(\.rawValue))

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        name = try c.decodeIfPresent(String.self, forKey: DynamicKey("name")) ?? ""
        if let raw = try c.decodeIfPresent(JSONValue.self, forKey: DynamicKey("shortcut")), raw != .null {
            if let parsed = Hotkey.parse(from: raw) {
                shortcut = parsed
                // Keep raw alongside parsed until SlashCommandConfig validates usability against top-level modifiers.
                preservedShortcut = raw
            } else {
                shortcut = nil
                preservedShortcut = raw
            }
        } else {
            shortcut = nil
            preservedShortcut = nil
        }
        presets = [:]
        for agent in Agent.allCases {
            if let preset = try c.decodeIfPresent(AgentPreset.self, forKey: DynamicKey(agent.rawValue)) {
                presets[agent] = preset
            }
        }
        extra = try DynamicKey.unknown(in: decoder, known: Slot.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        if !name.isEmpty { try c.encode(name, forKey: DynamicKey("name")) }
        if let shortcut {
            try c.encode(shortcut, forKey: DynamicKey("shortcut"))
        } else if let preservedShortcut {
            try c.encode(preservedShortcut, forKey: DynamicKey("shortcut"))
        }
        for agent in Agent.allCases {
            try c.encodeIfPresent(presets[agent], forKey: DynamicKey(agent.rawValue))
        }
        try DynamicKey.write(extra, to: encoder, known: Slot.known)
    }

    public func preset(for agent: Agent) -> AgentPreset? { presets[agent] }

    /// Agents that have settings (in a fixed order).
    public var agents: [Agent] { Agent.allCases.filter { presets[$0] != nil } }

    /// A short one-liner: lists only up to `limit` agents and shows the rest as a count — `Claude Code opus · high, Codex gpt-6-astra · high +4`.
    public func summary(limit: Int = 2) -> String {
        let listed = agents.prefix(limit).compactMap { agent in presets[agent].map { "\(agent.displayName) \($0.model) · \($0.effort)" } }
        guard !listed.isEmpty else { return loc("No agents set") }
        let more = agents.count - listed.count
        return listed.joined(separator: ", ") + (more > 0 ? " +\(more)" : "")
    }

    /// The one-liner to show in the menu. If the front session's agent is known, it shows only "what pressing it now will do" (`opus · high`).
    /// nil if that agent has no setting — that number does nothing right now. If the agent is unknown, the name or a short summary.
    public func menuTitle(for agent: Agent?) -> String? {
        guard let agent else { return name.isEmpty ? summary() : name }
        guard let preset = presets[agent] else { return nil }
        let value = "\(preset.model) · \(preset.effort)"
        return name.isEmpty ? value : "\(name) — \(value)"
    }

    /// Compact menu title for the status bar menu so inactive presets do not stretch menu width.
    /// When the front agent is known, matches `menuTitle(for:)`. When unknown, uses `name` or up to two model names (`opus · gpt-6.2-astra +3`).
    public func compactMenuTitle(for agent: Agent?) -> String? {
        if let agent { return menuTitle(for: agent) }
        if !name.isEmpty { return name }
        let agents = Agent.allCases.filter { presets[$0] != nil }
        let models = agents.prefix(2).compactMap { presets[$0]?.model }
        guard !models.isEmpty else { return loc("No agents set") }
        let more = agents.count - models.count
        return models.joined(separator: " · ") + (more > 0 ? " +\(more)" : "")
    }

    /// The one-liner to show in the list: `claude opus · high  /  codex gpt-6-astra · high`, with the name appended if there is one.
    public var listing: String {
        let parts = Agent.allCases.compactMap { agent in presets[agent].map { "\(agent.rawValue) \($0.model) · \($0.effort)" } }
        let body = parts.isEmpty ? loc("(no agents set)") : parts.joined(separator: "  /  ")
        return name.isEmpty ? body : "\(body)   — \(name)"
    }
}

public struct SlashCommandConfig: Codable, Equatable, Sendable {
    public var version: Int
    /// After a switch, restores the "new session default" to its value before the switch (claude's /model and /effort also save the default).
    public var keepDefaults: Bool
    /// When you change the model or effort in a conversation that has just answered, claude shows a confirmation dialog ("Switch model?" and "Change effort level?"
    /// — a notice that the conversation history will be reread). When true (default), that dialog is accepted with Enter only if it asks about "the value we chose" and the cursor is on Yes
    /// — pressing the hotkey is already that answer (decided 2026-10-06). When false, the dialog is left as is and the user chooses.
    public var acceptSwitchPrompt: Bool
    /// Show the notice after a switch that worked. Off by default (decided 2026-11-28): the agent's own screen already shows the new model.
    /// Refusals, failures, warnings, "Press Enter to confirm" and "nothing to change" are shown either way.
    public var successNotice: Bool
    /// The modifier keys plus `=` (up) and `-` (down) change only the effort by one step and leave the model alone.
    public var effortKeys: Bool
    /// Optional custom shortcut for raising effort (defaults to `modifiers` + `=`).
    public var effortUpShortcut: Hotkey?
    /// Raw JSON value preserved when `effortUpShortcut` was unsupported or malformed, so unrelated saves do not drop it.
    public var preservedEffortUpShortcut: JSONValue? = nil
    /// Optional custom shortcut for lowering effort (defaults to `modifiers` + `-`).
    public var effortDownShortcut: Hotkey?
    /// Raw JSON value preserved when `effortDownShortcut` was unsupported or malformed, so unrelated saves do not drop it.
    public var preservedEffortDownShortcut: JSONValue? = nil
    /// The modifier keys pressed together with the number keys. From `shift`, `option`, `control`, `command`.
    public var modifiers: [String]
    /// Names in the file that are not modifier keys, dropped when decoding. Not written to the file.
    public private(set) var ignoredModifiers: [String] = []
    /// The file's modifiers could not be used (no control, option or command) and were replaced. Not written to the file.
    public private(set) var modifiersWereReplaced = false
    /// Labels of custom shortcuts in the file that were invalid or had unrecognized modifiers. Not written to the file.
    public private(set) var invalidShortcuts: [String] = []
    public var slots: [Slot]
    /// Keys this version does not know (written back exactly as read).
    public var extra: [String: JSONValue] = [:]

    #if os(Windows)
    public static let defaultModifiers = ["option", "shift"]
    #else
    public static let defaultModifiers = ["option", "command"]
    #endif
    public static let knownModifiers = ["control", "option", "shift", "command"]
    public static let effortUpID = 101
    public static let effortDownID = 102

    /// The modifier a name in the file stands for. Besides the four names, the short forms people write by habit
    /// (`ctrl`, `alt`, `opt`, `cmd` — `alt` especially on Windows, where the key is labeled Alt), in any letter case.
    public static func modifierName(_ name: String) -> String? {
        switch name.lowercased() {
        case "control", "ctrl": return "control"
        case "option", "opt", "alt": return "option"
        case "shift": return "shift"
        case "command", "cmd": return "command"
        default: return nil
        }
    }

    public static func normalizeModifiers(_ raw: [String]) -> [String] {
        let named = raw.compactMap(modifierName)
        return knownModifiers.filter(named.contains)
    }

    public static func modifierSymbols(for modifiers: [String]) -> String {
        let symbols = ["control": "⌃", "option": "⌥", "shift": "⇧", "command": "⌘"]
        return knownModifiers.filter(modifiers.contains).compactMap { symbols[$0] }.joined()
    }

    public init(version: Int = 1, keepDefaults: Bool = true, acceptSwitchPrompt: Bool = true, successNotice: Bool = false, effortKeys: Bool = true,
                effortUpShortcut: Hotkey? = nil, effortDownShortcut: Hotkey? = nil,
                modifiers: [String] = SlashCommandConfig.defaultModifiers, slots: [Slot]) {
        self.version = version
        self.keepDefaults = keepDefaults
        self.acceptSwitchPrompt = acceptSwitchPrompt
        self.successNotice = successNotice
        self.effortKeys = effortKeys
        self.effortUpShortcut = effortUpShortcut
        self.effortDownShortcut = effortDownShortcut
        self.modifiers = modifiers
        self.slots = slots
    }

    /// The modifier keys as symbols in the Mac order (⌃⌥⇧⌘).
    public var modifierSymbols: String {
        SlashCommandConfig.modifierSymbols(for: modifiers)
    }

    /// Effective shortcut for preset at `index` (0-based): custom `slot.shortcut` if set, otherwise default `modifiers + (index + 1)`.
    public func effectiveShortcut(forSlot index: Int) -> Hotkey {
        if slots.indices.contains(index), let custom = slots[index].shortcut, custom.isUsable(with: modifiers) {
            return custom.resolved(with: modifiers)
        }
        return Hotkey(key: String(index + 1), modifiers: modifiers)
    }

    public var effectiveEffortUpShortcut: Hotkey {
        if let custom = effortUpShortcut, custom.isUsable(with: modifiers) { return custom.resolved(with: modifiers) }
        return Hotkey(key: "=", modifiers: modifiers)
    }

    public var effectiveEffortDownShortcut: Hotkey {
        if let custom = effortDownShortcut, custom.isUsable(with: modifiers) { return custom.resolved(with: modifiers) }
        return Hotkey(key: "-", modifiers: modifiers)
    }

    /// All active hotkey bindings in registration order: presets `1...slots.count` (up to `maxSlots`), plus effort up/down when `effortKeys` is on.
    public var resolvedBindings: [HotkeyBinding] {
        var result: [HotkeyBinding] = []
        let count = min(slots.count, SlashCommandConfig.maxSlots)
        for index in 0..<count {
            result.append(HotkeyBinding(id: index + 1, hotkey: effectiveShortcut(forSlot: index)))
        }
        if effortKeys {
            result.append(HotkeyBinding(id: SlashCommandConfig.effortUpID, hotkey: effectiveEffortUpShortcut))
            result.append(HotkeyBinding(id: SlashCommandConfig.effortDownID, hotkey: effectiveEffortDownShortcut))
        }
        return result
    }

    /// Effective hotkey for an action id (`1...9`, `101` effortUp, `102` effortDown).
    public func effectiveShortcut(forAction id: Int) -> Hotkey? {
        if id == SlashCommandConfig.effortUpID { return effectiveEffortUpShortcut }
        if id == SlashCommandConfig.effortDownID { return effectiveEffortDownShortcut }
        if (1...SlashCommandConfig.maxSlots).contains(id) { return effectiveShortcut(forSlot: id - 1) }
        return nil
    }

    /// Groups of active actions that resolve to the exact same `(modifiers, key)` shortcut.
    public func duplicateShortcuts() -> [(hotkey: Hotkey, ids: [Int])] {
        var order: [Hotkey] = []
        var grouped: [Hotkey: [Int]] = [:]
        for binding in resolvedBindings {
            let normalized = Hotkey(key: binding.hotkey.key, modifiers: binding.hotkey.modifiers)
            if grouped[normalized] == nil { order.append(normalized) }
            grouped[normalized, default: []].append(binding.id)
        }
        return order.compactMap { key in
            guard let ids = grouped[key], ids.count > 1 else { return nil }
            return (key, ids)
        }
    }

    public var shortcutWarning: String? {
        guard !invalidShortcuts.isEmpty else { return nil }
        return loc("Some custom shortcuts in the presets file were invalid and fell back to the default: %@", invalidShortcuts.joined(separator: ", "))
    }

    public var duplicateShortcutWarning: String? { duplicateShortcutWarning(keyLabel: nil) }

    public func duplicateShortcutWarning(keyLabel: ((HotkeyKey) -> String)?) -> String? {
        let dups = duplicateShortcuts()
        guard !dups.isEmpty else { return nil }
        return loc("Duplicate shortcuts in the presets file: %@", dups.map { $0.hotkey.macDisplay(keyLabel: keyLabel) }.joined(separator: ", "))
    }

    public var modifierWarning: String? { modifierWarning(using: modifierSymbols) }

    /// The warning about the file's modifiers, naming the keys actually used as `used` (Mac symbols here, `Alt+Shift` on Windows).
    public func modifierWarning(using used: String) -> String? {
        if !ignoredModifiers.isEmpty {
            return loc("The modifier keys in the presets file were not recognized (%@), so %@ is used. Use control, option, shift or command.", ignoredModifiers.joined(separator: ", "), used)
        }
        guard modifiersWereReplaced else { return nil }
        return loc("The modifier keys in the presets file cannot be used on their own, so %@ is used. Include control, option or command.", used)
    }

    private static func unknownKeys(in shortcut: Hotkey?, preserved: JSONValue?, prefix: String) -> [String] {
        if let shortcut {
            return shortcut.extra.keys.sorted().map { "\(prefix).\($0)" }
        }
        if case .object(let dict)? = preserved {
            return dict.keys.filter { !Hotkey.known.contains($0) }.sorted().map { "\(prefix).\($0)" }
        }
        return []
    }

    /// Keys in the file that this version does not use, as a path each: `acceptSwitchPromt`, `slots[1].claud`, `slots[1].claude.efort` (slot numbers start at 1).
    /// Top-level keys come first, then each slot in order. They are kept when the file is saved; this only names them so a typo does not pass silently.
    public var unknownKeys: [String] {
        var keys = extra.keys.sorted()
        keys += SlashCommandConfig.unknownKeys(in: effortUpShortcut, preserved: preservedEffortUpShortcut, prefix: "effortUpShortcut")
        keys += SlashCommandConfig.unknownKeys(in: effortDownShortcut, preserved: preservedEffortDownShortcut, prefix: "effortDownShortcut")
        for (index, slot) in slots.enumerated() {
            let prefix = "slots[\(index + 1)]"
            keys += slot.extra.keys.sorted().map { "\(prefix).\($0)" }
            keys += SlashCommandConfig.unknownKeys(in: slot.shortcut, preserved: slot.preservedShortcut, prefix: "\(prefix).shortcut")
            for agent in slot.agents {
                guard let preset = slot.presets[agent] else { continue }
                keys += preset.extra.keys.sorted().map { "\(prefix).\(agent.rawValue).\($0)" }
            }
        }
        return keys
    }

    /// The warning about keys in the file that this version does not use. nil when there are none.
    public var unknownKeyWarning: String? {
        let keys = unknownKeys
        guard !keys.isEmpty else { return nil }
        return loc("This version does not use these keys in the presets file (they are kept): %@", keys.joined(separator: ", "))
    }

    /// What the warning remembers about the file is not part of the settings: a draft built from these values is equal to the loaded file.
    public static func == (a: SlashCommandConfig, b: SlashCommandConfig) -> Bool {
        a.version == b.version && a.keepDefaults == b.keepDefaults && a.acceptSwitchPrompt == b.acceptSwitchPrompt && a.successNotice == b.successNotice
            && a.effortKeys == b.effortKeys && a.effortUpShortcut == b.effortUpShortcut && a.effortDownShortcut == b.effortDownShortcut
            && a.preservedEffortUpShortcut == b.preservedEffortUpShortcut && a.preservedEffortDownShortcut == b.preservedEffortDownShortcut
            && a.modifiers == b.modifiers && a.slots == b.slots && a.extra == b.extra
    }

    private static func sanitizeShortcut(parsed: Hotkey?, raw: JSONValue?, label: String, fallbackModifiers: [String], warnings: inout [String]) -> (shortcut: Hotkey?, preserved: JSONValue?) {
        guard let raw, raw != .null else { return (nil, nil) }
        guard let shortcut = parsed else {
            warnings.append(label)
            return (nil, raw)
        }
        guard shortcut.ignoredModifiers.isEmpty, shortcut.isUsable(with: fallbackModifiers) else {
            warnings.append(label)
            return (nil, raw)
        }
        return (shortcut, nil)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        keepDefaults = try c.decodeIfPresent(Bool.self, forKey: .keepDefaults) ?? true
        acceptSwitchPrompt = try c.decodeIfPresent(Bool.self, forKey: .acceptSwitchPrompt) ?? true
        successNotice = try c.decodeIfPresent(Bool.self, forKey: .successNotice) ?? false
        effortKeys = try c.decodeIfPresent(Bool.self, forKey: .effortKeys) ?? true
        let wanted = try c.decodeIfPresent([String].self, forKey: .modifiers) ?? SlashCommandConfig.defaultModifiers
        let named = wanted.compactMap(SlashCommandConfig.modifierName)
        modifiers = SlashCommandConfig.knownModifiers.filter(named.contains)
        // Grabbing bare digits without a modifier would make it impossible to type digits in the terminal. The same goes for Shift alone (`!`, `@`, `#` could not be typed).
        if !SlashCommandConfig.modifiersAreUsable(modifiers) {
            modifiers = SlashCommandConfig.defaultModifiers
            modifiersWereReplaced = true
        }
        ignoredModifiers = wanted.filter { SlashCommandConfig.modifierName($0) == nil }
        var warnings: [String] = []
        let rawUp = try c.decodeIfPresent(JSONValue.self, forKey: .effortUpShortcut)
        let up = SlashCommandConfig.sanitizeShortcut(
            parsed: rawUp.flatMap(Hotkey.parse(from:)), raw: rawUp,
            label: "effortUpShortcut", fallbackModifiers: modifiers, warnings: &warnings)
        effortUpShortcut = up.shortcut
        preservedEffortUpShortcut = up.preserved
        let rawDown = try c.decodeIfPresent(JSONValue.self, forKey: .effortDownShortcut)
        let down = SlashCommandConfig.sanitizeShortcut(
            parsed: rawDown.flatMap(Hotkey.parse(from:)), raw: rawDown,
            label: "effortDownShortcut", fallbackModifiers: modifiers, warnings: &warnings)
        effortDownShortcut = down.shortcut
        preservedEffortDownShortcut = down.preserved
        var decodedSlots = try c.decode([Slot].self, forKey: .slots)
        for index in decodedSlots.indices {
            let sanitized = SlashCommandConfig.sanitizeShortcut(
                parsed: decodedSlots[index].shortcut, raw: decodedSlots[index].preservedShortcut,
                label: "slots[\(index + 1)]", fallbackModifiers: modifiers, warnings: &warnings)
            decodedSlots[index].shortcut = sanitized.shortcut
            decodedSlots[index].preservedShortcut = sanitized.preserved
        }
        slots = decodedSlots
        invalidShortcuts = warnings
        extra = try DynamicKey.unknown(in: decoder, known: SlashCommandConfig.known)
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case version, keepDefaults, acceptSwitchPrompt, successNotice, effortKeys, effortUpShortcut, effortDownShortcut, modifiers, slots
    }

    private static let known = Set(CodingKeys.allCases.map(\.rawValue))

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(keepDefaults, forKey: .keepDefaults)
        try c.encode(acceptSwitchPrompt, forKey: .acceptSwitchPrompt)
        try c.encode(successNotice, forKey: .successNotice)
        try c.encode(effortKeys, forKey: .effortKeys)
        if let effortUpShortcut {
            try c.encode(effortUpShortcut, forKey: .effortUpShortcut)
        } else if let preservedEffortUpShortcut {
            try c.encode(preservedEffortUpShortcut, forKey: .effortUpShortcut)
        }
        if let effortDownShortcut {
            try c.encode(effortDownShortcut, forKey: .effortDownShortcut)
        } else if let preservedEffortDownShortcut {
            try c.encode(preservedEffortDownShortcut, forKey: .effortDownShortcut)
        }
        try c.encode(modifiers, forKey: .modifiers)
        try c.encode(slots, forKey: .slots)
        try DynamicKey.write(extra, to: encoder, known: SlashCommandConfig.known)
    }

    public static let maxSlots = 9

    /// Whether it is a usable hotkey combination: at least one of Control, Option, Command is required.
    /// Grabbing the number keys without one (no modifier, or Shift only) would make it impossible to type those characters in the terminal.
    public static func modifiersAreUsable(_ modifiers: [String]) -> Bool {
        modifiers.contains { ["control", "option", "command"].contains($0) }
    }

    public static let starter = SlashCommandConfig(slots: [
        Slot(claude: AgentPreset(model: "opus", effort: "high"),
             codex: AgentPreset(model: "gpt-6.3-astra", effort: "high"),
             grok: AgentPreset(model: "grok-4.7", effort: "high"),
             antigravity: AgentPreset(model: "Gemini Neon", effort: "high")),
        Slot(claude: AgentPreset(model: "sonnet", effort: "high"),
             codex: AgentPreset(model: "gpt-6.2-sol", effort: "high"),
             grok: AgentPreset(model: "grok-4.7", effort: "medium"),
             antigravity: AgentPreset(model: "Gemini Carbon", effort: "high")),
        Slot(claude: AgentPreset(model: "fable", effort: "high"),
             codex: nil,
             grok: AgentPreset(model: "grok-4.7", effort: "xhigh"),
             antigravity: AgentPreset(model: "Gemini Neon", effort: "xhigh")),
    ])
}

public struct ConfigStore: Sendable {
    public let url: URL

    public init(url: URL = ConfigStore.defaultURL) {
        self.url = url
    }

    /// By default `~/.config/slashcommand/presets.json`. `SLASHCOMMAND_CONFIG` can point to a different file.
    public static var defaultURL: URL {
        if let override = ProcessInfo.processInfo.environment["SLASHCOMMAND_CONFIG"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/slashcommand/presets.json")
    }

    /// If the file does not exist, creates the starter presets, saves them and returns them.
    public func load() throws -> SlashCommandConfig {
        guard FileManager.default.fileExists(atPath: url.path) else {
            try save(.starter)
            return .starter
        }
        let data = try Data(contentsOf: url)
        do {
            let config = try JSONDecoder().decode(SlashCommandConfig.self, from: data)
            guard config.slots.count <= SlashCommandConfig.maxSlots else {
                throw SlashCommandError(loc("At most %@ presets are allowed (there are %@): %@", SlashCommandConfig.maxSlots, config.slots.count, url.path), reason: .presetInvalid)
            }
            return config
        } catch let error as SlashCommandError {
            throw error
        } catch {
            throw SlashCommandError(loc("Could not read the presets file: %@ — %@", url.path, error.localizedDescription), reason: .presetInvalid)
        }
    }

    public func save(_ config: SlashCommandConfig) throws {
        guard config.slots.count <= SlashCommandConfig.maxSlots else {
            throw SlashCommandError(loc("At most %@ presets are allowed (there are %@): %@", SlashCommandConfig.maxSlots, config.slots.count, url.path), reason: .presetInvalid)
        }
        // If the preset file is a link (tools that manage config files in one place), write to the file the link points to
        // (including when the target does not exist yet) — writing in place of the link would turn it into a regular file.
        let target = DefaultsFile.writableTarget(for: url)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        var data = try encoder.encode(config)
        data.append(0x0A)
        try data.write(to: target, options: .atomic)
    }
}

public struct SlashCommandError: Error, CustomStringConvertible, Equatable {
    /// What happened to the terminal: whether keys were sent, backed out, left midway, or waiting on the user.
    /// For switches run through `Switcher`, this is computed from the actual write trace rather than guessed at the throw site.
    public enum Disposition: String, Equatable, Sendable {
        case nothingSent
        case backedOut
        case stoppedMidway
        case awaitingUser
        case nothingToDo

        /// Command-line exit code for this disposition (`0` is reserved for switched; `1` for usage/other errors).
        public var exitCode: Int32 {
            switch self {
            case .nothingToDo: return 2
            case .awaitingUser: return 3
            case .nothingSent: return 10
            case .backedOut: return 11
            case .stoppedMidway: return 12
            }
        }
    }

    /// Why the switch did not complete. Drives notice titles, CLI error headers, and log tags.
    public enum Reason: String, Equatable, Sendable, CaseIterable {
        case unsupportedApp
        case noAgent
        case targetAmbiguous
        case needsAccessibility
        case needsAutomation
        case screenUnreadable
        case agentNotReady
        case draftBlocks
        case presetInvalid
        case agentRefused
        case agentUIChanged
        case targetMoved
        case ioFailed
        case defaultsAtRisk
        case remoteHost
        case appBusy
        case unclassified
    }

    public let message: String
    public var disposition: Disposition
    public var reason: Reason
    /// Target that was being switched when the error occurred, if known.
    public var target: Target? = nil
    /// False when the user just clicked "Don't Allow" in the macOS Automation prompt (do not also pop open System Settings).
    private var openSettingsForAutomation = true

    /// A failure confirmed after closing the picker and returning to the input box — nothing changed, so it is fine to try again another way.
    public var cleanlyAborted: Bool {
        get { disposition == .backedOut }
        set {
            if newValue {
                disposition = .backedOut
            } else if disposition == .backedOut {
                disposition = .stoppedMidway
            }
        }
    }
    /// Not a failure but a state waiting for the user's confirmation (claude's "Switch model?" dialog is showing).
    public var awaitingUser: Bool {
        get { disposition == .awaitingUser }
        set {
            if newValue {
                disposition = .awaitingUser
            } else if disposition == .awaitingUser {
                disposition = .stoppedMidway
            }
        }
    }
    /// Not a failure; there was nothing to change (already at the highest level, etc.).
    public var nothingToDo: Bool {
        get { disposition == .nothingToDo }
        set {
            if newValue {
                disposition = .nothingToDo
            } else if disposition == .nothingToDo {
                disposition = .nothingSent
            }
        }
    }
    /// Not sent because the Accessibility permission is missing — the app opens the settings screen where it can be turned on.
    public var needsAccessibility: Bool {
        get { reason == .needsAccessibility }
        set {
            if newValue {
                reason = .needsAccessibility
            } else if reason == .needsAccessibility {
                reason = .unclassified
            }
        }
    }
    /// Not sent because the Automation permission is off — the app opens the settings screen where it can be turned on.
    public var needsAutomation: Bool {
        get { reason == .needsAutomation && openSettingsForAutomation }
        set {
            if newValue {
                reason = .needsAutomation
                openSettingsForAutomation = true
            } else if reason == .needsAutomation {
                openSettingsForAutomation = false
            }
        }
    }

    /// Pieces of `message` that came from the screen or a window title. The log file never gets them (see `logDescription`).
    public var quoted: [String] = []

    /// The wording for the log file when `message` carries a value read from the screen. It is written without that value, as its own sentence,
    /// so nothing is cut out of `message` (see `logDescription`).
    public var logMessage: String?

    /// Pieces of `message` that an external command (tmux, kitty, WezTerm, osascript, the orca command…) printed — they can carry window titles or screen text.
    /// Like `quoted`, the log file never gets them.
    public var quotedOutput: [String] = []

    /// A line for the log about how the frontmost terminal was looked for, made of counts only (`OrcaView.StripStats.diagnostic`).
    /// The app writes it under the failure; the command line prints it too.
    public var diagnostic: String?
    /// The reader's conclusion in that line (`notATerminal`, `noMatch, with session list`…), for the app's check after an Orca start.
    public var diagnosticOutcome: String?

    public init(_ message: String, reason: Reason = .unclassified, disposition: Disposition = .nothingSent) {
        self.message = message
        self.reason = reason
        self.disposition = disposition
    }

    public var description: String { message }

    /// A copy with a fixed note appended to `message` (and `logMessage`, when set), preserving all metadata and screen-text redaction lists.
    public func appending(_ note: String) -> SlashCommandError {
        var copy = SlashCommandError(message + " " + note, reason: reason, disposition: disposition)
        copy.target = target
        copy.openSettingsForAutomation = openSettingsForAutomation
        copy.quoted = quoted
        copy.quotedOutput = quotedOutput
        copy.logMessage = logMessage.map { $0 + " " + note }
        copy.diagnostic = diagnostic
        copy.diagnosticOutcome = diagnosticOutcome
        return copy
    }

    /// A copy with `reason` replaced.
    public func with(reason: Reason) -> SlashCommandError {
        var copy = self
        copy.reason = reason
        return copy
    }

    /// A copy with `target` set.
    public func with(target: Target) -> SlashCommandError {
        var copy = self
        copy.target = target
        return copy
    }

    /// A copy with a count-only diagnostic line (see `diagnostic`).
    public func diagnosing(_ line: String, outcome: String? = nil) -> SlashCommandError {
        var copy = self
        copy.diagnostic = line
        copy.diagnosticOutcome = outcome
        return copy
    }

    /// A copy that remembers which exact strings inside `message` were read from the screen or a window title.
    public func quoting(_ values: [String]) -> SlashCommandError {
        var copy = self
        copy.quoted += values
        return copy
    }

    /// A copy whose log line is `text`: the same failure without the value read from the screen. The notification and the command line still show `message`.
    public func logging(_ text: String) -> SlashCommandError {
        var copy = self
        copy.logMessage = text
        return copy
    }

    /// "Already at the highest/lowest level (X)." for the notification, and the same sentence without the level for the log: the level is a row read from the screen.
    public static func alreadyAtEnd(up: Bool, level: String) -> (message: String, log: String) {
        (up ? loc("Already at the highest level (%@).", level) : loc("Already at the lowest level (%@).", level),
         up ? "Already at the highest level." : "Already at the lowest level.")
    }

    /// A copy that remembers which exact strings inside `message` were printed by an external command.
    public func quotingOutput(_ values: [String]) -> SlashCommandError {
        var copy = self
        copy.quotedOutput += values
        return copy
    }

    /// `message` with the screen-derived pieces replaced, for the log file. The notification and the command line still show `message`.
    public var logDescription: String {
        if let logMessage { return logMessage }
        var text = message
        for value in quoted.filter({ $0.count >= 2 }).sorted(by: { $0.count > $1.count }) {
            text = text.replacingOccurrences(of: value, with: "‹screen text›")
        }
        for value in quotedOutput.filter({ $0.count >= 2 }).sorted(by: { $0.count > $1.count }) {
            text = text.replacingOccurrences(of: value, with: "‹command output›")
        }
        return text
    }

    /// What to write to the log file for any error.
    public static func logText(_ error: Error) -> String {
        if let error = error as? SlashCommandError { return error.logDescription }
        return "\(error)"
    }

    public static func == (a: SlashCommandError, b: SlashCommandError) -> Bool {
        a.message == b.message && a.disposition == b.disposition && a.reason == b.reason
            && a.openSettingsForAutomation == b.openSettingsForAutomation
    }
}

extension SlashCommandError: LocalizedError {
    public var errorDescription: String? { message }
}
