import AppKit
import RemapperCore

/// Zoom, Draw and the break timer: the hot keys, the menu and automation entry points, and the one session that may be showing at a time.
/// Starting one mode ends another. Perch comes to the front while a mode shows (it needs the keys), and the app that was in front gets the focus
/// back when it ends. Nothing is watched while no mode is showing, and Perch never reads a key outside its own overlay window.
final class ZoomToolsService {
    static let shared = ZoomToolsService()

    private(set) var settings = ZoomToolsSettings()
    private var session: ZoomSession?
    private var breakSession: BreakSession?
    private var previousApp: NSRunningApplication?
    private var resignObserver: NSObjectProtocol?
    private var token = 0
    private var live: LiveDrawOverlay?
    /// Cover boxes and the curtain. They stay up while Perch is paused: taking them away could show what they hide.
    let cover = CoverService()

    /// Shows a short message on screen. Set by the app.
    var flash: ((String) -> Void)?

    var isZoomShowing: Bool { session?.mode == .zoom }
    var isDrawShowing: Bool { session?.mode == .draw }
    var isSessionShowing: Bool { session != nil }
    var isBreakRunning: Bool { breakSession != nil }
    var liveMode: LiveDrawMode { live?.mode ?? .off }
    var currentSession: ZoomSession? { session }
    var currentBreak: BreakSession? { breakSession }

    // MARK: Settings

    func apply(_ new: ZoomToolsSettings) {
        settings = new.clamped
        GlobalHotKey.zoomStill.onPress = { [weak self] in self?.toggleZoom() }
        GlobalHotKey.zoomDraw.onPress = { [weak self] in self?.toggleDraw() }
        GlobalHotKey.breakTimer.onPress = { [weak self] in self?.toggleBreak() }
        GlobalHotKey.liveDraw.onPress = { [weak self] in _ = self?.toggleLive() }
        GlobalHotKey.liveDrawThrough.onPress = { [weak self] in _ = self?.toggleLiveThrough() }
        GlobalHotKey.liveDraw.register(keyCode: settings.liveKeyCode, modifiers: settings.liveModifiers)
        GlobalHotKey.liveDrawThrough.register(keyCode: settings.liveThroughKeyCode, modifiers: settings.liveThroughModifiers)
        live?.apply(settings)
        cover.curtainText = settings.curtainText
        cover.say = { [weak self] text in self?.flash?(text) }
        GlobalHotKey.coverBoxes.onPress = { [weak self] in self?.report(self?.cover.toggleCovers()) }
        GlobalHotKey.privacyCurtain.onPress = { [weak self] in self?.report(self?.cover.toggleCurtain()) }
        GlobalHotKey.coverBoxes.register(keyCode: settings.coverKeyCode, modifiers: settings.coverModifiers)
        GlobalHotKey.privacyCurtain.register(keyCode: settings.curtainKeyCode, modifiers: settings.curtainModifiers)
        GlobalHotKey.zoomStill.register(keyCode: settings.zoomKeyCode, modifiers: settings.zoomModifiers)
        GlobalHotKey.zoomDraw.register(keyCode: settings.drawKeyCode, modifiers: settings.drawModifiers)
        GlobalHotKey.breakTimer.register(keyCode: settings.breakKeyCode, modifiers: settings.breakModifiers)
    }

    /// Perch is quitting: nothing may be left on screen.
    func shutdown() { cover.shutdown(); endEverything(refocus: false) }

    // MARK: Entry points (hot keys, the menu, automation and button actions)

    /// The zoom hot key: show it, or leave if any zoom or draw is showing.
    func toggleZoom() { session != nil ? endSession() : begin(.zoom) }

    /// The draw hot key: draw (on the zoomed picture if zoom is showing); leave when already drawing.
    func toggleDraw() {
        guard let s = session else { begin(.draw); return }
        if s.mode == .zoom { s.enterDraw() } else { endSession() }
    }

    func toggleBreak(minutes: Int? = nil) {
        if breakSession != nil { stopBreak() } else { startBreak(minutes: minutes) }
    }

    /// Why a mode cannot start, in words, or nil when it can. Asks for the permission when it is missing.
    func problem() -> String? {
        guard Permissions.screenRecording else {
            Permissions.requestScreenRecording()
            return Permissions.screenRecordingNeeded(for: "Zoom and Draw")
        }
        return nil
    }

    // MARK: Covers

    func report(_ problem: String??) { if let text = problem ?? nil { flash?(text) } }

    // MARK: Live draw

    /// Ink over the running apps. Starting it while it is up ends it. No permission is needed: nothing is captured.
    /// Both return why they could not, or nil when they did.
    @discardableResult
    func toggleLive() -> String? { setLive(liveMode.toggled) }

    @discardableResult
    func toggleLiveThrough() -> String? { setLive(liveMode.toggledThrough) }

    private func setLive(_ mode: LiveDrawMode) -> String? {
        if mode == .off { live?.close(); return nil }
        if breakSession != nil {
            let problem = "A break is on. End it first."
            flash?(problem)
            return problem
        }
        if session != nil { endSession() }
        if let live { live.set(mode); return nil }
        let screen = OverlaySession.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens[0]
        let overlay = LiveDrawOverlay(screen: screen, settings: settings)
        overlay.say = { [weak self] text in self?.flash?(text) }
        overlay.onModeChange = { [weak self, weak overlay] in
            if let self, let overlay, overlay.mode == .off, self.live === overlay { self.live = nil }
        }
        live = overlay
        overlay.set(mode)
        return nil
    }

    // MARK: Zoom and Draw

    func begin(_ mode: ZoomSession.Mode) {
        if problem() != nil { flash?("Zoom and Draw needs Screen Recording"); return }
        let remember = previousApp ?? frontApp()
        endEverything(refocus: false)
        let mouse = NSEvent.mouseLocation
        let screen = OverlaySession.screen(containing: mouse) ?? NSScreen.main ?? NSScreen.screens[0]
        guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        let target = ScreenSnapshot.Target(displayID: displayID, pixelWidth: Int((screen.frame.width * screen.backingScaleFactor).rounded()),
                                           pixelHeight: Int((screen.frame.height * screen.backingScaleFactor).rounded()))
        token += 1
        let mine = token
        Task { @MainActor [weak self] in
            let images = await ScreenSnapshot.captureAll([target])
            guard let self, mine == self.token else { return }
            guard let picture = images[displayID] else { self.flash?("Could not take a picture of the display"); return }
            self.present(ZoomSession(screen: screen, displayID: displayID, picture: picture, settings: self.settings, mode: mode, pointerOnScreen: NSEvent.mouseLocation), previous: remember)
        }
    }

    private func present(_ s: ZoomSession, previous: NSRunningApplication?) {
        endEverything(refocus: false)
        session = s
        previousApp = previous
        s.onEnd = { [weak self, weak s] in
            guard let self, let s, self.session === s else { return }
            self.session = nil
            self.finished()
        }
        bringForward(s.window, responder: s.canvas)
    }

    func endSession() { session?.end() }

    // MARK: The break timer

    func startBreak(minutes: Int? = nil) {
        let remember = previousApp ?? frontApp()
        endEverything(refocus: false)
        let mouse = NSEvent.mouseLocation
        let screen = OverlaySession.screen(containing: mouse) ?? NSScreen.main ?? NSScreen.screens[0]
        let b = BreakSession(screen: screen, settings: settings, minutes: minutes ?? settings.breakMinutes)
        previousApp = remember
        breakSession = b
        b.onEnd = { [weak self, weak b] in
            guard let self, let b, self.breakSession === b else { return }
            self.breakSession = nil
            self.finished()
        }
        bringForward(b.window, responder: b.window.contentView)
    }

    func stopBreak() { breakSession?.end() }

    // MARK: Windows and focus

    private func frontApp() -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        return front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
    }

    private func bringForward(_ window: NSWindow, responder: NSResponder?) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(responder)
        // Activation can take a moment; ask once more if the window did not become the key one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak window] in
            guard let window, window.isVisible, !window.isKeyWindow else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(responder)
        }
        if resignObserver == nil {
            // Switching to another app (Command Tab, Mission Control) would leave a cover that cannot hear Esc, so the mode ends.
            resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.endEverything(refocus: false)
            }
        }
    }

    /// A mode ended by itself: give the focus back to the app that had it.
    private func finished() {
        if session == nil, breakSession == nil {
            if let o = resignObserver { NotificationCenter.default.removeObserver(o); resignObserver = nil }
            if let app = previousApp, !app.isTerminated { app.activate() }
            previousApp = nil
        }
    }

    func endEverything(refocus: Bool = true) {
        token += 1
        live?.close()
        let s = session, b = breakSession
        session = nil; breakSession = nil
        s?.close(); b?.close()
        if refocus {
            finished()
        } else if let o = resignObserver {
            NotificationCenter.default.removeObserver(o); resignObserver = nil
        }
    }
}
