import AppKit
import RemapperCore
import SwiftUI

// What the containers and navigation components share: the elevation shadow, a way to find the AppKit view and window under a SwiftUI view,
// the modal layer a dialog and a sheet are presented in (scrim, a page behind it that cannot be reached, focus given back when it closes),
// the little window a menu and a tooltip are drawn in, and the icon actions of a top app bar.

// MARK: - Elevation

private struct MaterialElevationModifier: ViewModifier {
    let points: CGFloat
    @Environment(\.material) private var material

    func body(content: Content) -> some View {
        content.shadow(color: material.color(.shadow).opacity(points > 0 ? 0.28 : 0), radius: points, y: points * 0.5)
    }
}

extension View {
    /// The shadow of a Material elevation in points (0, 1, 3, 6, 8 or 12: `MaterialElevation`), the same one the buttons use.
    func materialElevation(_ points: CGFloat) -> some View { modifier(MaterialElevationModifier(points: points)) }
}

// MARK: - Finding the AppKit view

/// Holds the AppKit view a `MaterialViewReader` found, without keeping it alive.
final class MaterialViewBox {
    weak var view: NSView?
    var window: NSWindow? { view?.window }

    /// The view's frame on the screen (AppKit's space, y up), or nil when it is not in a window.
    var screenFrame: CGRect? {
        guard let view, let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

/// An invisible view put behind (or beside) a SwiftUI view to find the AppKit view and window it sits in.
struct MaterialViewReader: NSViewRepresentable {
    let box: MaterialViewBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}

// MARK: - Giving focus back

/// Remembers what had keyboard focus in a window and puts it back later. A dialog or sheet moves focus into itself; when it closes, the person is
/// where they were, which is what a native sheet does.
@MainActor
final class MaterialFocusReturn {
    private weak var window: NSWindow?
    private weak var responder: NSResponder?
    /// Counts presentations, so a restore still retrying when the next one opens gives up instead of taking focus back from it.
    private var generation = 0

    func capture(in window: NSWindow?) {
        generation += 1
        self.window = window
        responder = window?.firstResponder
    }

    /// Puts the remembered responder back once the page behind is enabled again (a few tries, since the page becomes focusable a moment after
    /// the layer leaves). Gives up quietly if it is gone.
    func restore() {
        guard let window, let responder else { return }
        var attempts = 0
        let mine = generation
        func attempt() {
            guard mine == generation else { return }
            attempts += 1
            if window.firstResponder === responder { return }
            if window.makeFirstResponder(responder) || attempts >= 8 { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { attempt() }
        }
        DispatchQueue.main.async { attempt() }
    }
}

// MARK: - The modal layer

/// Puts a layer (a dialog or a sheet) over the view with a scrim behind it. While the layer shows, the page behind it takes no click, is out of
/// the way of Tab (the layer's guards send focus back in) and is hidden from VoiceOver, the layer is a modal element, and when it goes keyboard focus returns to where it was.
/// Apply it to the content at the root of a window. `transition` is how the layer arrives and leaves (it is given Reduce Motion).
private struct MaterialModalPresenter<Layer: View>: ViewModifier {
    @Binding var isPresented: Bool
    let dismissesOnScrimClick: Bool
    let transition: (Bool) -> AnyTransition
    let layer: () -> Layer

    @Environment(\.material) private var material
    @MaterialReduceMotion private var reduceMotion
    @State private var viewBox = MaterialViewBox()
    @State private var focusReturn = MaterialFocusReturn()

    func body(content: Content) -> some View {
        content
            // The page stays enabled (a disabled view drops its keyboard focus for good, so focus could not be given back), but takes no click and
            // is hidden from VoiceOver; the layer's guards keep Tab inside it.
            .allowsHitTesting(!isPresented)
            .accessibilityHidden(isPresented)
            .background(MaterialViewReader(box: viewBox).allowsHitTesting(false))
            .overlay {
                ZStack {
                    if isPresented {
                        Rectangle()
                            .fill(material.color(MaterialScrimMetrics.role).opacity(MaterialScrimMetrics.opacity))
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { if dismissesOnScrimClick { isPresented = false } }
                            .accessibilityHidden(true)
                            .transition(.opacity)
                        layer()
                            .accessibilityAddTraits(.isModal)
                            .transition(transition(reduceMotion))
                    }
                }
                .animation(reduceMotion ? PerchMotion.reducedFade : PerchMotion.animation(.defaultSpatial), value: isPresented)
            }
            .onChange(of: isPresented) { _, shown in
                if shown { focusReturn.capture(in: viewBox.window) } else { focusReturn.restore() }
            }
    }
}

extension View {
    /// A modal layer over this view (see `MaterialModalPresenter`).
    func materialModal<Layer: View>(isPresented: Binding<Bool>, dismissesOnScrimClick: Bool, transition: @escaping (Bool) -> AnyTransition = { $0 ? .opacity : .scale(scale: 0.92).combined(with: .opacity) },
                                    @ViewBuilder layer: @escaping () -> Layer) -> some View {
        modifier(MaterialModalPresenter(isPresented: isPresented, dismissesOnScrimClick: dismissesOnScrimClick, transition: transition, layer: layer))
    }
}

// MARK: - A small window for a menu or a tooltip

/// The window a popup is drawn in: borderless and clear, so the SwiftUI content draws the whole look (its corners and elevation shadow).
final class MaterialPopupPanel: NSPanel {
    var allowsKey = true
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

/// A popup window attached to another window: a menu (which takes keyboard focus and closes on a click outside, Escape, the window moving or
/// losing focus) or a tooltip (which never takes focus and ignores the pointer).
@MainActor
final class MaterialPopupWindow: NSObject, NSWindowDelegate {
    /// For the in-process checks only: the "screen" popups are placed on, so a popup anchored to a window parked off screen stays off screen.
    static var screenOverride: CGRect?
    /// Every popup that is open, so the checks can find them.
    private(set) static var open: [MaterialPopupWindow] = []

    let panel: MaterialPopupPanel
    private weak var parent: NSWindow?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private let onClose: () -> Void
    private(set) var isClosed = false

    /// Opens a popup with `content`, placed by `MaterialPopupPlacement` against `anchor` (in AppKit's screen space). `maxHeight` is the room the
    /// popup may take, and `size` is the content's wanted size (its height may be cut to fit).
    init(content: AnyView, size: CGSize, anchor: CGRect, parent: NSWindow, takesKey: Bool, gap: CGFloat, onClose: @escaping () -> Void) {
        self.parent = parent
        self.onClose = onClose
        let screen = Self.screenOverride ?? parent.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let placed = MaterialPopupPlacement.frameYUp(anchor: anchor, size: size, screen: screen, gap: gap)
        panel = MaterialPopupPanel(contentRect: placed.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.allowsKey = takesKey
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.appearance = parent.effectiveAppearance
        panel.ignoresMouseEvents = !takesKey
        panel.delegate = self
        let host = NSHostingView(rootView: content)      // `content` is built by the caller with perchWindowRoot(scheme:)
        host.frame = NSRect(origin: .zero, size: placed.frame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.setFrame(placed.frame, display: false)
        parent.addChildWindow(panel, ordered: .above)
        if takesKey { panel.makeKeyAndOrderFront(nil) } else { panel.orderFront(nil) }
        Self.open.append(self)

        if takesKey {
            // A click outside the popup closes it and is not passed on (a menu swallows the click that dismisses it).
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                guard let self, event.window !== self.panel else { return event }
                self.close()
                return nil
            }
        }
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
            observers.append(center.addObserver(forName: name, object: parent, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        })
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.contentView = nil
        Self.open.removeAll { $0 === self }
        // A menu hands keyboard focus back to the window it came from.
        if panel.allowsKey, let parent { parent.makeKey() }
        onClose()
    }

    func windowDidResignKey(_ notification: Notification) {
        if panel.allowsKey { close() }
    }
}

// MARK: - Icon actions

/// An icon action of a top app bar or a search bar: an icon with the label that names it for VoiceOver.
struct MaterialAppBarAction: Identifiable {
    let id: String
    let systemImage: String
    let label: String
    var isEnabled = true
    /// The caller's focus state for this action's button (see `MaterialIconButton.focus`).
    var focus: FocusState<Bool>.Binding?
    let action: () -> Void

    init(id: String? = nil, systemImage: String, label: String, isEnabled: Bool = true, focus: FocusState<Bool>.Binding? = nil, action: @escaping () -> Void) {
        self.id = id ?? label; self.systemImage = systemImage; self.label = label; self.isEnabled = isEnabled; self.focus = focus; self.action = action
    }
}
