import Foundation

/// Turns the movement while a mouse's gesture button is held into swipes, the way Logi Options+ does: continuous, so a swipe
/// fires the moment it is long enough and keeps firing at a steady pace while the movement goes on, and tolerant of the small
/// shift that pressing the button causes. Pure: it never reads a clock, every time is an argument, so it is unit tested.
///
/// - Settle: motion in the first `settle` seconds after the press is the click itself moving the mouse. It is dropped
///   entirely, never counted towards a swipe or towards the tap test.
/// - Dead zone: net movement inside the dead zone counts as no movement. It does not move the tap test, and it is how much
///   sideways drift a clear swipe forgives. It is never more than half the threshold (`effectiveDeadZone`), so at a low
///   threshold it cannot swallow most of the distance a tap is allowed.
/// - Swipe: the net movement since the press (or since the last fire) reaches `threshold` on one axis and that axis clearly
///   leads the other (the same 1.5 to 1 as `GestureRecognizer`, after the dead zone is taken off the weaker axis).
/// - After a fire the net movement starts again from zero. The same direction fires again only once the repeat pause
///   (`repeatPauseX` across, `repeatPauseY` up and down) is over and a full threshold has built up. Movement that way during
///   the pause is kept, but never more than one threshold's worth, so a slow steady roll repeats at the pause's pace instead
///   of waiting a whole threshold after it. Any other direction can fire at once, but needs a full threshold of its own,
///   so reversing is not instant.
/// - Tap: nothing fired and the furthest the pointer got from where it began (outside the dead zone, after settle) stayed
///   under 0.75 of the threshold.
public struct GestureStepper: Sendable {
    /// The tap limit, as a fraction of the threshold.
    public static let tapFraction = 0.75
    /// The default settle window, in seconds: how long after the press the click's own shift is ignored.
    public static let defaultSettle: TimeInterval = 0.12

    public var threshold: Double
    public let settle: TimeInterval
    public let deadZone: Double
    public let repeatPauseX: TimeInterval
    public let repeatPauseY: TimeInterval

    public private(set) var netX = 0.0
    public private(set) var netY = 0.0
    private var peak = 0.0
    private var began: TimeInterval = 0
    private var lastDirection: GestureDirection?
    private var lastFired: TimeInterval = 0
    public private(set) var hasFired = false

    public init(threshold: Double, settle: TimeInterval = GestureStepper.defaultSettle, deadZone: Double = 25,
                repeatPauseX: TimeInterval = 0.4, repeatPauseY: TimeInterval = 0.3) {
        self.threshold = threshold
        self.settle = settle
        self.deadZone = deadZone
        self.repeatPauseX = repeatPauseX
        self.repeatPauseY = repeatPauseY
    }

    /// The button went down at `time`. Forgets everything from the last gesture.
    public mutating func begin(at time: TimeInterval) {
        began = time
        netX = 0; netY = 0; peak = 0
        lastDirection = nil
        lastFired = 0
        hasFired = false
    }

    /// The dead zone in use: `deadZone`, but never more than half the threshold (the API allows a threshold as low as 30, and
    /// a 25 count dead zone would then disagree with the tap limit of 22.5).
    public var effectiveDeadZone: Double { min(deadZone, 0.5 * threshold) }

    /// Net movement is inside the dead zone, so it is not yet movement at all.
    public var isInDeadZone: Bool { hypot(netX, netY) < effectiveDeadZone }

    /// Feed raw movement (y grows downwards). Returns the swipe to run now, if this movement completes one.
    public mutating func move(dx: Double, dy: Double, at time: TimeInterval) -> GestureDirection? {
        // The click's own shift: not movement.
        if time - began < settle { return nil }

        netX += dx; netY += dy

        // Same direction as the last fire, inside its pause: keep the movement, but no more than one threshold's worth. It
        // cannot fire yet; once the pause is over a threshold is already waiting, so a slow roll repeats at the pause's pace.
        var paused: GestureDirection?
        if let last = lastDirection, time - lastFired < pause(for: last) - 1e-9 {
            paused = last
            switch last {
            case .right: netX = min(netX, threshold)
            case .left: netX = max(netX, -threshold)
            case .down: netY = min(netY, threshold)
            case .up: netY = max(netY, -threshold)
            }
        }

        let distance = hypot(netX, netY)
        if distance >= effectiveDeadZone { peak = max(peak, distance) }

        guard let d = direction(), d != paused else { return nil }
        hasFired = true
        lastDirection = d
        lastFired = time
        netX = 0; netY = 0
        return d
    }

    /// Whether letting go now is a tap: nothing fired and the pointer never really left the spot.
    public func isTap(at time: TimeInterval) -> Bool {
        !hasFired && peak < GestureStepper.tapFraction * threshold
    }

    private func pause(for d: GestureDirection) -> TimeInterval {
        (d == .left || d == .right) ? repeatPauseX : repeatPauseY
    }

    /// The direction of the net movement if it is long and clear enough.
    private func direction() -> GestureDirection? {
        let ax = abs(netX), ay = abs(netY)
        let major = max(ax, ay)
        // Sideways drift up to the dead zone is forgiven.
        let minor = max(0, min(ax, ay) - effectiveDeadZone)
        guard major >= threshold, major >= minor * GestureRecognizer.dominance else { return nil }
        if ax >= ay { return netX > 0 ? .right : .left }
        return netY > 0 ? .down : .up
    }
}
