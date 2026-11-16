import CoreGraphics
import Foundation
import RemapperCore

// Momentum: the scroll glide emitter, and the trackball's use of it. When a fast roll in scroll mode stops, or the scroll button
// is let go while the ball rolls, the page keeps gliding at the speed the ball was rolling.
//
// THE EMITTER (shared with trackpad inertia scrolling, Task 12)
//
// `launch(vx:vy:phases:gestureOpen:tuning:stopOnClick:)` starts a glide, `cancel()` ends it, `isActive` says whether one is running.
// The convention is `Engine.postScroll`'s, so a glide scrolls exactly like the scroll mode it carries on from:
//   - Velocities are scroll pixels per second, in the sense `ScrollConverter` output is: positive `vy` is what
//     `postScroll(vertical:)` takes, positive `vx` is what `postScroll(horizontal:)` takes ("the ball moved right").
//   - Events are continuous pixel scrolls with two wheel axes. The first, vertical axis is posted as is; the second, horizontal
//     axis is NEGATED (`wheel2: -horizontal`), because CGEvent treats a positive second axis as scrolling left. Do not flip a
//     velocity to compensate: pass it in the postScroll convention and the emitter does the negation.
//   - Every event is tagged with `ActionRunner.sourceTag`, so Perch never measures, counts or re-glides its own scrolls.
//   - Phases (began 1, changed 4, ended 8) go out only if `phases` is true. If the caller has already begun a gesture and not
//     ended it, pass `gestureOpen: true`: the glide continues it with `changed` and ends it, rather than beginning a second.
//     The glide ends the gesture exactly once, however it stops (it runs out, `cancel()`, pause, sleep, switching it off).
//   - The tuning comes from the caller (`ScrollMomentum.tuning`), as does whether a button press brakes the glide.
// The driver must be running (`isRunning`) for `launch` to do anything: it is on while any ball has its glide on or the trackpad
// has inertia scrolling on (`ScrollGlideRules.anyGlideEnabled`). The ball's measuring runs only while a ball has it on.
// The trackpad (`TrackpadScrollDriver`) calls `launch` with no `device`, which makes it a pad glide: switching the trackpad's
// setting off ends it, a native momentum event (the tail of the gesture it replaced, which the pad driver drops) does not brake
// it, and `interrupted` (a new finger contact on the pad, from the contact feed) is checked every tick and brakes it.
// The decisions (phases, handover, ending) are `ScrollGlideStepper`'s, pure and tested; this class only owns the timer and posts.
//
// THE TRACKBALL
//
// The engine reports each tick of scroll-mode output (`ballScrolled`); this keeps the last ~80 ms of it as a release velocity
// (`ScrollReleaseTracker`). Two moments can launch a glide, and each takes over the scroll gesture the engine had open, so it
// is ended once, by the glide:
//   - The ball goes quiet in scroll mode (`ballQuiet`): the engine is about to close the gesture after 0.06 s without output,
//     and asks first. The rules are `ScrollGlideRules.quietLaunch`. This is the glide a toggled scroll mode gets, like the wheel's
//     flywheel: roll, stop, and the page carries on.
//   - Scroll mode ends with the button let go (`ballReleased`) while the ball still rolls (`ScrollGlideRules.launch`).
// A launch empties the tracker, so the other moment that follows (the release after a quiet launch) finds nothing and cannot
// launch a second time. A refusal leaves it alone.
// New scroll-mode output (the ball rolled again: "touching the ball stops it"), a new scroll-mode session, a fresh touch of the
// ball (counts after a quiet gap; a ball still turning from the release does not count), a real wheel click, a real button press
// (if `stopOnClick`), pause, sleep and switching it off all stop the glide, so it never fights a hand on the ball. The engine
// reports new output before it posts it, so the glide's `ended` goes out before the engine's own `began`.
//
// No timer exists until a glide launches, and it goes again when the glide is over. Nothing is measured while no ball glide is on.
// Everything is main thread.

/// The scroll glide driver. Conforms to `MomentumDriver` so the service starts, stops and brakes it with the rest.
final class ScrollGlideDriver: MomentumDriver {
    /// The tick (seconds): the same 120 Hz the smooth scroller and the wheel flywheel use.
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
    /// Some ball has its glide on: only then is scroll-mode output measured.
    private var ballOn = false
    private var config = AppConfig.default
    private var tracker = ScrollReleaseTracker()
    private var stepper: ScrollGlideStepper?
    private var stopOnClick = true
    /// The ball the glide was launched for, so switching that one off ends it.
    private var glideDevice: DeviceKind?
    /// The glide is the trackpad's (launched with no device).
    private var padGlide = false
    /// Asked every tick of a glide; true brakes it (the trackpad's new-contact check).
    private var interrupted: (() -> Bool)?
    /// Watches the ball's counts while a glide runs, to tell a fresh touch from a ball still turning.
    private var touch = BallTouchWatch()
    private var launchedAt = 0.0
    private var timer: Timer?
    private var lastTick = 0.0

    // MARK: State (for the self-test)

    /// On: some mouse or ball has the glide switched on and Perch is active. It does nothing until a release launches one.
    var isRunning: Bool { running }
    /// A glide is running.
    var isActive: Bool { stepper != nil }
    /// The tick timer exists. It only does while a glide runs.
    var isTicking: Bool { timer != nil }

    // MARK: Lifecycle (main thread)

    func apply(_ config: AppConfig, allowed: Bool) {
        self.config = config
        guard allowed, ScrollGlideRules.anyGlideEnabled(in: config) else { stop(); return }
        if !running {
            running = true
            tracker.reset()
            Log.info("momentum: scroll glide on")
        }
        let ball = ScrollGlideRules.anyBallEnabled(in: config)
        if ball != ballOn { ballOn = ball; tracker.reset() }
        // The ball (or the trackpad) in the middle of a glide has had it switched off: end it.
        if stepper != nil, let glideDevice {
            let m = config.momentum(for: glideDevice).scroll
            if !m.enabled || !m.keepGlidingAfterBallRelease { endMotion() }
        }
        if stepper != nil, padGlide, !ScrollGlideRules.trackpadEnabled(in: config) { endMotion() }
    }

    /// Stops and clears everything: a glide ends now, what was measured goes and the timer goes.
    func stop() {
        endMotion()
        tracker.reset()
        glideDevice = nil
        if running { Log.info("momentum: scroll glide off") }
        running = false
        ballOn = false
    }

    func brake() { endMotion() }

    // MARK: The emitter

    /// Starts a glide at this velocity, in the convention described above, replacing any glide in flight. Returns false, and starts
    /// nothing, if the driver is not running or the speed is too slow to matter; a gesture handed over with `gestureOpen` is then
    /// still the caller's to end. No `device` makes it a pad glide; `interrupted` is asked every tick and true brakes it.
    @discardableResult
    func launch(vx: Double, vy: Double, phases: Bool, gestureOpen: Bool = false, tuning: MomentumTuning,
                stopOnClick: Bool = true, device: DeviceKind? = nil, interrupted: (() -> Bool)? = nil) -> Bool {
        guard running else { return false }
        endMotion()
        var next = ScrollGlideStepper(tuning: tuning, phases: phases, gestureOpen: gestureOpen)
        guard next.launch(vx: vx, vy: vy) else { return false }
        stepper = next
        self.stopOnClick = stopOnClick
        glideDevice = device
        padGlide = device == nil
        self.interrupted = interrupted
        launchedAt = MomentumClock.now()
        touch.launched(at: launchedAt)
        startTimer()
        return true
    }

    /// Ends the glide now. An open phased gesture is ended with one `ended`.
    func cancel() { endMotion() }

    // MARK: The trackball (the engine's hooks, through the service)

    /// One tick of scroll-mode output, in scroll pixels, reported before the engine posts it. The ball has rolled again, so a ball
    /// glide stops first (with its one `ended`, ahead of the engine's own `began`); a pad glide is not the ball's to stop.
    func ballScrolled(horizontal: Int, vertical: Int) {
        guard running, ballOn else { return }
        if stepper != nil, !padGlide { endMotion() }
        tracker.add(horizontal: horizontal, vertical: vertical, at: MomentumClock.now(), wall: MomentumClock.wall())
    }

    /// Scroll mode has begun (again): whatever glides stops, and the measuring starts afresh.
    func scrollModeBegan() {
        if stepper != nil { endMotion() }
        tracker.reset()
    }

    /// A ball count arrived (pointer mode, while a glide runs). A hand back on the ball, after it had been still, stops the glide; a
    /// ball still turning from the release does not.
    func ballMoved() {
        guard stepper != nil else { return }
        if touch.count(at: MomentumClock.now()) { endMotion() }
    }

    /// Scroll mode has ended with the button let go. `gestureOpen` is whether the engine has a phased gesture open, `phases` whether
    /// it sends them. True when a glide has launched and taken the gesture over, so the engine must not end it.
    func ballReleased(device: DeviceKind?, gestureOpen: Bool, phases: Bool) -> Bool {
        guard running, ballOn else { return false }
        let velocity = tracker.release(now: MomentumClock.now())
        tracker.reset()
        guard let device else { return false }
        let momentum = config.momentum(for: device)
        let scroll = momentum.scroll.clamped
        let disabled = MomentumAppList.contains(frontmostApp(), in: momentum.disabledApps)
        guard let launch = ScrollGlideRules.launch(velocity, momentum: scroll, appDisabled: disabled) else {
            if CursorCoastDriver.debug, scroll.enabled, let velocity {
                Log.info(String(format: "momentum: ball release did not glide (%.0f, %.0f px/s, age %.0f ms)",
                                velocity.vx, velocity.vy, velocity.age * 1000))
            }
            return false
        }
        guard self.launch(vx: launch.vx, vy: launch.vy, phases: phases, gestureOpen: gestureOpen, tuning: scroll.tuning,
                          stopOnClick: scroll.stopOnClick, device: device) else { return false }
        if CursorCoastDriver.debug { Log.info(String(format: "momentum: ball glide launched at %.0f, %.0f px/s", launch.vx, launch.vy)) }
        return true
    }

    /// The ball has gone quiet in scroll mode (no output for a moment) and the engine is about to close its gesture. The same
    /// contract as `ballReleased`, with `ScrollGlideRules.quietLaunch`: true when a glide has launched and taken the gesture over.
    func ballQuiet(device: DeviceKind?, gestureOpen: Bool, phases: Bool) -> Bool {
        guard running, ballOn, let device else { return false }
        let velocity = tracker.release(now: MomentumClock.now())
        let momentum = config.momentum(for: device)
        let scroll = momentum.scroll.clamped
        let disabled = MomentumAppList.contains(frontmostApp(), in: momentum.disabledApps)
        guard let launch = ScrollGlideRules.quietLaunch(velocity, momentum: scroll, appDisabled: disabled) else {
            if CursorCoastDriver.debug, scroll.enabled, let velocity {
                Log.info(String(format: "momentum: ball went quiet, did not glide (%.0f, %.0f px/s, age %.0f ms)",
                                velocity.vx, velocity.vy, velocity.age * 1000))
            }
            return false
        }
        guard self.launch(vx: launch.vx, vy: launch.vy, phases: phases, gestureOpen: gestureOpen, tuning: scroll.tuning,
                          stopOnClick: scroll.stopOnClick, device: device) else { return false }
        tracker.reset()   // measured and used: the release that may follow must not launch this roll again
        if CursorCoastDriver.debug {
            Log.info(String(format: "momentum: ball went quiet, glide launched at %.0f, %.0f px/s", launch.vx, launch.vy))
        }
        return true
    }

    // MARK: Input

    func pointerDeviceActivity() {}

    /// Every tap event. A real button press (when the settings say so) or a real scroll ends the glide; Perch's own events,
    /// which the glide itself posts, never do. Moving the pointer never does: the ball may still be turning as the button lets go.
    func tapEvent(type: CGEventType, event: CGEvent) {
        guard stepper != nil else { return }
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if ScrollGlideRules.shouldBrakeOnButton(isOurs: ActionRunner.isOurs(event), isActive: true, stopOnClick: stopOnClick,
                                                    sinceLaunch: MomentumClock.now() - launchedAt, padGlide: padGlide) { endMotion() }
        case .scrollWheel:
            let nativeMomentum = event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0
                && event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
            if ScrollGlideRules.shouldBrakeOnWheel(isOurs: ActionRunner.isOurs(event), isActive: true,
                                                   isNativeMomentum: nativeMomentum, padGlide: padGlide) { endMotion() }
        default:
            break
        }
    }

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
        if interrupted?() == true {
            if CursorCoastDriver.debug { Log.info("momentum: pad glide braked (a finger landed)") }
            endMotion()
            return
        }
        let t = MomentumClock.now()
        let dt = min(t - lastTick, Self.longestTick)
        lastTick = t
        for step in stepper?.tick(dt: dt) ?? [] { post(step) }
        if stepper?.isActive != true {
            stepper = nil
            stopTimer()
        }
    }

    /// Drops the glide at once, closes a phased gesture that is open so the app is not left mid-scroll, and stops the timer.
    private func endMotion() {
        stopTimer()
        touch.reset()
        glideDevice = nil
        padGlide = false
        interrupted = nil
        guard var s = stepper else { return }
        stepper = nil
        if let end = s.cancel() { post(end) }
    }

    /// The same pixel scroll `Engine.postScroll` sends: continuous, tagged as ours, the horizontal axis negated.
    private func post(_ step: ScrollGlideStepper.Step) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                              wheel1: Int32(clamping: step.vertical), wheel2: Int32(clamping: -step.horizontal), wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        switch step.phase {
        case .none: break
        case .began: e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Self.phaseBegan)
        case .changed: e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Self.phaseChanged)
        case .ended: e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Self.phaseEnded)
        }
        e.setIntegerValueField(.eventSourceUserData, value: ActionRunner.sourceTag)
        e.post(tap: .cghidEventTap)
    }
}
