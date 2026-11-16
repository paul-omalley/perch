import Foundation

// Momentum: the mouse-wheel flywheel. Pure logic, no clock and no screen. Slow and single clicks go through `SmoothScroller` exactly
// as they do today, so ordinary scrolling does not change. A fast spin (clicks close together) turns into impulses on a
// `MomentumGlide`, so the page keeps travelling after the wheel stops, and a spin that carries on keeps feeding it.

// `SmoothScroller` is plain value data. The flywheel is Sendable, so the conformance is stated here rather than by editing it.
extension SmoothScroller: Sendable {}

/// The wheel flywheel. Feed it wheel clicks and the passage of time; it says what to scroll next.
///
/// How the two halves share the work:
///
/// - **Below the spin threshold** a click goes straight to the internal `SmoothScroller`, and `tick` hands back its steps untouched.
///   With momentum off, or while no spin has happened, the result is identical to a lone `SmoothScroller`.
/// - **At or above it** (and for as long as a glide is running) a click becomes a velocity impulse on the `MomentumGlide`. One click
///   adds `impulseGain * pixels / T` px/s, where `pixels` is what the smooth scroller would travel for that click (same distance setting, same
///   acceleration boost) and `T` is the glide's time constant, so a click travels at least as far as it does today (the gain makes up for the glide's drag).
/// - **No double counting.** A click goes to exactly one of the two. Whatever the `SmoothScroller` already had queued from earlier
///   slow clicks (usually the first click of the spin) carries on easing out beside the glide, and `tick` adds the two together.
///   Distance is therefore neither dropped nor counted twice.
/// - **Against the travel**: a click against the direction of travel drops the glide and the queue and answers at once. The page does
///   not stop in between: the gesture stays open and carries on with the new direction.
public struct WheelFlywheel: Sendable {
    /// The spin speed (clicks per second) at which a flywheel engages, at the least and the most sensitive ends of the slider.
    /// A geometric blend between them puts the default sensitivity (0.7) at about 8.6 clicks per second, a brisk spin:
    /// unhurried scrolling is a few clicks a second and a free-spinning wheel manages 20 or more.
    public static let spinThresholdLeastSensitive = 30.0
    public static let spinThresholdMostSensitive = 5.0

    /// The clicks per second a spin must reach to engage inertia, for a sensitivity slider value (0 needs a hard spin, 1 a gentle one).
    public static func spinThreshold(sensitivity: Double) -> Double {
        let s = sensitivity.isNaN ? MomentumTuning().sensitivity : min(max(sensitivity, 0), 1)
        return spinThresholdLeastSensitive * pow(spinThresholdMostSensitive / spinThresholdLeastSensitive, s)
    }

    /// How much more a spin click is worth to the glide than the distance it would travel in a plain glide. The glide's constant drag
    /// eats the small speeds a click adds, so without this a spin would travel less far than the same spin does today.
    public static let impulseGain = 2.0

    private var scroller = SmoothScroller()
    private var glide = MomentumGlide(tuning: MomentumTuning())
    private var glideTuning = MomentumTuning().clamped
    private var lastClickX: TimeInterval = -.infinity
    private var lastClickY: TimeInterval = -.infinity
    private var directionX = 0.0, directionY = 0.0    // sign of the last click on each axis
    private var engaged = false      // the glide has been used since things were last idle, so steps are merged and phased here
    private var open = false         // a began or changed step has been sent without its ended
    private var closing = false      // merged motion is done and only the closing "ended" is left to send

    public init() {}

    /// Something is gliding, queued, or about to say it has ended.
    public var isActive: Bool { scroller.isActive || glide.isActive || engaged }

    /// A wheel click, in lines, with the sign macOS gave it. `time` is when it happened.
    public mutating func addClick(vertical: Double, horizontal: Double, at time: TimeInterval, smooth: SmoothScrollSettings, momentum: ScrollMomentum) {
        let v = vertical.isFinite ? vertical : 0, h = horizontal.isFinite ? horizontal : 0
        guard v != 0 || h != 0 else { return }
        let wasActive = isActive

        // How fast the wheel is turning: the same gap-to-rate rule the smooth scroller uses for its own boost.
        func rate(_ last: TimeInterval) -> Double { let gap = time - last; return gap > 0 && gap < 0.6 ? 1 / gap : 0 }
        let spin = max(v != 0 ? rate(lastClickY) : 0, h != 0 ? rate(lastClickX) : 0)
        let opposed = wasActive && ((v != 0 && directionY != 0 && (v < 0) != (directionY < 0)) || (h != 0 && directionX != 0 && (h < 0) != (directionX < 0)))
        if v != 0 { lastClickY = time; directionY = v < 0 ? -1 : 1 }
        if h != 0 { lastClickX = time; directionX = h < 0 ? -1 : 1 }

        guard momentum.enabled else {
            // Momentum off: exactly the smooth scroller. A glide left over from before is dropped; the queue and phases finish normally.
            glide.cancel()
            scroller.addClick(vertical: v, horizontal: h, at: time, settings: smooth)
            if engaged { closing = false }
            return
        }

        let threshold = Self.spinThreshold(sensitivity: momentum.tuning.sensitivity)
        let toGlide = glide.isActive || spin >= threshold
        if !toGlide {
            scroller.addClick(vertical: v, horizontal: h, at: time, settings: smooth)
            if engaged { closing = false }
            return
        }

        // Against the travel: drop everything. The smooth scroller on its own already turns round at once, so it is only dropped
        // here when the glide is involved.
        if opposed { glide.cancel(); scroller.cancel() }
        // A new tuning applies to a new glide, never one in flight.
        let tuning = momentum.tuning.clamped
        if !glide.isActive, tuning != glideTuning { glide = MomentumGlide(tuning: tuning); glideTuning = tuning }

        let t = MomentumGlide.timeConstant(glide: glideTuning.glide)
        let boost = 1 + min(max(smooth.acceleration, 0), 1) * (min(max(spin, 3), 30) - 3) / 9
        let pixels = SmoothScrollSettings.pixelsPerClick * min(max(smooth.distance, 0.1), 5) * boost
        glide.addImpulse(vx: h * pixels * Self.impulseGain / t, vy: v * pixels * Self.impulseGain / t)
        if glide.isActive {
            engaged = true; closing = false
        } else {
            // Too small to start a glide (a tiny distance setting with the longest glide): the smooth scroller keeps it instead.
            scroller.addClick(vertical: v, horizontal: h, at: time, settings: smooth)
            if engaged { closing = false }
        }
    }

    /// Advance by `dt` seconds. Returns what to send, or nil if there is nothing to send this time.
    public mutating func tick(dt: TimeInterval, smooth: SmoothScrollSettings, momentum: ScrollMomentum) -> SmoothScroller.Step? {
        guard isActive, dt > 0 else { return nil }
        if !momentum.enabled { glide.cancel() }

        guard engaged else {
            // Plain smooth scrolling: the scroller's steps, untouched. The one change is after a drop (against the travel, or momentum
            // switched off mid-glide), when the gesture is already open and the scroller would open it a second time.
            guard var step = scroller.tick(dt: dt, settings: smooth) else { return nil }
            if step.phase == .began, open { step.phase = .changed }
            open = step.phase != .ended
            return step
        }

        if closing {
            finish()
            return SmoothScroller.Step(dx: 0, dy: 0, phase: .ended)
        }
        // The queue and the glide are added together: the queue is distance already earned, the glide is what the spin is still earning.
        let queued = scroller.tick(dt: dt, settings: smooth)
        let gliding = glide.isActive ? glide.tick(dt: dt) : nil
        let dx = (queued?.dx ?? 0) + (gliding?.dx ?? 0)
        let dy = (queued?.dy ?? 0) + (gliding?.dy ?? 0)
        let done = !glide.isActive && !scroller.isActive
        if dx != 0 || dy != 0 {
            let phase: SmoothScroller.Phase = open ? .changed : .began
            open = true
            if done { closing = true }
            return SmoothScroller.Step(dx: dx, dy: dy, phase: phase)
        }
        if done {
            let wasOpen = open
            finish()
            return wasOpen ? SmoothScroller.Step(dx: 0, dy: 0, phase: .ended) : nil
        }
        return nil
    }

    /// Stop at once, dropping the glide and whatever is queued. Like `SmoothScroller.cancel`, it sends nothing: the caller decides
    /// whether to close an open gesture.
    public mutating func cancel() {
        scroller.cancel(); glide.cancel()
        engaged = false; open = false; closing = false
        directionX = 0; directionY = 0
    }

    private mutating func finish() {
        engaged = false; open = false; closing = false
    }
}
