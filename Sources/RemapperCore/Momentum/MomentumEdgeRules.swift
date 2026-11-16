import CoreGraphics
import Foundation

// Momentum: what a cursor glide does at the edge of the display layout. Pure geometry, so the same rules serve every platform.
//
// The idea (an axis held by an edge is dropped so the glide slides along the edge or ends) is Coast's pinnedX / pinnedY logic
// (MIT licence, Copyright (c) 2026 Seth Eastwood; licence copy in docs/third-party/coast-LICENSE.txt). Coast infers the pin from
// where the window server left the cursor; here the layout is known up front, so the pin is worked out directly.

public enum MomentumEdgeRules {
    /// How much speed a bounce keeps on the axis it reverses.
    public static let bounceRetention = 0.5

    /// Moves `position` by `step` and settles the result against the layout.
    ///
    /// A step that lands on any display (a rectangle's half-open area, seam strip included) is left alone, so a glide crosses from one display to the next, and across the seam
    /// between side-by-side displays, without noticing. A step that lands off every display is held at the nearest edge
    /// (`Geometry.clamp`), and each axis it was held on is dealt with by `mode`: `.slide` drops that axis's velocity and keeps
    /// the other, so the glide runs along the edge; `.bounce` sends that axis back the other way, at `bounceRetention` of the speed.
    /// With no bounds the step is applied as given.
    public static func resolve(position: CGPoint, step: CGVector, velocity: CGVector, bounds: [CGRect], mode: MomentumEdge) -> (position: CGPoint, velocity: CGVector) {
        let target = CGPoint(x: position.x + step.dx, y: position.y + step.dy)
        guard !bounds.isEmpty else { return (target, velocity) }
        // Half-open containment, so the last point of a display (past Geometry.clamp's one point inset) still counts as on it, and a
        // fractional position crossing a seam is never mistaken for an edge.
        if bounds.contains(where: { $0.contains(target) }) { return (target, velocity) }
        let held = Geometry.clamp(target, to: bounds)
        var v = velocity
        if held.x != target.x { v.dx = mode == .bounce ? -velocity.dx * bounceRetention : 0 }
        if held.y != target.y { v.dy = mode == .bounce ? -velocity.dy * bounceRetention : 0 }
        return (held, v)
    }
}
