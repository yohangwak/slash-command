#if os(Windows)
import WinSDK
import SlashCommandCore

final class HotKeys {
    private(set) var registered: [Int] = []
    private var loggedState: [Int] = []
    private var signature = ""
    private(set) var failed: [Int] = []
    private(set) var warning: String?

    func update(window: HWND, foreground: Foreground, config: SlashCommandConfig?, retry: Bool = false) {
        // The warning and resolved bindings are part of the signature: a presets-file edit that changes only a custom shortcut or warning must still refresh.
        let bindingSig = config?.resolvedBindings.map { "\($0.id)=\($0.hotkey.modifiers.joined(separator: "+"))+\($0.hotkey.key)" }.joined(separator: ",") ?? ""
        let next = foreground.supported ? "\(bindingSig):\(config.flatMap(WindowsAppModel.modifierWarning(for:)) ?? ""):\(UInt(bitPattern: GetKeyboardLayout(GetWindowThreadProcessId(foreground.window, nil))))" : "off"
        guard retry || next != signature else { return }
        clear(window: window)
        signature = next
        guard foreground.supported, let config else { logState(); return }
        warning = WindowsAppModel.modifierWarning(for: config)
        if let warning { Log.write("hotkeys: \(warning)") }
        let layout = GetKeyboardLayout(GetWindowThreadProcessId(foreground.window, nil))
        for binding in config.resolvedBindings {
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
                Log.write("hotkey registration failed \(WindowsAppModel.shortcutLabel(binding.hotkey)): \(GetLastError())")
            }
        }
        logState()
    }

    private func clear(window: HWND) {
        for id in registered { UnregisterHotKey(window, Int32(id)) }
        registered = []; failed = []; warning = nil; signature = ""
    }
    func unregister(window: HWND) { clear(window: window); logState() }
    private func logState() {
        guard let line = WindowsAppModel.hotkeysLine(previous: loggedState, registered: registered) else { return }
        loggedState = registered
        Log.write(line)
    }
}
#endif
