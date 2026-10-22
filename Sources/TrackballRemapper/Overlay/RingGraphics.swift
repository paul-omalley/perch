import AppKit
import RemapperCore

/// One ring, drawn with Core Animation: its shape, line, glow and tint, tilting in 3D and shrinking while a button is down, pulsing when it appears.
/// The always-on ring window and the Ring effect's overlay both use it, so the two look alike.
final class RingGraphics {
    /// Positioned at the ring's centre. Add it to a layer and move it with `setCenter`.
    let root = CALayer()
    private let body = CALayer()                 // tilted and scaled on a press; zero size, so it turns about the centre
    private let halo = CAShapeLayer()            // a wider, softer copy under the line, for strong glows
    private let tint = CAShapeLayer()
    private let line = CAShapeLayer()
    private(set) var settings: RingSettings
    private var emphasis: CGFloat
    private var leftDown = false, rightDown = false

    init(settings: RingSettings, emphasis: CGFloat = 1) {
        self.settings = settings.clamped
        self.emphasis = emphasis
        root.bounds = .zero
        var perspective = CATransform3DIdentity
        perspective.m34 = -1.0 / 420
        root.sublayerTransform = perspective
        root.addSublayer(body)
        body.addSublayer(halo)
        body.addSublayer(tint)
        body.addSublayer(line)
        draw()
    }

    /// Radius of the whole ring in points, including glow and the ripple's reach, for sizing a window that holds it.
    var reach: CGFloat { CGFloat(settings.diameter) * emphasis / 2 * 1.9 + CGFloat(settings.glow) * 1.6 + CGFloat(settings.thickness) + 10 }

    private var radius: CGFloat { CGFloat(settings.diameter) * emphasis / 2 }

    func apply(_ new: RingSettings, emphasis: CGFloat? = nil) {
        settings = new.clamped
        if let emphasis { self.emphasis = emphasis }
        draw()
        applyButtons(animated: false)
    }

    // MARK: Drawing

    /// The ring's colour now: the system accent or the chosen colour, or a click colour while that button is down.
    private var currentColour: CGColor {
        if leftDown, settings.leftClickColorEnabled { return Self.cg(settings.leftClickColor) }
        if rightDown, settings.rightClickColorEnabled { return Self.cg(settings.rightClickColor) }
        return baseColour
    }

    private var baseColour: CGColor {
        if settings.useAccent, let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) { return c.cgColor }
        return Self.cg(settings.color)
    }

    private func draw() {
        let r = radius, w = CGFloat(settings.thickness) * (emphasis > 1 ? 1.2 : 1)
        let colour = currentColour
        noActions {
            let path = Self.path(settings.shape, radius: r - w / 2)
            line.path = path
            line.fillColor = nil
            line.lineWidth = w
            line.lineJoin = .round
            line.lineCap = .round
            line.lineDashPattern = settings.style == .dashed ? [NSNumber(value: Double(w) * 1.7), NSNumber(value: Double(w) * 1.7)] : nil
            line.strokeColor = colour
            tint.path = Self.path(settings.shape, radius: r - w)
            tint.fillColor = Self.cgFill(colour, alpha: max(settings.fill, emphasis > 1 ? 0.18 : 0))
            tint.strokeColor = nil
            // The glow: the line's own shadow, plus a soft wider copy behind it when the glow is strong.
            let glow = CGFloat(settings.glow)
            line.shadowColor = colour
            line.shadowOpacity = glow > 0 ? 0.95 : 0
            line.shadowRadius = glow / 2
            line.shadowOffset = .zero
            halo.path = path
            halo.fillColor = nil
            halo.lineWidth = w * 1.8
            halo.lineJoin = .round
            halo.strokeColor = Self.cgFill(colour, alpha: glow > 20 ? 0.35 : 0)
            halo.shadowColor = colour
            halo.shadowOpacity = glow > 20 ? 0.9 : 0
            halo.shadowRadius = glow
            halo.shadowOffset = .zero
            root.opacity = Float(settings.opacity)
        }
    }

    /// The outline for a shape, centred on the origin, `radius` from the middle to the edge.
    static func path(_ shape: RingShape, radius r: CGFloat) -> CGPath {
        switch shape {
        case .circle:
            return CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        case .square:
            return CGPath(roundedRect: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), cornerWidth: r * 0.28, cornerHeight: r * 0.28, transform: nil)
        case .squircle:
            // |x|^4 + |y|^4 = r^4, the smooth shape between a square and a circle.
            let p = CGMutablePath()
            let steps = 120
            for i in 0...steps {
                let t = Double(i) / Double(steps) * 2 * .pi
                let c = cos(t), s = sin(t)
                let x = r * CGFloat(copysign(pow(abs(c), 0.5), c)), y = r * CGFloat(copysign(pow(abs(s), 0.5), s))
                i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
            }
            p.closeSubpath()
            return p
        case .rhombus:
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 0, y: r)); p.addLine(to: CGPoint(x: r, y: 0)); p.addLine(to: CGPoint(x: 0, y: -r)); p.addLine(to: CGPoint(x: -r, y: 0))
            p.closeSubpath()
            return p
        }
    }

    func setCenter(_ p: CGPoint) { noActions { root.position = p } }
    func setHidden(_ hidden: Bool) { noActions { root.isHidden = hidden } }
    func setAlpha(_ a: Double) { noActions { root.opacity = Float(a) } }

    /// Fade to `alpha` over `duration`.
    func fade(to alpha: Double, duration: Double) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = root.presentation()?.opacity ?? root.opacity
        a.toValue = Float(alpha); a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        root.add(a, forKey: "fade")
        noActions { root.opacity = Float(alpha) }
    }

    // MARK: Clicks

    /// The real state of the buttons (from the system, never counted here, so a missed release cannot leave the ring stuck).
    func setButtons(left: Bool, right: Bool) {
        guard left != leftDown || right != rightDown else { return }
        let wasDown = leftDown || rightDown
        leftDown = left; rightDown = right
        applyButtons(animated: true)
        if settings.ripple, wasDown, !(left || right) { ripple(baseColour) }
    }

    private func targetTransform() -> CATransform3D {
        let down = leftDown || rightDown
        var t = CATransform3DIdentity
        guard down, settings.clickBehavior != .none else {
            return settings.clickUsesPerspective && down ? CATransform3DMakeRotation(CGFloat(RingSettings.tilt(left: leftDown, right: rightDown)), 0, 1, 0) : t
        }
        let scale: CGFloat = settings.clickBehavior == .grow ? 1.0 / CGFloat(max(settings.pressedScale, 0.3)) * 0.92 + 0.08 : CGFloat(settings.pressedScale)
        t = CATransform3DMakeScale(scale, scale, 1)
        if settings.clickUsesPerspective {
            t = CATransform3DConcat(t, CATransform3DMakeRotation(CGFloat(RingSettings.tilt(left: leftDown, right: rightDown)), 0, 1, 0))
        }
        return t
    }

    private func applyButtons(animated: Bool) {
        let target = targetTransform()
        let colour = currentColour
        if animated {
            let down = leftDown || rightDown
            let from = body.presentation()?.transform ?? body.transform
            if down {
                let a = CABasicAnimation(keyPath: "transform")
                a.fromValue = NSValue(caTransform3D: from); a.toValue = NSValue(caTransform3D: target); a.duration = 0.09
                a.timingFunction = CAMediaTimingFunction(name: .easeOut)
                body.add(a, forKey: "press")
            } else {
                // Let go: spring back, with a little overshoot.
                let spring = CASpringAnimation(keyPath: "transform")
                spring.fromValue = NSValue(caTransform3D: from); spring.toValue = NSValue(caTransform3D: target)
                spring.damping = 9; spring.stiffness = 240; spring.mass = 0.7
                spring.duration = spring.settlingDuration
                body.add(spring, forKey: "press")
            }
            for layer in [line, halo] {
                let c = CABasicAnimation(keyPath: "strokeColor")
                c.fromValue = layer.presentation()?.strokeColor; c.toValue = layer === line ? colour : Self.cgFill(colour, alpha: settings.glow > 20 ? 0.35 : 0); c.duration = 0.12
                layer.add(c, forKey: "colour")
            }
        }
        noActions {
            body.transform = target
            line.strokeColor = colour
            line.shadowColor = colour
            halo.strokeColor = Self.cgFill(colour, alpha: settings.glow > 20 ? 0.35 : 0)
            halo.shadowColor = colour
            tint.fillColor = Self.cgFill(colour, alpha: max(settings.fill, emphasis > 1 ? 0.18 : 0))
        }
    }

    /// A short grow-and-settle, for when the ring appears or comes back after hiding.
    func pulse() {
        guard settings.pulse == .animated else { return }
        let grow = CAKeyframeAnimation(keyPath: "transform.scale")
        grow.values = [1.0, 1.35, 0.96, 1.0]; grow.keyTimes = [0, 0.35, 0.7, 1]
        grow.duration = 0.45
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        body.add(grow, forKey: "pulse")
    }

    private func ripple(_ colour: CGColor) {
        let r = radius, w = CGFloat(settings.thickness)
        let wave = CAShapeLayer()
        wave.path = Self.path(settings.shape, radius: r)
        wave.fillColor = nil
        wave.strokeColor = colour
        wave.lineWidth = max(w * 0.8, 1.5)
        wave.opacity = 0
        root.addSublayer(wave)
        let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 1; grow.toValue = 1.9
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0.9, 0.0]; fade.keyTimes = [0, 1]
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.5
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { wave.removeFromSuperlayer() }
        wave.add(group, forKey: "ripple")
        CATransaction.commit()
    }

    // MARK: Helpers

    private func noActions(_ body: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit()
    }

    static func cg(_ c: RGBA, alpha: Double? = nil) -> CGColor { CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha ?? c.a) }

    static func cgFill(_ colour: CGColor, alpha: Double) -> CGColor { colour.copy(alpha: CGFloat(alpha)) ?? colour }
}

/// The Ring effect while a button shows it: a bigger, tinted ring that finds the pointer, on every screen. The pointer is in the view's own coordinates.
final class RingEffectView: EffectView {
    private let graphics: RingGraphics

    init(frame: NSRect, settings: RingSettings) {
        graphics = RingGraphics(settings: settings, emphasis: 1.6)
        super.init(frame: frame)
        layer?.addSublayer(graphics.root)
        setPointer(nil)
    }

    override func setPointer(_ local: CGPoint?) {
        guard let p = local else { graphics.setHidden(true); return }
        graphics.setHidden(false)
        graphics.setCenter(p)
    }
}
