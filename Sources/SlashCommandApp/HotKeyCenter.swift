import Carbon.HIToolbox
import Foundation
import SlashCommandCore

/// Resolves the visible character for a physical `HotkeyKey` under macOS's current ASCII-capable keyboard layout.
/// On QWERTZ/AZERTY layouts this shows the letter printed on that physical key (`⌃Y` instead of `⌃Z`), while non-Latin
/// IMEs (Korean, Japanese, Chinese) fall back cleanly to the active ASCII layout.
enum KeyboardLayoutLabel {
    static func display(for key: HotkeyKey) -> String {
        guard let text = translated(key) else { return key.display }
        return text.uppercased()
    }

    static func menuKeyEquivalent(for key: HotkeyKey) -> String {
        if key.isFunctionKey, let number = Int(key.name.dropFirst()), (1...12).contains(number),
           let scalar = UnicodeScalar(0xF704 + (number - 1)) { // NSF1FunctionKey == 0xF704
            return String(scalar)
        }
        guard let text = translated(key) else { return key.name }
        return text.lowercased()
    }

    static func macDisplay(for hotkey: Hotkey) -> String {
        hotkey.macDisplay(keyLabel: display(for:))
    }

    private static func translated(_ key: HotkeyKey) -> String? {
        guard Thread.isMainThread, !key.isFunctionKey else { return nil }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = UCKeyTranslate(layout,
                                    UInt16(key.carbonKeyCode),
                                    UInt16(kUCKeyActionDisplay),
                                    0,
                                    UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                    &deadKeyState,
                                    chars.count,
                                    &length,
                                    &chars)
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: chars, count: length)
        guard !text.isEmpty,
              text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespacesAndNewlines.contains($0) }) else {
            return nil
        }
        return text
    }
}

/// Global hotkeys for presets (1 … 9) and effort up/down (`=` · `-`, or user-customized keys).
/// Carbon hotkeys are matched by physical key position, so they work regardless of the Korean input state and need no Accessibility permission.
final class HotKeyCenter {
    enum FailureKind: Equatable {
        case takenByAnotherApp
        case unsupportedKey
    }

    struct FailedBinding: Equatable {
        let binding: HotkeyBinding
        let kind: FailureKind
    }

    var onPress: ((Int) -> Void)?
    /// Bindings that could not be registered during the currently active session.
    private(set) var failed: [HotkeyBinding] = []
    /// Last known registration failures (preserved across `unregister()` so Settings and the menu still show conflicts when switching out of a terminal).
    private(set) var lastFailed: [FailedBinding] = []

    private var refs: [EventHotKeyRef] = []
    private(set) var registeredBindings: [HotkeyBinding] = []
    private var handler: EventHandlerRef?

    /// The number passed to `onPress`: 1 … 9 are presets, the two below are one effort step.
    static let effortUp = SlashCommandConfig.effortUpID
    static let effortDown = SlashCommandConfig.effortDownID

    private static let signature: OSType = 0x534C_434D // 'SLCM'

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr else { return status }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
            center.onPress?(Int(id.id))
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// With `retry`, register again even if the settings are the same, to retry keys that could not be taken earlier because another app held them.
    func register(bindings: [HotkeyBinding], retry: Bool = false) {
        guard retry || bindings != registeredBindings else { return }
        unregister()
        let masks = ["shift": shiftKey, "option": optionKey, "control": controlKey, "command": cmdKey]
        var currentFailed: [FailedBinding] = []
        for binding in bindings {
            guard let key = binding.hotkey.resolvedKey,
                  SlashCommandConfig.modifiersAreUsable(binding.hotkey.modifiers) else {
                failed.append(binding)
                currentFailed.append(FailedBinding(binding: binding, kind: .unsupportedKey))
                continue
            }
            let mask = binding.hotkey.modifiers.compactMap { masks[$0] }.reduce(0, |)
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: HotKeyCenter.signature, id: UInt32(binding.id))
            let status = RegisterEventHotKey(key.carbonKeyCode, UInt32(mask), id, GetEventDispatcherTarget(), 0, &ref)
            if status == noErr, let ref {
                refs.append(ref)
            } else {
                failed.append(binding)
                currentFailed.append(FailedBinding(binding: binding, kind: .takenByAnotherApp))
            }
        }
        lastFailed = currentFailed
        registeredBindings = bindings
    }

    func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        failed = []
        registeredBindings = []
    }
}
