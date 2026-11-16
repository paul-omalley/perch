import Foundation

/// Smooth scrolling for a mouse whose wheel clicks line by line: each click is turned into a glide of small pixel steps that
/// eases out, the way a free-spinning wheel (the MX Master's) feels. Chosen per mouse, and off until you switch it on.
public struct SmoothScrollSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// 0 is a short, snappy glide; 1 is a long, floaty one.
    public var smoothness: Double
    /// How far one click travels, as a multiple of the usual (1 is about 60 pixels).
    public var distance: Double
    /// 0 to 1: how much faster spins travel further.
    public var acceleration: Double
    /// Tag the scrolls with begin/change/end phases, as a trackpad does (rubber-banding in Safari). Off by default:
    /// some web pages react badly to it (the same caution as the trackball's scroll mode).
    public var usePhases: Bool

    public init(enabled: Bool = false, smoothness: Double = 0.4, distance: Double = 1, acceleration: Double = 0.3, usePhases: Bool = false) {
        self.enabled = enabled; self.smoothness = smoothness; self.distance = distance
        self.acceleration = acceleration; self.usePhases = usePhases
    }

    public static let pixelsPerClick = 60.0
    public static let smoothnessRange = 0.0...1.0
    public static let distanceRange = 0.4...3.0

    /// The time constant of the glide, in seconds: about 63 percent of a click's distance is covered in this time and the glide
    /// is over in roughly four to five times it.
    public var glideSeconds: Double { 0.04 + 0.30 * min(max(smoothness, 0), 1) }
}

/// The maths of the glide, with no clock or screen: feed it clicks and the passage of time, and it says how many pixels to scroll
/// next. Distance is conserved (a click always travels the same total), the glide eases out, a click against the direction of travel
/// turns it round at once, and the result does not depend on how fast it is ticked.
public struct SmoothScroller: Sendable {
    public enum Phase: Equatable, Sendable { case began, changed, ended }

    public struct Step: Equatable, Sendable {
        public var dx: Int
        public var dy: Int
        public var phase: Phase
        public init(dx: Int, dy: Int, phase: Phase) { self.dx = dx; self.dy = dy; self.phase = phase }
    }

    /// One direction of travel.
    private struct Axis {
        var remaining = 0.0        // pixels still to travel
        var carry = 0.0            // the fraction of a pixel worked out but not yet sent
        var lastClick: TimeInterval = -.infinity

        mutating func add(lines: Double, at time: TimeInterval, settings s: SmoothScrollSettings) {
            guard lines != 0 else { return }
            // Clicks in quick succession travel further, up to four times as far at a fast spin.
            let gap = time - lastClick
            let rate = gap > 0 && gap < 0.6 ? 1 / gap : 0
            let boost = 1 + min(max(s.acceleration, 0), 1) * (min(max(rate, 3), 30) - 3) / 9
            let pixels = lines * SmoothScrollSettings.pixelsPerClick * min(max(s.distance, 0.1), 5) * boost
            // Turning round: what was left in the other direction is dropped, so the page answers at once.
            if remaining != 0, (remaining < 0) != (pixels < 0) { remaining = 0; carry = 0 }
            remaining = min(max(remaining + pixels, -SmoothScroller.queueLimit), SmoothScroller.queueLimit)
            lastClick = time
        }

        /// Whole pixels to send for `fraction` of what is left.
        mutating func step(_ fraction: Double) -> Int {
            let take = remaining * fraction
            remaining -= take
            let total = carry + take
            let whole = total.rounded(.towardZero)
            carry = total - whole
            return Int(whole)
        }

        /// Send everything that is left.
        mutating func flush() -> Int {
            let total = remaining + carry
            remaining = 0; carry = 0
            return Int(total.rounded())
        }

        var remainingMagnitude: Double { abs(remaining) }
    }

    private var x = Axis(), y = Axis()
    private var started = false      // a step has been sent, so the next one is a continuation
    private var finishing = false    // the motion is done and only the closing "ended" is left to send

    public init() {}

    /// Something is gliding, or about to say it has ended.
    public var isActive: Bool { started || x.remaining != 0 || y.remaining != 0 }

    /// The most pixels a pile of fast clicks may queue up, so a burst never means a long unstoppable run.
    public static let queueLimit = 6000.0

    /// A wheel click. `vertical` and `horizontal` are in lines (a click is one; the system's own acceleration may make it more),
    /// with the sign macOS gave them.
    public mutating func addClick(vertical: Double = 0, horizontal: Double = 0, at time: TimeInterval, settings: SmoothScrollSettings) {
        y.add(lines: vertical, at: time, settings: settings)
        x.add(lines: horizontal, at: time, settings: settings)
        if vertical != 0 || horizontal != 0 { finishing = false }
    }

    /// Advance by `dt` seconds. Returns what to send, or nil if there is nothing to send this time.
    public mutating func tick(dt: TimeInterval, settings: SmoothScrollSettings) -> Step? {
        guard isActive, dt > 0 else { return nil }
        if finishing {
            finishing = false; started = false
            return Step(dx: 0, dy: 0, phase: .ended)
        }
        // Exponential ease-out: each tick covers the same share of what remains, whatever the tick length.
        let fraction = 1 - exp(-dt / settings.glideSeconds)
        var dx = x.step(fraction), dy = y.step(fraction)
        // Close enough: send the last of it and finish on the next tick.
        let done = max(x.remainingMagnitude, y.remainingMagnitude) < 0.75
        if done { dx += x.flush(); dy += y.flush() }
        if dx == 0, dy == 0 {
            if done {                       // nothing left to send: close the gesture if one was open
                let wasOpen = started
                started = false
                return wasOpen ? Step(dx: 0, dy: 0, phase: .ended) : nil
            }
            return nil
        }
        let phase: Phase = started ? .changed : .began
        started = true
        if done { finishing = true }
        return Step(dx: dx, dy: dy, phase: phase)
    }

    /// Stop at once, dropping whatever is left.
    public mutating func cancel() {
        x = Axis(); y = Axis(); started = false; finishing = false
    }
}
