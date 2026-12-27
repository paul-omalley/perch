import AppKit
import RemapperCore

/// Cover boxes and the privacy curtain. Both are panels at the highest level that screen captures can see, so a share of the whole display
/// shows them in place of what is underneath.
final class CoverService {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private var boxes: [(display: String, panel: NSPanel)] = []
    private var curtainKey = ""
    /// Covers were on when the displays changed to ones no box fits; they come back when one does.
    private var waiting = false
    private var curtain: NSPanel?
    private var editor: (panel: NSPanel, view: CoverEditorView, key: String)?
    private(set) var coversOn = false
    var curtainOn: Bool { curtain != nil }
    var curtainText = ZoomToolsSettings().curtainText
    var say: ((String) -> Void)?

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        }
    }

    private static var file: URL { DeviceRegistryStore.folder.appendingPathComponent("cover-boxes.json") }
    private static func load() -> CoverLayouts { CoverLayouts.parse(try? Data(contentsOf: file)) }

    private static func key(_ screen: NSScreen) -> String {
        let f = screen.frame
        return CoverLayouts.key(x: Int(f.minX), y: Int(f.minY), width: Int(f.width), height: Int(f.height))
    }

    private static var screenUnderPointer: NSScreen? { OverlaySession.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main }

    /// Returns why it could not, or nil when it did.
    @discardableResult
    func toggleCovers() -> String? { setCovers(!coversOn) }

    @discardableResult
    func setCovers(_ on: Bool) -> String? {
        finishEditing()
        closeBoxes()
        waiting = false
        coversOn = on
        if on && showBoxes() == 0 {
            coversOn = false
            return "No cover boxes yet. Draw them first with Edit cover boxes."
        }
        return nil
    }

    private func showBoxes() -> Int {
        let layouts = Self.load()
        let connected = Set(NSScreen.screens.map(Self.key))
        for screen in NSScreen.screens {
            let f = screen.frame
            for b in layouts.boxes(for: Self.key(screen), connected: connected) {
                // Fractions run from the top; screen coordinates run from the bottom.
                let rect = NSRect(x: f.minX + b.x * f.width, y: f.maxY - (b.y + b.h) * f.height, width: b.w * f.width, height: b.h * f.height).integral
                let panel = Self.panel(rect)
                panel.backgroundColor = .black
                panel.ignoresMouseEvents = true
                panel.orderFrontRegardless()
                boxes.append((Self.key(screen), panel))
            }
        }
        return boxes.count
    }

    /// Take down the boxes of one display, or of all of them.
    private func closeBoxes(_ display: String? = nil) {
        for box in boxes where display == nil || box.display == display { box.panel.orderOut(nil) }
        boxes.removeAll { display == nil || $0.display == display }
    }

    /// Draw, move and resize the boxes of the display the pointer is on. Ending it leaves the covers on.
    @discardableResult
    func toggleEdit() -> String? {
        if editor != nil { finishEditing(); return nil }
        if curtain != nil { return "The curtain is up. Take it down first." }
        guard let screen = Self.screenUnderPointer else { return "There is no display to draw on." }
        let key = Self.key(screen)
        closeBoxes(key)                                   // the other displays stay covered
        let panel = Self.panel(screen.frame)
        let view = CoverEditorView(frame: NSRect(origin: .zero, size: screen.frame.size), boxes: Self.load().boxes(for: key, connected: Set(NSScreen.screens.map(Self.key))))
        view.onDone = { [weak self] in self?.finishEditing() }
        panel.contentView = view
        editor = (panel, view, key)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
        return nil
    }

    private func finishEditing() {
        guard let editor else { return }
        self.editor = nil
        editor.panel.orderOut(nil)
        var layouts = Self.load()
        layouts.set(editor.key, editor.view.boxes)
        do {
            try FileManager.default.createDirectory(at: DeviceRegistryStore.folder, withIntermediateDirectories: true)
            try layouts.json.write(to: Self.file, options: .atomic)
        } catch {
            say?("Those boxes could not be saved.")
        }
        closeBoxes()
        waiting = false
        coversOn = showBoxes() > 0
    }

    func toggleCurtain() -> String? {
        if let up = curtain { up.orderOut(nil); curtain = nil; return nil }
        finishEditing()
        guard let screen = Self.screenUnderPointer else { return "There is no display to cover." }
        let panel = Self.panel(screen.frame)
        let view = CurtainView(frame: NSRect(origin: .zero, size: screen.frame.size), text: curtainText)
        view.onDone = { [weak self] in _ = self?.toggleCurtain() }
        panel.contentView = view
        curtain = panel
        curtainKey = Self.key(screen)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
        return nil
    }

    private static func panel(_ frame: NSRect) -> NSPanel {
        let p = Panel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.setFrame(frame, display: false)
        return p
    }

    private func screensChanged() {
        if let curtain { refit(curtain) }
        guard editor == nil, coversOn || waiting else { return }
        closeBoxes()
        let shown = showBoxes()
        // Never say "on" while nothing is covered.
        if shown == 0 && !waiting { say?("The displays changed and no cover boxes fit them. Nothing is covered.") }
        waiting = shown == 0
        coversOn = shown > 0
    }

    /// Keep the curtain over its display: the same one, else one of the same size, else the main one.
    private func refit(_ panel: NSPanel) {
        let screens = NSScreen.screens
        let size = String(curtainKey.prefix(while: { $0 != "@" })) + "@"
        guard let screen = screens.first(where: { Self.key($0) == curtainKey }) ?? screens.first(where: { Self.key($0).hasPrefix(size) }) ?? screens.first else { return }
        curtainKey = Self.key(screen)
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
    }

    func shutdown() {
        finishEditing()
        closeBoxes()
        coversOn = false
        curtain?.orderOut(nil)
        curtain = nil
    }
}

private final class CurtainView: NSView {
    var onDone: (() -> Void)?
    private let text: String

    init(frame: NSRect, text: String) {
        self.text = text
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onDone?() } }
    override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { onDone?() } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.07, green: 0.07, blue: 0.086, alpha: 1).setFill()
        bounds.fill()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.white, .paragraphStyle: style])
        let width = bounds.width - 96
        let height = string.boundingRect(with: NSSize(width: width, height: bounds.height), options: [.usesLineFragmentOrigin]).height
        string.draw(with: NSRect(x: 48, y: (bounds.height - height) / 2, width: width, height: height), options: [.usesLineFragmentOrigin])
    }
}

/// The dimmed display the boxes are drawn on. Drag to draw, drag a box to move it or its corner to resize, right click or Delete to remove.
private final class CoverEditorView: NSView {
    private static let handle = 16.0
    private(set) var boxes: [CoverBox]
    var onDone: (() -> Void)?
    private var selected: Int?
    private var making = false, resizing = false
    private var from = CGPoint.zero
    private var original = CoverBox(x: 0, y: 0, w: 1, h: 1)

    init(frame: NSRect, boxes: [CoverBox]) {
        self.boxes = boxes
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    /// The event's place as fractions of the display.
    private func at(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x / max(bounds.width, 1), y: p.y / max(bounds.height, 1))
    }

    private func hit(_ p: CGPoint) -> Int? { boxes.lastIndex { $0.contains(p) } }

    private func remove(_ index: Int?) {
        guard let index, boxes.indices.contains(index) else { return }
        boxes.remove(at: index)
        selected = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        from = at(event)
        selected = hit(from)
        making = selected == nil
        if let selected {
            original = boxes[selected]
            resizing = (original.x + original.w - from.x) * bounds.width <= Self.handle && (original.y + original.h - from.y) * bounds.height <= Self.handle
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = at(event)
        if making {
            // A plain click draws nothing.
            if selected == nil {
                if abs(p.x - from.x) * bounds.width < 4 && abs(p.y - from.y) * bounds.height < 4 { return }
                boxes.append(original)
                selected = boxes.count - 1
            }
            boxes[selected!] = CoverBox.between(from, p)
        } else if let selected {
            boxes[selected] = resizing ? original.resized(dx: p.x - from.x, dy: p.y - from.y) : original.moved(dx: p.x - from.x, dy: p.y - from.y)
        }
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) { remove(hit(at(event))) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53, 36, 76: onDone?()                 // Esc, Return, Enter
        case 51, 117: remove(selected)             // Delete, forward delete
        default: break
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill(using: .sourceOver)
        for (i, b) in boxes.enumerated() {
            let r = NSRect(x: b.x * bounds.width, y: b.y * bounds.height, width: b.w * bounds.width, height: b.h * bounds.height)
            NSColor.black.setFill()
            r.fill()
            (i == selected ? NSColor.systemTeal : NSColor.white).setStroke()
            let path = NSBezierPath(rect: r)
            path.lineWidth = 2
            path.stroke()
            NSColor.white.setFill()
            NSRect(x: r.maxX - Self.handle, y: r.maxY - Self.handle, width: Self.handle, height: Self.handle).fill()
        }
        let help = NSAttributedString(string: "Drag to draw a box. Drag a box to move it, its corner to resize. Right click or Delete removes it. Esc or Return when done.",
                                      attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black])
        help.draw(at: CGPoint(x: max(0, (bounds.width - help.size().width) / 2), y: 40))
    }
}
