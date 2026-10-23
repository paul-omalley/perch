import AppKit
import Combine
import RemapperCore
import SwiftUI

/// Owns the settings window. It is built from native split-view panes (a sidebar, a
/// content pane and an inspector), because that structure is what makes macOS 26 draw
/// the sidebar and inspector as floating Liquid Glass. The app is a menu-bar agent with
/// no Dock icon, so showing the window also has to activate the app.
///
/// It opens on Home: your devices and nothing else, so the sidebar and inspector are folded away
/// and their toolbar buttons hidden. Opening a device brings the sidebar in; the inspector comes
/// with the Buttons page. The Home button in the toolbar and the sidebar always leads back.
final class SettingsWindowController {
    private var window: NSWindow?
    private var sidebarItem: NSSplitViewItem?
    private var inspectorItem: NSSplitViewItem?
    private var cancellables: Set<AnyCancellable> = []
    private lazy var nav = SettingsNavigation()
    private var toolbarDelegate: SettingsToolbarDelegate?
    private var lastDevice: DeviceKind?

    func show(store: SettingsStore, actions: SettingsActions) {
        if window == nil {
            window = makeWindow(store: store, actions: actions)
        } else if window?.isVisible != true {
            nav.goLanding()       // opened afresh: start from Home, not wherever it was left
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Shows one of the Presenting pages (the menu bar uses this to open Workspaces).
    func openPresenting(_ page: PresentingPage) { nav.openPresenting(page) }

    private func makeWindow(store: SettingsStore, actions: SettingsActions) -> NSWindow {
        func host<V: View>(_ view: V) -> NSHostingController<some View> {
            let h = NSHostingController(rootView: view.interfaceFontRoot())
            h.sizingOptions = []          // the window sets the size, not the SwiftUI content
            return h
        }

        let sidebar = NSSplitViewItem(sidebarWithViewController: host(SidebarView(nav: nav, store: store)))
        sidebar.minimumThickness = 190
        sidebar.maximumThickness = 240
        sidebar.canCollapse = true
        sidebar.isCollapsed = nav.device == nil
        sidebarItem = sidebar

        let content = NSSplitViewItem(viewController:
            host(SettingsContentRoot(store: store, nav: nav, actions: actions).environment(\.playHaptic, actions.playHaptic)))
        content.minimumThickness = 560

        let inspector = NSSplitViewItem(inspectorWithViewController:
            host(ControlInspector(store: store, nav: nav).environment(\.playHaptic, actions.playHaptic)))
        inspector.minimumThickness = 300
        inspector.maximumThickness = 380
        inspector.isCollapsed = !(nav.device != nil && nav.page == .buttons)
        inspectorItem = inspector

        let split = NSSplitViewController()
        split.addSplitViewItem(sidebar)
        split.addSplitViewItem(content)
        split.addSplitViewItem(inspector)

        let w = NSWindow(contentViewController: split)
        w.title = "Perch"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 1280, height: 800))
        w.minSize = NSSize(width: 1100, height: 640)
        w.center()

        // A standard toolbar gives the window the macOS 26 glass title area, the sidebar and
        // inspector toggles, and the scroll edge effect where content passes beneath it.
        let toolbar = NSToolbar(identifier: "TrackballRemapper.settings")
        let delegate = SettingsToolbarDelegate(store: store, goHome: { [weak self] in self?.nav.goHome() })
        toolbarDelegate = delegate
        toolbar.delegate = delegate
        toolbar.displayMode = .iconOnly
        w.toolbar = toolbar
        w.toolbarStyle = .unified

        // Everything about the window follows where you are.
        Publishers.CombineLatest3(nav.$device, nav.$page, nav.$showingGeneral)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak w] device, page, general in
                guard let self, let w else { return }
                self.apply(device: device, page: page, general: general, store: store, window: w)
            }
            .store(in: &cancellables)
        // The toolbar's items exist only once the window is up; settle them then too.
        DispatchQueue.main.async { [weak self, weak w] in
            guard let self, let w else { return }
            self.apply(device: self.nav.device, page: self.nav.page, general: self.nav.showingGeneral, store: store, window: w)
        }
        return w
    }

    private func apply(device: DeviceKind?, page: SettingsPage, general: Bool, store: SettingsStore, window w: NSWindow) {
        let inWorkspace = device != nil && !general

        // Opening a different device points the Buttons page at it, in every app. A keyboard with a trackball also has the
        // ball's pages: they are for the ball's mouse kind, so moving between the two halves changes the device but keeps the app.
        if let device {
            let target = LinkedDevices.target(of: page, in: device)
            if device != lastDevice { store.scope = BindingScope(device: target) }
            else if store.scope.device != target, LinkedDevices.trackball(of: device) != nil { store.scope.device = target }
        }
        lastDevice = device

        sidebarItem?.animator().isCollapsed = !inWorkspace
        // The inspector edits one control, so it only belongs on the Buttons page of a device.
        inspectorItem?.animator().isCollapsed = !(inWorkspace && page == .buttons)

        toolbarDelegate?.update(inWorkspace: inWorkspace, onHome: device == nil && !general, buttons: inWorkspace && page == .buttons,
                                scoped: inWorkspace && (page == .buttons || page == .trackpad), in: w.toolbar)

        if general { w.subtitle = nav.showingKeyTester ? "Key Tester" : nav.showingTypingTest ? "Typing Test" : nav.showingAutomation ? "Automation" : nav.presentingPage.map(\.title) ?? (nav.showingKeystrokes ? "Keystrokes" : nav.showingWheel ? "Wheel & Scrolling" : (nav.showingPointer ? "Pointer Speed" : (nav.showingEffects ? "Effects" : (nav.showingMacros ? "Macros" : (nav.showingBackup ? "Backup & Sync" : "Perch Settings"))))) }
        else if let device {
            let ball = LinkedDevices.isTrackballPage(page, in: device) ? " · \(LinkedDevices.trackballHeading)" : ""
            w.subtitle = "\(device.title)\(ball) · \(page.title)"
        }
        else { w.subtitle = "Home" }
    }
}

/// The standard items (sidebar toggle, the separators that line the toolbar up with the split
/// view's dividers, the inspector toggle), a Home button, and the app picker the Buttons page uses.
/// macOS 26 draws every toolbar item as Liquid Glass.
private final class SettingsToolbarDelegate: NSObject, NSToolbarDelegate {
    private static let scope = NSToolbarItem.Identifier("perch.scope")
    private static let home = NSToolbarItem.Identifier("perch.home")
    private let store: SettingsStore
    private let goHome: () -> Void
    private var scopeItem: NSToolbarItem?
    private var homeItem: NSToolbarItem?

    private let identifiers: [NSToolbarItem.Identifier] = [
        .toggleSidebar, .sidebarTrackingSeparator, SettingsToolbarDelegate.home, SettingsToolbarDelegate.scope,
        .flexibleSpace, .inspectorTrackingSeparator, .toggleInspector,
    ]

    init(store: SettingsStore, goHome: @escaping () -> Void) { self.store = store; self.goHome = goHome }

    /// On Home there is no sidebar or inspector to toggle, and nowhere to go home to. The inspector
    /// belongs to the Buttons page only; the app picker is also on the Trackpad page.
    func update(inWorkspace: Bool, onHome: Bool, buttons: Bool, scoped: Bool, in toolbar: NSToolbar?) {
        scopeItem?.isHidden = !scoped
        homeItem?.isHidden = onHome
        for item in toolbar?.items ?? [] {
            if item.itemIdentifier == .toggleSidebar { item.isHidden = !inWorkspace }
            if item.itemIdentifier == .toggleInspector { item.isHidden = !buttons }
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { identifiers }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case Self.scope:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.view = NSHostingView(rootView: ScopeMenus(store: store).interfaceFontRoot())
            item.label = "App"
            item.visibilityPriority = .high
            scopeItem = item
            return item
        case Self.home:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.image = NSImage(systemSymbolName: "house", accessibilityDescription: "Home")
            item.label = "Home"
            item.toolTip = "Back to all your devices"
            item.isBordered = true
            item.target = self
            item.action = #selector(homeClicked)
            item.visibilityPriority = .high
            homeItem = item
            return item
        default:
            return nil   // the rest are created by AppKit
        }
    }

    @objc private func homeClicked() { goHome() }
}
