import AppKit
import ScreenCaptureKit
import RemapperCore

/// Cursor Wrap, Auto Hide Cursor, the double-tap spotlight and Mouse Jump. One service, one set of mouse and key monitors that run only while one
/// of the first three is on. It never records or stores what is typed: a key press only tells Auto Hide Cursor that you are typing, and Esc
/// closes the spotlight or the map.
final class PointerToolsService {
    static let shared = PointerToolsService()

    private var settings = PointerToolsSettings()
    private var monitors: [Any] = []
    private var displays: [CGRect] = []
    private var displayIDs: [CGDirectDisplayID] = []
    private var screenObserver: NSObjectProtocol?

    private var autoHide: AutoHideCursor?
    private var hideTimer: Timer?

    private var detector = DoubleTapDetector()
    private var watchedDown = false
    private var spotlight: OverlaySession?
    private var spotlightEnd: DispatchWorkItem?

    private var jump: JumpPanel?

    var isSpotlightShowing: Bool { spotlight != nil }
    var isJumpShowing: Bool { jump != nil }

    // MARK: Settings

    func apply(_ new: PointerToolsSettings) {
        let old = settings
        settings = new.clamped
        GlobalHotKey.mouseJump.onPress = { [weak self] in self?.toggleJump() }
        GlobalHotKey.mouseJump.register(keyCode: settings.jumpEnabled ? settings.jumpKeyCode : nil, modifiers: settings.jumpModifiers)

        if !settings.hideEnabled {
            restoreCursor()
        } else if !old.hideEnabled || old.hideAfterSeconds != settings.hideAfterSeconds || old.hideWhileTyping != settings.hideWhileTyping {
            _ = autoHide?.reset(at: ProcessInfo.processInfo.systemUptime)
            CursorHider.show()
            autoHide = AutoHideCursor(after: settings.hideAfterSeconds, whileTyping: settings.hideWhileTyping, now: ProcessInfo.processInfo.systemUptime)
        }
        if !settings.spotlightEnabled { endSpotlight() }
        if old.spotlightKey != settings.spotlightKey { detector.interrupted(); watchedDown = false }
        if !settings.jumpEnabled { closeJump() }

        refreshDisplays()
        if wantsMonitors { startMonitors() } else { stopMonitors() }
        if settings.hideEnabled {
            if hideTimer == nil { hideTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.hideTick() } }
        } else {
            hideTimer?.invalidate(); hideTimer = nil
        }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.refreshDisplays() }
        }
    }

    /// Perch is quitting: the pointer must be visible and nothing left on screen.
    func shutdown() {
        restoreCursor()
        endSpotlight(immediately: true)
        closeJump()
        stopMonitors()
        hideTimer?.invalidate(); hideTimer = nil
    }

    private var wantsMonitors: Bool { settings.wrapEnabled || settings.hideEnabled || settings.spotlightEnabled || settings.jumpEnabled }

    private func refreshDisplays() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        displayIDs = Array(ids.prefix(Int(count)))
        displays = displayIDs.map { CGDisplayBounds($0) }
    }

    // MARK: Events

    private func startMonitors() {
        guard monitors.isEmpty else { return }
        let masks: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                            .leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .flagsChanged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: masks, handler: { [weak self] e in self?.handle(e) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: masks, handler: { [weak self] e in self?.handle(e); return e }) { monitors.append(m) }
    }

    private func stopMonitors() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
    }

    /// Testing only: run an event through the same path a monitor would. A global monitor never sees events its own app posts.
    func handleForTesting(_ event: NSEvent) { handle(event) }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if settings.wrapEnabled { wrap(event) }
            pointerActive()
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            pointerActive()
            if spotlight != nil { endSpotlight() }
            closeJumpIfClickedOutside()
        case .keyDown:
            keyPressed(event)
        case .flagsChanged:
            modifiersChanged(event)
        default: break
        }
    }

    // MARK: Cursor Wrap

    private func wrap(_ event: NSEvent) {
        guard settings.wrapHorizontal || settings.wrapVertical else { return }
        if NSEvent.pressedMouseButtons != 0, !settings.wrapWhileDragging { return }
        // Only a real push wraps: a trackball's tiny drift against the edge does not.
        let dx = abs(event.deltaX) >= 1 ? event.deltaX : 0, dy = abs(event.deltaY) >= 1 ? event.deltaY : 0
        guard dx != 0 || dy != 0, let here = CGEvent(source: nil)?.location else { return }
        guard let target = CursorWrap.target(position: here, delta: CGVector(dx: dx, dy: dy), displays: displays,
                                             horizontal: settings.wrapHorizontal, vertical: settings.wrapVertical,
                                             singleDisplayOK: settings.wrapOnSingleDisplay) else { return }
        CGWarpMouseCursorPosition(target)
    }

    // MARK: Auto Hide Cursor

    private func pointerActive() {
        guard settings.hideEnabled, autoHide != nil else { return }
        if autoHide?.moved(at: ProcessInfo.processInfo.systemUptime) == .show { CursorHider.show() }
    }

    private func hideTick() {
        guard autoHide?.tick(at: ProcessInfo.processInfo.systemUptime) == .hide else { return }
        CursorHider.hide()
    }

    private func restoreCursor() {
        _ = autoHide?.reset(at: ProcessInfo.processInfo.systemUptime)
        autoHide = nil
        CursorHider.show()
    }

    private func keyPressed(_ event: NSEvent) {
        detector.interrupted()
        if settings.hideEnabled, autoHide?.keyPressed(at: ProcessInfo.processInfo.systemUptime) == .hide { CursorHider.hide() }
        if event.keyCode == 53 {                                   // Esc
            if spotlight != nil { endSpotlight() }
            if jump != nil { closeJump() }
        } else if jump != nil, let digit = Int(event.charactersIgnoringModifiers ?? ""), digit >= 1, digit <= displays.count {
            jumpToDisplay(digit - 1)
        }
    }

    // MARK: Spotlight

    private func modifiersChanged(_ event: NSEvent) {
        guard settings.spotlightEnabled else { return }
        let all: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let flags = event.modifierFlags.intersection(all)
        let mine = Self.flag(for: settings.spotlightKey)
        if !flags.subtracting(mine).isEmpty { detector.interrupted(); watchedDown = flags.contains(mine); return }
        let down = flags.contains(mine)
        if down, !watchedDown {
            if detector.pressed(at: event.timestamp) { spotlight == nil ? showSpotlight() : endSpotlight() }
        } else if !down, watchedDown {
            detector.released(at: event.timestamp)
        }
        watchedDown = down
    }

    private static func flag(for key: SpotlightKey) -> NSEvent.ModifierFlags {
        switch key { case .control: return .control; case .option: return .option; case .shift: return .shift; case .command: return .command }
    }

    /// Dim everything except a circle around the pointer, which follows it until a click, Esc or another double tap (or the set time).
    func showSpotlight() {
        endSpotlight(immediately: true)
        let mouse = NSEvent.mouseLocation
        let screen = OverlaySession.screen(containing: mouse) ?? NSScreen.main ?? NSScreen.screens[0]
        var e = EffectSettings()
        e.vignetteColor = RGBA(0, 0, 0, settings.spotlightDim)
        e.vignetteDiameterPercent = settings.spotlightRadius * 2 / Double(screen.frame.height) * 100
        e.fadeDuration = 0.18
        e.onlyCurrentScreen = false
        let session = OverlaySession.vignette(settings: e, pointer: mouse)
        session.show(at: mouse)
        session.startFollowingPointer()
        spotlight = session
        if settings.spotlightFadeSeconds > 0 {
            let work = DispatchWorkItem { [weak self] in self?.endSpotlight() }
            spotlightEnd = work
            DispatchQueue.main.asyncAfter(deadline: .now() + settings.spotlightFadeSeconds, execute: work)
        }
    }

    func endSpotlight(immediately: Bool = false) {
        spotlightEnd?.cancel(); spotlightEnd = nil
        guard let s = spotlight else { return }
        spotlight = nil
        immediately ? s.dismissNow() : s.fadeOut()
    }

    // MARK: Mouse Jump

    func toggleJump() { jump == nil ? showJump() : closeJump() }

    func showJump() {
        closeJump()
        refreshDisplays()
        guard displays.count > 0 else { return }
        let mouse = NSEvent.mouseLocation
        let screen = OverlaySession.screen(containing: mouse) ?? NSScreen.main ?? NSScreen.screens[0]
        let width = max(320, screen.frame.width * settings.jumpMapWidth)
        let map = JumpMap.layout(displays: displays, width: width)
        var names: [Int: String] = [:]
        for (i, id) in displayIDs.enumerated() {
            names[i] = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == id }?.localizedName ?? "Display \(i + 1)"
        }
        let view = JumpMapView(map: map, names: names)
        view.pointerOnMap = CGEvent(source: nil).flatMap { map.mapPoint(forReal: $0.location) }
        view.onPick = { [weak self] point in self?.pick(point) }
        let panel = JumpPanel(contentRect: NSRect(origin: .zero, size: map.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)) - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setFrameOrigin(NSPoint(x: screen.frame.midX - map.size.width / 2, y: screen.frame.midY - map.size.height / 2))
        panel.orderFrontRegardless()
        jump = panel
        if wantsMonitors, monitors.isEmpty { startMonitors() }
        loadPreviews(into: view, map: map)
    }

    func closeJump() {
        jump?.orderOut(nil); jump?.close(); jump = nil
        if !wantsMonitorsExcludingJump { stopMonitors() }
    }

    private var wantsMonitorsExcludingJump: Bool { settings.wrapEnabled || settings.hideEnabled || settings.spotlightEnabled }

    private func closeJumpIfClickedOutside() {
        guard let panel = jump, !panel.frame.contains(NSEvent.mouseLocation) else { return }
        closeJump()
    }

    private func pick(_ mapPoint: CGPoint) {
        guard let view = jump?.contentView as? JumpMapView, let real = view.map.realPoint(forMapPoint: mapPoint) else { return }
        move(to: real)
        closeJump()
    }

    private func jumpToDisplay(_ index: Int) {
        guard displays.indices.contains(index) else { return }
        let r = displays[index]
        move(to: CGPoint(x: r.midX, y: r.midY))
        closeJump()
    }

    /// Put the pointer there and tell apps it moved.
    func move(to point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    private func loadPreviews(into view: JumpMapView, map: JumpMap) {
        guard settings.jumpPreviews, Permissions.screenRecording else { return }
        Task { @MainActor in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return }
            let mine = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            for entry in map.entries {
                guard let display = content.displays.first(where: { CGDisplayBounds($0.displayID) == entry.real }) else { continue }
                let config = SCStreamConfiguration()
                config.width = Int(entry.drawn.width * 2); config.height = Int(entry.drawn.height * 2)
                config.showsCursor = false
                let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
                guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config), self.jump?.contentView === view else { continue }
                view.images[entry.index] = NSImage(cgImage: image, size: entry.drawn.size)
                view.needsDisplay = true
            }
        }
    }
}

// MARK: Hiding the pointer

/// The pointer hidden and shown again, from a background app. The window server only lets the front app hide it, unless the connection says
/// otherwise (the property terminal-style tools use), so that is set once. The hiding belongs to Perch's connection: if Perch ever dies the pointer comes back.
enum CursorHider {
    private(set) static var hidden = false

    static func hide() {
        guard !hidden else { return }
        allowInBackground()
        CGDisplayHideCursor(CGMainDisplayID())
        hidden = true
    }

    static func show() {
        guard hidden else { return }
        CGDisplayShowCursor(CGMainDisplayID())
        hidden = false
    }

    private static var allowed = false
    private static func allowInBackground() {
        guard !allowed else { return }
        allowed = true
        guard let handle = dlopen(nil, RTLD_NOW), let conn = dlsym(handle, "CGSMainConnectionID"), let set = dlsym(handle, "CGSSetConnectionProperty") else { return }
        let connection = unsafeBitCast(conn, to: (@convention(c) () -> Int32).self)
        let setProperty = unsafeBitCast(set, to: (@convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32).self)
        _ = setProperty(connection(), connection(), "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}

// MARK: The Mouse Jump map

final class JumpPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class JumpMapView: NSView {
    let map: JumpMap
    let names: [Int: String]
    var images: [Int: NSImage] = [:]
    var pointerOnMap: CGPoint?
    var onPick: ((CGPoint) -> Void)?
    private var hover: Int?

    init(map: JumpMap, names: [Int: String]) {
        self.map = map; self.names = names
        super.init(frame: NSRect(origin: .zero, size: map.size))
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 14, yRadius: 14)
        NSColor.windowBackgroundColor.withAlphaComponent(0.94).setFill(); background.fill()
        NSColor.separatorColor.setStroke(); background.lineWidth = 1; background.stroke()
        for e in map.entries {
            let shape = NSBezierPath(roundedRect: e.drawn, xRadius: 6, yRadius: 6)
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            if let image = images[e.index] {
                image.draw(in: e.drawn, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            } else {
                NSColor.quaternaryLabelColor.setFill(); e.drawn.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            let selected = hover == e.index
            (selected ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).setStroke()
            shape.lineWidth = selected ? 3 : 1; shape.stroke()
            let label = "\(e.index + 1)  \(names[e.index] ?? "")" as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor]
            let size = label.size(withAttributes: attributes)
            let tag = NSRect(x: e.drawn.minX + 8, y: e.drawn.minY + 8, width: size.width + 12, height: size.height + 6)
            NSColor.windowBackgroundColor.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: tag, xRadius: 5, yRadius: 5).fill()
            label.draw(at: NSPoint(x: tag.minX + 6, y: tag.minY + 3), withAttributes: attributes)
        }
        if let p = pointerOnMap {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)).fill()
            NSColor.white.setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)); ring.lineWidth = 2; ring.stroke()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let now = map.entries.first { $0.drawn.contains(p) }?.index
        if now != hover { hover = now; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) { hover = nil; needsDisplay = true }

    override func mouseDown(with event: NSEvent) { onPick?(convert(event.locationInWindow, from: nil)) }
}
