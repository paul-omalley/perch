import AppKit
import RemapperCore

/// The break timer's picture: big digits on a plain background, a line of help, and after the end, the message and the time since.
final class BreakView: NSView {
    private let headline = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let background: NSColor
    private var over = false

    var onKey: ((NSEvent) -> Bool)?

    init(frame: NSRect, background: RGBA, showHint: Bool) {
        self.background = NSColor(srgbRed: background.r, green: background.g, blue: background.b, alpha: 1)
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = self.background.cgColor
        let luminance = 0.2126 * background.r + 0.7152 * background.g + 0.0722 * background.b
        let ink = luminance > 0.55 ? NSColor(white: 0.08, alpha: 1) : NSColor(white: 0.97, alpha: 1)
        for field in [headline, detail, hint] {
            field.alignment = .center
            field.textColor = ink
            field.isBezeled = false; field.drawsBackground = false; field.isEditable = false; field.isSelectable = false
            field.lineBreakMode = .byClipping
            addSubview(field)
        }
        detail.textColor = ink.withAlphaComponent(0.7)
        hint.textColor = ink.withAlphaComponent(0.45)
        hint.stringValue = showHint ? "Up and Down add or remove a minute.  Esc ends the break." : ""
        hint.font = .systemFont(ofSize: 15, weight: .regular)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func keyDown(with event: NSEvent) { _ = onKey?(event) }

    func show(_ d: BreakTimer.Display, isOver: Bool) {
        over = isOver
        headline.stringValue = d.headline
        detail.stringValue = d.detail ?? ""
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // Digits as wide as the display allows, about a fifth of its height tall at most; the message is smaller so it fits.
        let width = bounds.width * 0.86
        var size = min(bounds.height * 0.42, bounds.width / 3.4)
        if over { size *= 0.62 }
        func fit(_ field: NSTextField, _ base: CGFloat, weight: NSFont.Weight, monospaced: Bool) {
            var s = base
            for _ in 0..<12 {
                field.font = monospaced ? .monospacedDigitSystemFont(ofSize: s, weight: weight) : .systemFont(ofSize: s, weight: weight)
                if field.intrinsicContentSize.width <= width { break }
                s *= 0.9
            }
            field.sizeToFit()
        }
        fit(headline, size, weight: .thin, monospaced: true)
        fit(detail, size * 0.32, weight: .light, monospaced: true)
        let hasDetail = !detail.stringValue.isEmpty
        let gap = hasDetail ? size * 0.12 : 0
        let total = headline.frame.height + (hasDetail ? gap + detail.frame.height : 0)
        var y = (bounds.height + total) / 2
        y -= headline.frame.height
        headline.frame.origin = CGPoint(x: (bounds.width - headline.frame.width) / 2, y: y)
        detail.frame.origin = CGPoint(x: (bounds.width - detail.frame.width) / 2, y: y - gap - detail.frame.height)
        hint.sizeToFit()
        hint.frame.origin = CGPoint(x: (bounds.width - hint.frame.width) / 2, y: 36)
    }
}

/// A break on one display: the countdown and its keys. It ends itself with Esc.
final class BreakSession {
    let window: ZoomOverlayWindow
    private let view: BreakView
    private(set) var timer = BreakTimer()
    private var settings: ZoomToolsSettings
    private var ticker: Timer?
    private var closed = false
    private var shownText = ""
    private let clock: () -> TimeInterval

    var onEnd: (() -> Void)?
    /// The sound played when it reaches zero. Replaced in the check so that nothing plays.
    var playSound: (ZoomToolsSettings) -> Void = BreakSession.defaultSound

    var phase: BreakTimer.Phase { timer.phase }
    var text: String { shownText }

    init(screen: NSScreen, settings: ZoomToolsSettings, minutes: Int, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.settings = settings.clamped; self.clock = clock
        window = ZoomOverlayWindow(screen: screen)
        view = BreakView(frame: NSRect(origin: .zero, size: screen.frame.size), background: settings.clamped.breakBackground, showHint: true)
        window.backgroundColor = NSColor(srgbRed: settings.clamped.breakBackground.r, green: settings.clamped.breakBackground.g, blue: settings.clamped.breakBackground.b, alpha: 1)
        window.contentView = view
        view.onKey = { [weak self] e in self?.key(e) ?? false }
        timer.start(minutes: minutes, at: clock())
        refresh()
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    func tick() {
        if timer.tick(at: clock()) == .expired, settings.breakSound { playSound(settings) }
        refresh()
    }

    private func refresh() {
        let d = timer.display(at: clock(), showElapsed: settings.breakShowElapsed)
        let combined = d.headline + "|" + (d.detail ?? "")
        guard combined != shownText else { return }
        shownText = combined
        view.show(d, isOver: timer.phase == .expired)
    }

    func adjust(minutes: Int) { timer.adjust(minutes: minutes, at: clock()); refresh() }

    private func key(_ e: NSEvent) -> Bool {
        switch e.keyCode {
        case 53: end(); return true                                  // Esc
        case 126: adjust(minutes: 1); return true                    // Up
        case 125: adjust(minutes: -1); return true                   // Down
        default: break
        }
        switch e.charactersIgnoringModifiers ?? "" {
        case "+", "=": adjust(minutes: 1); return true
        case "-", "_": adjust(minutes: -1); return true
        default: return false
        }
    }

    func end() {
        guard !closed else { return }
        closed = true
        ticker?.invalidate(); ticker = nil
        timer.stop()
        window.orderOut(nil)
        window.contentView = nil
        window.close()
        onEnd?()
    }

    func close() { onEnd = nil; end() }

    static func defaultSound(_ settings: ZoomToolsSettings) {
        let name = settings.breakSoundName.isEmpty ? "Glass" : settings.breakSoundName
        if let sound = NSSound(named: NSSound.Name(name)) { sound.play() } else { NSSound.beep() }
    }
}
