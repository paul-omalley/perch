import AppKit
import Carbon.HIToolbox
import RemapperCore

/// Keystrokes: watches the keyboard (a listen-only tap, so nothing is changed or swallowed), shows the keys as key caps on screen, and plays
/// keyboard sounds. Nothing typed is ever kept: a key goes into the model that decides what is showing, and is forgotten when it fades.
/// While macOS has secure input on (a password field), nothing is shown or heard at all.
final class KeystrokeService {
    static let shared = KeystrokeService()

    private var settings = KeystrokeSettings()
    private var model = KeystrokeModel()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var screens: [CGDirectDisplayID: (window: OverlayWindow, view: KeyCapsView)] = [:]
    private var expiry: Timer?
    private var cleanup: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    private var shownDisplay: KeystrokeDisplay?
    private var started = false

    var isOn: Bool { settings.enabled }

    // MARK: Settings

    func apply(_ new: KeystrokeSettings) {
        let s = new.clamped
        let wasEnabled = settings.enabled
        let old = settings
        settings = s
        if old.toggleKeyCode != s.toggleKeyCode || old.toggleModifiers != s.toggleModifiers || !started {
            GlobalHotKey.keystrokes.register(keyCode: s.toggleKeyCode, modifiers: s.toggleModifiers)
        }
        started = true
        model.mode = s.displayMode
        model.duration = s.duration
        guard s.enabled else {
            if wasEnabled || tap != nil { stopWatching() }
            return
        }
        startWatching()
        let sounds = s.soundEnabled
        KeySoundPlayer.shared.setRunning(sounds)
        if sounds { KeySoundPlayer.shared.use(pack: s.soundPack) }
        // A change to the look takes effect on what is showing now.
        screens.values.forEach { $0.view.clear() }
        shownDisplay = nil
        refresh()
    }

    // MARK: The tap

    private func startWatching() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue) | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let service = Unmanaged<KeystrokeService>.fromOpaque(info).takeUnretainedValue()
            service.handle(type, event)
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                                           callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.info("keystrokes: could not watch the keyboard (Input Monitoring is needed)")
            return
        }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.dropWindows()
            self?.refresh()
        }
    }

    private func stopWatching() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        model.reset()
        expiry?.invalidate()
        KeySoundPlayer.shared.setRunning(false)
        dropWindows()
    }

    // MARK: Keys

    /// The device-dependent bit that says one particular modifier key is down.
    private static func modifierMask(_ code: Int) -> UInt64 {
        switch code {
        case 59: return 0x1; case 62: return 0x2000
        case 56: return 0x2; case 60: return 0x4
        case 55: return 0x8; case 54: return 0x10
        case 58: return 0x20; case 61: return 0x40
        case 63: return 0x800000
        default: return 0
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        // Nothing is shown or heard while a password field has the keyboard.
        if IsSecureEventInputEnabled() { if shownDisplay != nil { model.reset(); refresh() }; return }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let now = CACurrentMediaTime()
        switch type {
        case .keyDown:
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if !isRepeat { play(code, down: true) }
            if settings.showKeys {
                model.keyDown(code, characters: NSEvent(cgEvent: event)?.charactersIgnoringModifiers, isRepeat: isRepeat, at: now)
                refresh()
            }
        case .keyUp:
            play(code, down: false)
        case .flagsChanged:
            if code == 57 {                                          // caps lock is a toggle: show it as a key
                play(code, down: true)
                if settings.showKeys { model.keyDown(code, characters: nil, at: now); refresh() }
                return
            }
            guard KeyCaps.isModifier(code), code != 63 else { return }
            let down = event.flags.rawValue & Self.modifierMask(code) != 0
            play(code, down: down)
            if settings.showKeys { model.modifier(code, down: down, at: now); refresh() }
        default:
            break
        }
    }

    private func play(_ code: Int, down: Bool) {
        guard settings.soundEnabled, down || settings.keyUpSounds else { return }
        if settings.returnBell, KeyboardSoundPacks.isReturnKey(code), KeySoundPlayer.shared.hasBell {
            KeySoundPlayer.shared.playBell(down: down, volume: settings.soundVolume)            // the bell takes the place of Return's usual sound
            return
        }
        KeySoundPlayer.shared.play(keyCode: code, down: down, volume: settings.soundVolume, spread: settings.soundSpread)
    }

    // MARK: Showing

    /// Testing only: put some key caps on screen in the given look, without any keys being pressed.
    func demoShow(_ caps: [KeyCap], settings s: KeystrokeSettings, generation: Int) {
        settings = s.clamped
        let display = KeystrokeDisplay(caps: caps, generation: generation)
        shownDisplay = display
        for screen in targetScreens() {
            guard let id = Self.id(of: screen) else { continue }
            let entry = screens[id] ?? makeWindow(for: screen, id: id)
            entry.view.configure(settings: settings, accent: .controlAccentColor, scale: screen.backingScaleFactor, safeArea: safeArea(of: screen))
            entry.window.orderFrontRegardless()
            entry.view.show(display)
        }
    }

    func demoClear() { dropWindows() }

    /// Make the screens show what the model says, and come back when it is time for it to go.
    private func refresh() {
        let now = CACurrentMediaTime()
        let display = settings.showKeys ? model.display(at: now) : nil
        expiry?.invalidate()
        if let left = model.timeLeft(at: now), display != nil {
            expiry = Timer.scheduledTimer(withTimeInterval: left + 0.02, repeats: false) { [weak self] _ in self?.refresh() }
        }
        if display == nil && shownDisplay == nil { return }
        shownDisplay = display
        guard let display else {
            screens.values.forEach { $0.view.hide() }
            scheduleCleanup()
            return
        }
        cleanup?.cancel()
        let targets = targetScreens()
        // A screen that is no longer a target lets go; the targets show.
        for (id, entry) in screens where !targets.contains(where: { Self.id(of: $0) == id }) { entry.view.hide() }
        for screen in targets {
            guard let id = Self.id(of: screen) else { continue }
            let entry = screens[id] ?? makeWindow(for: screen, id: id)
            entry.view.configure(settings: settings, accent: .controlAccentColor, scale: screen.backingScaleFactor, safeArea: safeArea(of: screen))
            entry.window.orderFrontRegardless()
            entry.view.show(display)
        }
    }

    private func targetScreens() -> [NSScreen] {
        switch settings.screens {
        case .all: return NSScreen.screens
        case .main: return [NSScreen.screens.first].compactMap { $0 }
        case .pointer:
            let p = NSEvent.mouseLocation
            return [NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main].compactMap { $0 }
        }
    }

    private static func id(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    private func safeArea(of screen: NSScreen) -> CGRect {
        let v = screen.visibleFrame
        return CGRect(x: v.minX - screen.frame.minX, y: v.minY - screen.frame.minY, width: v.width, height: v.height).insetBy(dx: 28, dy: 28)
    }

    private func makeWindow(for screen: NSScreen, id: CGDirectDisplayID) -> (window: OverlayWindow, view: KeyCapsView) {
        let window = OverlayWindow(screen: screen)
        let view = KeyCapsView(frame: CGRect(origin: .zero, size: screen.frame.size))
        window.contentView = view
        window.alphaValue = 1
        screens[id] = (window, view)
        return (window, view)
    }

    /// Take the windows off screen a moment after the last key has faded, so nothing sits over the screen for no reason.
    private func scheduleCleanup() {
        cleanup?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.shownDisplay == nil else { return }
            self.screens.values.forEach { $0.window.orderOut(nil) }
        }
        cleanup = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func dropWindows() {
        cleanup?.cancel()
        screens.values.forEach { $0.view.clear(); $0.window.orderOut(nil); $0.window.close() }
        screens = [:]
        shownDisplay = nil
    }
}
