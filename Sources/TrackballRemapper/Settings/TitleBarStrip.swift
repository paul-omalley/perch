import AppKit
import RemapperCore
import SwiftUI

/// What a double-click on the title bar strip does, and where it can be replaced (the checks put recorders in; the app never does).
@MainActor
enum TitleBarDoubleClickRunner {
    /// The system's setting, read at the moment of the click so a change in System Settings applies without a restart. (`UserDefaults.standard` searches the
    /// global domain, where `AppleActionOnDoubleClick` lives.)
    static var preference: () -> String? = { UserDefaults.standard.string(forKey: TitleBarDoubleClick.preferenceKey) }

    static var perform: (NSWindow, TitleBarDoubleClickAction) -> Void = { window, action in
        switch action {
        case .zoom: window.performZoom(nil)
        case .minimise: window.performMiniaturize(nil)
        case .doNothing: break
        }
    }

    /// A double-click on an empty spot of the strip in `window`: the system's choice, and nothing at all in full screen.
    static func doubleClicked(in window: NSWindow?) {
        guard let window else { return }
        perform(window, TitleBarDoubleClick.action(forPreference: preference(), inFullScreen: window.styleMask.contains(.fullScreen)))
    }
}

/// A transparent strip the height of a title bar, put BEHIND the shell's top controls (`View.titleBarDoubleClick()`). The settings window's content runs under
/// its title bar, so the system's "double-click the title bar" never reaches the window; this answers it: a double-click on an empty spot of the strip does what
/// System Settings says double-clicking a title bar does (zoom, minimise or nothing; `TitleBarDoubleClick`).
///
/// It is a SwiftUI gesture, not an AppKit view of its own: SwiftUI puts its content in container views that sit above anything placed behind them, so an
/// NSView under the content never gets a click (found by hit-testing the real shell: every point of the strip reached a `PlatformGroupContainer`, never the view
/// behind). A tap gesture on a view behind the content is still offered the click when nothing above it wants it, and a control above it (a button, the search
/// field, a rail item) has a gesture of its own and takes the click first, so the strip only gets the clicks that land on nothing. The window's standard buttons are
/// the window's own and sit above the content. A single press and drag on the strip is left as it is (this adds nothing for it).
private struct TitleBarDoubleClickStrip: View {
    @State private var window: NSWindow?

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { TitleBarDoubleClickRunner.doubleClicked(in: window) }
            .background(WindowReader { window = $0 })
    }
}

/// Reports the window its view is in, once it is in one.
private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView { Anchor(found: found) }
    func updateNSView(_ view: NSView, context: Context) { (view as? Anchor)?.found = found }

    private final class Anchor: NSView {
        var found: (NSWindow?) -> Void
        init(found: @escaping (NSWindow?) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func viewDidMoveToWindow() {
            let window = self.window
            DispatchQueue.main.async { [found] in found(window) }
        }
        /// Never takes a click: it is only a way to find the window.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    /// Installs the double-click strip behind this view, along its top edge and under the title bar.
    func titleBarDoubleClick() -> some View {
        background(alignment: .top) {
            TitleBarDoubleClickStrip()
                .frame(maxWidth: .infinity)
                .frame(height: TitleBarDoubleClick.stripHeight)
                .ignoresSafeArea(edges: .top)
        }
    }
}
