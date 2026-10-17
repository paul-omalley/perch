import Foundation

/// One click toggles an effect on or off; a double click cycles to the next effect.
///
/// The awkward part is that the first click of a double click looks exactly like a
/// single click. The rule used here keeps the common case instant:
///
/// - Turning **on** happens immediately on the first click.
/// - Turning **off** is deferred by `window` seconds, to see whether a second click
///   follows. If it does, that was a double click: cycle the effect and stay on.
///   If it does not, turn off once the window has passed.
///
/// So only "off" can lag, by one window, and double-clicking while the effect is on
/// never flickers it off and back on.
///
/// Time is injected (monotonic seconds), so this is fully unit-testable.
public final class ToggleClickDetector {
    public enum Action: Equatable, Sendable {
        case none
        case turnOn
        case turnOff
        /// A double click: switch to the next effect. The effect stays on.
        case cycle
    }

    public var window: TimeInterval
    /// Whether the effect should currently be showing.
    public private(set) var isOn = false
    /// True while a turn-off is waiting on a possible second click.
    public var hasPendingOff: Bool { pendingOffAt != nil }

    private var lastClick: TimeInterval?
    private var pendingOffAt: TimeInterval?

    public init(window: TimeInterval = 0.4) {
        self.window = window
    }

    /// A press of the toggle button.
    public func click(at t: TimeInterval) -> Action {
        if let last = lastClick, t - last < window {
            // Second click of a double click.
            lastClick = nil
            pendingOffAt = nil
            isOn = true
            return .cycle
        }
        lastClick = t
        if isOn {
            pendingOffAt = t + window      // maybe a double click: wait and see
            return .none
        }
        isOn = true
        return .turnOn
    }

    /// Call periodically so a deferred turn-off can fire.
    public func tick(at t: TimeInterval) -> Action {
        guard let deadline = pendingOffAt, t >= deadline else { return .none }
        pendingOffAt = nil
        isOn = false
        return .turnOff
    }

    public func reset() {
        isOn = false
        lastClick = nil
        pendingOffAt = nil
    }
}
