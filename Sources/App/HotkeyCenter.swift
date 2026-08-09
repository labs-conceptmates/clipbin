import AppKit
import Carbon.HIToolbox

/// Carbon's `RegisterEventHotKey`, not an `NSEvent` global monitor. A monitor only ever sees keys
/// once the user has granted Input Monitoring in System Settings — until then it stays silent and
/// the shortcuts simply don't work, with nothing on screen to say why. A registered hot key needs
/// no permission at all, fires while any app is focused, and stops the key from reaching that app.
final class HotkeyCenter {
    static let shared = HotkeyCenter()

    private var refs: [EventHotKeyRef] = []
    fileprivate var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?
    private var suspended = false
    private var bindings: [(Shortcut, () -> Void)] = []

    private init() {}

    func register(_ bindings: [(Shortcut, () -> Void)]) {
        self.bindings = bindings
        guard !suspended else { return }
        unregisterAll()
        installHandler()
        for (index, binding) in bindings.enumerated() {
            let id = UInt32(index + 1)                 // 0 would be indistinguishable from unset
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(binding.0.keyCode, carbonModifiers(binding.0.modifiers),
                                             EventHotKeyID(signature: 0x434C5042 /* "CLPB" */, id: id),
                                             GetApplicationEventTarget(), 0, &ref)
            // Already taken by another app (or by macOS itself) — that combination just won't fire.
            // Nothing to recover from, and a dialog per launch would be worse than the silence.
            guard status == noErr, let ref else { continue }
            refs.append(ref)
            actions[id] = binding.1
        }
    }

    /// The recorder has to be able to see a combination that is already registered — a live hot key
    /// swallows the key press before any monitor in this app runs.
    func suspend() {
        suspended = true
        unregisterAll()
    }

    func resume() {
        suspended = false
        register(bindings)
    }

    private func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
        actions.removeAll()
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            HotkeyCenter.shared.actions[id.id]?()
            return noErr
        }, 1, &spec, nil, &handler)
    }

    private func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option)  { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift)   { carbon |= UInt32(shiftKey) }
        return carbon
    }
}
