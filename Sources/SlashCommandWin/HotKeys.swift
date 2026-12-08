#if os(Windows)
import Foundation
import WinSDK
import SlashCommandCore

final class HotKeys {
    private(set) var registered: [Int] = []
    private var loggedState: [Int] = []
    private var signature = ""
    private(set) var failed: [Int] = []
    private(set) var warning: String?
    private(set) var activeLayout: HKL?

    /// Resolves the Win32 virtual-key code registered for `key` under `layout`.
    static func virtualKey(for key: HotkeyKey, layout: HKL?) -> UInt32 {
        if let fixedVK = key.windowsVirtualKey { return fixedVK }
        return MapVirtualKeyExW(key.windowsScanCode, UINT(MAPVK_VSC_TO_VK_EX), layout)
    }

    static func virtualKeyResolver(for layout: HKL?) -> (HotkeyKey) -> UInt32 {
        { key in virtualKey(for: key, layout: layout) }
    }

    /// Resolves a physical `HotkeyKey` to the character printed on that key under `layout` (including non-Latin layouts like Russian)
    /// using `ToUnicodeEx` with flag `1 << 2` (do not alter dead-key state).
    static func keyLabel(for key: HotkeyKey, layout: HKL?) -> String {
        if key.isFunctionKey { return key.display }
        let vk = virtualKey(for: key, layout: layout)
        guard vk != 0 else { return key.display }
        var state = [BYTE](repeating: 0, count: 256)
        var buffer = [WCHAR](repeating: 0, count: 8)
        let count = ToUnicodeEx(vk, key.windowsScanCode, &state, &buffer, Int32(buffer.count), UINT(1 << 2), layout)
        // A negative return value indicates a dead key (e.g. `´` on German layout); `buffer` still receives its spacing glyph.
        guard count != 0 else { return key.display }
        let length = min(abs(Int(count)), buffer.count)
        let units = buffer.prefix(length).prefix(while: { $0 != 0 })
        let text = String(decoding: units, as: UTF16.self)
        guard !text.isEmpty,
              text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespacesAndNewlines.contains($0) }) else {
            return key.display
        }
        return text.uppercased()
    }

    static func labeler(for layout: HKL?) -> (HotkeyKey) -> String {
        { key in keyLabel(for: key, layout: layout) }
    }

    func update(window: HWND, foreground: Foreground, config: SlashCommandConfig?, retry: Bool = false) {
        let layout = GetKeyboardLayout(GetWindowThreadProcessId(foreground.window, nil))
        // The warning and resolved bindings are part of the signature: a presets-file edit that changes only a custom shortcut or warning must still refresh.
        let bindingSig = config?.resolvedBindings.map { "\($0.id)=\($0.hotkey.modifiers.joined(separator: "+"))+\($0.hotkey.key)" }.joined(separator: ",") ?? ""
        let reservedSig = config.flatMap(WindowsAppModel.reservedKeyWarning(for:)) ?? ""
        let next = foreground.supported ? "\(bindingSig):\(config.flatMap(WindowsAppModel.modifierWarning(for:)) ?? ""):\(reservedSig):\(UInt(bitPattern: layout))" : "off"
        guard retry || next != signature else { return }
        clear(window: window)
        signature = next
        guard foreground.supported, let config else { logState(); return }
        activeLayout = layout
        warning = WindowsAppModel.modifierWarning(for: config)
        if let warning { Log.write("hotkeys: \(warning)") }
        if let reserved = WindowsAppModel.reservedKeyWarning(for: config) { Log.write("hotkeys: \(reserved)") }
        let label = HotKeys.labeler(for: layout)
        for binding in config.resolvedBindings {
            if WindowsAppModel.isKeyUnsupportedOnWindows(binding.hotkey.key) {
                Log.write("hotkey skipped \(WindowsAppModel.shortcutLabel(binding.hotkey, keyLabel: label)): reserved by Windows")
                continue
            }
            let modifiers = WindowsAppModel.modifiers(binding.hotkey.modifiers)
            let vk = binding.hotkey.resolvedKey.map { HotKeys.virtualKey(for: $0, layout: layout) } ?? 0
            if vk != 0, RegisterHotKey(window, Int32(binding.id), modifiers.flags, vk) {
                registered.append(binding.id)
            } else {
                failed.append(binding.id)
                Log.write("hotkey registration failed \(WindowsAppModel.shortcutLabel(binding.hotkey, keyLabel: label)): \(GetLastError())")
            }
        }
        logState()
    }

    private func clear(window: HWND) {
        for id in registered { UnregisterHotKey(window, Int32(id)) }
        registered = []; failed = []; warning = nil; signature = ""; activeLayout = nil
    }
    func unregister(window: HWND) { clear(window: window); logState() }
    private func logState() {
        guard let line = WindowsAppModel.hotkeysLine(previous: loggedState, registered: registered) else { return }
        loggedState = registered
        Log.write(line)
    }
}
#endif
