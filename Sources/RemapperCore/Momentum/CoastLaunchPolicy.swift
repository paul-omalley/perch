import Foundation

// Momentum: the decision to start a cursor glide when a finger leaves the trackpad. Pure rules over values the driver gathers, with
// no clock and no screen, so every platform shares it and every rule has its own test.
//
// The speed limits come from Coast (MIT licence, Copyright (c) 2026 Seth Eastwood; licence copy in docs/third-party/coast-LICENSE.txt):
// its flick-sensitivity slider and its `maxLaunchSpeed`. Coast measures in pixels per 120 Hz animation frame; here they are pixels
// per second (one Coast px per frame is 120 px per second).

/// What the driver knows at the moment of release, apart from the speed itself.
public struct LaunchContext: Equatable, Sendable {
    /// The trackpad has been reporting recent frames. False after sleep, or when contact detection has gone silent.
    public var padLive: Bool
    /// Fingers are still on the pad now. A glide only starts once every finger has lifted.
    public var fingersDown: Bool
    /// A mouse button is held (a drag, a selection). The pointer must stay under the user's hand.
    public var buttonHeld: Bool
    /// Seconds since a pointer event that did not come from the trackpad (a real mouse or ball moved the pointer).
    public var secondsSinceMouseMotion: Double
    /// The frontmost app is on the momentum exclusion list.
    public var appDisabled: Bool
    /// A glide is already running, or the driver is otherwise occupied.
    public var busy: Bool

    public init(padLive: Bool, fingersDown: Bool, buttonHeld: Bool, secondsSinceMouseMotion: Double, appDisabled: Bool, busy: Bool) {
        self.padLive = padLive; self.fingersDown = fingersDown; self.buttonHeld = buttonHeld
        self.secondsSinceMouseMotion = secondsSinceMouseMotion; self.appDisabled = appDisabled; self.busy = busy
    }
}

public enum CoastLaunchPolicy {
    /// A release velocity older than this is a pointer that had already paused. Measured on the processing clock, which the
    /// estimator reports as `age` without cutting it off itself. (Coast's own `staleSample` is 0.08 s; Perch allows a little more
    /// for its event-tap latency.)
    static let maximumAge = 0.12
    /// Mouse motion within this long means the pointer is under a real mouse or ball, so a palm resting on the pad must not launch.
    /// This is the guard for a palm-on-pad flick read while a mouse is moving.
    static let mouseQuietPeriod = 0.25
    /// Coast's slowest launching flick at sensitivity 0 (Low), 20 px per frame, as pixels per second.
    static let slowestMinimumSpeed = 2_400.0
    /// Coast's slowest launching flick at sensitivity 1 (High), 2 px per frame, as pixels per second. The minimum falls from the
    /// slowest value to this one by a factor of ten across the slider: `slowestMinimumSpeed * 0.1^sensitivity`, as Coast does.
    static let fastestMinimumSpeed = 240.0
    /// Coast's `maxLaunchSpeed` of 700 px per frame as pixels per second. Faster than any human flick is a glitch (a jump, or a
    /// captured-mouse blip), so it never launches.
    public static let maximumSpeed = 84_000.0

    /// The slowest flick that still launches, in pixels per second. Higher sensitivity gives a lower minimum.
    /// Anything that is not a number reads as the default sensitivity, and the slider is held to 0 through 1.
    public static func minimumSpeed(sensitivity: Double) -> Double {
        let t = sensitivity.isNaN ? MomentumTuning().sensitivity : min(max(sensitivity, 0), 1)
        return slowestMinimumSpeed * pow(fastestMinimumSpeed / slowestMinimumSpeed, t)
    }

    /// The velocity to start a glide with, or nil when any rule says no.
    public static func launch(_ v: ReleaseVelocity?, _ ctx: LaunchContext, _ s: CursorMomentum) -> (vx: Double, vy: Double)? {
        guard s.enabled, !ctx.busy, ctx.padLive, !ctx.fingersDown, !ctx.buttonHeld, !ctx.appDisabled,
              ctx.secondsSinceMouseMotion >= mouseQuietPeriod,
              let v, v.touched, v.age <= maximumAge,
              v.vx.isFinite, v.vy.isFinite else { return nil }
        let speed = hypot(v.vx, v.vy)
        guard speed >= minimumSpeed(sensitivity: s.tuning.sensitivity), speed <= maximumSpeed else { return nil }
        return (v.vx, v.vy)
    }
}
