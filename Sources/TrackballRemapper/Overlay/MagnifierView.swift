import AppKit
import RemapperCore

/// A circular lens showing a **frozen snapshot** of the screen magnified about
/// the pointer, matching Logi's behaviour (research guide 6.3):
///
/// - The snapshot is taken once, when the effect starts, so the lens does not
///   update if the screen changes underneath it.
/// - Magnification is about the pointer, so the pixel under the pointer stays put.
/// - Lens diameter is a percentage of screen height.
/// - The rim is two bands: the user colour inside, opaque black outside, each
///   3.75 pt wide. The bands sit inside the lens radius.
final class MagnifierView: EffectView {
    private static let bandWidth: CGFloat = 3.75

    private let lens = CALayer()
    private let lensMask = CAShapeLayer()
    private let imageLayer = CALayer()
    private let colourRing = CAShapeLayer()
    private let blackRing = CAShapeLayer()

    private let radius: CGFloat
    private let magnification: CGFloat

    init(frame: NSRect, image: CGImage, scale: CGFloat, rim: RGBA,
         diameterPercent: Double, magnification: Double, screenHeight: CGFloat) {
        radius = CGFloat(Geometry.radius(percent: diameterPercent, screenHeight: Double(screenHeight)))
        self.magnification = CGFloat(magnification)
        super.init(frame: frame)

        let size = frame.size
        withoutAnimation {
            imageLayer.contents = image
            imageLayer.contentsGravity = .resize
            imageLayer.contentsScale = scale
            imageLayer.bounds = CGRect(origin: .zero, size: size)
            imageLayer.magnificationFilter = .linear

            lensMask.fillColor = CGColor(gray: 0, alpha: 1)
            lens.frame = CGRect(origin: .zero, size: size)
            lensMask.frame = lens.bounds
            lens.mask = lensMask
            lens.addSublayer(imageLayer)

            for ring in [colourRing, blackRing] {
                ring.fillColor = nil
                ring.lineWidth = MagnifierView.bandWidth
                ring.frame = CGRect(origin: .zero, size: size)
            }
            colourRing.strokeColor = CGColor(srgbRed: rim.r, green: rim.g, blue: rim.b, alpha: 1)
            blackRing.strokeColor = CGColor(gray: 0, alpha: 1)

            layer?.addSublayer(lens)
            layer?.addSublayer(colourRing)
            layer?.addSublayer(blackRing)
        }
        setPointer(nil)
    }

    /// Replace the snapshot with a live frame. The layer's geometry (the 2x scale about the
    /// pointer, the circular mask) is unchanged, so only the pixels differ.
    func showLive(_ surface: IOSurfaceRef) {
        withoutAnimation { imageLayer.contents = surface }
    }

    override func setPointer(_ local: CGPoint?) {
        withoutAnimation {
            guard let p = local else {
                lens.isHidden = true
                colourRing.isHidden = true
                blackRing.isHidden = true
                return
            }
            lens.isHidden = false
            colourRing.isHidden = false
            blackRing.isHidden = false

            let w = bounds.width, h = bounds.height
            // Scale the snapshot about the pointer: anchor the image layer at the
            // pointer's relative position and pin that anchor to the pointer.
            imageLayer.anchorPoint = CGPoint(x: p.x / w, y: p.y / h)
            imageLayer.position = p
            imageLayer.setAffineTransform(CGAffineTransform(scaleX: magnification, y: magnification))

            lensMask.path = circlePath(centre: p, radius: radius)
            let band = MagnifierView.bandWidth
            blackRing.path = circlePath(centre: p, radius: radius - band / 2)
            colourRing.path = circlePath(centre: p, radius: radius - band * 1.5)
        }
    }
}
