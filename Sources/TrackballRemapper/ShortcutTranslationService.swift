import AppKit
import SwiftUI
import RemapperCore

/// Watches the keyboard while "Windows-style shortcuts" is on and rewrites Control chords to Command. A preference of this Mac, never synced.
final class ShortcutTranslationService {
    static let shared = ShortcutTranslationService()
    static let enabledKey = "translateShortcuts"
    static let exclusionsKey = "translateShortcutsExclusions"
    static let changesKey = "translateShortcutsChanges"

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var observer: NSObjectProtocol?
    private var retrying = false
    private var isPaused: () -> Bool = { false }
    /// Keys being held that went down translated, so they come up the same way.
    private var held: [Int: ShortcutTranslation.Chord] = [:]

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    func start(isPaused: @escaping () -> Bool) {
        self.isPaused = isPaused
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.apply()
        }
        apply()
    }

    private func apply() {
        if Self.isEnabled { startWatching() } else { stopWatching() }
    }

    private func startWatching() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            Unmanaged<ShortcutTranslationService>.fromOpaque(info).takeUnretainedValue().handle(type, event)
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.info("shortcut translation: could not watch the keyboard (Accessibility is needed)")
            // Granting the permission tells nobody, so try again shortly while the switch is on.
            if !retrying {
                retrying = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.retrying = false; self?.apply() }
            }
            return
        }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func stopWatching() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        held = [:]
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard event.getIntegerValueField(.eventSourceUserData) != ActionRunner.sourceTag else { return }
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        var chord: ShortcutTranslation.Chord?
        // Letters are matched by what the keyboard layout types, so Control+A on AZERTY is not mistaken for Control+Q.
        let typed = NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.lowercased()
        let letter = typed.flatMap { $0.count == 1 && $0.first?.isLetter == true ? ShortcutTranslation.keyCode(forLetter: $0) : nil } ?? key
        if type == .keyDown {
            chord = isPaused() ? nil : ShortcutTranslation.translate(
                keyCode: letter, control: flags.contains(.maskControl), shift: flags.contains(.maskShift),
                command: flags.contains(.maskCommand), option: flags.contains(.maskAlternate),
                app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                exclusions: UserDefaults.standard.string(forKey: Self.exclusionsKey) ?? ShortcutTranslation.defaultExclusions,
                changes: UserDefaults.standard.string(forKey: Self.changesKey) ?? "")
            // A chord on the same letter keeps the key that was pressed.
            if let c = chord, c.keyCode == letter { chord = .init(keyCode: key, modifiers: c.modifiers) }
            held[key] = chord
        } else {
            chord = held.removeValue(forKey: key)
        }
        guard let chord else { return }
        var changed = flags
        for (name, flag) in [("control", CGEventFlags.maskControl), ("command", .maskCommand), ("shift", .maskShift), ("option", .maskAlternate)] {
            if chord.modifiers.contains(name) { changed.insert(flag) } else { changed.remove(flag) }
        }
        event.flags = changed
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(chord.keyCode))
    }
}

/// The switch and the list of apps to leave alone, on the Perch Settings page.
struct ShortcutTranslationSection: View {
    @AppStorage(ShortcutTranslationService.enabledKey) private var enabled = false
    @AppStorage(ShortcutTranslationService.exclusionsKey) private var exclusions = ShortcutTranslation.defaultExclusions

    @AppStorage(ShortcutTranslationService.changesKey) private var changes = ""

    var body: some View {
        MaterialSettingsSection("Windows-style shortcuts", footer: "Control with C, V, X, Z, A, S, F, N, O, P, T or W acts as Command, and Control+Y redoes. In a terminal, hold Shift too; Control+C still interrupts.") {
            MaterialSwitchItem("Use Windows-style shortcuts", isOn: $enabled)
            MaterialListBlock { MaterialTextField(text: $exclusions, label: "Apps to leave alone (bundle identifiers)") }
            MaterialListBlock { MaterialTextField(text: $changes, label: "Your own keys", supporting: "For example r=cmd+r, shift+s=none. The left side is pressed with Control.") }
        }
    }
}
