import CoreGraphics
import Foundation
import RemapperCore

// Momentum: the mouse-wheel flywheel. A fast spin of the wheel keeps the page gliding after the wheel stops.
//
// The pure engine is `WheelFlywheel` (RemapperCore), which wraps `SmoothScroller`: slow clicks scroll exactly as smooth scrolling
// does, a sustained spin becomes a glide. This driver is the part that touches the system. It takes over a wheel click the way
// `Engine.smoothScrollIfWanted` does, with the same attribution and exclusions (decided by `WheelFlywheelRules.plan`), feeds the
// click to the flywheel and ticks it on the main run loop at 120 Hz, posting what comes out as pixel scrolls tagged as Perch's own.
// For a mouse that has the flywheel on it replaces `SmoothScroller`: a click goes to one or the other, never both.
//
// No thread and no timer exist until a click arrives, and the timer goes again when the glide is over. Everything is main thread.

/// The wheel flywheel's driver. Conforms to `MomentumDriver` so the service starts, stops and brakes it with the rest.
final class WheelFlywheelDriver: MomentumDriver {
    /// The tick (seconds): the same 120 Hz the smooth scroller uses.
    static let frameInterval = 1.0 / 120
    /// A tick is never credited with more than this, so a stalled main thread slows the glide rather than lurching it.
    private static let longestTick = 0.05

    /// The scroll phase values a pixel scroll event carries (the same as `Engine`'s).
    private static let phaseBegan: Int64 = 1
    private static let phaseChanged: Int64 = 4
    private static let phaseEnded: Int64 = 8

    /// The bundle id of the app in front. Set by the service.
    var frontmostApp: () -> String? = { nil }

    private var running = false
    private var config = AppConfig.default
    private var flywheel = WheelFlywheel()
    /// The settings the last click was taken with; the glide ticks with them.
    private var plan: WheelFlywheelPlan?
    private var device: DeviceKind?
    private var timer: Timer?
    private var lastTick = 0.0
    /// A phased gesture has been opened (began or changed sent) and not yet closed.
    private var gestureOpen = false

    // MARK: State (for the self-test)

    /// On: some mouse has the flywheel switched on and Perch is active. It does nothing until a wheel click arrives.
    var isRunning: Bool { running }
    /// Something is gliding or queued.
    var isGliding: Bool { flywheel.isActive }
    /// The tick timer exists. It only does while there is something to move.
    var isTicking: Bool { timer != nil }

    // MARK: Lifecycle (main thread)

    func apply(_ config: AppConfig, allowed: Bool) {
        self.config = config
        guard allowed, WheelFlywheelRules.anyEnabled(in: config) else { stop(); return }
        if !running {
            running = true
            Log.info("momentum: wheel flywheel on")
        }
        // The mouse in the middle of a glide has had it switched off (or the app in front is now on the off list): end it.
        if flywheel.isActive, let device, !config.momentum(for: device).scroll.enabled { endMotion() }
    }

    /// Stops and clears everything: whatever is gliding ends now and the timer goes.
    func stop() {
        endMotion()
        plan = nil
        device = nil
        if running { Log.info("momentum: wheel flywheel off") }
        running = false
    }

    func brake() { endMotion() }

    // MARK: Input

    /// A wheel click, from the engine's tap, with the device it is attributed to and how long ago that device last did anything.
    /// Returns true when the flywheel has taken the click, so the original is swallowed; false leaves it for smooth scrolling.
    func wheelClick(_ event: CGEvent, device: DeviceKind?, deviceAge: TimeInterval) -> Bool {
        guard running else { return false }
        let traits = WheelEventTraits(
            isOurs: ActionRunner.isOurs(event),
            isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            hasModifiers: !event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty)
        guard let plan = WheelFlywheelRules.plan(config: config, device: device, deviceAge: deviceAge,
                                                 attributionWindow: Engine.scrollAttributionWindow,
                                                 event: traits, frontmostApp: frontmostApp()) else {
            // Another mouse took over while this one's page was still gliding: that is one wheel at a time, so this one ends.
            if flywheel.isActive, device != self.device { endMotion() }
            return false
        }
        let v = WheelFlywheelRules.lines(fixed: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
                                         whole: event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        let h = WheelFlywheelRules.lines(fixed: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2),
                                         whole: event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
        guard v != 0 || h != 0 else { return false }
        self.plan = plan
        self.device = device
        flywheel.addClick(vertical: v, horizontal: h, at: MomentumClock.now(), smooth: plan.smooth, momentum: plan.momentum)
        startTimer()
        return true
    }

    /// Every tap event. A real button press ends a glide when the settings say so; the wheel's own ticks and a reversal are the
    /// flywheel's business, a real phased scroll (the trackpad) takes the page over, and moving the mouse never stops a glide.
    func tapEvent(type: CGEventType, event: CGEvent) {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard let plan else { return }
            if WheelFlywheelRules.shouldBrakeOnButton(isOurs: ActionRunner.isOurs(event), isActive: flywheel.isActive, momentum: plan.momentum) {
                endMotion()
            }
        case .scrollWheel:
            // A real trackpad scroll takes the page over, as it does for the trackball's glide.
            if WheelFlywheelRules.shouldBrakeOnScroll(isOurs: ActionRunner.isOurs(event), isActive: flywheel.isActive,
                                                      scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase)) {
                endMotion()
            }
        default:
            break
        }
    }

    /// The wheel does not care where the pointer goes.
    func pointerDeviceActivity() {}

    // MARK: Ticking

    private func startTimer() {
        guard timer == nil else { return }
        lastTick = MomentumClock.now()
        let timer = Timer(timeInterval: Self.frameInterval, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let t = MomentumClock.now()
        let dt = min(t - lastTick, Self.longestTick)
        lastTick = t
        if let plan, let step = flywheel.tick(dt: dt, smooth: plan.smooth, momentum: plan.momentum) { post(step, usePhases: plan.smooth.usePhases) }
        if !flywheel.isActive { stopTimer() }
    }

    /// Drops the glide and the queue at once, closes a phased gesture that is open so the app is not left mid-scroll, and stops
    /// the timer.
    private func endMotion() {
        stopTimer()
        let close = gestureOpen && (plan?.smooth.usePhases ?? false)
        flywheel.cancel()
        if close { post(SmoothScroller.Step(dx: 0, dy: 0, phase: .ended), usePhases: true) }
        gestureOpen = false
    }

    /// The same pixel scroll `Engine.postSmooth` sends: continuous, tagged as ours, with phases only if the settings ask for them.
    private func post(_ step: SmoothScroller.Step, usePhases: Bool) {
        if step.phase == .ended { gestureOpen = false } else if usePhases { gestureOpen = true }
        if step.phase == .ended && !usePhases { return }                      // nothing to say without phases
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                              wheel1: Int32(step.dy), wheel2: Int32(step.dx), wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if usePhases {
            let phase = step.phase == .began ? Self.phaseBegan : (step.phase == .changed ? Self.phaseChanged : Self.phaseEnded)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        }
        e.setIntegerValueField(.eventSourceUserData, value: ActionRunner.sourceTag)
        e.post(tap: .cghidEventTap)
    }
}
