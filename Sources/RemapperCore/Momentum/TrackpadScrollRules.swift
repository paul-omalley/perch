import Foundation

// Momentum: the decisions behind trackpad inertia scrolling. When a two-finger scroll ends, macOS sends its own momentum scroll
// events with a fixed friction; with this on, Perch glides the page instead, with the user's own friction, and drops the native
// momentum events of that gesture so the page does not scroll twice. Pure rules over values the driver gathers (time arrives as an
// argument), so every decision has its own test.
//
// The conservative default is the point: anything that is not clearly a trackpad gesture scroll (a Magic Mouse, a wheel, an event
// Perch posted, a gesture the pad did not see, momentum switched off) passes through untouched and macOS behaves as it always does.
// Native momentum events are only ever dropped after a glide has actually launched for that gesture.
//
// The release estimate is Coast's (MIT licence, Copyright (c) 2026 Seth Eastwood; licence copy in docs/third-party/coast-LICENSE.txt),
// through `ScrollReleaseTracker`, as the trackball glide uses it.

/// `kCGScrollWheelEventScrollPhase` values, as CoreGraphics defines them (`CGScrollPhase`).
public enum TrackpadScrollPhase {
    public static let began: Int64 = 1
    public static let changed: Int64 = 2
    public static let ended: Int64 = 4
    public static let cancelled: Int64 = 8
    /// A finger has landed on the pad; a gesture may follow.
    public static let mayBegin: Int64 = 128
}

/// `kCGScrollWheelEventMomentumPhase` values, as CoreGraphics defines them (`CGMomentumScrollPhase`).
public enum TrackpadMomentumPhase {
    public static let begin: Int64 = 1
    public static let `continue`: Int64 = 2
    public static let end: Int64 = 3
}

/// One scroll event, as the tap saw it.
public struct TrackpadScrollSample: Equatable, Sendable {
    /// Perch posted it (`ActionRunner.isOurs`).
    public var isOurs: Bool
    /// `scrollWheelEventIsContinuous` is 1: a pixel scroll, as a trackpad sends.
    public var isContinuous: Bool
    public var scrollPhase: Int64
    public var momentumPhase: Int64
    /// Scroll pixels in the convention of `Engine.postScroll`: `vertical` is the event's first axis as is, `horizontal` the second
    /// axis NEGATED (`postScroll` negates it again when posting), so a glide launched from these velocities scrolls the same way.
    public var horizontal: Int
    public var vertical: Int

    public init(isOurs: Bool, isContinuous: Bool, scrollPhase: Int64, momentumPhase: Int64, horizontal: Int, vertical: Int) {
        self.isOurs = isOurs; self.isContinuous = isContinuous; self.scrollPhase = scrollPhase; self.momentumPhase = momentumPhase
        self.horizontal = horizontal; self.vertical = vertical
    }

    /// From the event's raw fields: `axis1` and `axis2` are its point deltas. The second axis is negated here, once.
    public static func fromEvent(isOurs: Bool, isContinuous: Bool, scrollPhase: Int64, momentumPhase: Int64,
                                 axis1: Int64, axis2: Int64) -> TrackpadScrollSample {
        TrackpadScrollSample(isOurs: isOurs, isContinuous: isContinuous, scrollPhase: scrollPhase, momentumPhase: momentumPhase,
                             horizontal: Int(clamping: -axis2), vertical: Int(clamping: axis1))
    }
}

/// What the driver knows at the moment of an event, apart from the event itself.
public struct TrackpadScrollConditions: Equatable, Sendable {
    /// The trackpad's inertia scrolling setting (`config.momentum(for: .trackpad).scroll`).
    public var momentum: ScrollMomentum
    /// The app in front is on the trackpad's momentum off list.
    public var appDisabled: Bool
    /// The scroll is the trackpad's: `TrackpadScrollRules.isPadScroll` said so for this event.
    public var padAttributed: Bool

    public init(momentum: ScrollMomentum, appDisabled: Bool, padAttributed: Bool) {
        self.momentum = momentum; self.appDisabled = appDisabled; self.padAttributed = padAttributed
    }
}

public enum TrackpadScrollRules {
    /// The pad must have had two or more fingers on it this recently (seconds) for a scroll to count as the pad's. A two-finger
    /// scroll ends as the fingers lift, so the ended event arrives a few frames after the last two-finger frame. Untuned.
    public static let contactWindow = 0.25
    /// A mouse or ball reporting this recently means the scroll may be the mouse's (a Magic Mouse sends phased scrolls too), so it is
    /// not attributed to the pad. Cursor coast's `mouseQuietPeriod`.
    public static let mouseQuietPeriod = 0.25
    /// A release velocity older than this means the fingers had stopped before they lifted. Coast's `staleSample`.
    public static let maximumAge = 0.08
    /// The slowest and fastest minimum launch speeds (scroll pixels per second) at sensitivity 0 and 1. The trackball glide's
    /// figures for now; untuned for the pad.
    public static let slowestMinimumSpeed = ScrollGlideRules.slowestMinimumSpeed
    public static let fastestMinimumSpeed = ScrollGlideRules.fastestMinimumSpeed
    /// Faster than any hand moves is a glitch (Coast's `maxLaunchSpeed`): never launches.
    public static let maximumSpeed = ScrollGlideRules.maximumSpeed
    /// After a launch, native momentum events are dropped while they keep coming. A gap this long (seconds) since the last event of
    /// the gesture means its momentum is over, so nothing more is dropped even if its `end` was never seen. Untuned.
    public static let momentumGap = 0.3

    /// Whether a scroll at `now` is the trackpad's: two or more fingers were on the pad within `contactWindow`, and no mouse or ball
    /// has reported within `mouseQuietPeriod`. All times are one monotonic clock. No contact seen is never the pad's; contact
    /// stamped after `now` (clocks that disagree) does not count.
    public static func isPadScroll(now: Double, lastTwoFingerContact: Double?, lastMouseActivity: Double?) -> Bool {
        guard now.isFinite, let touched = lastTwoFingerContact else { return false }
        let age = now - touched
        guard age >= 0, age <= contactWindow else { return false }
        if let mouse = lastMouseActivity, now - mouse < mouseQuietPeriod { return false }
        return true
    }

    /// The slowest flick that still launches, in scroll pixels per second. Higher sensitivity gives a lower minimum; a value that is
    /// not a number reads as the default sensitivity, and the slider is held to 0 through 1.
    public static func minimumSpeed(sensitivity: Double) -> Double {
        let t = sensitivity.isNaN ? MomentumTuning().sensitivity : min(max(sensitivity, 0), 1)
        return slowestMinimumSpeed * pow(fastestMinimumSpeed / slowestMinimumSpeed, t)
    }

    /// The velocity to glide at when the gesture ends, or why not. The velocity is in the convention of `TrackpadScrollSample`.
    public static func launch(_ v: ReleaseVelocity?, momentum: ScrollMomentum) -> Result<TrackpadScrollVelocity, TrackpadScrollDecline> {
        guard momentum.enabled else { return .failure(.off) }
        guard let v, v.touched else { return .failure(.noVelocity) }
        guard v.vx.isFinite, v.vy.isFinite else { return .failure(.noVelocity) }
        guard v.age <= maximumAge else { return .failure(.stale) }
        let speed = hypot(v.vx, v.vy)
        guard speed >= minimumSpeed(sensitivity: momentum.tuning.sensitivity) else { return .failure(.tooSlow) }
        guard speed <= maximumSpeed else { return .failure(.tooFast) }
        return .success(TrackpadScrollVelocity(vx: v.vx, vy: v.vy))
    }
}

/// A glide velocity, scroll pixels per second, in `Engine.postScroll`'s convention.
public struct TrackpadScrollVelocity: Equatable, Sendable {
    public var vx: Double
    public var vy: Double
    public init(vx: Double, vy: Double) { self.vx = vx; self.vy = vy }
    public var speed: Double { hypot(vx, vy) }
}

/// Why a gesture did not glide (and its native momentum was left alone). For the debug log.
public enum TrackpadScrollDecline: String, Error, Equatable, Sendable {
    case off = "momentum is off"
    case appDisabled = "the app is on the off list"
    case notContinuous = "not a pixel scroll"
    case notPad = "not the trackpad"
    case noVelocity = "nothing measured"
    case stale = "the fingers had stopped"
    case tooSlow = "too slow"
    case tooFast = "too fast to be real"
    case emitterDeclined = "the glide would not start"
    case momentumFirst = "macOS momentum began before the gesture ended"
}

/// Follows one trackpad scroll gesture after another, and says what to do with each scroll event: let it through, launch a glide,
/// or drop it (a native momentum event of a gesture Perch is gliding for).
///
/// - A gesture starts with `began` (or a `changed` whose `began` was missed). Each event of it is a release-velocity sample, and
///   each is checked: a gesture is only eligible while every one of its events is a continuous scroll attributed to the pad, with
///   momentum on and the app not excluded.
/// - Only `ended` launches. The driver says whether the glide really started (`launchResult`), and only then are the gesture's
///   native momentum events dropped; a decline lets them through untouched.
/// - A native momentum `begin` that arrives before the gesture's `ended` leaves that gesture to macOS: its momentum goes through
///   and the late `ended` launches nothing. (Launching there would be braked by that late `ended` while its momentum was still
///   being dropped, so the page would stop dead.) A stray momentum `continue` or `end` mid-gesture changes nothing.
/// - This only decides launching and dropping. Braking a running glide is the emitter's (`ScrollGlideRules.shouldBrakeOnWheel`),
///   the single source of truth for it: any real scroll except native momentum while a pad glide runs. The tracker applies the
///   same rule to stop dropping, so a scroll that brakes the glide never leaves its momentum dropped with nothing replacing it.
///   (A glide that runs out, or one a click or a landing finger stopped, keeps its momentum dropped: the page was meant to stop.)
public struct TrackpadScrollTracker: Sendable {
    public enum Decision: Equatable, Sendable {
        /// Let the event through. `declined`: the gesture ended here, or was left to macOS here, and why (for the log).
        case pass(declined: TrackpadScrollDecline?)
        /// Launch a glide at this velocity, then report back with `launchResult`. The event itself (an `ended`) goes through.
        case launch(TrackpadScrollVelocity)
        /// Drop the event: a native momentum event of the gesture Perch is gliding for.
        case swallow
    }

    private enum State: Equatable, Sendable {
        case idle
        /// A gesture is under way. `ineligible`: the first reason it cannot glide, if any.
        case gesture(ineligible: TrackpadScrollDecline?)
        /// A glide launched for the gesture: its native momentum is dropped until it ends or goes quiet. `last` is when the last
        /// event of the gesture arrived.
        case gliding(last: Double)
        /// The decision has been asked for and the driver has not yet said whether the glide started.
        case launching
    }

    private var state: State = .idle
    private var release = ScrollReleaseTracker()
    /// Native momentum events dropped for the current gesture.
    public private(set) var swallowed = 0

    public init() {}

    /// A glide launched for the last gesture and its momentum is being dropped.
    public var isSwallowingMomentum: Bool { if case .gliding = state { return true } else { return false } }

    /// Forgets everything: the driver stopped, or the Mac slept.
    public mutating func reset() {
        state = .idle
        release.reset()
        swallowed = 0
    }

    /// One scroll event. `now` and `wall` are a monotonic clock that freezes in sleep and the wall clock (the sleep check).
    public mutating func handle(_ s: TrackpadScrollSample, _ c: TrackpadScrollConditions, now: Double, wall: Double) -> Decision {
        // Perch's own scrolls (this glide's among them) are never measured, counted or dropped.
        if s.isOurs { return .pass(declined: nil) }
        // A decision asked for and never answered counts as a decline.
        if case .launching = state { state = .idle }
        // The momentum of a gesture that went quiet without its end is over: nothing more is dropped.
        if case .gliding(let last) = state, now - last > TrackpadScrollRules.momentumGap { state = .idle }
        // An event that brakes the glide (the emitter's own rule, so the two always agree) also stops the dropping: nothing is
        // dropped once a real scroll has stopped the glide that replaced it.
        if case .gliding = state, ScrollGlideRules.shouldBrakeOnWheel(isOurs: false, isActive: true,
                                                                      isNativeMomentum: s.scrollPhase == 0 && s.momentumPhase != 0,
                                                                      padGlide: true) { state = .idle }

        if s.scrollPhase != 0 { return phaseEvent(s, c, now: now, wall: wall) }
        if s.momentumPhase != 0 { return momentumEvent(s, now: now) }
        return .pass(declined: nil)                 // a plain scroll (a wheel, say) leaves the gesture alone
    }

    /// The driver's answer to `.launch`: whether the glide really started. Only a started glide drops native momentum.
    public mutating func launchResult(started: Bool, at now: Double) {
        guard case .launching = state else { return }
        state = started ? .gliding(last: now) : .idle
    }

    // MARK: Private

    private mutating func phaseEvent(_ s: TrackpadScrollSample, _ c: TrackpadScrollConditions, now: Double, wall: Double) -> Decision {
        switch s.scrollPhase {
        case TrackpadScrollPhase.mayBegin:
            // A finger landed (the emitter brakes, and the dropping has stopped above). A gesture may follow.
            return .pass(declined: nil)
        case TrackpadScrollPhase.began:
            startGesture(c, s)
            sample(s, now: now, wall: wall)
            return .pass(declined: nil)
        case TrackpadScrollPhase.changed:
            if case .gesture = state { note(c, s) } else { startGesture(c, s) }    // its `began` was missed
            sample(s, now: now, wall: wall)
            return .pass(declined: nil)
        case TrackpadScrollPhase.ended:
            guard case .gesture = state else { return .pass(declined: nil) }
            note(c, s)
            return decide(c, now: now)
        default:
            // Cancelled, or a value this does not know: the gesture is over and nothing glides.
            state = .idle
            release.reset()
            return .pass(declined: nil)
        }
    }

    private mutating func momentumEvent(_ s: TrackpadScrollSample, now: Double) -> Decision {
        switch state {
        case .gliding:
            swallowed += 1
            state = s.momentumPhase == TrackpadMomentumPhase.end ? .idle : .gliding(last: now)
            return .swallow
        case .gesture(let ineligible):
            // Only a `begin` belongs to this gesture: its momentum started before its `ended`, so the gesture is macOS's.
            guard s.momentumPhase == TrackpadMomentumPhase.begin else { return .pass(declined: nil) }
            state = .idle
            release.reset()
            return .pass(declined: ineligible ?? .momentumFirst)
        case .idle, .launching:
            return .pass(declined: nil)             // momentum of a gesture that did not glide, or one never seen
        }
    }

    private mutating func startGesture(_ c: TrackpadScrollConditions, _ s: TrackpadScrollSample) {
        state = .gesture(ineligible: nil)
        release.reset()
        swallowed = 0
        note(c, s)
    }

    /// Records the first reason, if any, this event makes the gesture ineligible.
    private mutating func note(_ c: TrackpadScrollConditions, _ s: TrackpadScrollSample) {
        guard case .gesture(let ineligible) = state, ineligible == nil else { return }
        let reason: TrackpadScrollDecline?
        if !c.momentum.enabled { reason = .off }
        else if !s.isContinuous { reason = .notContinuous }
        else if !c.padAttributed { reason = .notPad }
        else if c.appDisabled { reason = .appDisabled }
        else { reason = nil }
        if let reason { state = .gesture(ineligible: reason) }
    }

    private mutating func sample(_ s: TrackpadScrollSample, now: Double, wall: Double) {
        release.add(horizontal: s.horizontal, vertical: s.vertical, at: now, wall: wall)
    }

    private mutating func decide(_ c: TrackpadScrollConditions, now: Double) -> Decision {
        guard case .gesture(let ineligible) = state else { return .pass(declined: nil) }
        let velocity = release.release(now: now)
        release.reset()
        if let ineligible {
            state = .idle
            return .pass(declined: ineligible)
        }
        switch TrackpadScrollRules.launch(velocity, momentum: c.momentum) {
        case .success(let v):
            state = .launching
            return .launch(v)
        case .failure(let reason):
            state = .idle
            return .pass(declined: reason)
        }
    }
}
