import Carbon.HIToolbox
import Foundation
import SlashCommandCore

/// Global hotkeys for presets (1 … 9) and effort up/down (`=` · `-`, or user-customized keys).
/// Carbon hotkeys are matched by physical key position, so they work regardless of the Korean input state and need no Accessibility permission.
final class HotKeyCenter {
    var onPress: ((Int) -> Void)?
    /// Bindings that could not be registered because another app already holds them (or a key was unsupported).
    private(set) var failed: [HotkeyBinding] = []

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
        for binding in bindings {
            guard let key = binding.hotkey.resolvedKey,
                  SlashCommandConfig.modifiersAreUsable(binding.hotkey.modifiers) else {
                failed.append(binding)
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
            }
        }
        registeredBindings = bindings
    }

    func unregister() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        failed = []
        registeredBindings = []
    }
}
