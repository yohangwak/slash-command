#if os(Windows)
import WinSDK
import SlashCommandCore

final class HotKeys {
    private(set) var registered: [Int] = []
    private var loggedState: [Int] = []
    private var signature = ""
    private(set) var failed: [Int] = []
    private(set) var warning: String?
    private(set) var activeLayout: HKL?

    /// Resolves a physical `HotkeyKey` to the character printed on that key under `layout` (e.g. QWERTZ / AZERTY).
    static func keyLabel(for key: HotkeyKey, layout: HKL?) -> String {
        if key.windowsVirtualKey != nil { return key.display }
        let vk = MapVirtualKeyExW(key.windowsScanCode, UINT(MAPVK_VSC_TO_VK_EX), layout)
        guard vk != 0 else { return key.display }
        let raw = MapVirtualKeyExW(vk, UINT(MAPVK_VK_TO_CHAR), layout) & 0x7FFF
        guard raw > 0x20, raw != 0x7F, raw < 0x0250, let scalar = UnicodeScalar(raw) else { return key.display }
        return String(scalar).uppercased()
    }

    static func labeler(for layout: HKL?) -> (HotkeyKey) -> String {
        { key in keyLabel(for: key, layout: layout) }
    }

    func update(window: HWND, foreground: Foreground, config: SlashCommandConfig?, retry: Bool = false) {
        let layout = GetKeyboardLayout(GetWindowThreadProcessId(foreground.window, nil))
        // The warning and resolved bindings are part of the signature: a presets-file edit that changes only a custom shortcut or warning must still refresh.
        let bindingSig = config?.resolvedBindings.map { "\($0.id)=\($0.hotkey.modifiers.joined(separator: "+"))+\($0.hotkey.key)" }.joined(separator: ",") ?? ""
        let next = foreground.supported ? "\(bindingSig):\(config.flatMap(WindowsAppModel.modifierWarning(for:)) ?? ""):\(UInt(bitPattern: layout))" : "off"
        guard retry || next != signature else { return }
        clear(window: window)
        signature = next
        guard foreground.supported, let config else { logState(); return }
        activeLayout = layout
        warning = WindowsAppModel.modifierWarning(for: config)
        if let warning { Log.write("hotkeys: \(warning)") }
        let label = HotKeys.labeler(for: layout)
        for binding in config.resolvedBindings {
            if WindowsAppModel.isKeyUnsupportedOnWindows(binding.hotkey.key) {
                Log.write("hotkey skipped \(WindowsAppModel.shortcutLabel(binding.hotkey, keyLabel: label)): reserved by Windows")
                continue
            }
            let modifiers = WindowsAppModel.modifiers(binding.hotkey.modifiers)
            let vk: UInt32
            if let fixedVK = WindowsAppModel.virtualKey(forKey: binding.hotkey.key) {
                vk = fixedVK
            } else if let scanCode = WindowsAppModel.scanCode(forKey: binding.hotkey.key) {
                vk = MapVirtualKeyExW(scanCode, UINT(MAPVK_VSC_TO_VK_EX), layout)
            } else {
                vk = 0
            }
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
