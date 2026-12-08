import AppKit
import RemapperCore

/// What the window's own controls, keys and wheel ask the service to do.
enum TeleprompterAction {
    case playPause, slower, faster, close
    case mode(TeleprompterMode)
    /// Jump to the section with this index in `ScriptNavigation.sections`.
    case section(Int)
    /// Move by this many words (negative goes back); from the wheel, the arrow keys and the Page keys.
    case nudge(Double)
    /// "Start from the top" (the section menu, the Home key), and the End key.
    case top, end
    /// Command-V in the window: the clipboard's text as a new script.
    case paste
    /// A file or some text dropped on the window.
    case importFile(URL)
    case loadText(String)
}

/// The strip of controls along the top of the window, shown while the pointer is over it: play or pause, slower, the speed, faster, the mode,
/// the section list and close. Menus open through the panel, which steps below the menu level while they are open.
final class TeleprompterControls: NSVisualEffectView {
    var onAction: ((TeleprompterAction) -> Void)?
    var sections: [ScriptNavigation.Section] = []

    static let height: CGFloat = 36

    private let playButton = TeleprompterControls.symbolButton("play.fill", "Play")
    private let slowerButton = TeleprompterControls.symbolButton("minus", "Slower")
    private let fasterButton = TeleprompterControls.symbolButton("plus", "Faster")
    private let speedLabel = NSTextField(labelWithString: "")
    private let modeButton = NSButton(title: "Manual", target: nil, action: nil)
    private let sectionsButton = TeleprompterControls.symbolButton("list.bullet", "Start from the top, or go to a section")
    private let closeButton = TeleprompterControls.symbolButton("xmark", "Hide the teleprompter")
    private var mode: TeleprompterMode = .manual

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        playButton.action = #selector(play); slowerButton.action = #selector(slower); fasterButton.action = #selector(faster)
        sectionsButton.action = #selector(showSections); closeButton.action = #selector(close)
        modeButton.action = #selector(showModes)
        modeButton.isBordered = false
        modeButton.font = .systemFont(ofSize: 12, weight: .semibold)
        modeButton.toolTip = "Scroll mode"
        speedLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        speedLabel.textColor = .labelColor
        speedLabel.alignment = .center
        speedLabel.toolTip = "Words a minute"
        for b in [playButton, slowerButton, fasterButton, sectionsButton, closeButton, modeButton] { b.target = self; addSubview(b) }
        addSubview(speedLabel)
        sectionsButton.isEnabled = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(isRunning: Bool, mode: TeleprompterMode, wpm: Int, hasWords: Bool) {
        let symbol = isRunning ? "pause.fill" : "play.fill"
        let tip = isRunning ? "Pause" : "Play"
        if playButton.toolTip != tip {
            playButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
            playButton.toolTip = tip
        }
        playButton.isEnabled = hasWords
        sectionsButton.isEnabled = hasWords      // "Start from the top" is there even with no headings
        let speed = "\(wpm) wpm"
        if speedLabel.stringValue != speed { speedLabel.stringValue = speed }
        let paced = mode == .pace
        slowerButton.isEnabled = paced; fasterButton.isEnabled = paced; speedLabel.alphaValue = paced ? 1 : 0.45
        if self.mode != mode || modeButton.title != Self.title(mode) {
            self.mode = mode
            modeButton.title = Self.title(mode)
        }
    }

    override func layout() {
        super.layout()
        let y = (bounds.height - 24) / 2
        var x: CGFloat = 8
        func place(_ v: NSView, _ w: CGFloat) { v.frame = CGRect(x: x, y: y, width: w, height: 24); x += w + 4 }
        place(playButton, 28)
        place(slowerButton, 24)
        speedLabel.frame = CGRect(x: x, y: y + 4, width: 64, height: 16); x += 68
        place(fasterButton, 24)
        x += 8
        place(modeButton, 64)
        place(sectionsButton, 28)
        closeButton.frame = CGRect(x: bounds.width - 32, y: y, width: 24, height: 24)
    }

    static func title(_ mode: TeleprompterMode) -> String {
        switch mode { case .manual: "Manual"; case .pace: "Pace"; case .voice: "Voice" }
    }

    private static func symbolButton(_ symbol: String, _ tip: String) -> NSButton {
        let b = NSButton()
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        b.isBordered = false
        b.imagePosition = .imageOnly
        b.contentTintColor = .labelColor
        b.toolTip = tip
        return b
    }

    // MARK: Actions

    @objc private func play() { onAction?(.playPause) }
    @objc private func slower() { onAction?(.slower) }
    @objc private func faster() { onAction?(.faster) }
    @objc private func close() { onAction?(.close) }

    @objc private func showModes() {
        let menu = NSMenu()
        // Voice is always offered; without a downloaded speech model the service says so instead of switching.
        for m in [TeleprompterMode.manual, .pace, .voice] {
            let item = NSMenuItem(title: Self.title(m), action: #selector(pickMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m.rawValue
            item.state = m == mode ? .on : .off
            menu.addItem(item)
        }
        pop(menu, from: modeButton)
    }

    @objc private func pickMode(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let m = TeleprompterMode(rawValue: raw) else { return }
        onAction?(.mode(m))
    }

    @objc private func showSections() {
        let menu = NSMenu()
        let top = NSMenuItem(title: "Start from the top", action: #selector(startFromTop), keyEquivalent: "")
        top.target = self
        menu.addItem(top)
        if !sections.isEmpty { menu.addItem(.separator()) }
        for (i, s) in sections.enumerated() {
            let title = String(repeating: "    ", count: max(min(s.level, 6) - 1, 0)) + s.title
            let item = NSMenuItem(title: title, action: #selector(pickSection(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            menu.addItem(item)
        }
        pop(menu, from: sectionsButton)
    }

    @objc private func pickSection(_ item: NSMenuItem) { onAction?(.section(item.tag)) }
    @objc private func startFromTop() { onAction?(.top) }

    private func pop(_ menu: NSMenu, from button: NSView) {
        let point = CGPoint(x: button.frame.minX, y: button.frame.maxY + 2)
        if let panel = window as? TeleprompterPanel { panel.popUp(menu, at: point, in: self) }
        else { menu.popUp(positioning: nil, at: point, in: self) }
    }
}

/// The corner handle for resizing: two diagonal strokes.
final class TeleprompterGrip: NSView {
    static let size: CGFloat = 22
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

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
