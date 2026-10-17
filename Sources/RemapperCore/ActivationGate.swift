import Foundation

/// Tunables for the hold-to-activate gate. Defaults reproduce the behaviour
/// observed in Logi Options+ "Spotlight Effects" (see the research guide, 6.6).
public struct GateConfig: Codable, Equatable, Sendable {
    /// The gesture starts once sqrt(sum(dx^2 + dy^2)) of raw counts since button
    /// down exceeds this. Logi: 20 counts. Counts are per-device, so you may want
    /// to retune this for a given trackball.
    public var startDistance: Double
    /// The gesture starts once the button has been held longer than this many
    /// seconds. A release at or below it counts as a short press. Logi: 0.5 s.
    public var holdThreshold: TimeInterval
    /// Two short presses closer together than this many seconds make a double
    /// press, which cycles the selected effect. Logi: 1.0 s.
    public var doublePressWindow: TimeInterval
    /// Toggle mode: a second click inside this many seconds is a double click.
    /// Shorter than `doublePressWindow` because a turn-off waits this long.
    public var toggleClickWindow: TimeInterval

    public init(startDistance: Double = 20,
                holdThreshold: TimeInterval = 0.5,
                doublePressWindow: TimeInterval = 1.0,
                toggleClickWindow: TimeInterval = 0.4) {
        self.startDistance = startDistance
        self.holdThreshold = holdThreshold
        self.doublePressWindow = doublePressWindow
        self.toggleClickWindow = toggleClickWindow
    }

    // Config files written before `toggleClickWindow` existed must still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startDistance = try c.decode(Double.self, forKey: .startDistance)
        holdThreshold = try c.decode(TimeInterval.self, forKey: .holdThreshold)
        doublePressWindow = try c.decode(TimeInterval.self, forKey: .doublePressWindow)
        toggleClickWindow = try c.decodeIfPresent(TimeInterval.self, forKey: .toggleClickWindow) ?? 0.4
    }
}

/// The hold-to-activate state machine.
///
/// Nothing appears when the button goes down. The gate "opens" (the effect starts)
/// only once the user has moved far enough or held long enough. A release before
/// that is a short press: a first one is a click, and a second one inside the
/// double-press window is a double press (cycle effect).
///
/// Time is injected (monotonic seconds), so the whole thing is unit-testable.
public final class ActivationGate {
    public enum Release: Equatable, Sendable {
        /// The button was released after the gate had opened.
        case active
        /// A short press that was not part of a double press.
        case click
        /// A second short press inside `doublePressWindow`.
        case doublePress
        /// The button was not down.
        case none
    }

    public var config: GateConfig
    public private(set) var isDown = false
    public private(set) var isActive = false

    private var downTime: TimeInterval = 0
    private var sumSquares: Double = 0
    private var lastShortPress: TimeInterval?

    public init(config: GateConfig = GateConfig()) {
        self.config = config
    }

    public func buttonDown(at t: TimeInterval) {
        isDown = true
        isActive = false
        downTime = t
        sumSquares = 0
    }

    /// Feed raw movement. Returns true on the call that opens the gate.
    @discardableResult
    public func motion(dx: Double, dy: Double, at t: TimeInterval) -> Bool {
        guard isDown, !isActive else { return false }
        sumSquares += dx * dx + dy * dy
        return evaluate(at: t)
    }

    /// Call periodically (Logi uses a 20 ms timer) so a still hold can open the
    /// gate. Returns true on the call that opens it.
    @discardableResult
    public func tick(at t: TimeInterval) -> Bool {
        guard isDown, !isActive else { return false }
        return evaluate(at: t)
    }

    public func buttonUp(at t: TimeInterval) -> Release {
        guard isDown else { return .none }
        // A hold that crossed the threshold between ticks still counts as active.
        if !isActive { _ = evaluate(at: t) }
        defer {
            isDown = false
            isActive = false
            sumSquares = 0
        }
        if isActive { return .active }

        if let last = lastShortPress, t - last < config.doublePressWindow {
            lastShortPress = nil
            return .doublePress
        }
        lastShortPress = t
        return .click
    }

    /// Drop any in-flight state, for example when the display configuration
    /// changes or the app is disabled.
    public func reset() {
        isDown = false
        isActive = false
        sumSquares = 0
        lastShortPress = nil
    }

    private func evaluate(at t: TimeInterval) -> Bool {
        let farEnough = sumSquares.squareRoot() > config.startDistance
        let heldLongEnough = (t - downTime) > config.holdThreshold
        if farEnough || heldLongEnough {
            isActive = true
            return true
        }
        return false
    }
}

/// Collects raw deltas between flushes. Logi sums queued deltas and applies them
/// on a 20 ms timer rather than per report.
public struct MotionAccumulator {
    private var dx: Double = 0
    private var dy: Double = 0

    public init() {}

    public mutating func add(dx: Double, dy: Double) {
        self.dx += dx
        self.dy += dy
    }

    public mutating func drain() -> (dx: Double, dy: Double) {
        defer { dx = 0; dy = 0 }
        return (dx, dy)
    }

    public mutating func clear() {
        dx = 0
        dy = 0
    }
}
