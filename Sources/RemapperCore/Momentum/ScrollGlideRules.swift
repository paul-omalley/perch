import Foundation

// Momentum: the decisions behind a trackball's scroll glide, the page that keeps moving when a fast roll in scroll mode stops or the
// scroll button is let go. Pure rules over values the driver gathers, with no clock and no screen, so each has its own test.
//
// The release velocity is the speed of the ball's scroll OUTPUT (the whole pixels `ScrollConverter` produced, with the user's
// speed, inversion and axis lock already applied), not of the raw ball counts: the glide carries on at the pace the page was
// moving. The estimator and the speed limits are Coast's (MIT licence, Copyright (c) 2026 Seth Eastwood; licence copy in
// docs/third-party/coast-LICENSE.txt), rescaled for scrolling.

/// Keeps a short history of what scroll mode has output, and turns it into a release velocity.
///
/// Each output is a sample on a virtual position that only ever moves by what was output, in the convention of `Engine.postScroll`
/// (vertical is what `postScroll(vertical:)` takes; horizontal is what `postScroll(horizontal:)` takes, before its wheel-axis
/// negation). A ball has no contact signal, so every sample counts as touched.
public struct ScrollReleaseTracker: Sendable {
    /// The span (seconds) the release speed is averaged over, ending at the newest output: Coast's 80 ms.
    public static let window = 0.08

    private var estimator = ReleaseVelocityEstimator(window: ScrollReleaseTracker.window)
    private var x = 0.0
    private var y = 0.0
    private var last: (monotonic: Double, wall: Double)?

    public init() {}

    /// Records one tick's output. `at` is a monotonic clock that freezes in sleep (`mach_absolute_time`), `wall` the wall clock;
    /// together they spot a sleep and wake and drop the history across it.
    public mutating func add(horizontal: Int, vertical: Int, at monotonic: Double, wall: Double) {
        if let last { estimator.noteGap(wallDelta: wall - last.wall, monotonicDelta: monotonic - last.monotonic) }
        last = (monotonic, wall)
        x += Double(horizontal); y += Double(vertical)
        estimator.add(MotionSample(x: x, y: y, dx: Double(horizontal), dy: Double(vertical), time: monotonic, fingersDown: true))
    }

    /// Forgets everything: scroll mode has begun or ended, or the driver stopped.
    public mutating func reset() {
        estimator.reset()
        x = 0; y = 0
        last = nil
    }

    /// The speed at `now` (on the same monotonic clock as `add`), or nil with fewer than two outputs.
    public func release(now: Double) -> ReleaseVelocity? { estimator.release(now: now) }
}

/// Tells a fresh touch of the ball from a ball that is still turning, while a glide runs.
///
/// The glide is launched when the ball stops, or as the scroll button is let go with the ball still free-spinning, and the counts
/// that follow a release (pointer motion by then) must not stop it. A hand that comes back to the ball is a quiet gap in the counts
/// and then motion. So a count stops the glide when at least `quietGap` seconds have passed since the previous count, or since the
/// launch if none has arrived.
public struct BallTouchWatch: Sendable {
    /// How long the ball must have been still before a count counts as a fresh touch. Untuned.
    public static let quietGap = 0.12

    private var last: Double?

    public init() {}

    /// A glide has just launched: that moment counts as the last count.
    public mutating func launched(at time: Double) { last = time }

    /// The ball is no longer watched (the glide is over).
    public mutating func reset() { last = nil }

    /// A ball count arrived at `time` (a monotonic clock). True when it is a fresh touch and the glide should stop. Not watching
    /// (no launch noted) is never a touch.
    public mutating func count(at time: Double) -> Bool {
        guard let previous = last else { return false }
        last = time
        return time - previous >= Self.quietGap
    }
}

public enum ScrollGlideRules {
    /// A release velocity older than this means the ball had stopped before the button was let go. Scroll mode closes its gesture
    /// after 0.06 s without output, so this allows for that plus one tick of slack. Coast's own `staleSample` is 0.08 s.
    public static let maximumAge = 0.08
    /// The oldest the newest output may be when the ball goes quiet in scroll mode (`quietLaunch`). The engine asks after the
    /// silence that closes the gesture, 0.06 s, at its next 8 ms tick, so this allows for that plus slack. It is larger than
    /// `maximumAge` because here the age is the silence itself, not a pause before a release.
    public static let quietMaximumAge = 0.12
    /// The slowest roll that launches at sensitivity 0 (a hard flick is needed), in scroll pixels per second. Untuned: it is Coast's
    /// cursor figure scaled to scrolling, where a page moves a long way for a small ball movement.
    public static let slowestMinimumSpeed = 1_500.0
    /// The slowest roll that launches at sensitivity 1 (a gentle roll will do). The minimum falls from the slowest figure to this
    /// one by a factor of ten across the slider, as Coast's does.
    public static let fastestMinimumSpeed = 150.0
    /// Faster than any hand rolls a ball is a glitch (Coast's `maxLaunchSpeed`), so it never launches.
    public static let maximumSpeed = CoastLaunchPolicy.maximumSpeed
    /// A real button press this soon after a launch is not a new click: the press that let go of toggled scroll mode reaches the
    /// event tap a moment after the HID report that ended it, and must not brake the glide it just started.
    public static let buttonGrace = 0.2

    /// The slowest roll that still launches, in scroll pixels per second. Higher sensitivity gives a lower minimum. A value that is
    /// not a number reads as the default sensitivity, and the slider is held to 0 through 1.
    public static func minimumSpeed(sensitivity: Double) -> Double {
        let t = sensitivity.isNaN ? MomentumTuning().sensitivity : min(max(sensitivity, 0), 1)
        return slowestMinimumSpeed * pow(fastestMinimumSpeed / slowestMinimumSpeed, t)
    }

    /// Whether any mouse or ball (the trackpad's inertia is `trackpadEnabled`) has the ball glide on, for itself or through the shared
    /// default. Generous on purpose: the driver stays idle, with no timer, until a release actually launches.
    public static func anyBallEnabled(in config: AppConfig) -> Bool {
        func on(_ m: MomentumSettings?) -> Bool { m.map { $0.scroll.enabled && $0.scroll.keepGlidingAfterBallRelease } ?? false }
        if on(config.sharedWheel.momentum) { return true }
        let trackpadKey = DeviceKind.trackpad.rawValue
        return config.deviceSettings.contains { $0.key != trackpadKey && on($0.value.momentum) }
    }

    /// Whether the trackpad has inertia scrolling on (its own setting; the trackpad never inherits the shared wheel's).
    public static func trackpadEnabled(in config: AppConfig) -> Bool { config.momentum(for: .trackpad).scroll.enabled }

    /// Whether the scroll glide emitter should run at all: some ball has its glide on, or the trackpad has inertia scrolling on.
    /// What a release may do is still each device's own setting, so this widening changes nothing for a ball.
    public static func anyGlideEnabled(in config: AppConfig) -> Bool { anyBallEnabled(in: config) || trackpadEnabled(in: config) }

    /// The velocity to start a glide with when scroll mode ends, or nil when any rule says no. `appDisabled` is whether the app in
    /// front is on the device's momentum off list. The velocity is in the convention of `ScrollReleaseTracker`.
    public static func launch(_ v: ReleaseVelocity?, momentum: ScrollMomentum, appDisabled: Bool) -> (vx: Double, vy: Double)? {
        launch(v, momentum: momentum, appDisabled: appDisabled, oldest: maximumAge)
    }

    /// The velocity to start a glide with when the ball goes quiet while scroll mode is still on (the engine is about to close the
    /// gesture), or nil when any rule says no. The same rules as `launch`, with `quietMaximumAge` as the age limit.
    public static func quietLaunch(_ v: ReleaseVelocity?, momentum: ScrollMomentum, appDisabled: Bool) -> (vx: Double, vy: Double)? {
        launch(v, momentum: momentum, appDisabled: appDisabled, oldest: quietMaximumAge)
    }

    private static func launch(_ v: ReleaseVelocity?, momentum: ScrollMomentum, appDisabled: Bool,
                               oldest: Double) -> (vx: Double, vy: Double)? {
        guard momentum.enabled, momentum.keepGlidingAfterBallRelease, !appDisabled,
              let v, v.touched, v.age <= oldest, v.vx.isFinite, v.vy.isFinite else { return nil }
        let speed = hypot(v.vx, v.vy)
        guard speed >= minimumSpeed(sensitivity: momentum.tuning.sensitivity), speed <= maximumSpeed else { return nil }
        return (v.vx, v.vy)
    }

    /// Whether a button press ends the glide: only a real press (never Perch's own), only while it glides, only if the setting
    /// says so, and not the press that is merely the other half of a ball launch (`sinceLaunch` seconds). A pad glide
    /// (`padGlide`) has no such press, so the grace does not apply to it.
    public static func shouldBrakeOnButton(isOurs: Bool, isActive: Bool, stopOnClick: Bool, sinceLaunch: Double,
                                           padGlide: Bool = false) -> Bool {
        !isOurs && isActive && stopOnClick && (padGlide || sinceLaunch >= buttonGrace)
    }

    /// Whether a scroll event ends the glide: any real one (a wheel click, the trackpad), whatever the click setting says. Perch's
    /// own, which includes this glide's, never does. Nor does a native momentum event (`isNativeMomentum`: a momentum phase and no
    /// scroll phase) while the glide is the trackpad's (`padGlide`): that is the tail of the very gesture the glide replaced, which
    /// the trackpad driver drops; a hand on the pad shows up as a scroll phase (a finger landing is `mayBegin`) and still brakes.
    public static func shouldBrakeOnWheel(isOurs: Bool, isActive: Bool, isNativeMomentum: Bool = false, padGlide: Bool = false) -> Bool {
        !isOurs && isActive && !(padGlide && isNativeMomentum)
    }
}
