import AppKit
import RemapperCore

/// The cursor ring: one small click-through window that follows the pointer, reacts to the buttons, hides when asked, turns into a magnifier while a
/// key is held, and can be switched on and off from the menu, a shortcut or a button. It holds no window and watches no events while it is off.
final class CursorRingService {
    static let shared = CursorRingService()

    private var settings = RingSettings()
    private var window: NSWindow?
    private var graphics: RingGraphics?
    private var monitors: [Any] = []
    private var tickTimer: Timer?
    private var suppressed = 0
    private var lastMove = CACurrentMediaTime()
    private var windowSide: CGFloat = 0
    private var shownAlpha: Double = -1
    private var buttonsDown = false
    private var lastPulse = CACurrentMediaTime()

    // The magnifier opened by holding a key.
    /// The lens's zoom was changed with the wheel, a two-finger scroll or a pinch: the app saves it as the ring's zoom setting.
    var onZoomChanged: ((Double) -> Void)?

    private var lens: OverlaySession?
    private var lensToken = 0
    private var lensKeyDown = false

    var isOn: Bool { settings.alwaysOn }

    /// A new setting arrived (the settings window, a sync, a menu choice).
    func apply(_ new: RingSettings) {
        let old = settings
        settings = new.clamped
        if old.toggleKeyCode != settings.toggleKeyCode || old.toggleModifiers != settings.toggleModifiers { GlobalHotKey.shared.register(keyCode: settings.toggleKeyCode, modifiers: settings.toggleModifiers) }
        if old.magnifierKey != settings.magnifierKey || !settings.magnifierEnabled { endLens() }
        refresh()
    }

    /// What turning it on and off does to the settings. Set by the app, which owns the configuration.
    var onToggle: (() -> Void)?

    /// The Ring effect shows its own ring while a button is held, so this one steps aside for that time.
    /// The Cursor ring effect is running: the ring shows even if "Show the ring around the pointer" is off.
    private var forced = 0
    func pushForced() { forced += 1; refresh() }
    func popForced() { forced = max(forced - 1, 0); refresh() }
    private var ringWanted: Bool { settings.alwaysOn || forced > 0 }

    func pushSuppression() { suppressed += 1; refresh() }
    func popSuppression() { suppressed = max(suppressed - 1, 0); refresh() }

    /// The monitors run while the ring is on or the magnifier key is armed; the ring's own window only while the ring is on.
    /// The magnifier belongs to the ring: with the ring off (neither shown at all times nor running as the chosen effect) nothing opens it.
    private var wantsEvents: Bool { ringWanted }

    private func refresh() {
        guard wantsEvents else { endLens(); tearDown(); return }
        startMonitors()
        guard ringWanted else { hideRing(); return }
        guard suppressed == 0 else { window?.orderOut(nil); return }
        buildIfNeeded()
        graphics?.apply(settings)
        lastMove = CACurrentMediaTime()
        shownAlpha = -1
        place()
        updateVisibility(force: true)
        window?.orderFrontRegardless()
        tickTimer?.invalidate(); tickTimer = nil
        if settings.hide != .never || settings.attention != .never { tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.updateVisibility(force: false) } }
    }

    private func buildIfNeeded() {
        let g = graphics ?? RingGraphics(settings: settings)
        g.apply(settings)
        let side = ceil(g.reach * 2 + 8)
        if window != nil, abs(side - windowSide) < 0.5 { graphics = g; return }
        window?.orderOut(nil)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: side, height: side), styleMask: .borderless, backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        view.wantsLayer = true
        view.layer = CALayer()
        g.root.removeFromSuperlayer()
        view.layer?.addSublayer(g.root)
        g.setCenter(CGPoint(x: side / 2, y: side / 2))
        w.contentView = view
        window = w; graphics = g; windowSide = side
    }

    /// Take the ring itself away but keep watching for the magnifier key.
    private func hideRing() {
        tickTimer?.invalidate(); tickTimer = nil
        window?.orderOut(nil)
        window = nil; graphics = nil; windowSide = 0; buttonsDown = false
    }

    private func tearDown() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        tickTimer?.invalidate(); tickTimer = nil
        window?.orderOut(nil)
        window = nil; graphics = nil; windowSide = 0; buttonsDown = false
    }

    // MARK: Events

    private func startMonitors() {
        guard monitors.isEmpty else { return }
        let masks: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
                                            .flagsChanged, .magnify]
        let handler: (NSEvent) -> Void = { [weak self] event in self?.handle(event) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: masks, handler: handler) { monitors.append(m) }
        // Events inside Perch's own windows do not reach a global monitor.
        if let m = NSEvent.addLocalMonitorForEvents(matching: masks, handler: { [weak self] event in self?.handle(event); return event }) { monitors.append(m) }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged: handleModifier(event); return
        case .magnify:
            if settings.magnifierPinchZoom, let lens { lens.zoomBy(steps: Double(event.magnification) * 9) }
            return
        default: break
        }
        // The system's own count of held buttons: never kept by hand, so a release that happens somewhere else cannot leave the ring stuck.
        syncButtons()
        lastMove = CACurrentMediaTime()
        place()
        updateVisibility(force: false)
    }

    private func syncButtons() {
        let mask = NSEvent.pressedMouseButtons
        graphics?.setButtons(left: mask & 1 != 0, right: mask & 2 != 0)
        buttonsDown = mask & 3 != 0
    }

    private func place() {
        guard let window else { return }
        let p = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: p.x - windowSide / 2, y: p.y - windowSide / 2))
    }

    /// Show or hide the ring by the hide setting: fade it out while the pointer rests (or moves), and bring it back with a pulse.
    private func updateVisibility(force: Bool) {
        guard let graphics else { return }
        if buttonsDown { syncButtons() }
        // "Beg for attention": a pulse now and then while the pointer rests.
        if let every = settings.attention.interval, lens == nil, CACurrentMediaTime() - lastMove > every, CACurrentMediaTime() - lastPulse > every {
            lastPulse = CACurrentMediaTime(); graphics.pulse()
        }                          // catch a release the monitors missed
        let target = lens != nil ? 0 : settings.alpha(sinceMove: CACurrentMediaTime() - lastMove)
        guard force || abs(target - shownAlpha) > 0.001 else { return }
        let wasHidden = shownAlpha == 0
        shownAlpha = target
        graphics.fade(to: target, duration: force ? 0.01 : (target > 0 ? 0.18 : 0.35))
        if target > 0, wasHidden || force { graphics.pulse() }
    }

    // MARK: The magnifier

    private func handleModifier(_ event: NSEvent) {
        guard ringWanted, settings.magnifierEnabled, settings.magnifierKey != .none else { return }
        let key = settings.magnifierKey
        guard Int(event.keyCode) == key.keyCode else { return }
        let down = event.modifierFlags.rawValue & key.deviceMask != 0
        guard down != lensKeyDown else { return }
        lensKeyDown = down
        down ? startLens() : endLens()
    }

    /// The wheel or a two-finger scroll while the lens is open: changes the zoom (and is kept from scrolling the page) when the setting says so.
    /// Returns true when it took the event. Called from the event tap, which can stop the page from seeing it.
    func handleScroll(_ event: CGEvent) -> Bool {
        guard lens != nil, settings.magnifierScrollZoom != .off else { return false }
        switch settings.magnifierScrollZoom {
        case .off: return false
        case .withShift: guard event.flags.contains(.maskShift) else { return false }
        case .whileOpen: break
        }
        var steps = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        if steps == 0 { steps = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2) }
        if steps != 0 { lens?.zoomBy(steps: steps) }
        return true
    }

    /// Testing only: put the ring in a button state without a real click.
    func demoButtons(left: Bool, right: Bool) { graphics?.setButtons(left: left, right: right) }

    // MARK: Bound buttons and keys

    /// What is holding the lens open from a binding, so one button's release cannot close a lens another is holding.
    private var holders = Set<Trigger>()

    /// Testing only: whether the lens is open.
    var lensIsOpen: Bool { lens != nil }

    /// A button or key bound to the lens was used while the ring is off: the app says why nothing opened.
    var onLensBlocked: (() -> Void)?

    func lensDown(from trigger: Trigger) {
        guard settings.magnifierEnabled else { return }
        guard ringWanted else { onLensBlocked?(); return }
        holders.insert(trigger)
        lensKeyDown = true
        startLens()
    }

    func lensUp(from trigger: Trigger) {
        holders.remove(trigger)
        if holders.isEmpty { endLens() }
    }

    func lensToggle() {
        guard settings.magnifierEnabled else { return }
        guard ringWanted || lens != nil else { onLensBlocked?(); return }
        if lens != nil || lensKeyDown { holders.removeAll(); endLens() } else { lensKeyDown = true; startLens() }
    }

    /// The lens as an effect session would build it: sized from the ring's lens length on the pointer's screen.
    func lensSettings(at pointer: CGPoint) -> EffectSettings {
        let screen = OverlaySession.screen(containing: pointer) ?? NSScreen.main ?? NSScreen.screens[0]
        var e = EffectSettings()
        e.magnifierDiameterPercent = min(max(settings.magnifierLength / Double(screen.frame.height) * 100, 5), 100)
        e.magnification = settings.magnifierScale
        e.magnifierColor = ringColour()
        e.magnifierShape = LensShape.matching(settings.shape)
        e.magnifierCrisp = settings.magnifierQuality == .crisp
        e.magnifierLive = true; e.liveFrameRate = 30; e.lensShowsCursor = false
        e.fadeDuration = 0.12
        return e
    }

    private func startLens() {
        guard lens == nil, Permissions.screenRecording else { return }
        lensToken += 1
        let token = lensToken
        let targets = ScreenSnapshot.targets()
        Task { @MainActor [weak self] in
            let images = await ScreenSnapshot.captureAll(targets)
            guard let self, token == self.lensToken, self.lensKeyDown else { return }
            let pointer = NSEvent.mouseLocation
            let e = self.lensSettings(at: pointer)
            guard let session = OverlaySession.magnifier(settings: e, images: images) else { return }
            self.lens = session
            session.onZoomed = { [weak self] level in self?.onZoomChanged?(level) }
            session.show(at: pointer)
            session.startFollowingPointer()
            self.updateVisibility(force: true)                  // the ring gives way to the lens
        }
    }

    private func endLens() {
        holders.removeAll()
        lensKeyDown = false
        lensToken += 1
        guard let session = lens else { return }
        lens = nil
        session.fadeOut()
        updateVisibility(force: true)
    }

    private func ringColour() -> RGBA {
        if settings.useAccent, let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) {
            return RGBA(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
        }
        return settings.color
    }
}
