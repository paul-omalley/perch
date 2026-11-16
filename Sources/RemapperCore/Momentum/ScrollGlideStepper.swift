import Foundation

// Momentum: one scroll glide as a stream of scroll steps, with the phase each carries. The shared emitter (trackball release now,
// trackpad inertia later) ticks one of these and posts what it returns. Pure, so "one began at most, one ended exactly once, and
// an open gesture is continued rather than begun again" is checked by tests, not by hand.

/// A glide over `MomentumGlide`, plus the bookkeeping of a phased scroll gesture.
///
/// Steps are in the convention of `Engine.postScroll`: `vertical` is what `postScroll(vertical:)` takes, `horizontal` what
/// `postScroll(horizontal:)` takes, so whoever posts negates `horizontal` for the event's second wheel axis exactly as it does.
public struct ScrollGlideStepper: Sendable {
    /// The phase a step is posted with. `none` is a glide that sends no phases (the setting is off).
    public enum Phase: Equatable, Sendable { case none, began, changed, ended }

    public struct Step: Equatable, Sendable {
        public var horizontal: Int
        public var vertical: Int
        public var phase: Phase
        public init(horizontal: Int, vertical: Int, phase: Phase) { self.horizontal = horizontal; self.vertical = vertical; self.phase = phase }
    }

    private var glide: MomentumGlide
    private let phases: Bool
    /// A phased gesture has been opened (began or changed sent, or handed over by the caller) and not yet closed.
    private var gestureOpen: Bool

    /// - Parameters:
    ///   - phases: send began/changed/ended with the steps.
    ///   - gestureOpen: the caller hands over a gesture it has already begun (and not ended), so the glide continues it with
    ///     `changed` and ends it, instead of beginning a second. Ignored when `phases` is false.
    public init(tuning: MomentumTuning, phases: Bool, gestureOpen: Bool) {
        glide = MomentumGlide(tuning: tuning)
        self.phases = phases
        self.gestureOpen = phases && gestureOpen
    }

    public var isActive: Bool { glide.isActive }

    /// Starts at this velocity (px/s). False when it is too slow to matter (or not a number): nothing runs, and a gesture the
    /// caller handed over is still the caller's to close.
    public mutating func launch(vx: Double, vy: Double) -> Bool {
        glide.launch(vx: vx, vy: vy)
        return glide.isActive
    }

    /// Advances by `dt` seconds. Usually one step; the tick that ends the glide also returns its closing `ended`; none when
    /// nothing moves. Whole pixels only, so a slow tail has ticks with nothing to post.
    public mutating func tick(dt: Double) -> [Step] {
        guard glide.isActive, let move = glide.tick(dt: dt) else { return [] }
        var steps: [Step] = []
        if move.dx != 0 || move.dy != 0 {
            let phase: Phase = phases ? (gestureOpen ? .changed : .began) : .none
            steps.append(Step(horizontal: move.dx, vertical: move.dy, phase: phase))
            if phases { gestureOpen = true }
        }
        if !glide.isActive, let end = close() { steps.append(end) }
        return steps
    }

    /// Stops now. Returns the `ended` step if a phased gesture is open, once; nil otherwise.
    public mutating func cancel() -> Step? {
        glide.cancel()
        return close()
    }

    private mutating func close() -> Step? {
        guard phases, gestureOpen else { return nil }
        gestureOpen = false
        return Step(horizontal: 0, vertical: 0, phase: .ended)
    }
}
