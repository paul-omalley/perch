import AppKit
import RemapperCore

/// The teleprompter window: a borderless panel that never activates Perch (the presentation app keeps the focus), floats above full-screen apps
/// on every Space (the cursor ring's level and collection behaviour), can be left out of screen captures, can let clicks through, and remembers
/// its frame per display. A remembered frame is always clamped onto a connected display, so unplugging a screen never strands it.
final class TeleprompterPanel: NSPanel {
    let scriptView = TeleprompterView()
    private var snapToTop = false
    /// Above everything, as the cursor ring sits.
    private static let topLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: TeleprompterPlacement.defaultSize),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = Self.topLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        // Keys go to the panel only after a click in the script itself (Space, arrows, Page keys); the buttons never take the focus.
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = false
        minSize = TeleprompterPlacement.minimumSize
        contentView = scriptView
        scriptView.frame = CGRect(origin: .zero, size: TeleprompterPlacement.defaultSize)
        scriptView.autoresizingMask = [.width, .height]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The window-level settings. Called when the panel is made and whenever the settings change.
    func apply(_ s: TeleprompterSettings) {
        // Spike 1: `.none` kept the window out of ScreenCaptureKit and `screencapture` on macOS 27.2.1; other apps' shares are unverified.
        sharingType = s.excludeFromCapture ? .none : .readOnly
        ignoresMouseEvents = s.clickThrough
        alphaValue = CGFloat(s.opacity)
        let snapTurnedOn = s.snapToTop && !snapToTop
        snapToTop = s.snapToTop
        if snapTurnedOn, isVisible { snapIfNeeded() }
    }

    // MARK: Placement

    /// Shows the panel on `screen` at the frame remembered for that display (or the default), without taking the focus.
    func present(on screen: NSScreen) {
        let saved = TeleprompterFrames.saved(for: screen)
        setFrame(TeleprompterPlacement.restore(saved: saved, visible: screen.visibleFrame, snapToTop: snapToTop), display: true)
        orderFrontRegardless()
    }

    /// After a display change: keep all of the panel on a connected display (the pointer's, if the panel is on none of them now).
    func ensureOnScreen() {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        if let i = TeleprompterPlacement.bestDisplay(for: frame, among: screens.map(\.visibleFrame)) {
            let visible = screens[i].visibleFrame
            let target = snapToTop ? TeleprompterPlacement.topCentre(size: frame.size, visible: visible) : TeleprompterPlacement.clamp(frame, into: visible)
            if target != frame { setFrame(target, display: true) }
        } else {
            guard let screen = TeleprompterScreens.pointerScreen() else { return }
            setFrame(TeleprompterPlacement.restore(saved: TeleprompterFrames.saved(for: screen), visible: screen.visibleFrame, snapToTop: snapToTop), display: true)
        }
    }

    /// After a drag or a resize: under the camera again when snapping is on.
    func snapIfNeeded() {
        guard snapToTop, let screen = currentScreen() else { return }
        let target = TeleprompterPlacement.topCentre(size: frame.size, visible: screen.visibleFrame)
        if target != frame { setFrame(target, display: true, animate: false) }
    }

    /// Remembers the frame for the display holding most of the panel.
    func rememberFrame() {
        guard isVisible, let screen = currentScreen() else { return }
        TeleprompterFrames.save(frame, for: screen)
    }

    private func currentScreen() -> NSScreen? {
        let screens = NSScreen.screens
        return TeleprompterPlacement.bestDisplay(for: frame, among: screens.map(\.visibleFrame)).map { screens[$0] }
    }

    /// Takes the keys, after a plain click on the script. Perch is never activated: a non-activating panel can be key on its own.
    func takeKeys() {
        makeKey()
        makeFirstResponder(scriptView)
    }

    /// Gives the keys back to the app in front (the presentation) on Escape, while the panel stays on screen. (Hide needs nothing more:
    /// `orderOut` gives up key status by itself.)
    ///
    /// `resignKey()` must not be called for this: it is the notification AppKit sends a window when it has already lost key status, and
    /// calling it does not take the status away. What does: ordering the panel out (AppKit moves key status back to the active app's key
    /// window) and straight back in with `orderFrontRegardless()`, which shows a window without making it key. Both happen in the same run
    /// loop turn, so the window server shows no gap. Nothing else changes: the frame, level, opacity, sharing type and click-through are
    /// window properties that ordering leaves alone, the service observes no key, close or visibility notifications (only screen changes,
    /// moves and resizes, none of which fire), and the display link keeps ticking, so a count in or a scroll carries on.
    /// Perch is never activated, and nothing happens while Perch itself is active or is the front app (keys then belong to Perch anyway).
    func giveBackKeys() {
        guard isKeyWindow else { return }
        makeFirstResponder(nil)
        guard !NSApp.isActive,
              NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        orderOut(nil)
        orderFrontRegardless()
    }

    /// While a system prompt is on its way (the microphone permission), the panel steps down to the floating level so the prompt shows
    /// above it, and back up when the answer comes.
    func yieldToSystemPrompts(_ yield: Bool) {
        level = yield ? .floating : Self.topLevel
    }

    /// Shows a menu from the panel. The panel sits above the menu level, so it steps down to the floating level while the menu is open.
    func popUp(_ menu: NSMenu, at point: CGPoint, in view: NSView) {
        let old = level
        level = .floating
        menu.popUp(positioning: nil, at: point, in: view)
        level = old
    }
}

/// Picking a display the way Zoom and Draw do: the one with the pointer, then the main display by `CGMainDisplayID()` (not `NSScreen.main`, which
/// is the display with the keyboard focus), then any.
enum TeleprompterScreens {
    static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    static func pointerScreen() -> NSScreen? {
        OverlaySession.screen(containing: NSEvent.mouseLocation)
            ?? NSScreen.screens.first { displayID($0) == CGMainDisplayID() }
            ?? NSScreen.screens.first
    }
}

/// The panel's frame per display, kept in this Mac's preferences (displays belong to the Mac, so this is not synced). Keyed by the display's
/// UUID, which stays the same when a screen is unplugged and plugged in again.
enum TeleprompterFrames {
    private static let defaultsKey = "teleprompter.framesByDisplay"

    static func displayKey(for screen: NSScreen) -> String? {
        guard let id = TeleprompterScreens.displayID(screen), let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    static func saved(for screen: NSScreen) -> CGRect? {
        guard let key = displayKey(for: screen),
              let all = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String],
              let text = all[key] else { return nil }
        return TeleprompterPlacement.decode(text)
    }

    static func save(_ frame: CGRect, for screen: NSScreen) {
        guard let key = displayKey(for: screen) else { return }
        var all = (UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String]) ?? [:]
        let text = TeleprompterPlacement.encode(frame)
        guard all[key] != text else { return }
        all[key] = text
        UserDefaults.standard.set(all, forKey: defaultsKey)
    }
}
