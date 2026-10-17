import AppKit

/// One of these per screen. Matches what the Logi decompile showed: a borderless,
/// transparent, click-through window at the maximum window level. Unlike Logi
/// (which never sets a collection behaviour, so it may not appear over full-screen
/// apps), we explicitly join all Spaces and full-screen Spaces.
final class OverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        // Logi uses kCGMaximumWindowLevel (0x7FFFFFEF = 2147483631).
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        alphaValue = 0
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A layer-backed view that draws one effect. `pointer` is in the view's own
/// (non-flipped, bottom-left origin) coordinates, or nil when the pointer is on
/// a different screen.
class EffectView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func setPointer(_ local: CGPoint?) {}

    /// Run a block of layer changes with implicit animations off, so the effect
    /// tracks the pointer instantly instead of lagging behind a 0.25 s animation.
    final func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
}

func circlePath(centre: CGPoint, radius: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                             width: radius * 2, height: radius * 2), transform: nil)
}
