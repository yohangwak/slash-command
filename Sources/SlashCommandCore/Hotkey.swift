import Foundation

/// A physical key supported for global hotkeys across macOS (Carbon key code) and Windows (PS/2 Set 1 scan code / VK).
/// Matching by physical key position ensures shortcuts work regardless of keyboard input method (e.g., Korean IME).
public struct HotkeyKey: Equatable, Hashable, Sendable {
    /// Canonical lowercase name stored in `presets.json` (e.g. `"1"`, `"a"`, `"="`, `"-"`, `"f1"`).
    public let name: String
    /// Short display text shown in badges and menus (e.g. `"1"`, `"A"`, `"="`, `"-"`, `"F1"`).
    public let display: String
    /// macOS HIToolbox virtual key code (`kVK_ANSI_*` / `kVK_F*`).
    public let carbonKeyCode: UInt32
    /// Windows PS/2 Set 1 scan code (used with `MapVirtualKeyExW` for layout-independent physical keys).
    public let windowsScanCode: UInt32
    /// Fixed Windows virtual-key code when layout mapping should be bypassed (function keys `F1`–`F12`).
    public let windowsVirtualKey: UInt32?

    public init(name: String, display: String, carbonKeyCode: UInt32, windowsScanCode: UInt32, windowsVirtualKey: UInt32? = nil) {
        self.name = name
        self.display = display
        self.carbonKeyCode = carbonKeyCode
        self.windowsScanCode = windowsScanCode
        self.windowsVirtualKey = windowsVirtualKey
    }

    /// True for function keys `F1`–`F12` (never layout-translated; never matched by printable letter `"f"`).
    public var isFunctionKey: Bool { windowsVirtualKey != nil }

    public static let all: [HotkeyKey] = [
        // Digits
        HotkeyKey(name: "1", display: "1", carbonKeyCode: 0x12, windowsScanCode: 0x02),
        HotkeyKey(name: "2", display: "2", carbonKeyCode: 0x13, windowsScanCode: 0x03),
        HotkeyKey(name: "3", display: "3", carbonKeyCode: 0x14, windowsScanCode: 0x04),
        HotkeyKey(name: "4", display: "4", carbonKeyCode: 0x15, windowsScanCode: 0x05),
        HotkeyKey(name: "5", display: "5", carbonKeyCode: 0x17, windowsScanCode: 0x06),
        HotkeyKey(name: "6", display: "6", carbonKeyCode: 0x16, windowsScanCode: 0x07),
        HotkeyKey(name: "7", display: "7", carbonKeyCode: 0x1A, windowsScanCode: 0x08),
        HotkeyKey(name: "8", display: "8", carbonKeyCode: 0x1C, windowsScanCode: 0x09),
        HotkeyKey(name: "9", display: "9", carbonKeyCode: 0x19, windowsScanCode: 0x0A),
        HotkeyKey(name: "0", display: "0", carbonKeyCode: 0x1D, windowsScanCode: 0x0B),
        // Punctuation
        HotkeyKey(name: "-", display: "-", carbonKeyCode: 0x1B, windowsScanCode: 0x0C),
        HotkeyKey(name: "=", display: "=", carbonKeyCode: 0x18, windowsScanCode: 0x0D),
        HotkeyKey(name: "[", display: "[", carbonKeyCode: 0x21, windowsScanCode: 0x1A),
        HotkeyKey(name: "]", display: "]", carbonKeyCode: 0x1E, windowsScanCode: 0x1B),
        HotkeyKey(name: "\\", display: "\\", carbonKeyCode: 0x2A, windowsScanCode: 0x2B),
        HotkeyKey(name: ";", display: ";", carbonKeyCode: 0x29, windowsScanCode: 0x27),
        HotkeyKey(name: "'", display: "'", carbonKeyCode: 0x27, windowsScanCode: 0x28),
        HotkeyKey(name: ",", display: ",", carbonKeyCode: 0x2B, windowsScanCode: 0x33),
        HotkeyKey(name: ".", display: ".", carbonKeyCode: 0x2F, windowsScanCode: 0x34),
        HotkeyKey(name: "/", display: "/", carbonKeyCode: 0x2C, windowsScanCode: 0x35),
        HotkeyKey(name: "`", display: "`", carbonKeyCode: 0x32, windowsScanCode: 0x29),
        // Letters
        HotkeyKey(name: "a", display: "A", carbonKeyCode: 0x00, windowsScanCode: 0x1E),
        HotkeyKey(name: "b", display: "B", carbonKeyCode: 0x0B, windowsScanCode: 0x30),
        HotkeyKey(name: "c", display: "C", carbonKeyCode: 0x08, windowsScanCode: 0x2E),
        HotkeyKey(name: "d", display: "D", carbonKeyCode: 0x02, windowsScanCode: 0x20),
        HotkeyKey(name: "e", display: "E", carbonKeyCode: 0x0E, windowsScanCode: 0x12),
        HotkeyKey(name: "f", display: "F", carbonKeyCode: 0x03, windowsScanCode: 0x21),
        HotkeyKey(name: "g", display: "G", carbonKeyCode: 0x05, windowsScanCode: 0x22),
        HotkeyKey(name: "h", display: "H", carbonKeyCode: 0x04, windowsScanCode: 0x23),
        HotkeyKey(name: "i", display: "I", carbonKeyCode: 0x22, windowsScanCode: 0x17),
        HotkeyKey(name: "j", display: "J", carbonKeyCode: 0x26, windowsScanCode: 0x24),
        HotkeyKey(name: "k", display: "K", carbonKeyCode: 0x28, windowsScanCode: 0x25),
        HotkeyKey(name: "l", display: "L", carbonKeyCode: 0x25, windowsScanCode: 0x26),
        HotkeyKey(name: "m", display: "M", carbonKeyCode: 0x2E, windowsScanCode: 0x32),
        HotkeyKey(name: "n", display: "N", carbonKeyCode: 0x2D, windowsScanCode: 0x31),
        HotkeyKey(name: "o", display: "O", carbonKeyCode: 0x1F, windowsScanCode: 0x18),
        HotkeyKey(name: "p", display: "P", carbonKeyCode: 0x23, windowsScanCode: 0x19),
        HotkeyKey(name: "q", display: "Q", carbonKeyCode: 0x0C, windowsScanCode: 0x10),
        HotkeyKey(name: "r", display: "R", carbonKeyCode: 0x0F, windowsScanCode: 0x13),
        HotkeyKey(name: "s", display: "S", carbonKeyCode: 0x01, windowsScanCode: 0x1F),
        HotkeyKey(name: "t", display: "T", carbonKeyCode: 0x11, windowsScanCode: 0x14),
        HotkeyKey(name: "u", display: "U", carbonKeyCode: 0x20, windowsScanCode: 0x16),
        HotkeyKey(name: "v", display: "V", carbonKeyCode: 0x09, windowsScanCode: 0x2F),
        HotkeyKey(name: "w", display: "W", carbonKeyCode: 0x0D, windowsScanCode: 0x11),
        HotkeyKey(name: "x", display: "X", carbonKeyCode: 0x07, windowsScanCode: 0x2D),
        HotkeyKey(name: "y", display: "Y", carbonKeyCode: 0x10, windowsScanCode: 0x15),
        HotkeyKey(name: "z", display: "Z", carbonKeyCode: 0x06, windowsScanCode: 0x2C),
        // Function keys
        HotkeyKey(name: "f1", display: "F1", carbonKeyCode: 0x7A, windowsScanCode: 0x3B, windowsVirtualKey: 0x70),
        HotkeyKey(name: "f2", display: "F2", carbonKeyCode: 0x78, windowsScanCode: 0x3C, windowsVirtualKey: 0x71),
        HotkeyKey(name: "f3", display: "F3", carbonKeyCode: 0x63, windowsScanCode: 0x3D, windowsVirtualKey: 0x72),
        HotkeyKey(name: "f4", display: "F4", carbonKeyCode: 0x76, windowsScanCode: 0x3E, windowsVirtualKey: 0x73),
        HotkeyKey(name: "f5", display: "F5", carbonKeyCode: 0x60, windowsScanCode: 0x3F, windowsVirtualKey: 0x74),
        HotkeyKey(name: "f6", display: "F6", carbonKeyCode: 0x61, windowsScanCode: 0x40, windowsVirtualKey: 0x75),
        HotkeyKey(name: "f7", display: "F7", carbonKeyCode: 0x62, windowsScanCode: 0x41, windowsVirtualKey: 0x76),
        HotkeyKey(name: "f8", display: "F8", carbonKeyCode: 0x64, windowsScanCode: 0x42, windowsVirtualKey: 0x77),
        HotkeyKey(name: "f9", display: "F9", carbonKeyCode: 0x65, windowsScanCode: 0x43, windowsVirtualKey: 0x78),
        HotkeyKey(name: "f10", display: "F10", carbonKeyCode: 0x6D, windowsScanCode: 0x44, windowsVirtualKey: 0x79),
        HotkeyKey(name: "f11", display: "F11", carbonKeyCode: 0x67, windowsScanCode: 0x57, windowsVirtualKey: 0x7A),
        HotkeyKey(name: "f12", display: "F12", carbonKeyCode: 0x6F, windowsScanCode: 0x58, windowsVirtualKey: 0x7B),
    ]

    private static let byName: [String: HotkeyKey] = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
    private static let byCarbon: [UInt32: HotkeyKey] = Dictionary(uniqueKeysWithValues: all.map { ($0.carbonKeyCode, $0) })

    private static let aliases: [String: String] = [
        "equal": "=",
        "plus": "=",
        "minus": "-",
        "grave": "`",
        "backquote": "`",
        "backtick": "`",
        "comma": ",",
        "period": ".",
        "slash": "/",
        "backslash": "\\",
        "semicolon": ";",
        "quote": "'",
        "apostrophe": "'",
        "leftbracket": "[",
        "rightbracket": "]",
    ]

    public static func named(_ raw: String) -> HotkeyKey? {
        let lower = raw.trimmingCharacters(in: .whitespaces).lowercased()
        let canonical = aliases[lower] ?? lower
        return byName[canonical]
    }

    public static func carbon(_ keyCode: UInt32) -> HotkeyKey? {
        byCarbon[keyCode]
    }
}

/// A custom keyboard shortcut (`modifiers` + `key`) for a single preset or effort action.
public struct Hotkey: Codable, Equatable, Hashable, Sendable {
    /// Canonical lowercase key name (from `HotkeyKey.all`).
    public var key: String
    /// Canonical modifier names in Mac order (`control`, `option`, `shift`, `command`). Empty when `inheritsModifiers` is true.
    public var modifiers: [String]
    /// True when `modifiers` was omitted in JSON so this shortcut dynamically inherits the top-level `modifiers`.
    public var inheritsModifiers: Bool
    /// Unrecognized modifier names dropped when decoding from JSON. Not stored on disk.
    var ignoredModifiers: [String] = []
    /// Keys this version does not know (preserved on save).
    public var extra: [String: JSONValue] = [:]

    public init(key: String, modifiers: [String], inheritsModifiers: Bool = false) {
        self.key = HotkeyKey.named(key)?.name ?? key.trimmingCharacters(in: .whitespaces).lowercased()
        self.inheritsModifiers = inheritsModifiers
        self.modifiers = inheritsModifiers ? [] : SlashCommandConfig.normalizeModifiers(modifiers)
    }

    public var resolvedKey: HotkeyKey? { HotkeyKey.named(key) }

    public var isUsable: Bool {
        resolvedKey != nil && SlashCommandConfig.modifiersAreUsable(modifiers)
    }

    /// True when the shortcut is Control alone plus a single ASCII letter (`⌃C`, `⌃D`, `⌃Z`, `⌃S`, …),
    /// which are reserved terminal control keys and should be rejected by the shortcut recorder.
    public static func isControlLetterOnly(key: HotkeyKey, modifiers: [String]) -> Bool {
        Set(modifiers) == ["control"] && key.name.count == 1 && (key.name.first?.isLetter == true)
    }

    public func isUsable(with defaultModifiers: [String]) -> Bool {
        resolvedKey != nil && SlashCommandConfig.modifiersAreUsable(inheritsModifiers ? defaultModifiers : modifiers)
    }

    /// Returns a concrete `Hotkey` with inherited modifiers filled from `defaultModifiers`.
    public func resolved(with defaultModifiers: [String]) -> Hotkey {
        guard inheritsModifiers else { return self }
        var copy = Hotkey(key: key, modifiers: defaultModifiers, inheritsModifiers: false)
        copy.extra = extra
        return copy
    }

    /// Mac key-glyph representation (e.g. `⌥⌘1`, `⌃⌥A`, `⌥⌘F1`).
    public var macDisplay: String { macDisplay(keyLabel: nil) }

    /// Mac key-glyph representation using an optional layout-aware label resolver for the physical key.
    public func macDisplay(keyLabel: ((HotkeyKey) -> String)?) -> String {
        let keyText = resolvedKey.map { keyLabel?($0) ?? $0.display } ?? key.uppercased()
        return SlashCommandConfig.modifierSymbols(for: modifiers) + keyText
    }

    /// Windows-style text label (e.g. `Alt+Shift+1`, `Ctrl+Alt+A`).
    public var windowsDisplay: String {
        let names = [("control", "Ctrl"), ("option", "Alt"), ("shift", "Shift"), ("command", "Cmd")]
            .filter { modifiers.contains($0.0) }
            .map(\.1)
        let keyText = resolvedKey?.display ?? key.uppercased()
        return (names + [keyText]).joined(separator: "+")
    }

    public static func == (a: Hotkey, b: Hotkey) -> Bool {
        a.key == b.key && a.modifiers == b.modifiers && a.inheritsModifiers == b.inheritsModifiers && a.extra == b.extra
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(modifiers)
        hasher.combine(inheritsModifiers)
    }

    static let known: Set<String> = ["key", "modifiers"]

    /// Parses a `Hotkey` from a raw `JSONValue` without throwing, so a malformed shortcut field never breaks loading the whole presets file.
    static func parse(from raw: JSONValue) -> Hotkey? {
        guard case .object(let dict) = raw,
              case .string(let rawKey)? = dict["key"] else {
            return nil
        }
        var mods: [String] = []
        var ignored: [String] = []
        let inherits: Bool
        if let rawModsValue = dict["modifiers"], rawModsValue != .null {
            guard case .array(let items) = rawModsValue else { return nil }
            var strings: [String] = []
            for item in items {
                guard case .string(let s) = item else { return nil }
                strings.append(s)
            }
            let named = strings.compactMap(SlashCommandConfig.modifierName)
            mods = SlashCommandConfig.knownModifiers.filter(named.contains)
            ignored = strings.filter { SlashCommandConfig.modifierName($0) == nil }
            inherits = false
        } else {
            inherits = true
        }
        var extra: [String: JSONValue] = [:]
        for (k, v) in dict where !Hotkey.known.contains(k) {
            extra[k] = v
        }
        var made = Hotkey(key: rawKey, modifiers: mods, inheritsModifiers: inherits)
        made.ignoredModifiers = ignored
        made.extra = extra
        return made
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        let rawKey = try c.decode(String.self, forKey: DynamicKey("key"))
        key = HotkeyKey.named(rawKey)?.name ?? rawKey.trimmingCharacters(in: .whitespaces).lowercased()
        if let rawMods = try c.decodeIfPresent([String].self, forKey: DynamicKey("modifiers")) {
            let named = rawMods.compactMap(SlashCommandConfig.modifierName)
            modifiers = SlashCommandConfig.knownModifiers.filter(named.contains)
            ignoredModifiers = rawMods.filter { SlashCommandConfig.modifierName($0) == nil }
            inheritsModifiers = false
        } else {
            modifiers = []
            inheritsModifiers = true
        }
        extra = try DynamicKey.unknown(in: decoder, known: Hotkey.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encode(key, forKey: DynamicKey("key"))
        if !inheritsModifiers {
            try c.encode(modifiers, forKey: DynamicKey("modifiers"))
        }
        try DynamicKey.write(extra, to: encoder, known: Hotkey.known)
    }
}

/// One active hotkey registration: action id (`1...9`, `101` effortUp, `102` effortDown) paired with its effective `Hotkey`.
public struct HotkeyBinding: Equatable, Hashable, Sendable {
    public let id: Int
    public let hotkey: Hotkey

    public init(id: Int, hotkey: Hotkey) {
        self.id = id
        self.hotkey = hotkey
    }
}
