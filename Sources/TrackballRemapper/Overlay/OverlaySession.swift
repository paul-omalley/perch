import AppKit
import RemapperCore

/// The set of overlay windows (one per screen) that make up one running effect.
/// Position is tracked in global AppKit coordinates (bottom-left origin of the
/// primary screen), and each screen's view gets the pointer in its own local
/// coordinates, or nil if the pointer is on another screen.
final class OverlaySession {
    struct Panel {
        let screen: NSScreen
        let window: OverlayWindow
        let view: EffectView
    }

    let kind: EffectKind
    private var panels: [Panel]
    private let targetAlpha: CGFloat
    private let fadeDuration: TimeInterval
    private var closed = false
    private var releasedRingSuppression = false

    // Live magnifier: stream only the display the pointer is on.
    private var liveSettings: (frameRate: Double, showsCursor: Bool)?
    private var captures: [CGDirectDisplayID: LiveCapture] = [:]
    private var activeDisplay: CGDirectDisplayID?
    private var followTimer: DispatchSourceTimer?

    private init(kind: EffectKind, panels: [Panel], targetAlpha: CGFloat, fadeDuration: TimeInterval) {
        self.kind = kind
        self.panels = panels
        self.targetAlpha = targetAlpha
        self.fadeDuration = fadeDuration
    }

    // MARK: Factories

    static func vignette(settings: EffectSettings, pointer: CGPoint) -> OverlaySession {
        let screens: [NSScreen]
        if settings.onlyCurrentScreen {
            screens = [screen(containing: pointer) ?? NSScreen.main ?? NSScreen.screens[0]]
        } else {
            screens = NSScreen.screens
        }
        let panels = screens.map { screen -> Panel in
            let view = VignetteView(frame: CGRect(origin: .zero, size: screen.frame.size),
                                    color: settings.vignetteColor,
                                    diameterPercent: settings.vignetteDiameterPercent,
                                    screenHeight: screen.frame.height)
            return makePanel(screen: screen, view: view)
        }
        return OverlaySession(kind: .vignette, panels: panels,
                              targetAlpha: CGFloat(settings.vignetteColor.a),
                              fadeDuration: settings.fadeDuration)
    }

    /// The Ring effect: a bigger, tinted ring on every screen. The always-on ring steps aside until this one has gone.
    static func ring(settings: RingSettings, fadeDuration: TimeInterval) -> OverlaySession {
        // No windows of its own: the effect is the real cursor ring, held on for as long as the session lasts.
        CursorRingService.shared.pushForced()
        return OverlaySession(kind: .ring, panels: [], targetAlpha: 1, fadeDuration: fadeDuration)
    }

    /// The scroll wheel changed the lens's zoom (positive notches zoom in).
    /// Told the level the lens is now zooming to, so the setting can follow what you did with the wheel.
    var onZoomed: ((Double) -> Void)?

    func zoomBy(steps: Double) {
        for p in panels { (p.view as? MagnifierView)?.zoomBy(steps: steps) }
        if let level = panels.lazy.compactMap({ ($0.view as? MagnifierView)?.zoomTarget }).first { onZoomed?((level * 100).rounded() / 100) }
    }

    static func magnifier(settings: EffectSettings, images: [CGDirectDisplayID: CGImage]) -> OverlaySession? {
        let panels = NSScreen.screens.compactMap { screen -> Panel? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let image = images[id] else { return nil }
            let view = MagnifierView(frame: CGRect(origin: .zero, size: screen.frame.size),
                                     image: image,
                                     scale: screen.backingScaleFactor,
                                     rim: settings.magnifierColor,
                                     diameterPercent: settings.magnifierDiameterPercent,
                                     magnification: settings.magnification,
                                     screenHeight: screen.frame.height,
                                     shape: settings.magnifierShape,
                                     crisp: settings.magnifierCrisp)
            return makePanel(screen: screen, view: view)
        }
        guard !panels.isEmpty else { return nil }
        let session = OverlaySession(kind: .magnifier, panels: panels, targetAlpha: 1, fadeDuration: settings.fadeDuration)
        if settings.magnifierLive {
            session.liveSettings = (settings.liveFrameRate, settings.lensShowsCursor)
        }
        return session
    }

    private static func makePanel(screen: NSScreen, view: EffectView) -> Panel {
        let window = OverlayWindow(screen: screen)
        window.contentView = view
        return Panel(screen: screen, window: window, view: view)
    }

    static func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    // MARK: Lifecycle

    func show(at point: CGPoint) {
        move(to: point)
        for p in panels { p.window.orderFrontRegardless() }
        animate(to: targetAlpha, duration: fadeDuration)
    }

    func move(to point: CGPoint) {
        guard !closed else { return }
        for p in panels {
            let f = p.screen.frame
            let onThisScreen = f.contains(point)
            p.view.setPointer(onThisScreen ? CGPoint(x: point.x - f.minX, y: point.y - f.minY) : nil)
            if onThisScreen, liveSettings != nil { ensureLive(for: p) }
        }
    }

    /// Track the real pointer on a fast timer of our own, independent of how often frames
    /// arrive, so the lens follows the pointer smoothly even at a low capture rate.
    func startFollowingPointer() {
        guard followTimer == nil, !closed else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .milliseconds(8))
        t.setEventHandler { [weak self] in self?.move(to: NSEvent.mouseLocation) }
        t.resume()
        followTimer = t
    }

    // MARK: Live capture

    /// Make sure the display under the pointer is streaming, and stop the one it left.
    private func ensureLive(for panel: Panel) {
        guard let live = liveSettings,
              let id = panel.screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              id != activeDisplay else { return }

        if let old = activeDisplay { captures.removeValue(forKey: old)?.stop() }
        activeDisplay = id

        let scale = panel.screen.backingScaleFactor
        let capture = LiveCapture(displayID: id)
        capture.onFrame = { [weak view = panel.view] surface in
            (view as? MagnifierView)?.showLive(surface)
        }
        capture.onFailure = { [weak self] in
            // Fall back to the snapshot already on screen.
            Log.info("live magnifier unavailable; keeping the snapshot")
            self?.liveSettings = nil
        }
        captures[id] = capture
        capture.start(pixelWidth: Int((panel.screen.frame.width * scale).rounded()),
                      pixelHeight: Int((panel.screen.frame.height * scale).rounded()),
                      frameRate: live.frameRate, showsCursor: live.showsCursor)
    }

    private func stopLive() {
        followTimer?.cancel()
        followTimer = nil
        captures.values.forEach { $0.stop() }
        captures.removeAll()
        activeDisplay = nil
    }

    func fadeOut(duration: TimeInterval? = nil, completion: (() -> Void)? = nil) {
        guard !closed else { completion?(); return }
        closed = true
        animate(to: 0, duration: duration ?? fadeDuration) { [self] in
            stopLive()
            for p in panels { p.window.orderOut(nil); p.window.close() }
            panels.removeAll()
            releaseRingSuppression()
            completion?()
        }
    }

    private func releaseRingSuppression() {
        guard kind == .ring, !releasedRingSuppression else { return }
        releasedRingSuppression = true
        CursorRingService.shared.popForced()
    }

    /// Logi uses a ~1 ms fade when the display configuration changes.
    func dismissNow() {
        fadeOut(duration: 0.001)
    }

    private func animate(to alpha: CGFloat, duration: TimeInterval, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            for p in panels { p.window.animator().alphaValue = alpha }
        }, completionHandler: completion)
    }
}
