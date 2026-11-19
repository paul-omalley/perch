import Foundation

/// Turns the movement while a mouse's gesture button is held into swipes, the way Logi Options+ does: continuous, so a swipe
/// fires the moment it is long enough and keeps firing at a steady pace while the movement goes on, and tolerant of the small
/// shift that pressing the button causes. Pure: it never reads a clock, every time is an argument, so it is unit tested.
///
/// - Settle: motion in the first `settle` seconds after the press is the click itself moving the mouse. It is dropped
///   entirely, never counted towards a swipe or towards the tap test.
/// - Dead zone: net movement inside `deadZone` counts as no movement. It does not move the tap test, and it is how much
///   sideways drift a clear swipe forgives.
/// - Swipe: the net movement since the press (or since the last fire) reaches `threshold` on one axis and that axis clearly
///   leads the other (the same 1.5 to 1 as `GestureRecognizer`, after the dead zone is taken off the weaker axis).
/// - After a fire the net movement starts again from zero. The same direction fires again only after the repeat pause
///   (`repeatPauseX` across, `repeatPauseY` up and down) and another full threshold of movement made after it; movement that
///   way during the pause is dropped. Any other direction can fire at once, but needs a full threshold of its own, so
///   reversing is not instant.
/// - Tap: nothing fired and the furthest the pointer got from where it began (outside the dead zone, after settle) stayed
///   under 0.75 of the threshold.
public struct GestureStepper: Sendable {
    /// The tap limit, as a fraction of the threshold.
    public static let tapFraction = 0.75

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

    public init(threshold: Double, settle: TimeInterval = 0.12, deadZone: Double = 25,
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

    /// Net movement is inside the dead zone, so it is not yet movement at all.
    public var isInDeadZone: Bool { hypot(netX, netY) < deadZone }

    /// Feed raw movement (y grows downwards). Returns the swipe to run now, if this movement completes one.
    public mutating func move(dx: Double, dy: Double, at time: TimeInterval) -> GestureDirection? {
        // The click's own shift: not movement.
        if time - began < settle { return nil }

        var dx = dx, dy = dy
        // Same direction as the last fire, inside its pause: drop the movement that way (the rest still counts).
        if let last = lastDirection, time - lastFired < pause(for: last) - 1e-9 {
            switch last {
            case .right: dx = min(dx, 0)
            case .left: dx = max(dx, 0)
            case .down: dy = min(dy, 0)
            case .up: dy = max(dy, 0)
            }
        }
        netX += dx; netY += dy

        let distance = hypot(netX, netY)
        if distance >= deadZone { peak = max(peak, distance) }

        guard let d = direction() else { return nil }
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
        let minor = max(0, min(ax, ay) - deadZone)
        guard major >= threshold, major >= minor * GestureRecognizer.dominance else { return nil }
        if ax >= ay { return netX > 0 ? .right : .left }
        return netY > 0 ? .down : .up
    }
}
