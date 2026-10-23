import AppKit
import RemapperCore

/// The window that covers one display for Zoom, Draw and the break timer. Unlike the click-through overlays, this one takes the mouse and the keys,
/// so it can become the key window. It sits above everything, over full-screen apps and on every Space, like the cursor ring's window.
final class ZoomOverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The ink on top of the picture, a layer of its own so that drawing a stroke never redraws the screenshot underneath.
final class InkLayer: CALayer {
    var snapshot: () -> (items: [DrawItem], inProgress: Stroke?, pendingText: TextNote?) = { ([], nil, nil) }

    override func draw(in ctx: CGContext) {
        // Layers are bottom left origin; the model is top left.
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        let s = snapshot()
        InkPainter.paint(items: s.items, inProgress: s.inProgress, pendingText: s.pendingText, in: ctx)
    }
}

/// The picture of the display, zoomed and panned, with the drawing on it. All the points it speaks in are top left origin, y down.
final class ZoomCanvasView: NSView {
    private let backdropLayer = CALayer()
    private let pictureLayer = CALayer()
    private let inkLayer = InkLayer()
    private let hud = NSTextField(labelWithString: "")
    private var hudHide: DispatchWorkItem?

    let picture: CGImage
    private(set) var level = 1.0
    private(set) var origin = CGPoint.zero
    private(set) var backdrop: DrawBackdrop = .picture
    var cursor: NSCursor = .arrow { didSet { window?.invalidateCursorRects(for: self) } }

    // What the session wants to hear about.
    var onMouseMove: ((CGPoint) -> Void)?
    var onMouseDown: ((CGPoint, NSEvent) -> Void)?
    var onMouseDrag: ((CGPoint, NSEvent) -> Void)?
    var onMouseUp: ((CGPoint, NSEvent) -> Void)?
    var onRightClick: (() -> Void)?
    var onScroll: ((NSEvent) -> Void)?
    var onKey: ((NSEvent) -> Bool)?

    init(frame: NSRect, picture: CGImage, scale: CGFloat) {
        self.picture = picture
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        for l in [backdropLayer, pictureLayer, inkLayer] { l.contentsScale = scale; l.anchorPoint = .zero }
        backdropLayer.frame = bounds
        pictureLayer.contents = picture
        pictureLayer.contentsGravity = .resize
        pictureLayer.magnificationFilter = .trilinear
        pictureLayer.minificationFilter = .trilinear
        inkLayer.frame = bounds
        inkLayer.needsDisplayOnBoundsChange = true
        backdropLayer.isHidden = true
        layer?.addSublayer(backdropLayer); layer?.addSublayer(pictureLayer); layer?.addSublayer(inkLayer)

        hud.font = .systemFont(ofSize: 15, weight: .medium)
        hud.textColor = .white
        hud.alignment = .center
        hud.wantsLayer = true
        hud.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        hud.layer?.cornerRadius = 10
        hud.isHidden = true
        addSubview(hud)

        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    // MARK: Showing

    /// Where a point of the picture is drawn: the level and the corner come from `ZoomMath`.
    func place(level: Double, origin: CGPoint) {
        self.level = level; self.origin = origin
        let frame = ZoomMath.pictureFrame(origin: origin, level: level, size: bounds.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pictureLayer.frame = CGRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height)
        CATransaction.commit()
    }

    func setBackdrop(_ b: DrawBackdrop) {
        backdrop = b
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pictureLayer.isHidden = b != .picture
        backdropLayer.isHidden = b == .picture
        backdropLayer.backgroundColor = b == .white ? CGColor(gray: 1, alpha: 1) : CGColor(gray: 0, alpha: 1)
        CATransaction.commit()
    }

    func setInk(_ provider: @escaping () -> (items: [DrawItem], inProgress: Stroke?, pendingText: TextNote?)) { inkLayer.snapshot = provider }
    func redrawInk() { inkLayer.setNeedsDisplay() }

    /// A short message near the bottom of the display (Copied, Saved).
    func showHUD(_ text: String) {
        hud.stringValue = text
        let size = hud.intrinsicContentSize
        let w = size.width + 28, h = size.height + 14
        hud.frame = NSRect(x: (bounds.width - w) / 2, y: 64, width: w, height: h)
        hud.isHidden = false; hud.alphaValue = 1
        hudHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; self?.hud.animator().alphaValue = 0 }, completionHandler: { self?.hud.isHidden = true })
        }
        hudHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    // MARK: Events (local only: they arrive because this is the key window)

    private func point(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    override func mouseMoved(with event: NSEvent) { onMouseMove?(point(event)) }
    override func mouseDown(with event: NSEvent) { onMouseDown?(point(event), event) }
    override func mouseDragged(with event: NSEvent) { onMouseDrag?(point(event), event) }
    override func mouseUp(with event: NSEvent) { onMouseUp?(point(event), event) }
    override func rightMouseDown(with event: NSEvent) { onRightClick?() }
    override func otherMouseDown(with event: NSEvent) { onRightClick?() }
    override func scrollWheel(with event: NSEvent) { onScroll?(event) }

    override func keyDown(with event: NSEvent) {
        _ = onKey?(event)
    }

    /// Command C, S and Z come here first, before the window would look for a menu item (there is none).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return false }
        return onKey?(event) ?? false
    }

    // MARK: Pictures

    /// The display as it looks now, the picture, the backdrop and the drawing, at the display's own pixel size. For copy and save.
    func renderImage(items: [DrawItem], scale: CGFloat) -> CGImage? {
        let size = bounds.size
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .high
        // Top left origin from here on.
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        switch backdrop {
        case .picture:
            let frame = ZoomMath.pictureFrame(origin: origin, level: level, size: size)
            ctx.saveGState()
            ctx.translateBy(x: frame.minX, y: frame.maxY)
            ctx.scaleBy(x: 1, y: -1)                                       // an image is drawn upright in a bottom left context
            ctx.draw(picture, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
            ctx.restoreGState()
        case .white:
            ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: size))
        case .black:
            ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: size))
        }
        InkPainter.paint(items: items, inProgress: nil, pendingText: nil, in: ctx)
        return ctx.makeImage()
    }
}
