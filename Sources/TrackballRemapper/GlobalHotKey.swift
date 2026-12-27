import AppKit
import Carbon.HIToolbox

/// A system-wide shortcut that works whichever app is in front, with no extra permission (Carbon's hot key API). One instance per shortcut.
final class GlobalHotKey {
    /// The cursor ring's shortcut.
    static let shared = GlobalHotKey(id: 1, name: "cursor ring")
    /// The Keystrokes shortcut.
    static let keystrokes = GlobalHotKey(id: 2, name: "Keystrokes")
    /// The Keep Awake, Hide Desktop, Focus Dim and Mirror shortcuts.
    static let keepAwake = GlobalHotKey(id: 3, name: "Keep Awake")
    static let hideDesktop = GlobalHotKey(id: 4, name: "Hide Desktop")
    static let focusDim = GlobalHotKey(id: 5, name: "Focus Dim")
    static let mirror = GlobalHotKey(id: 6, name: "Mirror")
    /// The Mouse Jump map.
    static let mouseJump = GlobalHotKey(id: 7, name: "Mouse Jump")
    /// Pin or unpin the front window (Always On Top).
    static let alwaysOnTop = GlobalHotKey(id: 8, name: "Always On Top")
    /// Zoom, Draw and the break timer.
    static let zoomStill = GlobalHotKey(id: 9, name: "Zoom")
    static let zoomDraw = GlobalHotKey(id: 10, name: "Draw")
    static let breakTimer = GlobalHotKey(id: 11, name: "Break timer")
    /// The teleprompter's eight shortcuts.
    static let teleprompterShow = GlobalHotKey(id: 12, name: "Teleprompter show")
    static let teleprompterPlayPause = GlobalHotKey(id: 13, name: "Teleprompter play and pause")
    static let teleprompterFaster = GlobalHotKey(id: 14, name: "Teleprompter faster")
    static let teleprompterSlower = GlobalHotKey(id: 15, name: "Teleprompter slower")
    static let teleprompterBack = GlobalHotKey(id: 16, name: "Teleprompter back a sentence")
    static let teleprompterNextSection = GlobalHotKey(id: 17, name: "Teleprompter next section")
    static let teleprompterVoice = GlobalHotKey(id: 18, name: "Teleprompter voice")
    static let teleprompterClickThrough = GlobalHotKey(id: 19, name: "Teleprompter click-through")
    /// The cheat sheet, shown while the shortcut is held.
    static let cheatSheet = GlobalHotKey(id: 20, name: "Cheat sheet")

    /// Live draw, and its switch between drawing and click-through.
    static let liveDraw = GlobalHotKey(id: 21, name: "Live draw")
    static let liveDrawThrough = GlobalHotKey(id: 22, name: "Live draw click-through")

    /// Screen share covers.
    static let coverBoxes = GlobalHotKey(id: 23, name: "Cover boxes")
    static let privacyCurtain = GlobalHotKey(id: 24, name: "Privacy curtain")

    private static var instances: [UInt32: GlobalHotKey] = [:]
    private static var handlerInstalled = false

    /// Held: push-to-talk and push-to-mute.
    static let talk = GlobalHotKey(id: 25, name: "Push-to-talk")
    static let micMute = GlobalHotKey(id: 26, name: "Push-to-mute")

    var onPress: (() -> Void)?
    /// For a shortcut that is held: called when it is let go.
    var onRelease: (() -> Void)?
    private let id: UInt32
    private let name: String
    private var ref: EventHotKeyRef?

    private init(id: UInt32, name: String) {
        self.id = id; self.name = name
        Self.instances[id] = self
    }

    /// Register the shortcut (replacing any earlier one), or clear it with a nil key code.
    func register(keyCode: Int?, modifiers: [String]) {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        guard let keyCode else { return }
        Self.installHandlerIfNeeded()
        var carbon: UInt32 = 0
        if modifiers.contains("command") { carbon |= UInt32(cmdKey) }
        if modifiers.contains("option") { carbon |= UInt32(optionKey) }
        if modifiers.contains("control") { carbon |= UInt32(controlKey) }
        if modifiers.contains("shift") { carbon |= UInt32(shiftKey) }
        let hotKeyID = EventHotKeyID(signature: OSType(0x50524E47), id: id)             // 'PRNG'
        var out: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), carbon, hotKeyID, GetApplicationEventTarget(), 0, &out)
        if status == noErr { ref = out } else { Log.info("could not register the \(name) shortcut (status \(status)); another app may be using it") }
    }

    private static func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let released = GetEventKind(event) == UInt32(kEventHotKeyReleased)
            DispatchQueue.main.async {
                let key = GlobalHotKey.instances[hotKeyID.id]
                if released { key?.onRelease?() } else { key?.onPress?() }
            }
            return noErr
        }, specs.count, &specs, nil, nil)
    }
}
