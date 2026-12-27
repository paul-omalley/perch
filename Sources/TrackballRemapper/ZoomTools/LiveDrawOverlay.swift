import AppKit
import RemapperCore

/// Live draw: a clear panel over one display. In draw it takes the mouse and, while it is the key window, the keys; it does not activate Perch, so the app
/// in front stays in front. In click-through every click goes to the app underneath and the ink stays. It stays visible in screen shares on purpose.
final class LiveDrawOverlay {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private let panel: Panel
    private let view: LiveDrawView
    private var timer: Timer?
    private var resignObserver: NSObjectProtocol?
    private(set) var mode: LiveDrawMode = .off
    var onModeChange: (() -> Void)?
    var say: ((String) -> Void)?

    init(screen: NSScreen, settings: ZoomToolsSettings) {
        panel = Panel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        view = LiveDrawView(frame: NSRect(origin: .zero, size: screen.frame.size), settings: settings)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
        panel.setFrame(screen.frame, display: false)
        view.onLeave = { [weak self] in self?.close() }
        view.onThrough = { [weak self] in self?.set(.clickThrough) }
        view.onSay = { [weak self] in self?.say?($0) }
        view.onLaserInk = { [weak self] in self?.startTimer() }
        // Cmd+Tab and the like take the keys away: stop holding the mouse too, and keep the ink.
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            if self?.mode == .draw { self?.set(.clickThrough) }
        }
    }

    deinit {
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
    }

    func apply(_ settings: ZoomToolsSettings) { view.apply(settings) }

    func set(_ new: LiveDrawMode) {
        if new == .off { close(); return }
        guard new != mode else { return }
        let first = mode == .off
        mode = new
        view.drawing = new == .draw
        // Set explicitly, so a clear window still gets (or passes on) the mouse.
        panel.ignoresMouseEvents = new != .draw
        if new == .draw {
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
            say?("Live draw: Space clicks through, L laser, N steps, Esc ends")
        } else {
            view.finishStroke()
            panel.orderOut(nil)                  // gives up the keys
            panel.orderFrontRegardless()
            if !first { say?("Click-through: use the shortcut or the menu to draw again") }
        }
        view.needsDisplay = true
        onModeChange?()
    }

    func close() {
        guard mode != .off else { return }
        mode = .off
        timer?.invalidate(); timer = nil
        panel.orderOut(nil)
        onModeChange?()
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !self.view.tick() { self.timer?.invalidate(); self.timer = nil }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

private final class LiveDrawView: NSView {
    private var ink: LiveInk
    private var stamping = false
    private var laserSetting: Bool?
    var drawing = false
    var onLeave: (() -> Void)?
    var onThrough: (() -> Void)?
    var onSay: ((String) -> Void)?
    var onLaserInk: (() -> Void)?

    init(frame: NSRect, settings: ZoomToolsSettings) {
        ink = LiveInk(board: DrawingBoard(settings: settings))
        super.init(frame: frame)
        apply(settings)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func apply(_ s: ZoomToolsSettings) {
        // Only a changed setting overrides what L has done since.
        if laserSetting != s.liveLaser { ink.laser = s.liveLaser }
        laserSetting = s.liveLaser
        ink.laserSeconds = s.laserSeconds
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Repaint the fading ink. False when nothing is fading any more.
    func tick() -> Bool {
        let had = ink.hasLaserInk
        ink.expire(at: now)
        if had { needsDisplay = true }
        return had
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    private func kind(_ event: NSEvent) -> DrawShapeKind {
        let f = event.modifierFlags
        return DrawModifiers(shift: f.contains(.shift), rectangleKey: f.contains(.command), ellipseKey: f.contains(.option)).kind
    }

    override func mouseDown(with event: NSEvent) {
        if stamping { ink.stamp(at: point(event)) } else { ink.board.beginStroke(at: point(event), kind: kind(event)) }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        ink.board.extendStroke(to: point(event), kind: kind(event))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) { finishStroke() }
    override func rightMouseDown(with event: NSEvent) { onLeave?() }

    func finishStroke() {
        guard ink.board.inProgress != nil else { return }
        ink.endStroke(at: now)
        if ink.hasLaserInk { onLaserInk?() }
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.option), event.scrollingDeltaY != 0 else { return }
        stepWidth(event.scrollingDeltaY > 0 ? 1 : -1)
    }

    private func stepWidth(_ delta: Double) {
        ink.board.adjustWidth(by: delta)
        onSay?("Pen \(Int(ink.board.penWidth)) pt")
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard drawing, event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "z" else { return false }
        ink.expire(at: now)                  // never bring back ink whose time has passed
        ink.undo()
        if ink.hasLaserInk { onLaserInk?() }
        needsDisplay = true
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onLeave?(); return }            // Esc
        if event.keyCode == 49 { onThrough?(); return }          // Space
        guard !event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers?.first else { return }
        switch Character(key.lowercased()) {
        case "l": ink.laser.toggle(); onSay?(ink.laser ? "Laser ink on" : "Laser ink off")
        case "n": stamping.toggle(); onSay?(stamping ? "Step stamps (next is \(ink.nextStamp))" : "Pen")
        case "e": ink.eraseAll()
        case "[": stepWidth(-1)
        case "]": stepWidth(1)
        default: ink.board.pressColourKey(key, shift: event.modifierFlags.contains(.shift))
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        let time = now
        for item in ink.items {
            ctx.saveGState()
            ctx.setAlpha(LiveInk.opacity(item, at: time))
            switch item.content {
            case .stroke(let s): InkPainter.paint(s, in: ctx)
            case .stamp(let s): paint(s, in: ctx)
            }
            ctx.restoreGState()
        }
        if let s = ink.board.inProgress { InkPainter.paint(s, in: ctx) }
        // A thin frame says the mouse is being taken.
        if drawing {
            let c = ink.board.penColour
            ctx.setStrokeColor(InkPainter.cgColour(RGBA(c.r, c.g, c.b, 0.8)))
            ctx.setLineWidth(3)
            ctx.stroke(bounds.insetBy(dx: 1.5, dy: 1.5))
        }
    }

    private func paint(_ s: StepStamp, in ctx: CGContext) {
        let r = CGFloat(LiveInk.stampRadius)
        let circle = CGRect(x: s.at.x - r, y: s.at.y - r, width: r * 2, height: r * 2)
        ctx.setFillColor(InkPainter.cgColour(s.colour)); ctx.fillEllipse(in: circle)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1)); ctx.setLineWidth(2); ctx.strokeEllipse(in: circle)
        let light = 0.299 * s.colour.r + 0.587 * s.colour.g + 0.114 * s.colour.b > 0.6
        let text = NSAttributedString(string: "\(s.number)", attributes: [.font: NSFont.systemFont(ofSize: r, weight: .bold),
                                                                        .foregroundColor: light ? NSColor.black : NSColor.white])
        let size = text.size()
        text.draw(at: CGPoint(x: s.at.x - size.width / 2, y: s.at.y - size.height / 2))
    }
}
