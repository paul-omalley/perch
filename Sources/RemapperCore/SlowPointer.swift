import CoreGraphics
import Foundation

/// The maths behind slow-pointer ("sniper") mode.
///
/// How it works on macOS, learned the hard way from live logs:
///
/// - The tap's integer `deltaX/deltaY` fields are **useless for this**. At trackball
///   speeds most single reports move the cursor by well under a pixel, and the
///   integer fields round that to 0, so scaling them throws most of the motion away.
///   The true, fractional movement is only visible as the change in each event's
///   `location` between consecutive events.
/// - So we scale the *location differences* and integrate our own virtual cursor
///   position in floating point. The fractional part lives in that position, which
///   means slow movement never stalls (no dead zone, the stiction problem).
/// - When we swallow a move and post our own, the HID system's internal position
///   resets to our posted position a few milliseconds later. When our own event
///   comes back through the tap we must resync the reference to it, or the next
///   delta would include a bogus jump.
public struct SlowPointer {
    /// Where we believe the cursor is, in global display coordinates (top-left origin).
    public private(set) var position: CGPoint?
    private var reference: CGPoint?        // HID system's position after the last event we saw
    private var lastPostedRounded: CGPoint?

    public init() {}

    public var isActive: Bool { position != nil }

    public mutating func begin(at p: CGPoint?) {
        position = p
        reference = p
        lastPostedRounded = p.map { CGPoint(x: $0.x.rounded(), y: $0.y.rounded()) }
    }

    public mutating func end() {
        position = nil
        reference = nil
        lastPostedRounded = nil
    }

    /// One of OUR posted moves came back through the tap: the system's position is
    /// now `p`, so measure the next delta from there.
    public mutating func ownMoveSeen(at p: CGPoint) {
        reference = p
    }

    /// A move from another device passed through unscaled and moved the real cursor.
    public mutating func passthrough(at p: CGPoint) {
        position = p
        reference = p
        lastPostedRounded = CGPoint(x: p.x.rounded(), y: p.y.rounded())
    }

    /// An original (unscaled) move from the slowed device, reported at `location`.
    /// Returns where to post the replacement move, plus the whole-pixel delta to put
    /// in its delta fields.
    public mutating func apply(eventLocation loc: CGPoint, factor: Double, bounds: [CGRect])
        -> (target: CGPoint, delta: (dx: Int, dy: Int)) {
        let prev = reference ?? loc
        reference = loc
        let base = position ?? loc
        // Factor 0 parks the pointer: every move is replaced by one to the same spot,
        // which keeps the system's internal position from drifting away from the cursor.
        let f = CGFloat(min(max(factor, 0), 1))
        let next = CGPoint(x: base.x + (loc.x - prev.x) * f, y: base.y + (loc.y - prev.y) * f)
        let target = Geometry.clamp(next, to: bounds)
        position = target

        let rounded = CGPoint(x: target.x.rounded(), y: target.y.rounded())
        let before = lastPostedRounded ?? rounded
        lastPostedRounded = rounded
        return (target, (Int(rounded.x - before.x), Int(rounded.y - before.y)))
    }
}
