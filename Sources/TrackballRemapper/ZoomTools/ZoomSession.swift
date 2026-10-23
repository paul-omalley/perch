import AppKit
import RemapperCore
import UniformTypeIdentifiers

/// One Zoom or Draw session on one display: the still picture, the pan and zoom, the drawing, and every key and mouse event it listens to.
/// Events come only from its own window (it is the key window while it shows), never from a global monitor.
final class ZoomSession {
    enum Mode { case zoom, draw }

    let window: ZoomOverlayWindow
    let canvas: ZoomCanvasView
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    private(set) var mode: Mode
    private var settings: ZoomToolsSettings
    private(set) var board: DrawingBoard

    /// Called once when the session has ended itself (Esc, right click). The service then gives the focus back.
    var onEnd: (() -> Void)?

    // Zoom
    private var ease: EasedValue
    private var targetLevel: Double
    private var animationEnd: Double = 0
    private var animationTimer: Timer?
    private var pointer: CGPoint
    private var wheelRemainder = 0.0
    private var clock: Double { CACurrentMediaTime() }

    // Draw
    private var startedFromZoom: Bool
    private var frozenLevel = 1.0
    private var frozenOrigin = CGPoint.zero
    private(set) var textMode = false
    private var dragging = false
    private var closed = false

    var size: CGSize { canvas.bounds.size }
    var isDrawing: Bool { mode == .draw }
    var level: Double { canvas.level }

    init(screen: NSScreen, displayID: CGDirectDisplayID, picture: CGImage, settings: ZoomToolsSettings, mode: Mode, pointerOnScreen: CGPoint) {
        self.screen = screen; self.displayID = displayID; self.settings = settings.clamped; self.mode = mode
        self.startedFromZoom = mode == .zoom
        board = DrawingBoard(settings: settings)
        window = ZoomOverlayWindow(screen: screen)
        let scale = screen.backingScaleFactor
        canvas = ZoomCanvasView(frame: NSRect(origin: .zero, size: screen.frame.size), picture: picture, scale: scale)
        window.contentView = canvas
        pointer = CGPoint(x: pointerOnScreen.x - screen.frame.minX, y: screen.frame.maxY - pointerOnScreen.y)
        targetLevel = mode == .zoom ? ZoomMath.clampLevel(settings.clamped.zoomStartLevel) : 1
        ease = EasedValue(1, duration: 0.18)
        wire()
        canvas.setInk { [weak self] in
            guard let self else { return ([], nil, nil) }
            return (self.board.items, self.board.inProgress, self.board.pendingText)
        }
        if mode == .zoom {
            if settings.zoomAnimates { ease.move(to: targetLevel, at: clock); startAnimating() } else { ease = EasedValue(targetLevel, duration: 0.18) }
        } else {
            freeze()
        }
        layout()
        updateCursor()
    }

    private func wire() {
        canvas.onMouseMove = { [weak self] p in self?.moved(to: p) }
        canvas.onMouseDown = { [weak self] p, e in self?.pressed(at: p, event: e) }
        canvas.onMouseDrag = { [weak self] p, e in self?.dragged(to: p, event: e) }
        canvas.onMouseUp = { [weak self] p, e in self?.released(at: p, event: e) }
        canvas.onRightClick = { [weak self] in self?.leaveFromUser() }
        canvas.onScroll = { [weak self] e in self?.scrolled(e) }
        canvas.onKey = { [weak self] e in self?.key(e) ?? false }
    }

    // MARK: Layout and zoom

    private var currentLevel: Double { mode == .draw ? frozenLevel : ease.value(at: clock) }

    private func layout() {
        if mode == .draw {
            canvas.place(level: frozenLevel, origin: frozenOrigin)
        } else {
            let level = ease.value(at: clock)
            canvas.place(level: level, origin: ZoomMath.origin(pointer: pointer, level: level, size: size))
        }
    }

    private func startAnimating() {
        animationEnd = clock + ease.duration + 0.05
        guard animationTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.layout()
            if self.clock > self.animationEnd { t.invalidate(); self.animationTimer = nil }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    /// Wheel, arrows: step the level by whole notches, gliding when the setting says so.
    func zoom(by notches: Int) {
        guard mode == .zoom, notches != 0 else { return }
        targetLevel = ZoomMath.stepped(targetLevel, by: notches)
        if settings.zoomAnimates {
            ease = { var e = EasedValue(ease.value(at: clock), duration: 0.14); e.move(to: targetLevel, at: clock); return e }()
            startAnimating()
        } else {
            ease = EasedValue(targetLevel, duration: 0.14)
        }
        layout()
    }

    // MARK: Entering and leaving drawing

    /// Stop panning: the picture stays exactly as it is while you draw on it.
    private func freeze() {
        let level = mode == .zoom ? ease.value(at: clock) : frozenLevel
        frozenLevel = level
        frozenOrigin = mode == .zoom ? ZoomMath.origin(pointer: pointer, level: level, size: size) : frozenOrigin
        if mode == .zoom { ease = EasedValue(level, duration: 0.18); targetLevel = level }
        animationTimer?.invalidate(); animationTimer = nil
    }

    func enterDraw() {
        guard mode == .zoom else { return }
        freeze()
        mode = .draw
        board = DrawingBoard(settings: settings)
        textMode = false
        layout(); updateCursor()
    }

    /// Esc or a right click while drawing: back to the zoom if it started there, else out.
    private func leaveDraw() {
        board.cancelStroke()
        dragging = false
        guard startedFromZoom else { end(); return }
        mode = .zoom
        textMode = false
        board.reset()
        canvas.setBackdrop(.picture); canvas.redrawInk()
        ease = EasedValue(frozenLevel, duration: 0.18); targetLevel = frozenLevel
        layout(); updateCursor()
    }

    private func leaveFromUser() {
        if mode == .draw { leaveDraw() } else { end() }
    }

    func end() {
        guard !closed else { return }
        closed = true
        animationTimer?.invalidate(); animationTimer = nil
        window.orderOut(nil)
        window.contentView = nil
        window.close()
        onEnd?()
    }

    /// Close without telling anyone (the service is already ending things).
    func close() { onEnd = nil; end() }

    private func updateCursor() {
        canvas.cursor = mode == .zoom ? .arrow : (textMode ? .iBeam : .crosshair)
    }

    // MARK: Mouse

    private func moved(to p: CGPoint) {
        pointer = p
        if mode == .zoom { layout() }
    }

    private func modifiers(_ e: NSEvent) -> DrawModifiers {
        DrawModifiers(shift: e.modifierFlags.contains(.shift), rectangleKey: e.modifierFlags.contains(.command), ellipseKey: e.modifierFlags.contains(.option))
    }

    private func pressed(at p: CGPoint, event: NSEvent) {
        pointer = p
        if mode == .zoom { enterDraw() }                        // a click while zoomed starts drawing, and is the first mark
        if textMode {
            board.beginText(at: p)
        } else {
            board.beginStroke(at: p, kind: modifiers(event).kind)
            dragging = true
        }
        canvas.redrawInk()
    }

    private func dragged(to p: CGPoint, event: NSEvent) {
        pointer = p
        guard mode == .draw, dragging else { return }
        board.extendStroke(to: p, kind: modifiers(event).kind)
        canvas.redrawInk()
    }

    private func released(at p: CGPoint, event: NSEvent) {
        guard dragging else { return }
        dragging = false
        board.extendStroke(to: p, kind: modifiers(event).kind)
        board.endStroke()
        canvas.redrawInk()
    }

    private func scrolled(_ e: NSEvent) {
        let raw = e.scrollingDeltaY != 0 ? e.scrollingDeltaY : e.scrollingDeltaX
        let notches = ZoomMath.notches(delta: Double(raw), precise: e.hasPreciseScrollingDeltas, remainder: &wheelRemainder)
        guard notches != 0 else { return }
        switch mode {
        case .zoom:
            zoom(by: notches)
        case .draw:
            if textMode {
                board.adjustTextSize(by: Double(notches) * 4)
            } else if e.modifierFlags.contains(.option) {
                board.adjustWidth(by: Double(notches))
            }
            canvas.redrawInk()
        }
    }

    // MARK: Keys

    private func key(_ e: NSEvent) -> Bool {
        let command = e.modifierFlags.contains(.command)
        let letter = (e.charactersIgnoringModifiers ?? "").lowercased()
        if command {
            switch letter {
            case "c": copyToClipboard(); return true
            case "s": save(); return true
            case "z": if mode == .draw { _ = board.undo(); canvas.redrawInk() }; return true
            default: return false
            }
        }
        if e.keyCode == 53 { escape(); return true }
        if mode == .draw, textMode { return textKey(e, letter: letter) }
        switch e.keyCode {
        case 126: zoom(by: 1); return true                       // Up
        case 125: zoom(by: -1); return true                      // Down
        case 49: centrePointer(); return true                    // Space
        default: break
        }
        // The drawing keys also work from the zoom: they start drawing.
        if mode == .zoom, Self.isDrawKey(letter) { enterDraw() }
        guard mode == .draw else { return false }
        return drawKey(letter, shift: e.modifierFlags.contains(.shift))
    }

    private static func isDrawKey(_ l: String) -> Bool { ["r", "g", "b", "o", "y", "p", "w", "k", "t", "e"].contains(l) }

    private func drawKey(_ letter: String, shift: Bool) -> Bool {
        guard let ch = letter.first else { return false }
        if board.pressColourKey(ch, shift: shift) { return true }
        switch letter {
        case "e": board.eraseAll(); canvas.redrawInk()
        case "w": board.toggleBackdrop(.white); canvas.setBackdrop(board.backdrop)
        case "k": board.toggleBackdrop(.black); canvas.setBackdrop(board.backdrop)
        case "t": textMode = true; updateCursor()
        case "[": board.adjustWidth(by: -1)
        case "]": board.adjustWidth(by: 1)
        default: return false
        }
        return true
    }

    private func textKey(_ e: NSEvent, letter: String) -> Bool {
        switch e.keyCode {
        case 36, 76:                                              // Return, Enter: finish this text
            board.commitText(); textMode = false; updateCursor(); canvas.redrawInk(); return true
        case 51:                                                  // Delete
            board.deleteBackward(); canvas.redrawInk(); return true
        default:
            guard let chars = e.characters, !chars.isEmpty else { return false }
            board.typeText(chars); canvas.redrawInk(); return true
        }
    }

    private func escape() {
        if mode == .draw, textMode {
            board.commitText(); textMode = false; updateCursor(); canvas.redrawInk()
        } else {
            leaveFromUser()
        }
    }

    /// Space: put the pointer back in the middle of the display.
    private func centrePointer() {
        let bounds = CGDisplayBounds(displayID)
        CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY))
        pointer = CGPoint(x: size.width / 2, y: size.height / 2)
        if mode == .zoom { layout() }
    }

    // MARK: Copy and save

    func renderedImage() -> CGImage? {
        board.commitText()
        return canvas.renderImage(items: board.items, scale: screen.backingScaleFactor)
    }

    func copyToClipboard() {
        guard let image = renderedImage() else { canvas.showHUD("Could not copy"); return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([NSImage(cgImage: image, size: size)])
        canvas.redrawInk()
        canvas.showHUD("Copied to the clipboard")
    }

    func save() {
        guard let image = renderedImage() else { canvas.showHUD("Could not save"); return }
        canvas.redrawInk()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        let stamp = DateFormatter(); stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        panel.nameFieldStringValue = "Perch Zoom \(stamp.string(from: Date())).png"
        // The overlay is above everything, so it steps down for as long as the panel is open.
        let level = window.level
        window.level = .floating
        let response = panel.runModal()
        window.level = level
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        guard response == .OK, let url = panel.url else { return }
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { canvas.showHUD("Could not save"); return }
        do { try png.write(to: url); canvas.showHUD("Saved \(url.lastPathComponent)") } catch { canvas.showHUD("Could not save: \(error.localizedDescription)") }
    }

    /// Testing only: the pointer as the session thinks it is, and the corner of the picture.
    var debugState: String { "mode=\(mode) level=\(String(format: "%.2f", canvas.level)) origin=(\(Int(canvas.origin.x)),\(Int(canvas.origin.y))) items=\(board.items.count) backdrop=\(board.backdrop)" }
}

extension ZoomSession {
    // Driven by the check, with the same calls the events make.
    func testMove(to p: CGPoint) { moved(to: p) }
    func testPress(at p: CGPoint, modifiers m: DrawModifiers = DrawModifiers()) {
        pointer = p
        if mode == .zoom { enterDraw() }
        if textMode { board.beginText(at: p) } else { board.beginStroke(at: p, kind: m.kind); dragging = true }
        canvas.redrawInk()
    }
    func testDrag(to p: CGPoint, modifiers m: DrawModifiers = DrawModifiers()) {
        guard mode == .draw, dragging else { return }
        board.extendStroke(to: p, kind: m.kind); canvas.redrawInk()
    }
    func testRelease() { dragging = false; board.endStroke(); canvas.redrawInk() }
    func testDrawKey(_ letter: String, shift: Bool = false) { if mode == .zoom { enterDraw() }; _ = drawKey(letter, shift: shift) }
    func testType(_ s: String) { board.typeText(s); canvas.redrawInk() }
    func testFinishText() { board.commitText(); textMode = false; updateCursor(); canvas.redrawInk() }
    func testUndo() { _ = board.undo(); canvas.redrawInk() }
}
