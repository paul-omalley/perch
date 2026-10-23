import AppKit
import RemapperCore

/// Always On Top. macOS does not let one app change another app's window level (tried: the call reports success and nothing changes), so pinning a
/// window opens a floating live copy of it: a panel above ordinary windows, fed by ScreenCaptureKit, that keeps working while the real window is
/// covered. The copy goes away when the real window closes, when it is unpinned, when the app quits. Nothing is pinned at start.
final class AlwaysOnTopService: ObservableObject {
    static let shared = AlwaysOnTopService()

    struct Pin: Identifiable, Equatable { let id: Int; var name: String }

    @Published private(set) var pins: [Pin] = []
    /// Something to tell the person on the page (a permission that is missing, a window that could not be copied).
    @Published private(set) var message: String?

    /// Shows a short message in the menu bar. Set by the app.
    var flash: ((String) -> Void)?

    private final class Copy {
        let window: OpenWindow
        var realFrame: CGRect
        var title: String
        var aspect: CGFloat
        let panel: PinPanel
        let capture: WindowLiveCapture
        var shown = true
        var gotFrame = false
        init(window: OpenWindow, panel: PinPanel, capture: WindowLiveCapture) {
            self.window = window; realFrame = window.frame; title = window.title; aspect = window.frame.width / max(window.frame.height, 1)
            self.panel = panel; self.capture = capture
        }
    }

    private var settings = WindowToolsSettings()
    private var copies: [Int: Copy] = [:]
    private var order: [Int] = []
    private var timer: Timer?
    private var spaceObserver: NSObjectProtocol?

    var isOn: Bool { !copies.isEmpty }
    var count: Int { copies.count }
    var detail: String { PinText.detail(count: copies.count) }
    /// The floating copies, for the self check.
    var panels: [PinPanel] { order.compactMap { copies[$0]?.panel } }
    func isShowing(windowID: Int) -> Bool { copies[windowID]?.panel.isVisible ?? false }
    func frameCount(windowID: Int) -> Int { copies[windowID]?.capture.frameCount ?? 0 }

    // MARK: Settings

    func apply(_ new: WindowToolsSettings) {
        settings = new.clamped
        GlobalHotKey.alwaysOnTop.onPress = { [weak self] in self?.toggleFront() }
        GlobalHotKey.alwaysOnTop.register(keyCode: settings.alwaysOnTopKeyCode, modifiers: settings.alwaysOnTopModifiers)
        for copy in copies.values { style(copy) }
    }

    private func style(_ copy: Copy) {
        copy.panel.alphaValue = CGFloat(settings.pinOpacity)
        copy.panel.ignoresMouseEvents = settings.pinClickThrough
        copy.panel.copyView.sendClicks = settings.pinSendClicks
        copy.panel.copyView.setBorder(visible: settings.pinBorder, color: settings.pinBorderColor)
    }

    // MARK: Pinning

    /// Pin the front window, or unpin it when it is pinned already (what the shortcut, the menu and the toggle command do).
    @discardableResult
    func toggleFront() -> String {
        let decision = PinDecision.toggle(target: frontTarget(), pinned: Set(copies.keys))
        switch decision {
        case .pin(let w): return pin(w)
        case .unpin(let id): unpin(id: id); return report(PinDecision.message(for: decision))
        case .nothing: return report(PinDecision.message(for: decision))
        }
    }

    /// Pin the front window (nothing happens when it is pinned already).
    @discardableResult
    func pinFront() -> String {
        guard let target = frontTarget() else { return report("There is no window to pin") }
        if copies[target.id] != nil { return report("\(PinText.name(of: target)) is already pinned") }
        return pin(target)
    }

    private func frontTarget() -> OpenWindow? {
        PinTarget.choose(windows: WindowList.current(), frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier, ownPID: getpid())
    }

    /// Pin one window.
    @discardableResult
    func pin(_ window: OpenWindow) -> String {
        guard copies[window.id] == nil else { return report("\(PinText.name(of: window)) is already pinned") }
        guard PinTarget.isPinnable(window, ownPID: getpid()) else { return report("That window cannot be pinned") }
        guard Permissions.screenRecording else {
            message = "Always On Top needs Screen Recording permission, to show the live copy. Turn it on for Perch in System Settings, Privacy & Security."
            return report("Always On Top needs Screen Recording permission")
        }
        message = nil

        let screen = WindowList.screen(holding: window.frame) ?? NSScreen.main
        let usable = (screen.map { WindowList.topLeftFrame($0.visibleFrame) }) ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = PinGeometry.initialSize(window: window.frame.size, display: usable)
        let origin = PinGeometry.corner(size: size, in: usable, index: copies.count)
        let panel = PinPanel(frame: WindowList.appKitFrame(CGRect(origin: origin, size: size)))
        let capture = WindowLiveCapture(windowID: CGWindowID(window.id))
        let copy = Copy(window: window, panel: panel, capture: capture)
        copy.panel.copyView.title = PinText.name(of: window)
        copy.panel.copyView.aspect = copy.aspect
        copy.panel.copyView.sizeLimit = usable.size
        style(copy)
        wire(copy)

        let scale = screen?.backingScaleFactor ?? 2
        capture.onFrame = { [weak copy] surface in copy?.gotFrame = true; copy?.panel.copyView.show(surface: surface) }
        capture.onFailure = { [weak self] reason in
            guard let self, self.copies[window.id] != nil else { return }
            Log.info("always on top: the copy of \(PinText.name(of: window)) stopped: \(reason)")
            self.unpin(id: window.id)
            self.message = "The live copy of \(PinText.name(of: window)) stopped: \(reason)"
            _ = self.report("The copy of \(window.appName) stopped")
        }
        capture.start(pixelSize: Self.pixelSize(for: window.frame.size, scale: scale))

        copies[window.id] = copy
        order.append(window.id)
        let front = PinTarget.frontWindowID(windows: WindowList.current(), ownPID: getpid())
        copy.shown = PinGeometry.copyShown(hideWhenFront: settings.pinHideWhenFront, frontWindowID: front, pinnedID: window.id)
        if copy.shown { panel.orderFrontRegardless() }
        startTimer()
        publish()
        Log.info("always on top: pinned \(PinText.name(of: window)) (window \(window.id))")
        let name = PinText.name(of: window)
        return report(copy.shown ? "Pinned \(name)" : "Pinned \(name). Its copy shows when another window is in front")
    }

    func unpin(id: Int) {
        guard let copy = copies.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        copy.capture.stop()
        copy.panel.orderOut(nil)
        copy.panel.close()
        if copies.isEmpty { stopTimer() }
        publish()
    }

    func unpinAll() { for id in order { unpin(id: id) } }

    /// Perch is quitting.
    func shutdown() {
        unpinAll()
        GlobalHotKey.alwaysOnTop.register(keyCode: nil, modifiers: [])
    }

    private func publish() {
        pins = order.compactMap { id in copies[id].map { Pin(id: id, name: PinText.name(of: $0.window)) } }
    }

    @discardableResult
    private func report(_ text: String) -> String {
        flash?(text)
        return text
    }

    private static func pixelSize(for size: CGSize, scale: CGFloat) -> CGSize {
        let w = min(size.width * scale, 2400)
        return CGSize(width: w, height: w * size.height / max(size.width, 1))
    }

    // MARK: Wiring a copy to its real window

    private func wire(_ copy: Copy) {
        let id = copy.window.id, pid = copy.window.pid
        let view = copy.panel.copyView
        view.onClose = { [weak self] in self?.unpin(id: id) }
        view.onActivateReal = { NSRunningApplication(processIdentifier: pid)?.activate() }
        view.onResized = { [weak self, weak copy] in
            guard let self, let copy else { return }
            copy.capture.resize(pixelSize: Self.pixelSize(for: copy.realFrame.size, scale: copy.panel.backingScaleFactor))
            _ = self
        }
        view.onForward = { [weak self, weak copy] type, local, clicks, button in
            guard let self, let copy else { return }
            self.forward(type, local: local, clicks: clicks, button: button, to: copy)
        }
        view.onScroll = { [weak self, weak copy] local, dx, dy in
            guard let self, let copy else { return }
            self.forwardScroll(local: local, dx: dx, dy: dy, to: copy)
        }
    }

    /// A click on the copy, sent to the real window at the matching point. Nothing moves the real pointer.
    private func forward(_ type: CGEventType, local: CGPoint, clicks: Int, button: CGMouseButton, to copy: Copy) {
        guard settings.pinSendClicks, let point = PinGeometry.clickTarget(local: local, copySize: copy.panel.frame.size, window: copy.realFrame),
              let event = CGEvent(mouseEventSource: CGEventSource(stateID: .combinedSessionState), mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        WindowEventTarget.aim(event, at: copy.window.id, windowFrame: copy.realFrame, point: point)
        event.postToPid(copy.window.pid)
        forwardedEvents += 1
    }

    private func forwardScroll(local: CGPoint, dx: CGFloat, dy: CGFloat, to copy: Copy) {
        guard settings.pinSendClicks, let point = PinGeometry.clickTarget(local: local, copySize: copy.panel.frame.size, window: copy.realFrame),
              let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0) else { return }
        event.location = point
        WindowEventTarget.aim(event, at: copy.window.id, windowFrame: copy.realFrame, point: point)
        event.postToPid(copy.window.pid)
    }

    /// How many mouse events have been sent on to real windows (for the self check).
    private(set) var forwardedEvents = 0

    /// A click on a copy as the person would make it, for the self check. Local point, origin top left.
    func simulateClick(windowID: Int, local: CGPoint) {
        guard let copy = copies[windowID] else { return }
        copy.panel.copyView.onForward?(.leftMouseDown, local, 1, .left)
        copy.panel.copyView.onForward?(.leftMouseUp, local, 1, .left)
    }

    // MARK: Keeping the copies true

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.tick() }
    }

    private func stopTimer() {
        timer?.invalidate(); timer = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
    }

    /// Four times a second: forget a copy whose window has closed, follow the real window's size, and show or hide each copy.
    private func tick() {
        let all = WindowList.current(onScreenOnly: false)
        guard !all.isEmpty else { return }
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let front = PinTarget.frontWindowID(windows: all.filter(\.isOnScreen), ownPID: getpid())
        for id in order {
            guard let copy = copies[id] else { continue }
            guard let real = byID[id], !PinTarget.isGone(real) else {
                let name = PinText.name(of: copy.window)
                unpin(id: id)
                _ = report("\(name) closed, unpinned")
                continue
            }
            if real.title != copy.title, !real.title.isEmpty { copy.title = real.title; copy.panel.copyView.title = PinText.name(of: real) }
            if PinGeometry.aspectChanged(from: copy.realFrame.size, to: real.frame.size) {
                copy.aspect = real.frame.width / max(real.frame.height, 1)
                copy.panel.copyView.aspect = copy.aspect
                var f = copy.panel.frame
                let newHeight = (f.width / copy.aspect).rounded()
                f.origin.y += f.height - newHeight
                f.size.height = newHeight
                copy.panel.setFrame(f, display: true)
            }
            if real.frame.size != copy.realFrame.size { copy.capture.resize(pixelSize: Self.pixelSize(for: real.frame.size, scale: copy.panel.backingScaleFactor)) }
            copy.realFrame = real.frame
            let wanted = PinGeometry.copyShown(hideWhenFront: settings.pinHideWhenFront, frontWindowID: front, pinnedID: id)
            if wanted != copy.shown {
                copy.shown = wanted
                wanted ? copy.panel.orderFrontRegardless() : copy.panel.orderOut(nil)
            }
        }
    }
}

/// Aims a mouse event posted to an app at one of its windows. A posted event carries no window, so the app would not know which window was clicked: it
/// needs the window's number and the point in the window. macOS has public fields for the first (used for hit testing) but AppKit reads the window from
/// field 51, and the point in the window from `CGEventSetWindowLocation`; neither is documented, so the second is looked up by name and the whole
/// thing is skipped quietly if it is ever gone. Found by experiment: without them AppKit apps see a click with no window and ignore it.
enum WindowEventTarget {
    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    private static let setWindowLocation: SetWindowLocation? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") else { return nil }      // RTLD_DEFAULT
        return unsafeBitCast(sym, to: SetWindowLocation.self)
    }()

    /// `point` is in global coordinates (origin top left), `windowFrame` the window's frame in the same.
    static func aim(_ event: CGEvent, at windowID: Int, windowFrame: CGRect, point: CGPoint) {
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowID))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(windowID))
        if let field = CGEventField(rawValue: 51) { event.setIntegerValueField(field, value: Int64(windowID)) }
        setWindowLocation?(event, CGPoint(x: point.x - windowFrame.minX, y: point.y - windowFrame.minY))
    }
}
