import AppKit
import RemapperCore

/// The floating copy of a window: a borderless panel that never takes focus, floats above ordinary windows, and shows on every Space and over
/// full-screen apps (the same behaviour as the cursor ring and the Mirror). Drag it by its top strip (or anywhere when clicks are not sent on),
/// resize it from the corner grip (the window's proportions are kept), close it with the cross, double-click to go to the real window.
final class PinPanel: NSPanel {
    let copyView = PinnedCopyView()

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = copyView
        copyView.frame = CGRect(origin: .zero, size: frame.size)
        copyView.autoresizingMask = [.width, .height]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PinnedCopyView: NSView {
    // What the copy does with the person's actions; set by the service.
    var onClose: (() -> Void)?
    var onActivateReal: (() -> Void)?
    /// A click, drag or release the person made on the copy, as the matching point in the copy (origin top left) and the button; see `AlwaysOnTopService`.
    var onForward: ((CGEventType, CGPoint, Int, CGMouseButton) -> Void)?
    var onScroll: ((CGPoint, CGFloat, CGFloat) -> Void)?
    var onResized: (() -> Void)?

    var sendClicks = false { didSet { needsDisplay = true } }
    var aspect: CGFloat = 1.6
    var sizeLimit: CGSize = .zero
    var title = "" { didSet { label.stringValue = title } }

    private let content = CALayer()
    private let borderLayer = CALayer()
    private let headerBackground = NSVisualEffectView()
    private let label = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private let grip = GripView()
    private var hovering = false
    private var resizing: (mouse: CGPoint, frame: CGRect)?
    private var forwardingButton: CGMouseButton?

    static let headerHeight: CGFloat = 24
    static let gripSize: CGFloat = 22
    private static let radius: CGFloat = 10

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.cornerRadius = Self.radius
        layer?.masksToBounds = true
        content.masksToBounds = true
        content.cornerRadius = Self.radius
        content.contentsGravity = .resize
        content.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        layer?.addSublayer(content)
        borderLayer.cornerRadius = Self.radius
        borderLayer.borderWidth = 2
        layer?.addSublayer(borderLayer)

        headerBackground.material = .hudWindow
        headerBackground.blendingMode = .withinWindow
        headerBackground.state = .active
        headerBackground.alphaValue = 0
        addSubview(headerBackground)

        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        headerBackground.addSubview(label)

        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Unpin this window")
        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.toolTip = "Unpin this window"
        headerBackground.addSubview(closeButton)

        grip.alphaValue = 0
        addSubview(grip)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Looks

    func show(surface: IOSurfaceRef) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        content.contents = surface
        CATransaction.commit()
    }

    func setBorder(visible: Bool, color: RGBA) {
        borderLayer.isHidden = !visible
        borderLayer.borderColor = NSColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1).cgColor
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        content.frame = bounds
        borderLayer.frame = bounds
        CATransaction.commit()
        headerBackground.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.headerHeight)
        label.frame = CGRect(x: 10, y: 4, width: max(bounds.width - 44, 10), height: 16)
        closeButton.frame = CGRect(x: bounds.width - 24, y: 2, width: 20, height: 20)
        grip.frame = CGRect(x: bounds.width - Self.gripSize, y: bounds.height - Self.gripSize, width: Self.gripSize, height: Self.gripSize)
    }

    private func setChromeVisible(_ on: Bool) {
        hovering = on
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            headerBackground.animator().alphaValue = on ? 1 : 0
            grip.animator().alphaValue = on ? 1 : 0
        }
    }

    override func mouseEntered(with event: NSEvent) { setChromeVisible(true) }
    override func mouseExited(with event: NSEvent) { setChromeVisible(false) }

    @objc private func closeTapped() { onClose?() }

    // MARK: Mouse

    private var headerRect: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: Self.headerHeight) }
    private var gripRect: CGRect { grip.frame }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if gripRect.contains(p), let window {
            resizing = (NSEvent.mouseLocation, window.frame)
            return
        }
        if headerRect.contains(p) || !sendClicks {
            if event.clickCount == 2 { onActivateReal?(); return }
            window?.performDrag(with: event)
            return
        }
        forwardingButton = .left
        onForward?(.leftMouseDown, p, max(event.clickCount, 1), .left)
    }

    override func mouseDragged(with event: NSEvent) {
        if let resizing, let window {
            let now = NSEvent.mouseLocation
            let proposed = CGSize(width: resizing.frame.width + (now.x - resizing.mouse.x), height: resizing.frame.height - (now.y - resizing.mouse.y))
            let size = PinGeometry.fit(proposed: proposed, from: resizing.frame.size, aspect: aspect, limit: sizeLimit)
            window.setFrame(CGRect(x: resizing.frame.minX, y: resizing.frame.maxY - size.height, width: size.width, height: size.height), display: true)
            return
        }
        if forwardingButton == .left { onForward?(.leftMouseDragged, convert(event.locationInWindow, from: nil), 1, .left) }
    }

    override func mouseUp(with event: NSEvent) {
        if resizing != nil { resizing = nil; onResized?(); return }
        if forwardingButton == .left {
            forwardingButton = nil
            onForward?(.leftMouseUp, convert(event.locationInWindow, from: nil), max(event.clickCount, 1), .left)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard sendClicks else { return }
        let p = convert(event.locationInWindow, from: nil)
        if headerRect.contains(p) { return }
        onForward?(.rightMouseDown, p, 1, .right)
    }

    override func rightMouseUp(with event: NSEvent) {
        guard sendClicks else { return }
        onForward?(.rightMouseUp, convert(event.locationInWindow, from: nil), 1, .right)
    }

    override func scrollWheel(with event: NSEvent) {
        guard sendClicks else { return }
        onScroll?(convert(event.locationInWindow, from: nil), event.scrollingDeltaX, event.scrollingDeltaY)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if !gripRect.isEmpty { addCursorRect(gripRect, cursor: .crosshair) }
    }
}

/// The corner handle: two diagonal strokes.
private final class GripView: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.85).setStroke()
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.6); shadow.shadowBlurRadius = 2; shadow.shadowOffset = .zero
        shadow.set()
        for inset in [6.0, 11.0] {
            let path = NSBezierPath()
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            path.move(to: CGPoint(x: bounds.maxX - 4, y: bounds.maxY - inset - 4))
            path.line(to: CGPoint(x: bounds.maxX - inset - 4, y: bounds.maxY - 4))
            path.stroke()
        }
    }
}
