import CoreGraphics
import Foundation

public enum Geometry {
    /// Keep a point inside the union of the given frames. A point already inside
    /// any frame is returned unchanged. Otherwise it snaps to the nearest edge,
    /// stopping `inset` points short of the far edge (Logi stops 1 pt short).
    public static func clamp(_ p: CGPoint, to frames: [CGRect], inset: CGFloat = 1) -> CGPoint {
        guard !frames.isEmpty else { return p }
        var best = p
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for f in frames {
            let c = CGPoint(
                x: min(max(p.x, f.minX), f.maxX - inset),
                y: min(max(p.y, f.minY), f.maxY - inset)
            )
            let d = hypot(c.x - p.x, c.y - p.y)
            if d == 0 { return p }
            if d < bestDistance {
                bestDistance = d
                best = c
            }
        }
        return best
    }

    /// Lens or spotlight radius in points. Logi sizes its effects as a percentage
    /// of the screen *height*: on-screen diameter = percent% of height.
    public static func radius(percent: Double, screenHeight: Double) -> Double {
        percent / 100 * screenHeight / 2
    }

    public static func centre(of rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }
}
