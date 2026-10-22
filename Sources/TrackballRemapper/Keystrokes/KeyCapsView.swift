import AppKit
import QuartzCore
import RemapperCore

/// Draws the key caps for one screen: a row of keys in the chosen style, placed where the settings say, that arrive and leave with the chosen
/// transition. It follows a `KeystrokeDisplay` (what the model says is showing) and animates only what changed: a key that was already up
/// stays still, a new one arrives, and the same key pressed again bounces.
final class KeyCapsView: EffectView {
    private var settings = KeystrokeSettings()
    private var accent = NSColor.controlAccentColor
    private let container = CALayer()
    private var capLayers: [(cap: KeyCap, layer: CALayer)] = []
    private var lastGeneration = -1
    private var visible = false
    private var screenScale: CGFloat = 2
    private var safeArea = CGRect.zero               // where the row may sit, in this view's coordinates

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        container.opacity = 0
        layer?.addSublayer(container)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    func configure(settings: KeystrokeSettings, accent: NSColor, scale: CGFloat, safeArea: CGRect) {
        self.settings = settings
        self.accent = accent
        self.screenScale = scale
        self.safeArea = safeArea
    }

    // MARK: Showing

    /// Show what the model says, or fade everything away for nil.
    func show(_ display: KeystrokeDisplay?) {
        guard let display else { hide(); return }
        let newPress = display.generation != lastGeneration
        lastGeneration = display.generation
        let old = capLayers
        let sameKeys = old.map(\.cap.id) == display.caps.map(\.id)
        if sameKeys && !newPress && visible { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        old.forEach { $0.layer.removeFromSuperlayer() }
        capLayers = []
        let unit = CGFloat(settings.size.keyWidth)
        let spacing = CGFloat(settings.spacing)
        let pad = settings.style == .retro ? unit * 0.14 : (settings.style == .glass ? unit * 0.10 : 0)
        let depth = settings.style == .retro ? unit * 0.07 : 0
        let widths = display.caps.map { unit * CGFloat($0.width) }
        let rowWidth = widths.reduce(0, +) + spacing * CGFloat(max(display.caps.count - 1, 0))
        let size = CGSize(width: rowWidth + pad * 2, height: unit + depth + pad * 2)
        let frame = place(size)
        container.frame = frame
        container.sublayers?.forEach { $0.removeFromSuperlayer() }
        container.addSublayer(tray(size: size, unit: unit))

        var x = pad
        for (i, cap) in display.caps.enumerated() {
            let l = makeCap(cap, width: widths[i], unit: unit, depth: depth)
            l.frame = CGRect(x: x, y: pad, width: widths[i], height: unit + depth)
            container.addSublayer(l)
            capLayers.append((cap, l))
            x += widths[i] + spacing
        }
        container.opacity = Float(settings.opacity)
        CATransaction.commit()

        // Arrival: keys that were not up a moment ago come in; the same key pressed again bounces.
        let arrivals = capLayers.filter { entry in !old.contains(where: { $0.cap.id == entry.cap.id }) || !visible }
        for entry in arrivals { arrive(entry.layer, from: container.frame) }
        if arrivals.isEmpty && newPress { capLayers.forEach { bounce($0.layer, depth: depth) } }
        if !visible {
            visible = true
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0; fade.toValue = Float(settings.opacity); fade.duration = settings.transition == .none ? 0 : 0.12
            container.add(fade, forKey: "fadeIn")
        }
    }

    func hide() {
        guard visible else { return }
        visible = false
        lastGeneration = -1
        let from = container.presentation()?.opacity ?? container.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.opacity = 0
        CATransaction.commit()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from; fade.toValue = 0; fade.duration = 0.25
        container.add(fade, forKey: "fadeOut")
    }

    /// Drop everything at once (Keystrokes was turned off).
    func clear() {
        visible = false; lastGeneration = -1
        container.removeAllAnimations()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        container.opacity = 0
        container.sublayers?.forEach { $0.removeFromSuperlayer() }
        capLayers = []
        CATransaction.commit()
    }

    // MARK: Placing

    private func place(_ size: CGSize) -> CGRect {
        let area = safeArea.isEmpty ? bounds : safeArea
        let p = settings.position
        let x: CGFloat, y: CGFloat
        switch p.horizontal { case -1: x = area.minX; case 1: x = area.maxX - size.width; default: x = area.midX - size.width / 2 }
        switch p.vertical { case 1: y = area.maxY - size.height; case -1: y = area.minY; default: y = area.midY - size.height / 2 }
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    // MARK: Drawing a key

    private func colour(for cap: KeyCap) -> NSColor {
        func ns(_ c: RGBA) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
        switch cap.kind {
        case .regular: return ns(settings.keyColor)
        case .modifier: return settings.modifierUsesAccent ? accent : ns(settings.modifierColor)
        case .escape: return settings.escapeUsesAccent ? accent : ns(settings.escapeColor)
        }
    }

    private func luminance(_ c: NSColor) -> CGFloat {
        let s = c.usingColorSpace(.sRGB) ?? c
        return 0.299 * s.redComponent + 0.587 * s.greenComponent + 0.114 * s.blueComponent
    }

    private func mix(_ c: NSColor, with other: NSColor, _ t: CGFloat) -> NSColor {
        c.blended(withFraction: t, of: other) ?? c
    }

    private func tray(size: CGSize, unit: CGFloat) -> CALayer {
        let l = CALayer()
        l.frame = CGRect(origin: .zero, size: size)
        switch settings.style {
        case .retro:
            let b = settings.borderColor
            l.backgroundColor = NSColor(srgbRed: b.r, green: b.g, blue: b.b, alpha: 0.88).cgColor
            l.cornerRadius = unit * 0.30
            l.borderWidth = 1; l.borderColor = NSColor(white: 1, alpha: 0.55).cgColor
            l.shadowColor = NSColor.black.cgColor; l.shadowOpacity = 0.35; l.shadowRadius = unit * 0.14; l.shadowOffset = CGSize(width: 0, height: -unit * 0.05)
        case .glass:
            l.backgroundColor = NSColor(white: 0.08, alpha: 0.45).cgColor
            l.cornerRadius = unit * 0.28
            l.borderWidth = 1; l.borderColor = NSColor(white: 1, alpha: 0.18).cgColor
        case .flat:
            break
        }
        return l
    }

    private func font(_ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .bold)
        if let d = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: size) { return f }
        return base
    }

    private func text(_ string: String, size: CGFloat, colour: NSColor, align: CATextLayerAlignmentMode, in rect: CGRect) -> CATextLayer {
        let t = CATextLayer()
        t.string = string
        t.font = font(size)
        t.fontSize = size
        t.foregroundColor = colour.cgColor
        t.alignmentMode = align
        t.contentsScale = screenScale
        t.frame = rect
        t.truncationMode = .none
        return t
    }

    private func makeCap(_ cap: KeyCap, width: CGFloat, unit: CGFloat, depth: CGFloat) -> CALayer {
        let base = colour(for: cap)
        let radius = unit * 0.22
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: width, height: unit + depth)

        // The face sits on top of the depth edge: raised in retro, flat otherwise.
        let face = CAGradientLayer()
        face.frame = CGRect(x: 0, y: depth, width: width, height: unit)
        face.cornerRadius = radius
        face.masksToBounds = true
        var ink = NSColor.white
        switch settings.style {
        case .retro:
            let edge = CALayer()
            edge.frame = CGRect(x: 0, y: 0, width: width, height: unit)
            edge.cornerRadius = radius
            edge.backgroundColor = mix(base, with: .black, 0.42).cgColor
            root.addSublayer(edge)
            face.colors = [mix(base, with: .white, 0.22).cgColor, base.cgColor]
            face.startPoint = CGPoint(x: 0.5, y: 1); face.endPoint = CGPoint(x: 0.5, y: 0)
            face.borderWidth = 1; face.borderColor = mix(base, with: .white, 0.45).cgColor
        case .flat:
            face.colors = [base.cgColor, base.cgColor]
            face.borderWidth = 1; face.borderColor = mix(base, with: .black, 0.2).cgColor
        case .glass:
            let g = NSColor(white: 0.12, alpha: 0.72)
            face.colors = [g.cgColor, g.cgColor]
            face.borderWidth = 1; face.borderColor = NSColor(white: 1, alpha: 0.28).cgColor
            ink = NSColor(white: 1, alpha: 0.96)
        }
        if settings.style != .glass, luminance(base) > 0.72 { ink = NSColor(white: 0.12, alpha: 1) }
        root.addSublayer(face)

        // The lettering.
        let faceRect = face.frame
        if cap.title.isEmpty {
            // A symbol alone (an arrow), drawn large.
            let s = unit * 0.5
            root.addSublayer(text(cap.symbol ?? "", size: s, colour: ink, align: .center, in: CGRect(x: 0, y: faceRect.minY + (unit - s * 1.2) / 2, width: width, height: s * 1.25)))
        } else if cap.title.count == 1 && cap.symbol == nil {
            let s = unit * 0.5
            root.addSublayer(text(cap.title, size: s, colour: ink, align: .center, in: CGRect(x: 0, y: faceRect.minY + (unit - s * 1.2) / 2, width: width, height: s * 1.25)))
        } else {
            let w = unit * 0.2
            if let symbol = cap.symbol {
                let s = unit * 0.27
                root.addSublayer(text(symbol, size: s, colour: ink.withAlphaComponent(0.92), align: cap.kind == .regular && width < unit * 1.2 ? .center : .right,
                                      in: CGRect(x: w, y: faceRect.maxY - s * 1.45, width: width - w * 2, height: s * 1.3)))
            }
            let s = min(unit * 0.25, width / CGFloat(max(cap.title.count, 4)) * 1.5)
            root.addSublayer(text(cap.title, size: s, colour: ink, align: .center, in: CGRect(x: 0, y: faceRect.minY + unit * 0.12, width: width, height: s * 1.3)))
        }
        return root
    }

    // MARK: Animations

    private func arrive(_ layer: CALayer, from container: CGRect) {
        switch settings.transition {
        case .none:
            break
        case .fade:
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = 0.18
            layer.add(a, forKey: "arrive")
        case .pop:
            let a = CABasicAnimation(keyPath: "transform.scale"); a.fromValue = 1.22; a.toValue = 1; a.duration = 0.14
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = 0; f.toValue = 1; f.duration = 0.08
            layer.add(a, forKey: "arrive"); layer.add(f, forKey: "arriveFade")
        case .slide:
            let dir: CGFloat = settings.position.vertical == 1 ? 1 : -1
            let a = CABasicAnimation(keyPath: "transform.translation.y"); a.fromValue = dir * layer.bounds.height * 0.9; a.toValue = 0; a.duration = 0.22
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = 0; f.toValue = 1; f.duration = 0.16
            layer.add(a, forKey: "arrive"); layer.add(f, forKey: "arriveFade")
        case .blob:
            let s = CASpringAnimation(keyPath: "transform.scale")
            s.fromValue = 0.55; s.toValue = 1; s.mass = 0.7; s.stiffness = 320; s.damping = 9; s.initialVelocity = 6
            s.duration = s.settlingDuration
            let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = 0; f.toValue = 1; f.duration = 0.08
            layer.add(s, forKey: "arrive"); layer.add(f, forKey: "arriveFade")
        }
    }

    /// The same key pressed again: it dips and comes back, like a key does.
    private func bounce(_ layer: CALayer, depth: CGFloat) {
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = [1, 0.9, 1.03, 1]; a.keyTimes = [0, 0.3, 0.7, 1]; a.duration = 0.2
        layer.add(a, forKey: "bounce")
    }
}
