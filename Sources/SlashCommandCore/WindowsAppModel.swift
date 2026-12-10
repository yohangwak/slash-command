import Foundation

/// Windows presentation decisions, kept independent of WinSDK for portable tests.
public enum WindowsAppModel {
    public enum RefreshReason { case foregroundChanged, menu, tick }

    /// A WezTerm or Windows Terminal lookup launches CLI children; idle ticks must remain in-process.
    public static func looksUpTarget(app: String, reason: RefreshReason) -> Bool {
        switch app {
        case "orca": return true
        case "wezterm", "windowsterminal": return reason != .tick
        default: return false
        }
    }
    /// Which capture the menu describes: the latest window seen in front other than the tray, hidden icons or this app,
    /// if it still exists. So a terminal stays described when the tray opens before its lookup finishes, and a capture
    /// that another app has since replaced is dropped (the app's own refresh follows).
    public static func adoptsForeground(keepsSnapshot: Bool, latest: Bool, windowExists: Bool) -> Bool {
        !keepsSnapshot && latest && windowExists
    }
    /// UI Automation reports which Windows Terminal pane has keyboard focus only while its window is in front, and the tray
    /// holds the foreground when its menu opens. So each tick notes the focused pane (in-process, no text), and the menu
    /// resolves that pane, as it is then. Nil when the pane was seen in another window.
    public static func menuPane(seen: (window: UInt, pane: String)?, window: UInt?) -> String? {
        guard let seen, let window, seen.window == window else { return nil }
        return seen.pane
    }

    public static let version = "1.0.6" // scripts/Info.plist
    public static let effortUp = SlashCommandConfig.effortUpID
    public static let effortDown = SlashCommandConfig.effortDownID

    public struct Modifiers: Equatable {
        public let flags: UInt32
        public let warning: String?
    }

    public static func modifiers(_ names: [String]) -> Modifiers {
        if names.contains("command") {
            return Modifiers(flags: 0x4005, warning: loc("Command is unavailable on Windows. Using Alt+Shift."))
        }
        guard names.contains("control") || names.contains("option") else {
            return Modifiers(flags: 0x4005, warning: loc("Shortcuts need Control or Alt. Using Alt+Shift."))
        }
        let bits: [String: UInt32] = ["option": 1, "control": 2, "shift": 4]
        return Modifiers(flags: Set(names).compactMap { bits[$0] }.reduce(0x4000, |), warning: nil)
    }

    /// F12 is reserved for the debugger by Win32 `RegisterHotKey` at all times.
    public static func isKeyUnsupportedOnWindows(_ keyName: String) -> Bool {
        HotkeyKey.named(keyName)?.name == "f12"
    }

    /// Warning when any active binding uses a Windows-reserved key (kept separate from `modifierWarning` so a modifier warning cannot hide it).
    public static func reservedKeyWarning(for config: SlashCommandConfig) -> String? {
        guard config.resolvedBindings.contains(where: { isKeyUnsupportedOnWindows($0.hotkey.key) }) else { return nil }
        return loc("F12 is reserved by Windows and cannot be used as a shortcut.")
    }

    /// The warning the tray shows: what was wrong in the presets file (naming the keys Windows actually uses), else a Windows-only limit.
    public static func modifierWarning(for config: SlashCommandConfig) -> String? {
        let platform = modifiers(config.modifiers)
        if let top = config.modifierWarning(using: modifierLabel(platform.flags)) ?? platform.warning {
            return top
        }
        for binding in config.resolvedBindings {
            if let warn = modifiers(binding.hotkey.modifiers).warning {
                return warn
            }
        }
        return nil
    }

    /// `Ctrl+Alt+Shift` style names for RegisterHotKey flags.
    public static func modifierLabel(_ flags: UInt32) -> String {
        [(2, "Ctrl"), (1, "Alt"), (4, "Shift")].filter { flags & $0.0 != 0 }.map(\.1).joined(separator: "+")
    }

    /// Full Windows shortcut label after applying Windows modifier fallback (e.g. `Alt+Shift+Q`).
    /// Pass `keyLabel` to resolve the physical key under the active keyboard layout (e.g. QWERTZ / AZERTY / Russian).
    public static func shortcutLabel(_ hotkey: Hotkey, keyLabel: ((HotkeyKey) -> String)? = nil) -> String {
        let mod = modifierLabel(modifiers(hotkey.modifiers).flags)
        let keyText = hotkey.resolvedKey.map { keyLabel?($0) ?? $0.display } ?? hotkey.key.uppercased()
        return "\(mod)+\(keyText)"
    }

    private struct WindowsRegistrationKey: Hashable {
        let flags: UInt32
        let keyID: UInt32
    }

    /// Duplicate active shortcuts grouped by the actual `(modifierFlags, virtualKey)` registered with Win32,
    /// then formatted with `keyLabel` so distinct virtual keys are never conflated by display fallbacks.
    public static func duplicateShortcutWarning(for config: SlashCommandConfig,
                                                virtualKey: ((HotkeyKey) -> UInt32)? = nil,
                                                keyLabel: ((HotkeyKey) -> String)? = nil) -> String? {
        var order: [WindowsRegistrationKey] = []
        var counts: [WindowsRegistrationKey: Int] = [:]
        var sample: [WindowsRegistrationKey: Hotkey] = [:]
        for binding in config.resolvedBindings {
            guard !isKeyUnsupportedOnWindows(binding.hotkey.key),
                  let resolved = binding.hotkey.resolvedKey else { continue }
            let flags = modifiers(binding.hotkey.modifiers).flags
            let vk = virtualKey?(resolved) ?? resolved.windowsVirtualKey ?? resolved.windowsScanCode
            let reg = WindowsRegistrationKey(flags: flags, keyID: vk)
            if counts[reg] == nil {
                order.append(reg)
                sample[reg] = binding.hotkey
            }
            counts[reg, default: 0] += 1
        }
        let dups = order.filter { (counts[$0] ?? 0) > 1 }.compactMap { sample[$0].map { shortcutLabel($0, keyLabel: keyLabel) } }
        guard !dups.isEmpty else { return nil }
        return loc("Duplicate shortcuts in the presets file: %@", dups.joined(separator: ", "))
    }

    public static func scanCode(for id: Int) -> UInt32? {
        if (1...9).contains(id) { return UInt32(id + 1) }
        if id == effortUp { return 0x0D }
        if id == effortDown { return 0x0C }
        return nil
    }

    public static func scanCode(forKey name: String) -> UInt32? {
        HotkeyKey.named(name)?.windowsScanCode
    }

    public static func virtualKey(forKey name: String) -> UInt32? {
        HotkeyKey.named(name)?.windowsVirtualKey
    }

    public static func supports(image: String) -> Bool {
        app(image: image) != nil
    }

    public static func app(image: String) -> String? {
        switch image.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last?.lowercased() {
        case "orca.exe": return "orca"
        case "wezterm-gui.exe": return "wezterm"
        case "windowsterminal.exe": return "windowsterminal"
        default: return nil
        }
    }

    public static func keyName(_ id: Int) -> String {
        id == effortUp ? "=" : id == effortDown ? "-" : String(id)
    }

    public static func pressID(_ value: String) -> Int? {
        if value == "up" { return effortUp }
        if value == "down" { return effortDown }
        guard let id = Int(value), String(id) == value, (1...9).contains(id) else { return nil }
        return id
    }

    /// Shell tray activation and our own no-activate UI must not replace the terminal snapshot.
    public static func keepsSnapshot(pid: UInt32, ownPID: UInt32, image: String, windowClass: String) -> Bool {
        if pid != 0 && pid == ownPID { return true }
        let name = image.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last?.lowercased()
        // Windows 11 opens hidden tray icons in TopLevelWindowForOverflowXamlIsland (measured 2026-10-16, build 26200),
        // passing through the taskbar's InputSite window on the way (measured 2026-10-17).
        return name == "explorer.exe" && ["Shell_TrayWnd", "Shell_SecondaryTrayWnd", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland",
                                           "Windows.UI.Input.InputSite.WindowClass"].contains(windowClass)
    }

    public enum NoticeKind { case result, error, awaiting, awaitingError, unchanged, multiline }
    public static func seconds(_ kind: NoticeKind) -> TimeInterval? {
        switch kind {
        case .result: return 1.6
        case .error: return 5
        case .awaiting: return nil
        case .awaitingError: return 6
        case .unchanged: return 2.5
        case .multiline: return 4
        }
    }
    public struct Notice {
        public let text: String
        public let seconds: TimeInterval?
        public init(_ text: String, kind: NoticeKind = .result) {
            self.text = text; seconds = WindowsAppModel.seconds(kind)
        }
    }
    public static func targetLine(_ target: Target) -> String {
        "\(target.agent.displayName) · \(target.host.appName) · \(displayLabel(target.label))"
    }

    /// Agents put status symbols at the start of the tab title (Claude Code: `✳`, spinner frames in the Braille block).
    /// The notice's font has no glyph for most of them, so they are dropped for display only.
    public static func displayLabel(_ label: String) -> String {
        let trimmed = label.drop(while: { character in
            character.unicodeScalars.allSatisfy { scalar in
                scalar.properties.generalCategory == .otherSymbol || (0x2800...0x28FF).contains(scalar.value)
                    || scalar.properties.isWhitespace || scalar.value == 0xFE0F
            }
        })
        return trimmed.isEmpty ? label : String(trimmed)
    }
    /// nil when the switch worked and the notice for that is off (`successNotice`). The Orca tab note is a safety hint, so it is shown either way.
    public static func hud(result: SwitchResult, tabLagNote: Bool = false, successNotice: Bool = true) -> Notice? {
        var orcaTabNote = false
        if tabLagNote, case .orca = result.target.host { orcaTabNote = true }
        guard result.showsNotice(successNotice: successNotice) || orcaTabNote else { return nil }
        // The warnings first: the terminal title and the preset name can be long.
        var lines = [result.warning, result.effortNote].compactMap { $0.map { "⚠️ " + $0 } }
        lines.append(targetLine(result.target))
        if !result.slotName.isEmpty { lines.append(result.slotName) }
        if tabLagNote, case .orca = result.target.host { lines.append(loc("Right after switching Orca tabs, wait 2.5 seconds before pressing a shortcut; the visible tab is read from Orca’s delayed state file.")) }
        return Notice(([result.summary] + lines).joined(separator: "\n"), kind: lines.count > 2 ? .multiline : .result)
    }
    public static func actionLabel(_ id: Int) -> String {
        id <= 9 ? "preset \(id)" : id == effortUp ? "effort up" : "effort down"
    }
    public static func hotkeyLine(_ id: Int) -> String {
        "hotkey " + (id <= 9 ? String(id) : actionLabel(id))
    }
    public static func refusal(id: Int, supported: Bool, busy: Bool, registered: [Int]) -> String? {
        if !supported { return "no supported terminal in front" }
        if busy { return "still switching" }
        if !registered.contains(id) { return "key not registered" }
        return nil
    }
    /// While the app waits for the user's Enter on claude's confirmation, the "Press Enter to confirm" notice stays instead of "Still switching".
    public static func showsStillSwitching(busy: Bool, awaiting: Bool) -> Bool { busy && !awaiting }
    public static func appliedLine(id: Int, result: SwitchResult) -> String {
        "applied \(actionLabel(id)): \(result.logSummary)\(result.confirmed ? "" : " (no confirmation text)") → \(result.target.agent.rawValue)@\(result.target.host.appName)\(result.warning.map { " ⚠️ " + $0 } ?? "")"
    }
    public static func hotkeysLine(previous: [Int], registered: [Int]) -> String? {
        guard previous != registered else { return nil }
        return registered.isEmpty ? "hotkeys off" : "hotkeys on \(registered.map(keyName).joined(separator: ", "))"
    }
    public static func errorPrefix(_ error: Error) -> String {
        if let error = error as? SlashCommandError {
            if error.awaitingUser { return "awaiting confirmation" }
            if error.nothingToDo { return "unchanged" }
        }
        return "failed"
    }
    public static func logLine(_ message: String, date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter(); formatter.timeZone = timeZone
        return "\(formatter.string(from: date)) \(message)\n"
    }

    /// The tray menu's clickable rows, always last and in this order. The tray gives them the command ids 201, 202, … .
    public static var menuActions: [String] {
        [loc("Open presets file"), loc("Open log folder"), loc("Open at login"), loc("Report a Problem…"), loc("Quit Slash Command")]
    }

    public static func menu(config: SlashCommandConfig?, supported: Bool, agent: Agent?, terminal: String? = nil,
                            failures: [Int] = [], warning: String? = nil, appName: String = "Orca",
                            keyLabel: ((HotkeyKey) -> String)? = nil) -> [String] {
        let status = supported ? "\(appName) · \(agent?.displayName ?? loc("Checking…"))\(terminal.map { " · " + displayLabel($0) } ?? "")"
            : loc("No supported terminal in front")
        var lines = [status]
        if let config {
            for number in 1...9 {
                let slot = number <= config.slots.count ? config.slots[number - 1] : nil
                let title = slot?.menuTitle(for: agent)
                let custom = slot?.shortcut != nil ? "  [\(shortcutLabel(config.effectiveShortcut(forSlot: number - 1), keyLabel: keyLabel))]" : ""
                lines.append("\(number)  \(title ?? loc("Not set"))\(custom)")
            }
            if config.effortKeys {
                if config.effortUpShortcut != nil {
                    lines.append("\(loc("Raise Effort"))  [\(shortcutLabel(config.effectiveEffortUpShortcut, keyLabel: keyLabel))]")
                }
                if config.effortDownShortcut != nil {
                    lines.append("\(loc("Lower Effort"))  [\(shortcutLabel(config.effectiveEffortDownShortcut, keyLabel: keyLabel))]")
                }
            }
        } else {
            lines.append(loc("The presets file could not be read — choose Open presets file to fix it."))
        }
        if let warning { lines.append(warning) }
        if !failures.isEmpty {
            let names = failures.map { id -> String in
                if let config, let binding = config.resolvedBindings.first(where: { $0.id == id }) {
                    let isCustom: Bool
                    if id == effortUp {
                        isCustom = config.effortUpShortcut != nil
                    } else if id == effortDown {
                        isCustom = config.effortDownShortcut != nil
                    } else {
                        isCustom = config.slots.indices.contains(id - 1) && config.slots[id - 1].shortcut != nil
                    }
                    if isCustom { return shortcutLabel(binding.hotkey, keyLabel: keyLabel) }
                }
                return keyName(id)
            }
            lines.append(loc("Another app is using these shortcut keys: %@", names.joined(separator: ", ")))
        }
        lines += menuActions
        return lines
    }
}
