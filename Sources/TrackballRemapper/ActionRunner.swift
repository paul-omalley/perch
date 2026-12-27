import AppKit
import CoreGraphics
import Foundation

/// Posts synthetic keyboard events. Every event we create is tagged in the
/// source-userData field so our own event tap recognises and ignores it, which
/// is the same loop guard ELECOM's agent uses.
enum ActionRunner {
    /// "TRBMR" in ASCII.
    static let sourceTag: Int64 = 0x5452424D52

    static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == sourceTag
    }

    static func flags(for modifiers: [String]?) -> CGEventFlags {
        var result: CGEventFlags = []
        for name in modifiers ?? [] {
            switch name.lowercased() {
            case "command", "cmd": result.insert(.maskCommand)
            case "shift": result.insert(.maskShift)
            case "option", "alt": result.insert(.maskAlternate)
            case "control", "ctrl": result.insert(.maskControl)
            case "fn": result.insert(.maskSecondaryFn)
            default: Log.info("unknown modifier '\(name)' in config")
            }
        }
        return result
    }

    /// Set while an action chosen by modifier keys is posted, so those keys do not join it.
    nonisolated(unsafe) static var ignoreHeldModifiers = false

    /// Press goes down on button down and up on button up, so a held button holds
    /// the shortcut.
    static func postKey(keyCode: Int, modifiers: [String]?, down: Bool) {
        postKey(keyCode: keyCode, flags: flags(for: modifiers), down: down)
    }

    /// The same with the flags already worked out, which is what a macro holding its own modifier keys needs. `modifierKey` posts
    /// it as a modifier changing (Shift going down or up) rather than as a key.
    static func postKey(keyCode: Int, flags base: CGEventFlags, down: Bool, modifierKey: Bool = false) {
        guard let event = CGEvent(keyboardEventSource: nil,
                                  virtualKey: CGKeyCode(keyCode),
                                  keyDown: down) else { return }
        if modifierKey { event.type = .flagsChanged }
        var f = base
        // Real arrow, Home/End and Page keys carry the Fn flag (arrows also the numeric
        // pad flag). Without them a synthetic Ctrl+Up is not recognised as the
        // Mission Control hotkey, which is why Button 7 originally did nothing.
        if (123...126).contains(keyCode) { f.insert([.maskSecondaryFn, .maskNumericPad]) }
        if [115, 116, 117, 119, 121].contains(keyCode) { f.insert(.maskSecondaryFn) }
        event.flags = f
        event.setIntegerValueField(.eventSourceUserData, value: sourceTag)
        event.post(tap: .cghidEventTap)
    }
}

// MARK: - More actions

extension ActionRunner {
    /// Click a mouse button at the current pointer position. Down on press and up on
    /// release, so holding the ELECOM button holds the click (dragging works).
    /// Buttons: 0 left, 1 right, 2 middle, 3 back, 4 forward.
    static func postMouseClick(button: Int, down: Bool, clickState: Int = 1) {
        guard let location = CGEvent(source: nil)?.location else { return }
        let type: CGEventType
        let cgButton: CGMouseButton
        switch button {
        case 0: type = down ? .leftMouseDown : .leftMouseUp; cgButton = .left
        case 1: type = down ? .rightMouseDown : .rightMouseUp; cgButton = .right
        default: type = down ? .otherMouseDown : .otherMouseUp; cgButton = .center
        }
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type,
                              mouseCursorPosition: location, mouseButton: cgButton) else { return }
        e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
        e.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
        if ignoreHeldModifiers { e.flags = [] }
        e.setIntegerValueField(.eventSourceUserData, value: sourceTag)
        e.post(tap: .cghidEventTap)
    }

    static func postDoubleClick(button: Int) {
        for state in 1...2 {
            postMouseClick(button: button, down: true, clickState: state)
            postMouseClick(button: button, down: false, clickState: state)
        }
    }

    /// Media and display keys are not ordinary key codes; they are system-defined
    /// events carrying a key type and an up/down flag.
    private static let mediaKeyTypes: [String: Int] = [
        "volumeUp": 0, "volumeDown": 1, "brightnessUp": 2, "brightnessDown": 3,
        "mute": 7, "playPause": 16, "next": 17, "previous": 18,
    ]

    static func postMediaKey(_ name: String) {
        guard let type = mediaKeyTypes[name] else {
            Log.info("unknown media key '\(name)'")
            return
        }
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = (type << 16) | ((down ? 0xA : 0xB) << 8)
            guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                                                 timestamp: 0, windowNumber: 0, context: nil,
                                                 subtype: 8, data1: data1, data2: -1)?.cgEvent else { continue }
            event.setIntegerValueField(.eventSourceUserData, value: sourceTag)
            event.post(tap: .cghidEventTap)
        }
    }

    /// Open an app, file or web page.
    static func open(_ target: String) {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let scheme = url.scheme, scheme.count > 1 {
            NSWorkspace.shared.open(url)               // http(s)://, mailto:, a custom app scheme
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath))
        }
    }

    /// Run a shell command as you. The command comes from your own config file.
    static func runShell(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", command]
        process.terminationHandler = { p in
            if p.terminationStatus != 0 { Log.info("shell command exited with status \(p.terminationStatus)") }
        }
        do { try process.run() } catch { Log.info("could not run shell command: \(error.localizedDescription)") }
    }

    /// Type text by sending it as Unicode, so it does not depend on the keyboard layout.
    static func typeText(_ text: String) {
        for scalar in text.unicodeScalars {
            let units = Array(String(scalar).utf16)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { continue }
                e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                if ignoreHeldModifiers { e.flags = [] }
                e.setIntegerValueField(.eventSourceUserData, value: sourceTag)
                e.post(tap: .cghidEventTap)
            }
        }
    }

    /// One burst of scrolling in lines (as a mouse wheel sends it): positive y is up, positive x is right. For macros.
    static func postScrollLines(x: Int, y: Int) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                              wheel1: Int32(clamping: y), wheel2: Int32(clamping: -x), wheel3: 0) else { return }
        if ignoreHeldModifiers { e.flags = [] }
        e.setIntegerValueField(.eventSourceUserData, value: sourceTag)
        e.post(tap: .cghidEventTap)
    }

    /// One notch of scrolling in a direction.
    static func postScrollStep(_ direction: String, pixels: Int32 = 60) {
        var vertical: Int32 = 0, horizontal: Int32 = 0
        switch direction {
        case "up": vertical = pixels
        case "down": vertical = -pixels
        case "left": horizontal = pixels
        case "right": horizontal = -pixels
        default: return
        }
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                              wheel1: vertical, wheel2: horizontal, wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if ignoreHeldModifiers { e.flags = [] }
        e.setIntegerValueField(.eventSourceUserData, value: sourceTag)
        e.post(tap: .cghidEventTap)
    }
}
