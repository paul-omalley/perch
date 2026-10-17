import AppKit
import RemapperCore

/// Spotlight dim: an opaque colour everywhere except a circular hole around the
/// pointer, with a hard edge about a pixel wide. The colour's *alpha* is applied
/// to the whole window, so it is also the fade-in target (Logi's default colour
/// is about 80% black).
final class VignetteView: EffectView {
    private let dim = CALayer()
    private let hole = CAShapeLayer()
    private let radius: CGFloat
    private var pointer: CGPoint?

    init(frame: NSRect, color: RGBA, diameterPercent: Double, screenHeight: CGFloat) {
        radius = CGFloat(Geometry.radius(percent: diameterPercent, screenHeight: Double(screenHeight)))
        super.init(frame: frame)

        // Opaque RGB. The alpha lives on the window.
        dim.backgroundColor = CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1)
        hole.fillColor = CGColor(gray: 0, alpha: 1)
        hole.fillRule = .evenOdd
        dim.mask = hole
        layer?.addSublayer(dim)
        withoutAnimation { relayout() }
    }

    override func layout() {
        super.layout()
        withoutAnimation { relayout() }
    }

    override func setPointer(_ local: CGPoint?) {
        pointer = local
        withoutAnimation { rebuildPath() }
    }

    private func relayout() {
        dim.frame = bounds
        hole.frame = bounds
        rebuildPath()
    }

    private func rebuildPath() {
        let path = CGMutablePath()
        path.addRect(bounds)
        if let p = pointer {
            path.addPath(circlePath(centre: p, radius: radius))
        }
        hole.path = path
    }
}
