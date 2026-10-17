import AppKit
import RemapperCore

/// What you see while a gesture is in progress: a trail following the ball (ELECOM's "show
/// stroke") and a small Liquid Glass label with the direction and what releasing will do.
/// The label only appears once a swipe is long enough, so a plain press shows nothing.
final class GestureFeedback {
    /// Screen points of trail per raw count. The trail is only a guide, not the real path.
    private static let trailScale = 0.60

    private let screen: NSScreen
    private let trailWindow: OverlayWindow
    private let trailView: TrailView
    private let hud: NSPanel
    private let glass = NSGlassEffectView()
    private let label = NSTextField(labelWithString: "")
    private let origin: CGPoint
    private var virtual: CGPoint
    private var closed = false

    /// `pointer` is in AppKit global coordinates (bottom-left origin of the primary screen).
    init?(at pointer: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return nil }
        self.screen = screen
        origin = pointer
        virtual = pointer

        trailWindow = OverlayWindow(screen: screen)
        trailView = TrailView(frame: CGRect(origin: .zero, size: screen.frame.size))
        trailWindow.contentView = trailView

        hud = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        hud.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.hasShadow = true
        hud.ignoresMouseEvents = true
        hud.isReleasedWhenClosed = false
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hud.alphaValue = 0

        label.font = .systemFont(ofSize: 22, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        let padded = NSView()
        padded.addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: padded.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: padded.trailingAnchor, constant: -24),
            label.topAnchor.constraint(equalTo: padded.topAnchor, constant: 14),
            label.bottomAnchor.constraint(equalTo: padded.bottomAnchor, constant: -14),
        ])
        glass.contentView = padded
        glass.cornerRadius = 24
        hud.contentView = glass

        trailView.begin(at: local(pointer))
        trailWindow.alphaValue = 1
        trailWindow.orderFrontRegardless()
    }

    private func local(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - screen.frame.minX, y: p.y - screen.frame.minY)
    }

    /// Raw counts have y growing downwards; AppKit's y grows upwards.
    func addMovement(dx: Double, dy: Double) {
        guard !closed else { return }
        virtual.x += dx * GestureFeedback.trailScale
        virtual.y -= dy * GestureFeedback.trailScale
        trailView.add(local(virtual))
        if hud.alphaValue > 0 { placeLabel() }
    }

    /// The label rides just above the end of the trail, so it never covers the trail itself.
    private func placeLabel() {
        let size = glass.fittingSize
        hud.setFrame(CGRect(x: virtual.x - size.width / 2, y: virtual.y + 44, width: size.width, height: size.height),
                     display: true)
    }

    /// The direction so far and, if letting go now would do something, its name. Nil direction
    /// hides the label (the ball is back near where it began), unless `cancelled`.
    func update(direction: GestureDirection?, title: String?, cancelled: Bool = false) {
        guard !closed else { return }
        let text: String
        if cancelled { text = "Cancelled" }
        else if let direction { text = title.map { "\(direction.arrow)  ·  \($0)" } ?? direction.arrow }
        else {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.1; hud.animator().alphaValue = 0 }
            return
        }
        label.stringValue = text
        placeLabel()
        if hud.alphaValue == 0 { hud.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.1; hud.animator().alphaValue = 1 }
    }

    /// The trail goes at once; the label stays for `labelLinger` seconds so you see what ran.
    func finish(labelLinger: TimeInterval) {
        guard !closed else { return }
        closed = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.1
            trailWindow.animator().alphaValue = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + labelLinger) { [self] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.15
                hud.animator().alphaValue = 0
            }, completionHandler: { [self] in
                trailWindow.orderOut(nil); trailWindow.close()
                hud.orderOut(nil); hud.close()
            })
        }
    }
}

/// Draws the path the ball has taken, fading toward its start.
private final class TrailView: EffectView {
    private let line = CAShapeLayer()
    private var points: [CGPoint] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        line.fillColor = nil
        line.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
        line.lineWidth = 7
        line.lineCap = .round
        line.lineJoin = .round
        line.shadowColor = NSColor.black.cgColor
        line.shadowOpacity = 0.45
        line.shadowRadius = 4
        line.shadowOffset = .zero
        layer?.addSublayer(line)
    }

    func begin(at p: CGPoint) { points = [p] }

    func add(_ p: CGPoint) {
        if let last = points.last, hypot(p.x - last.x, p.y - last.y) < 2 { return }
        points.append(p)
        let path = CGMutablePath()
        path.addLines(between: points)
        withoutAnimation { line.path = path }
    }
}
