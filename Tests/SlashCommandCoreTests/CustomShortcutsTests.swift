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
        XCTAssertNotNil(loaded.preservedEffortUpShortcut)
        XCTAssertEqual(loaded.effectiveEffortUpShortcut, Hotkey(key: "=", modifiers: ["option", "command"]))
        XCTAssertNil(loaded.slots[0].shortcut)
        XCTAssertNotNil(loaded.slots[0].preservedShortcut)
        XCTAssertEqual(loaded.effectiveShortcut(forSlot: 0), Hotkey(key: "1", modifiers: ["option", "command"]))
        XCTAssertNil(loaded.slots[1].shortcut, "Unknown modifiers fall back to the default so the warning, behavior and preserved JSON agree")
        XCTAssertNotNil(loaded.slots[1].preservedShortcut)
        XCTAssertEqual(loaded.effectiveShortcut(forSlot: 1), Hotkey(key: "2", modifiers: ["option", "command"]))
        XCTAssertEqual(loaded.invalidShortcuts, ["effortUpShortcut", "slots[1]", "slots[2]"])
        XCTAssertEqual(loaded.shortcutWarning,
                       "Some custom shortcuts in the presets file were invalid and fell back to the default: effortUpShortcut, slots[1], slots[2]")

        // Saving an unrelated change preserves the raw unknown modifier entry instead of dropping `hyper`.
        let encoded = try JSONEncoder().encode(loaded)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let slots = try XCTUnwrap(obj["slots"] as? [[String: Any]])
        let s1 = try XCTUnwrap(slots[1]["shortcut"] as? [String: Any])
        XCTAssertEqual(s1["modifiers"] as? [String], ["hyper", "option"])

        var draft = SlashCommandConfig(version: loaded.version, keepDefaults: loaded.keepDefaults,
                                       acceptSwitchPrompt: loaded.acceptSwitchPrompt, successNotice: loaded.successNotice,
                                       effortKeys: loaded.effortKeys,
                                       effortUpShortcut: loaded.effortUpShortcut, effortDownShortcut: loaded.effortDownShortcut,
                                       modifiers: loaded.modifiers, slots: loaded.slots)
        draft.preservedEffortUpShortcut = loaded.preservedEffortUpShortcut
        draft.preservedEffortDownShortcut = loaded.preservedEffortDownShortcut
        XCTAssertEqual(draft, loaded)
    }

    func testUnsupportedAndMalformedShortcutsArePreservedAndDoNotBreakLoad() throws {
        let json = """
        {
          "modifiers": ["option", "command"],
          "effortUpShortcut": {},
          "effortDownShortcut": { "key": "enter", "modifiers": ["option", "command"], "future": true },
          "slots": [
            { "shortcut": 123, "claude": { "model": "opus", "effort": "high" } },
            { "shortcut": { "key": "tab", "futureFlag": 42 } }
          ]
        }
        """
        var loaded = try JSONDecoder().decode(SlashCommandConfig.self, from: Data(json.utf8))
        XCTAssertNil(loaded.effortUpShortcut)
        XCTAssertNil(loaded.effortDownShortcut)
        XCTAssertNil(loaded.slots[0].shortcut)
        XCTAssertNil(loaded.slots[1].shortcut)
        XCTAssertEqual(loaded.invalidShortcuts, ["effortUpShortcut", "effortDownShortcut", "slots[1]", "slots[2]"])
        XCTAssertEqual(loaded.unknownKeys, ["effortDownShortcut.future", "slots[2].shortcut.futureFlag"])
        XCTAssertEqual(loaded.effectiveShortcut(forSlot: 0), Hotkey(key: "1", modifiers: ["option", "command"]))

        // Saving an unrelated setting keeps all preserved shortcut fields intact.
        loaded.successNotice = true
        let encoded = try JSONEncoder().encode(loaded)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let down = try XCTUnwrap(obj["effortDownShortcut"] as? [String: Any])
        XCTAssertEqual(down["key"] as? String, "enter")
        XCTAssertEqual(down["future"] as? Bool, true)
        let slots = try XCTUnwrap(obj["slots"] as? [[String: Any]])
        XCTAssertEqual(slots[0]["shortcut"] as? Int, 123)
        let slot1Shortcut = try XCTUnwrap(slots[1]["shortcut"] as? [String: Any])
        XCTAssertEqual(slot1Shortcut["futureFlag"] as? Int, 42)
    }

    func testInheritedModifiersStayDynamicAcrossTopLevelEditsAndRoundTrip() throws {
        let json = """
        {
          "modifiers": ["control", "option"],
          "effortUpShortcut": { "key": "f2" },
          "effortDownShortcut": { "key": "f3", "modifiers": null },
          "slots": [
            { "shortcut": { "key": "q" } }
          ]
        }
        """
        var config = try JSONDecoder().decode(SlashCommandConfig.self, from: Data(json.utf8))
        XCTAssertNil(config.shortcutWarning)
        XCTAssertEqual(config.effortUpShortcut?.inheritsModifiers, true)
        XCTAssertEqual(config.effortDownShortcut?.inheritsModifiers, true)
        XCTAssertEqual(config.slots[0].shortcut?.inheritsModifiers, true)
        XCTAssertEqual(config.effectiveEffortUpShortcut, Hotkey(key: "f2", modifiers: ["control", "option"]))
        XCTAssertEqual(config.effectiveEffortDownShortcut, Hotkey(key: "f3", modifiers: ["control", "option"]))
        XCTAssertEqual(config.effectiveShortcut(forSlot: 0), Hotkey(key: "q", modifiers: ["control", "option"]))

        // Changing top-level modifiers dynamically updates inherited shortcuts.
        config.modifiers = ["option", "command"]
        XCTAssertEqual(config.effectiveEffortUpShortcut, Hotkey(key: "f2", modifiers: ["option", "command"]))
        XCTAssertEqual(config.effectiveEffortDownShortcut, Hotkey(key: "f3", modifiers: ["option", "command"]))
        XCTAssertEqual(config.effectiveShortcut(forSlot: 0), Hotkey(key: "q", modifiers: ["option", "command"]))

        // Re-encoding omits `modifiers` on inherited shortcuts instead of freezing the old value.
        let encoded = try JSONEncoder().encode(config)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let up = try XCTUnwrap(obj["effortUpShortcut"] as? [String: Any])
        XCTAssertEqual(up["key"] as? String, "f2")
        XCTAssertNil(up["modifiers"])
        let slots = try XCTUnwrap(obj["slots"] as? [[String: Any]])
        let s0 = try XCTUnwrap(slots[0]["shortcut"] as? [String: Any])
        XCTAssertEqual(s0["key"] as? String, "q")
        XCTAssertNil(s0["modifiers"])
    }

    func testWindowsMenuHandlesEmptySlotsWithFailedEffortHotkeysAndShowsCustomEffort() {
        // Empty slots + failed default effort hotkeys must not trap creating an invalid range `1...0`.
        let empty = SlashCommandConfig(effortKeys: true, modifiers: ["option", "shift"], slots: [])
        let emptyLines = WindowsAppModel.menu(config: empty, supported: true, agent: .claude, failures: [WindowsAppModel.effortUp, WindowsAppModel.effortDown])
        XCTAssertTrue(emptyLines.contains { $0.contains("Another app is using these shortcut keys: =, -") })

        // Custom effort shortcuts are displayed in the Windows tray menu.
        let customEffort = SlashCommandConfig(
            effortKeys: true,
            effortUpShortcut: Hotkey(key: "f2", modifiers: ["control"]),
            effortDownShortcut: Hotkey(key: "f3", modifiers: ["option"], inheritsModifiers: true),
            modifiers: ["option", "shift"],
            slots: []
        )
        let customLines = WindowsAppModel.menu(config: customEffort, supported: true, agent: .claude, failures: [WindowsAppModel.effortUp])
        XCTAssertTrue(customLines.contains("Raise Effort  [Ctrl+F2]"))
        XCTAssertTrue(customLines.contains("Lower Effort  [Alt+Shift+F3]"))
        XCTAssertTrue(customLines.contains { $0.contains("Another app is using these shortcut keys: Ctrl+F2") })
    }

    func testNonUSLayoutResolverDisplaysLayoutCharacterForPhysicalKey() {
        // On German QWERTZ, physical kVK_ANSI_Z (`z`) prints `Y` and physical kVK_ANSI_Y (`y`) prints `Z`.
        let qwertz: (HotkeyKey) -> String = { key in
            switch key.name {
            case "z": return "Y"
            case "y": return "Z"
            default: return key.display
            }
        }
        let hotkey = Hotkey(key: "z", modifiers: ["control"])
        XCTAssertEqual(hotkey.macDisplay, "⌃Z")
        XCTAssertEqual(hotkey.macDisplay(keyLabel: qwertz), "⌃Y")
        XCTAssertEqual(WindowsAppModel.shortcutLabel(hotkey, keyLabel: qwertz), "Ctrl+Y")

        let config = SlashCommandConfig(
            effortKeys: false,
            modifiers: ["option", "shift"],
            slots: [
                Slot(shortcut: hotkey, claude: AgentPreset(model: "opus", effort: "high")),
                Slot(shortcut: hotkey, claude: AgentPreset(model: "sonnet", effort: "high")),
            ]
        )
        XCTAssertEqual(config.duplicateShortcutWarning(keyLabel: qwertz), "Duplicate shortcuts in the presets file: ⌃Y")
        XCTAssertEqual(WindowsAppModel.duplicateShortcutWarning(for: config, keyLabel: qwertz), "Duplicate shortcuts in the presets file: Ctrl+Y")
        let lines = WindowsAppModel.menu(config: config, supported: true, agent: .claude, failures: [1], keyLabel: qwertz)
        XCTAssertTrue(lines[1].contains("[Ctrl+Y]"))
        XCTAssertTrue(lines.contains { $0.contains("Another app is using these shortcut keys: Ctrl+Y") })
    }

    func testWindowsFlagsF12AsReservedWhilePreservingItForMacOS() {
        XCTAssertTrue(WindowsAppModel.isKeyUnsupportedOnWindows("f12"))
        XCTAssertTrue(WindowsAppModel.isKeyUnsupportedOnWindows("F12"))
        XCTAssertFalse(WindowsAppModel.isKeyUnsupportedOnWindows("f11"))
        XCTAssertFalse(HotkeyKey.named("f")!.isFunctionKey, "Printable letter 'f' must not be treated as a function key")
        XCTAssertTrue(HotkeyKey.named("f1")!.isFunctionKey)
        XCTAssertTrue(HotkeyKey.named("f12")!.isFunctionKey)

        // Even when top-level modifiers emit a Command warning on Windows, reservedKeyWarning still surfaces F12.
        let config = SlashCommandConfig(
            effortKeys: false,
            modifiers: ["option", "command"],
            slots: [Slot(shortcut: Hotkey(key: "f12", modifiers: ["control", "option"]))]
        )
        XCTAssertEqual(config.effectiveShortcut(forSlot: 0).macDisplay, "⌃⌥F12")
        XCTAssertEqual(WindowsAppModel.modifierWarning(for: config), "Command is unavailable on Windows. Using Alt+Shift.")
        XCTAssertEqual(WindowsAppModel.reservedKeyWarning(for: config), "F12 is reserved by Windows and cannot be used as a shortcut.")
        XCTAssertNil(WindowsAppModel.duplicateShortcutWarning(for: config))

        // Distinct virtual keys must not be flagged as duplicates even if display labels collide.
        let russianLike = SlashCommandConfig(
            effortKeys: false,
            modifiers: ["option", "shift"],
            slots: [
                Slot(shortcut: Hotkey(key: ".", modifiers: ["control"])),
                Slot(shortcut: Hotkey(key: "/", modifiers: ["control"])),
            ]
        )
        XCTAssertNil(WindowsAppModel.duplicateShortcutWarning(
            for: russianLike,
            virtualKey: { $0.name == "." ? 0xBE : 0xBF },
            keyLabel: { _ in "." }
        ))
        XCTAssertEqual(WindowsAppModel.shortcutLabel(Hotkey(key: ".", modifiers: ["control"]), keyLabel: { $0.name == "." ? "Ю" : $0.display }), "Ctrl+Ю")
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
