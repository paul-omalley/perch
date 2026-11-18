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
/// with the Buttons page. The house in the toolbar always leads to Home; every page has one back button, and Command-[ is Back.
final class SettingsWindowController {
    private var window: NSWindow?
    private var sidebarItem: NSSplitViewItem?
    private var inspectorItem: NSSplitViewItem?
    private var cancellables: Set<AnyCancellable> = []
    private lazy var nav: SettingsNavigation = {
        let n = SettingsNavigation()
        SettingsNavigation.current = n
        return n
    }()
    private var toolbarDelegate: SettingsToolbarDelegate?
    private var lastDevice: DeviceKind?
    private var lastWidth: CGFloat = 0
    private var lastPlace = ""
    /// Below this width the Buttons page gives up its inspector (open it again from the toolbar and the window grows to fit).
    private static let inspectorNarrow: CGFloat = 930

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
        // Every pane gets the Material theme at its root. Only the page pane fills itself with the surface colour: macOS draws the
        // sidebar and the inspector as floating glass, which stays until the shell is rebuilt.
        func host<V: View>(_ view: V, fillsSurface: Bool) -> NSHostingController<some View> {
            let h = NSHostingController(rootView: view.perchWindowRoot(fillsSurface: fillsSurface))
            h.sizingOptions = []          // the window sets the size, not the SwiftUI content
            return h
        }

        let sidebar = NSSplitViewItem(sidebarWithViewController: host(SidebarView(nav: nav, store: store), fillsSurface: false))
        sidebar.minimumThickness = 190
        sidebar.maximumThickness = 240
        sidebar.canCollapse = true
        sidebar.isCollapsed = nav.device == nil
        sidebarItem = sidebar

        let content = NSSplitViewItem(viewController:
            host(SettingsContentRoot(store: store, nav: nav, actions: actions).environment(\.playHaptic, actions.playHaptic), fillsSurface: true))
        content.minimumThickness = 400

        let inspector = NSSplitViewItem(inspectorWithViewController:
            host(ControlInspector(store: store, nav: nav).environment(\.playHaptic, actions.playHaptic), fillsSurface: false))
        inspector.minimumThickness = 260
        inspector.maximumThickness = 380
        inspector.isCollapsed = !(nav.device != nil && nav.page == .buttons)
        inspectorItem = inspector

        let split = NSSplitViewController()
        split.addSplitViewItem(sidebar)
        split.addSplitViewItem(content)
        split.addSplitViewItem(inspector)
        // In a narrow window the sidebar and the inspector float over the page instead of squeezing it.
        split.minimumThicknessForInlineSidebars = 720

        let w = NSWindow(contentViewController: split)
        w.title = "Perch"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 1280, height: 800))
        w.minSize = NSSize(width: 640, height: 520)
        w.center()

        // A standard toolbar gives the window the macOS 26 glass title area, the sidebar and
        // inspector toggles, and the scroll edge effect where content passes beneath it.
        let toolbar = NSToolbar(identifier: "TrackballRemapper.settings")
        let delegate = SettingsToolbarDelegate(store: store, goHome: { [weak self] in self?.nav.goLanding() }, search: { [weak self] in MainActor.assumeIsolated { self?.nav.togglePalette() } })
        toolbarDelegate = delegate
        toolbar.delegate = delegate
        toolbar.displayMode = .iconOnly
        w.toolbar = toolbar
        w.toolbarStyle = .unified

        lastWidth = w.frame.width
        // Shrinking the window below the width the three panes need folds the inspector away, rather than squeezing the page.
        NotificationCenter.default.publisher(for: NSWindow.didResizeNotification, object: w)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak w] _ in
                guard let self, let w else { return }
                let width = w.frame.width
                defer { self.lastWidth = width }
                if width < self.lastWidth, width < Self.inspectorNarrow, self.inspectorItem?.isCollapsed == false { self.inspectorItem?.animator().isCollapsed = true }
            }
            .store(in: &cancellables)
        // Everything about the window follows where you are: any change of screen, device or page. (Sent before the change lands, so look again after it.)
        nav.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak w] _ in
                guard let self, let w else { return }
                // Only a change of place counts: choosing a control on the Buttons page must not reopen an inspector that was closed.
                let place = "\(self.nav.screen)|\(self.nav.page.rawValue)"
                guard place != self.lastPlace else { return }
                self.lastPlace = place
                self.apply(device: self.nav.device, page: self.nav.page, general: self.nav.showingGeneral, store: store, window: w)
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
        inspectorItem?.animator().isCollapsed = !(inWorkspace && page == .buttons) || w.frame.width < Self.inspectorNarrow

        toolbarDelegate?.update(inWorkspace: inWorkspace, onHome: nav.isRootHome, buttons: inWorkspace && page == .buttons,
                                scoped: inWorkspace && (page == .buttons || page == .trackpad), in: w.toolbar)

        if general { w.subtitle = nav.showingGallery ? "Components gallery" : nav.showingKeyTester ? "Key Tester" : nav.showingTypingTest ? "Typing Test" : nav.showingAutomation ? "Automation" : nav.presentingPage.map(\.title) ?? (nav.showingKeystrokes ? "Keystrokes" : nav.showingWheel ? "Wheel & Scrolling" : (nav.showingPointer ? "Pointer Speed" : (nav.showingEffects ? "Effects" : (nav.showingMacros ? "Macros" : (nav.showingBackup ? "Backup & Sync" : "Perch Settings"))))) }
        else if let device {
            let ball = LinkedDevices.isTrackballPage(page, in: device) ? " · \(LinkedDevices.trackballHeading)" : ""
            w.subtitle = "\(device.title)\(ball) · \(page.title)"
        }
        else { w.subtitle = nav.hub?.title ?? "Home" }
    }
}

/// The standard items (sidebar toggle, the separators that line the toolbar up with the split
/// view's dividers, the inspector toggle), the one house button (go to Home), and the app picker the Buttons page uses.
/// macOS 26 draws every toolbar item as Liquid Glass.
private final class SettingsToolbarDelegate: NSObject, NSToolbarDelegate {
    private static let scope = NSToolbarItem.Identifier("perch.scope")
    private static let home = NSToolbarItem.Identifier("perch.home")
    private static let search = NSToolbarItem.Identifier("perch.search")
    private let store: SettingsStore
    private let goHome: () -> Void
    private let search: () -> Void
    private var scopeItem: NSToolbarItem?
    private var homeItem: NSToolbarItem?

    private let identifiers: [NSToolbarItem.Identifier] = [
        .toggleSidebar, .sidebarTrackingSeparator, SettingsToolbarDelegate.home, SettingsToolbarDelegate.scope,
        .flexibleSpace, SettingsToolbarDelegate.search, .inspectorTrackingSeparator, .toggleInspector,
    ]

    init(store: SettingsStore, goHome: @escaping () -> Void, search: @escaping () -> Void) { self.store = store; self.goHome = goHome; self.search = search }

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
            item.view = NSHostingView(rootView: ScopeMenus(store: store).perchWindowRoot(fillsSurface: false))
            item.label = "App"
            item.visibilityPriority = .high
            scopeItem = item
            return item
        case Self.search:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")
            item.label = "Search"
            item.toolTip = "Search settings and actions   \u{2318}K"
            item.isBordered = true
            item.target = self
            item.action = #selector(searchClicked)
            item.visibilityPriority = .high
            return item
        case Self.home:
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            item.image = NSImage(systemSymbolName: "house", accessibilityDescription: "Home")
            item.label = "Home"
            item.toolTip = "Go to Home"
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
    @objc private func searchClicked() { search() }
}

/// The Go menu: Back (Command-[), Home, and the three hubs (Command-Option-1, 2, 3). They act on the settings window's navigation, and are
/// greyed when there is nowhere to go.
@MainActor
final class GoMenuTarget: NSObject, NSMenuItemValidation {
    static let shared = GoMenuTarget()
    private var nav: SettingsNavigation? { SettingsNavigation.current }

    @objc func goBack(_ sender: Any?) { nav?.back() }
    @objc func goHome(_ sender: Any?) { nav?.goLanding() }
    @objc func goHub(_ sender: NSMenuItem) { nav?.openHubByNumber(sender.tag) }
    @objc func search(_ sender: Any?) { nav?.togglePalette() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let nav, NSApp.keyWindow?.title.contains("Perch") == true else { return false }
        switch item.action {
        case #selector(goBack(_:)): return nav.canGoBack
        case #selector(goHome(_:)): return !nav.isRootHome
        default: return true
        }
    }

    /// Adds the Go menu to the main menu.
    static func install(in main: NSMenu) {
        let item = NSMenuItem(); main.addItem(item)
        let menu = NSMenu(title: "Go"); item.submenu = menu
        func add(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags, tag: Int = 0) {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = shared
            i.tag = tag
        }
        add("Search\u{2026}", #selector(search(_:)), "k", [.command])
        menu.addItem(.separator())
        add("Back", #selector(goBack(_:)), "[", [.command])
        add("Home", #selector(goHome(_:)), "h", [.command, .shift])
        menu.addItem(.separator())
        add("Presenting", #selector(goHub(_:)), "1", [.command, .option], tag: 1)
        add("Shared settings", #selector(goHub(_:)), "2", [.command, .option], tag: 2)
        add("Your devices", #selector(goHub(_:)), "3", [.command, .option], tag: 3)
    }
}
