import AppKit
import RemapperCore

/// What the window shows besides the script, pushed in by the service each frame (the view only redraws what changed).
struct TeleprompterDisplay: Equatable {
    var position: Double = 0
    var isRunning = false
    var mode: TeleprompterMode = .manual
    var wpm = 150
    /// The 3-2-1 count in, while it runs.
    var countdown: Int?
    var progress = TeleprompterProgress(position: 0, wordCount: 0, totalSeconds: 0)
    var hasWords = false
    /// A script is being read in the background and none is shown yet.
    var loading = false
}

/// The window's content: the script, the reading-guide band (drawn by the script view), the PAUSED badge, the count in, "Nothing to read",
/// a progress bar with elapsed and remaining time, and the controls that fade in on hover and out when idle. Drag anywhere on the script to
/// move the window, drag the corner grip to resize it. The wheel and the Up, Down and Page keys move the script; Space plays and pauses
/// once the window has been clicked, Home goes to the top and End to the end, and Command-V pastes the clipboard's text as a new script.
/// A file or text dropped on the window is imported (off the main thread); a drop never makes the window key or brings Perch forward.
final class TeleprompterView: NSView {
    var onAction: ((TeleprompterAction) -> Void)?

    let text = ScriptTextView()
    private let controls = TeleprompterControls()
    private let grip = TeleprompterGrip()
    private let badge = TeleprompterView.label(size: 12, weight: .bold)
    private let countdownLabel = TeleprompterView.label(size: 120, weight: .bold)
    private let emptyLabel = TeleprompterView.label(size: 22, weight: .medium)
    private let timeLabel = TeleprompterView.label(size: 11, weight: .medium)
    private let toastLabel = TeleprompterView.label(size: 13, weight: .semibold)
    private let progressBar = CALayer()
    private var display = TeleprompterDisplay()
    private var background = TeleprompterSettings.defaultBackgroundColor
    private var textColour = TeleprompterSettings.defaultTextColor
    private var chromeShown = false
    private var hideTimer: Timer?
    private var toastTimer: Timer?
    private var resizing: (mouse: CGPoint, frame: CGRect)?

    private static let radius: CGFloat = 12

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    // A click never makes the panel key by itself: only a plain click on the script does (see mouseDown), never a drag or a resize,
    // so moving the window during a slideshow leaves the clicker's keys with the presentation.
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Self.radius
        layer?.masksToBounds = true
        addSubview(text)
        progressBar.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        layer?.addSublayer(progressBar)
        emptyLabel.stringValue = "Nothing to read"
        emptyLabel.alignment = .center
        countdownLabel.alignment = .center
        badge.stringValue = "PAUSED"
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 9
        toastLabel.alignment = .center
        toastLabel.wantsLayer = true
        toastLabel.layer?.cornerRadius = 9
        toastLabel.alphaValue = 0
        for v in [emptyLabel, countdownLabel, badge, timeLabel, toastLabel] { addSubview(v) }
        controls.alphaValue = 0
        controls.onAction = { [weak self] action in self?.onAction?(action) }
        addSubview(controls)
        grip.alphaValue = 0
        addSubview(grip)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
        registerForDraggedTypes([.fileURL, .string])
        apply(TeleprompterSettings())
        update(display)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Content

    func apply(_ s: TeleprompterSettings) {
        background = s.backgroundColor
        textColour = s.textColor
        layer?.backgroundColor = NSColor(srgbRed: background.r, green: background.g, blue: background.b, alpha: 1).cgColor
        text.setStyle(ScriptTextView.Style(s))
        let fg = NSColor(srgbRed: textColour.r, green: textColour.g, blue: textColour.b, alpha: 1)
        for l in [emptyLabel, countdownLabel] { l.textColor = fg.withAlphaComponent(0.8) }
        timeLabel.textColor = fg.withAlphaComponent(0.55)
        badge.textColor = NSColor(srgbRed: background.r, green: background.g, blue: background.b, alpha: 1)
        badge.layer?.backgroundColor = fg.withAlphaComponent(0.85).cgColor
        toastLabel.textColor = badge.textColor
        toastLabel.layer?.backgroundColor = fg.withAlphaComponent(0.85).cgColor
        progressBar.backgroundColor = fg.withAlphaComponent(0.5).cgColor
        needsLayout = true
    }

    func setScript(_ blocks: [ScriptBlock], sections: [ScriptNavigation.Section]) {
        text.setBlocks(blocks)
        controls.sections = sections
    }

    func update(_ new: TeleprompterDisplay) {
        let old = display
        display = new
        text.position = new.position
        controls.update(isRunning: new.isRunning, mode: new.mode, wpm: new.wpm, hasWords: new.hasWords)      // it only touches what changed
        let empty = new.loading ? "Loading\u{2026}" : "Nothing to read"
        if emptyLabel.stringValue != empty { emptyLabel.stringValue = empty }
        emptyLabel.isHidden = new.hasWords
        text.isHidden = !new.hasWords
        countdownLabel.isHidden = new.countdown == nil
        if let c = new.countdown, countdownLabel.stringValue != "\(c)" { countdownLabel.stringValue = "\(c)" }
        badge.isHidden = !(new.hasWords && !new.isRunning && new.countdown == nil && new.mode != .manual)
        let time = new.hasWords ? "\(TeleprompterProgress.clock(new.progress.elapsed)) elapsed, \(TeleprompterProgress.clock(new.progress.remaining)) left" : ""
        if timeLabel.stringValue != time { timeLabel.stringValue = time }
        if old.progress.fraction != new.progress.fraction || old.hasWords != new.hasWords { layoutProgress() }
    }

    /// A short note inside the window (the new speed, say) that fades on its own.
    func showToast(_ message: String) {
        toastLabel.stringValue = "  \(message)  "
        needsLayout = true
        toastLabel.alphaValue = 1
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.3; self?.toastLabel.animator().alphaValue = 0 }
        }
    }

    override func layout() {
        super.layout()
        text.frame = bounds
        controls.frame = CGRect(x: 0, y: 0, width: bounds.width, height: TeleprompterControls.height)
        grip.frame = CGRect(x: bounds.width - TeleprompterGrip.size, y: bounds.height - TeleprompterGrip.size, width: TeleprompterGrip.size, height: TeleprompterGrip.size)
        emptyLabel.frame = CGRect(x: 12, y: (bounds.height - 30) / 2, width: bounds.width - 24, height: 30)
        countdownLabel.frame = CGRect(x: 0, y: (bounds.height - 150) / 2, width: bounds.width, height: 150)
        badge.sizeToFit()
        badge.frame = CGRect(x: 12, y: TeleprompterControls.height + 6, width: badge.frame.width + 20, height: 18)
        toastLabel.sizeToFit()
        toastLabel.frame = CGRect(x: (bounds.width - toastLabel.frame.width) / 2, y: TeleprompterControls.height + 6, width: toastLabel.frame.width, height: 20)
        timeLabel.frame = CGRect(x: 12, y: bounds.height - 22, width: max(bounds.width - 24 - TeleprompterGrip.size, 40), height: 14)
        layoutProgress()
    }

    private func layoutProgress() {
        let w = display.hasWords ? bounds.width * CGFloat(display.progress.fraction) : 0
        progressBar.frame = CGRect(x: 0, y: bounds.height - 3, width: w, height: 3)
    }

    private static func label(size: CGFloat, weight: NSFont.Weight) -> NSTextField {
        let l = NSTextField(labelWithString: "")
        l.font = size > 40 ? .monospacedDigitSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        l.isSelectable = false
        return l
    }

    // MARK: Hover

    private func setChrome(_ on: Bool) {
        guard on != chromeShown else { return }
        chromeShown = on
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = on ? 0.15 : 0.4
            controls.animator().alphaValue = on ? 1 : 0
            grip.animator().alphaValue = on ? 1 : 0
        }
    }

    private func hideChrome(after seconds: TimeInterval) {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self, self.resizing == nil else { return }
            // Keep the controls while the pointer rests on them.
            if let w = self.window {
                let p = self.convert(w.mouseLocationOutsideOfEventStream, from: nil)
                if self.controls.frame.contains(p) { self.hideChrome(after: 1.5); return }
            }
            self.setChrome(false)
        }
    }

    override func mouseEntered(with event: NSEvent) { setChrome(true); hideChrome(after: 2.5) }
    override func mouseMoved(with event: NSEvent) { setChrome(true); hideChrome(after: 2.5) }
    override func mouseExited(with event: NSEvent) { hideChrome(after: 0.4) }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if grip.frame.contains(p), let window {
            resizing = (NSEvent.mouseLocation, window.frame)
            return
        }
        let mouseBefore = NSEvent.mouseLocation, frameBefore = window?.frame
        window?.performDrag(with: event)
        let mouseAfter = NSEvent.mouseLocation
        let moved = window?.frame != frameBefore || hypot(mouseAfter.x - mouseBefore.x, mouseAfter.y - mouseBefore.y) > 3
        if moved { settled() } else { (window as? TeleprompterPanel)?.takeKeys() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let resizing, let window else { return }
        let now = NSEvent.mouseLocation
        let min = TeleprompterPlacement.minimumSize
        let w = Swift.max(resizing.frame.width + (now.x - resizing.mouse.x), min.width)
        let h = Swift.max(resizing.frame.height - (now.y - resizing.mouse.y), min.height)
        window.setFrame(CGRect(x: resizing.frame.minX, y: resizing.frame.maxY - h, width: w, height: h), display: true)
    }

    override func mouseUp(with event: NSEvent) {
        if resizing != nil { resizing = nil; settled() }
    }

    /// A move or resize finished: snap if asked, then remember the frame for this display.
    private func settled() {
        guard let panel = window as? TeleprompterPanel else { return }
        panel.snapIfNeeded()
        panel.rememberFrame()
    }

    override func scrollWheel(with event: NSEvent) {
        guard display.hasWords else { return }
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * text.lineHeight
        guard dy != 0, dy.isFinite else { return }
        onAction?(.nudge(text.position(scrolledBy: dy) - text.position))
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(grip.frame, cursor: .crosshair)
    }

    // MARK: Keys (only once the window has been clicked; it never takes the keys by itself)

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers?.lowercased() == "v" {
            onAction?(.paste)
            return
        }
        let page = Swift.max((bounds.height * 0.8) / Swift.max(text.lineHeight, 1), 1)
        switch Int(event.keyCode) {
        case 49: onAction?(.playPause)                         // Space
        case 125: move(lines: 1)                               // Down
        case 126: move(lines: -1)                              // Up
        case 121: move(lines: page)                            // Page Down
        case 116: move(lines: -page)                           // Page Up
        case 115: if display.hasWords { onAction?(.top) }      // Home: start from the top
        case 119: if display.hasWords { onAction?(.end) }      // End
        case 53: (window as? TeleprompterPanel)?.giveBackKeys() // Escape: the keys go back to the presentation
        default: break                                         // anything else is ignored quietly (no beep)
        }
    }

    /// Edit > Paste (Command-V) when the app's menu sends it here rather than as a key press.
    @objc func paste(_ sender: Any?) { onAction?(.paste) }

    // MARK: Drops (a file or text; the window is not made key and Perch is not activated)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let board = sender.draggingPasteboard      // only the types are looked at while dragging, never the text itself
        let takes = board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) || board.availableType(from: [.string]) != nil
        return takes ? .copy : []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let drop = Self.dropped(sender.draggingPasteboard) else { return false }
        onAction?(drop)
        return true
    }

    private static func dropped(_ board: NSPasteboard) -> TeleprompterAction? {
        if let url = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first {
            return .importFile(url)
        }
        if let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .loadText(text) }
        return nil
    }

    private func move(lines: CGFloat) {
        guard display.hasWords else { return }
        onAction?(.nudge(text.position(movedBy: lines) - text.position))
    }
}
