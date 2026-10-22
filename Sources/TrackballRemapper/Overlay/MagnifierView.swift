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
    private let shape: LensShape
    private var zoom: EasedValue
    private var targetMagnification: Double
    private var pointer: CGPoint?
    private var animationTimer: Timer?
    private var clock: Double { CACurrentMediaTime() }

    init(frame: NSRect, image: CGImage, scale: CGFloat, rim: RGBA,
         diameterPercent: Double, magnification: Double, screenHeight: CGFloat, shape: LensShape = .circle, crisp: Bool = false) {
        radius = CGFloat(Geometry.radius(percent: diameterPercent, screenHeight: Double(screenHeight)))
        self.shape = shape
        targetMagnification = magnification
        zoom = EasedValue(1.0, duration: 0.18)
        super.init(frame: frame)
        zoom.move(to: magnification, at: clock)          // the lens glides in from 1x
        animateZoom()

        let size = frame.size
        withoutAnimation {
            imageLayer.contents = image
            imageLayer.contentsGravity = .resize
            imageLayer.contentsScale = scale
            imageLayer.bounds = CGRect(origin: .zero, size: size)
            imageLayer.magnificationFilter = crisp ? .nearest : .linear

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

    /// The level the lens is gliding to.
    var zoomTarget: Double { targetMagnification }

    /// The wheel changed the zoom: glide to the new level.
    func zoomBy(steps: Double) {
        targetMagnification = Magnification.adjusted(targetMagnification, steps: steps)
        zoom = { var z = zoom; z = EasedValue(z.value(at: clock), duration: 0.12); z.move(to: targetMagnification, at: clock); return z }()
        animateZoom()
    }

    /// Redraw for a moment so a glide finishes even when the pointer is not moving.
    private func animateZoom() {
        animationTimer?.invalidate()
        let end = clock + zoom.duration + 0.05
        animationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.setPointer(self.pointer)
            if self.clock > end { timer.invalidate(); self.animationTimer = nil }
        }
    }

    private func lensPath(centre: CGPoint, radius r: CGFloat) -> CGPath {
        switch shape {
        case .circle: return circlePath(centre: centre, radius: r)
        case .roundedSquare, .squircle, .rhombus:
            // The same outlines the cursor ring draws, so a lens matches the ring that opened it.
            let ring: RingShape = shape == .squircle ? .squircle : (shape == .rhombus ? .rhombus : .square)
            var move = CGAffineTransform(translationX: centre.x, y: centre.y)
            return RingGraphics.path(ring, radius: r).copy(using: &move) ?? circlePath(centre: centre, radius: r)
        }
    }

    override func setPointer(_ local: CGPoint?) {
        pointer = local
        let magnification = CGFloat(zoom.value(at: clock))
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

            lensMask.path = lensPath(centre: p, radius: radius)
            let band = MagnifierView.bandWidth
            blackRing.path = lensPath(centre: p, radius: radius - band / 2)
            colourRing.path = lensPath(centre: p, radius: radius - band * 1.5)
        }
    }
}
