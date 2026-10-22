import AppKit
import Carbon.HIToolbox

/// One system-wide shortcut that works whichever app is in front, with no extra permission (Carbon's hot key API).
final class GlobalHotKey {
    static let shared = GlobalHotKey()

    var onPress: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    /// Register the shortcut (replacing any earlier one), or clear it with a nil key code.
    func register(keyCode: Int?, modifiers: [String]) {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        guard let keyCode else { return }
        installHandlerIfNeeded()
        var carbon: UInt32 = 0
        if modifiers.contains("command") { carbon |= UInt32(cmdKey) }
        if modifiers.contains("option") { carbon |= UInt32(optionKey) }
        if modifiers.contains("control") { carbon |= UInt32(controlKey) }
        if modifiers.contains("shift") { carbon |= UInt32(shiftKey) }
        let id = EventHotKeyID(signature: OSType(0x50524E47), id: 1)             // 'PRNG'
        var out: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), carbon, id, GetApplicationEventTarget(), 0, &out)
        if status == noErr { ref = out } else { Log.info("could not register the cursor ring shortcut (status \(status)); another app may be using it") }
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { GlobalHotKey.shared.onPress?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
