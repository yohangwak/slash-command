import XCTest
@testable import SlashCommandCore
#if os(macOS)
import Carbon.HIToolbox
#endif

final class CustomShortcutsTests: XCTestCase {
    override func setUp() { super.setUp(); L10n.use(language: "en", directory: nil) }
    override func tearDown() { L10n.use(language: "en", directory: nil); super.tearDown() }

    func testPlatformDefaultModifiers() {
        #if os(Windows)
        XCTAssertEqual(SlashCommandConfig.defaultModifiers, ["option", "shift"])
        XCTAssertEqual(SlashCommandConfig.starter.modifierSymbols, "⌥⇧")
        XCTAssertEqual(SlashCommandConfig.starter.effectiveShortcut(forSlot: 0), Hotkey(key: "1", modifiers: ["option", "shift"]))
        #else
        XCTAssertEqual(SlashCommandConfig.defaultModifiers, ["option", "command"])
        XCTAssertEqual(SlashCommandConfig.starter.modifierSymbols, "⌥⌘")
        XCTAssertEqual(SlashCommandConfig.starter.effectiveShortcut(forSlot: 0), Hotkey(key: "1", modifiers: ["option", "command"]))
        XCTAssertEqual(SlashCommandConfig.starter.effectiveShortcut(forSlot: 2).macDisplay, "⌥⌘3")
        XCTAssertEqual(SlashCommandConfig.starter.effectiveEffortUpShortcut.macDisplay, "⌥⌘=")
        XCTAssertEqual(SlashCommandConfig.starter.effectiveEffortDownShortcut.macDisplay, "⌥⌘-")
        #endif
    }

    func testKeyTableIsUniqueAndAliasesResolve() {
        let names = HotkeyKey.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        let carbonCodes = HotkeyKey.all.map(\.carbonKeyCode)
        XCTAssertEqual(Set(carbonCodes).count, carbonCodes.count)
        let scanCodes = HotkeyKey.all.map(\.windowsScanCode)
        XCTAssertEqual(Set(scanCodes).count, scanCodes.count)

        XCTAssertEqual(HotkeyKey.named("A")?.name, "a")
        XCTAssertEqual(HotkeyKey.named("  F12 ")?.name, "f12")
        XCTAssertEqual(HotkeyKey.named("equal")?.name, "=")
        XCTAssertEqual(HotkeyKey.named("plus")?.name, "=")
        XCTAssertEqual(HotkeyKey.named("minus")?.name, "-")
        XCTAssertEqual(HotkeyKey.named("backtick")?.name, "`")
        XCTAssertNil(HotkeyKey.named("enter"))
        XCTAssertNil(HotkeyKey.named(""))
    }

    #if os(macOS)
    func testCarbonKeyCodesMatchHIToolboxConstants() {
        let expected: [(String, Int)] = [
            ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3), ("4", kVK_ANSI_4), ("5", kVK_ANSI_5),
            ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8), ("9", kVK_ANSI_9), ("0", kVK_ANSI_0),
            ("-", kVK_ANSI_Minus), ("=", kVK_ANSI_Equal), ("[", kVK_ANSI_LeftBracket), ("]", kVK_ANSI_RightBracket),
            ("\\", kVK_ANSI_Backslash), (";", kVK_ANSI_Semicolon), ("'", kVK_ANSI_Quote),
            (",", kVK_ANSI_Comma), (".", kVK_ANSI_Period), ("/", kVK_ANSI_Slash), ("`", kVK_ANSI_Grave),
            ("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D), ("e", kVK_ANSI_E),
            ("f", kVK_ANSI_F), ("g", kVK_ANSI_G), ("h", kVK_ANSI_H), ("i", kVK_ANSI_I), ("j", kVK_ANSI_J),
            ("k", kVK_ANSI_K), ("l", kVK_ANSI_L), ("m", kVK_ANSI_M), ("n", kVK_ANSI_N), ("o", kVK_ANSI_O),
            ("p", kVK_ANSI_P), ("q", kVK_ANSI_Q), ("r", kVK_ANSI_R), ("s", kVK_ANSI_S), ("t", kVK_ANSI_T),
            ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W), ("x", kVK_ANSI_X), ("y", kVK_ANSI_Y),
            ("z", kVK_ANSI_Z),
            ("f1", kVK_F1), ("f2", kVK_F2), ("f3", kVK_F3), ("f4", kVK_F4), ("f5", kVK_F5), ("f6", kVK_F6),
            ("f7", kVK_F7), ("f8", kVK_F8), ("f9", kVK_F9), ("f10", kVK_F10), ("f11", kVK_F11), ("f12", kVK_F12),
        ]
        XCTAssertEqual(expected.count, HotkeyKey.all.count)
        for (name, vk) in expected {
            let key = HotkeyKey.named(name)
            XCTAssertNotNil(key, "missing \(name)")
            XCTAssertEqual(key?.carbonKeyCode, UInt32(vk), "carbon keyCode mismatch for \(name)")
            XCTAssertEqual(HotkeyKey.carbon(UInt32(vk))?.name, name)
        }
    }
    #endif

    func testCustomSlotAndEffortShortcutsRoundTripAndInheritModifiers() throws {
        let json = """
        {
          "version": 1,
          "modifiers": ["control", "option"],
          "effortUpShortcut": { "key": "]", "modifiers": ["option", "command"], "future": true },
          "effortDownShortcut": { "key": "[" },
          "slots": [
            { "shortcut": { "key": "Q", "modifiers": ["cmd", "opt"] }, "claude": { "model": "opus", "effort": "high" } },
            { "shortcut": { "key": "f1" }, "claude": { "model": "sonnet", "effort": "high" } },
            { "claude": { "model": "fable", "effort": "high" } }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(SlashCommandConfig.self, from: Data(json.utf8))
        XCTAssertNil(decoded.shortcutWarning)
        XCTAssertNil(decoded.duplicateShortcutWarning)
        XCTAssertEqual(decoded.effectiveShortcut(forSlot: 0), Hotkey(key: "q", modifiers: ["option", "command"]))
        XCTAssertEqual(decoded.effectiveShortcut(forSlot: 0).macDisplay, "⌥⌘Q")
        XCTAssertEqual(decoded.effectiveShortcut(forSlot: 1), Hotkey(key: "f1", modifiers: ["control", "option"]))
        XCTAssertEqual(decoded.effectiveShortcut(forSlot: 1).macDisplay, "⌃⌥F1")
        XCTAssertEqual(decoded.effectiveShortcut(forSlot: 2), Hotkey(key: "3", modifiers: ["control", "option"]))
        XCTAssertEqual(decoded.effectiveEffortUpShortcut.macDisplay, "⌥⌘]")
        XCTAssertEqual(decoded.effectiveEffortDownShortcut.macDisplay, "⌃⌥[")
        XCTAssertEqual(decoded.unknownKeys, ["effortUpShortcut.future"])

        let encoded = try JSONEncoder().encode(decoded)
        let roundTripped = try JSONDecoder().decode(SlashCommandConfig.self, from: encoded)
        XCTAssertEqual(roundTripped, decoded)

        // Slot 3 has no custom shortcut, so its JSON omits `shortcut`.
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let slots = try XCTUnwrap(obj["slots"] as? [[String: Any]])
        XCTAssertNotNil(slots[0]["shortcut"])
        XCTAssertNil(slots[2]["shortcut"])
    }

    func testInvalidCustomShortcutsFallBackAndWarnWithoutMakingDraftDirty() throws {
        let json = """
        {
          "modifiers": ["option", "command"],
          "effortUpShortcut": { "key": "enter", "modifiers": ["option", "command"] },
          "slots": [
            { "shortcut": { "key": "a", "modifiers": ["shift"] } },
            { "shortcut": { "key": "b", "modifiers": ["hyper", "option"] } }
          ]
        }
        """
        let loaded = try JSONDecoder().decode(SlashCommandConfig.self, from: Data(json.utf8))
        XCTAssertNil(loaded.effortUpShortcut)
        XCTAssertEqual(loaded.effectiveEffortUpShortcut, Hotkey(key: "=", modifiers: ["option", "command"]))
        XCTAssertNil(loaded.slots[0].shortcut)
        XCTAssertEqual(loaded.effectiveShortcut(forSlot: 0), Hotkey(key: "1", modifiers: ["option", "command"]))
        XCTAssertEqual(loaded.slots[1].shortcut, Hotkey(key: "b", modifiers: ["option"]))
        XCTAssertEqual(loaded.invalidShortcuts, ["effortUpShortcut", "slots[1]", "slots[2]"])
        XCTAssertEqual(loaded.shortcutWarning,
                       "Some custom shortcuts in the presets file were invalid and fell back to the default: effortUpShortcut, slots[1], slots[2]")

        let draft = SlashCommandConfig(version: loaded.version, keepDefaults: loaded.keepDefaults,
                                       acceptSwitchPrompt: loaded.acceptSwitchPrompt, successNotice: loaded.successNotice,
                                       effortKeys: loaded.effortKeys,
                                       effortUpShortcut: loaded.effortUpShortcut, effortDownShortcut: loaded.effortDownShortcut,
                                       modifiers: loaded.modifiers, slots: loaded.slots)
        XCTAssertEqual(draft, loaded)
    }

    func testDuplicateShortcutDetectionRespectsEffortKeysFlag() {
        let shared = Hotkey(key: "2", modifiers: ["option", "command"])
        var config = SlashCommandConfig(
            effortKeys: true,
            effortUpShortcut: Hotkey(key: "1", modifiers: ["option", "command"]),
            modifiers: ["option", "command"],
            slots: [Slot(shortcut: shared), Slot()]
        )
        let dups = config.duplicateShortcuts()
        XCTAssertEqual(dups.count, 1)
        XCTAssertEqual(dups[0].hotkey, shared)
        XCTAssertEqual(dups[0].ids, [1, 2])
        XCTAssertEqual(config.duplicateShortcutWarning, "Duplicate shortcuts in the presets file: ⌥⌘2")

        // When slot 1 uses default ⌥⌘1 and effortUp also uses ⌥⌘1:
        config.slots[0].shortcut = nil
        let effortDup = config.duplicateShortcuts()
        XCTAssertEqual(effortDup.count, 1)
        XCTAssertEqual(effortDup[0].ids, [1, SlashCommandConfig.effortUpID])

        // Turning effortKeys off removes the conflict.
        config.effortKeys = false
        XCTAssertTrue(config.duplicateShortcuts().isEmpty)
        XCTAssertNil(config.duplicateShortcutWarning)
    }

    func testWindowsCustomShortcutLabelsWarningsAndMenu() {
        XCTAssertEqual(WindowsAppModel.scanCode(forKey: "a"), 0x1E)
        XCTAssertEqual(WindowsAppModel.scanCode(forKey: "f1"), 0x3B)
        XCTAssertEqual(WindowsAppModel.virtualKey(forKey: "f1"), 0x70)
        XCTAssertEqual(WindowsAppModel.virtualKey(forKey: "f12"), 0x7B)
        XCTAssertNil(WindowsAppModel.virtualKey(forKey: "a"))

        // Custom shortcut with `command` warns on Windows and falls back to Alt+Shift, which can collide with another slot.
        let config = SlashCommandConfig(
            effortKeys: false,
            modifiers: ["option", "shift"],
            slots: [
                Slot(shortcut: Hotkey(key: "q", modifiers: ["control", "option"]), claude: AgentPreset(model: "opus", effort: "high")),
                Slot(shortcut: Hotkey(key: "2", modifiers: ["option", "command"]), claude: AgentPreset(model: "sonnet", effort: "high")),
                Slot(shortcut: Hotkey(key: "2", modifiers: ["option", "shift"]), claude: AgentPreset(model: "fable", effort: "high")),
            ]
        )
        XCTAssertEqual(WindowsAppModel.shortcutLabel(config.effectiveShortcut(forSlot: 0)), "Ctrl+Alt+Q")
        XCTAssertEqual(WindowsAppModel.modifierWarning(for: config), "Command is unavailable on Windows. Using Alt+Shift.")
        XCTAssertEqual(WindowsAppModel.duplicateShortcutWarning(for: config), "Duplicate shortcuts in the presets file: Alt+Shift+2")

        let lines = WindowsAppModel.menu(config: config, supported: true, agent: .claude, failures: [1])
        XCTAssertTrue(lines[1].contains("[Ctrl+Alt+Q]"))
        XCTAssertTrue(lines.contains { $0.contains("Another app is using these shortcut keys: Ctrl+Alt+Q") })
    }
}
