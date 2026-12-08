import AppKit
import Combine
import RemapperCore
import SwiftUI

/// Owns the settings window: one SwiftUI root, the adaptive Material shell (`SettingsShell`), in place of the three native split-view panes it had.
/// The app is a menu-bar agent with no Dock icon, so showing the window also has to activate the app.
///
/// Window chrome, chosen for the shell: the title bar is part of the content (full size content view, a transparent title bar with its title hidden)
/// and there is no toolbar, so the navigation runs to the top of the window and the close, minimise and zoom buttons sit in the room the rail and the
/// drawer leave at their top. The title stays "Perch" (the Window menu, Mission Control and the Go menu's checks use it) and the subtitle still names
/// the place, for VoiceOver's window title. Full screen works as before (the title bar slides away; the navigation keeps its top room). The window
/// opens centred at 1280 by 800 and is not restored between launches, as before; its least size is 640 by 520.
///
/// It opens on Home. The navigation's Home always leads there; every page has one back button, and Command-[ is Back.
final class SettingsWindowController {
    private var window: NSWindow?
    private var cancellables: Set<AnyCancellable> = []
    private lazy var nav: SettingsNavigation = {
        let n = SettingsNavigation()
        SettingsNavigation.current = n
        return n
    }()
    private var lastDevice: DeviceKind?
    private var lastPlace = ""
    private var closeObserver: NSObjectProtocol?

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
        let host = NSHostingController(rootView: SettingsShell(store: store, nav: nav, actions: actions).perchWindowRoot())
        host.sizingOptions = []          // the window sets the size, not the SwiftUI content

        let w = NSWindow(contentViewController: host)
        w.title = "Perch"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.setContentSize(NSSize(width: 1280, height: 800))
        w.minSize = NSSize(width: ShellLayout.minimumWindowWidth, height: 520)
        w.center()

        // Closing the window may not send the page's onDisappear, so the Teleprompter page lets go of the service's callbacks here too (a
        // hot key during a talk then costs nothing on the page). Opening the window again starts from Home, and coming back to the
        // page attaches it again (its onAppear).
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { TeleprompterPageState.shared.detach() }
        }

        // Everything about the window follows where you are: any change of screen, device or page. (Sent before the change lands, so look again after it.)
        nav.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak w] _ in
                guard let self, let w else { return }
                // Only a change of place counts: choosing a control on the Buttons page is not one.
                let place = "\(self.nav.screen)|\(self.nav.page.rawValue)"
                guard place != self.lastPlace else { return }
                self.lastPlace = place
                self.apply(store: store, window: w)
            }
            .store(in: &cancellables)
        DispatchQueue.main.async { [weak self, weak w] in
            guard let self, let w else { return }
            self.apply(store: store, window: w)
        }
        return w
    }

    private func apply(store: SettingsStore, window w: NSWindow) {
        let device = nav.device, page = nav.page
        // Opening a different device points the Buttons page at it, in every app. A keyboard with a trackball also has the
        // ball's pages: they are for the ball's mouse kind, so moving between the two halves changes the device but keeps the app.
        if let device {
            let target = LinkedDevices.target(of: page, in: device)
            if device != lastDevice { store.scope = BindingScope(device: target) }
            else if store.scope.device != target, LinkedDevices.trackball(of: device) != nil { store.scope.device = target }
        }
        lastDevice = device

        if nav.showingGeneral { w.subtitle = nav.screen.title }
        else if let device {
            let ball = LinkedDevices.isTrackballPage(page, in: device) ? " \u{00B7} \(LinkedDevices.trackballHeading)" : ""
            w.subtitle = "\(device.title)\(ball) \u{00B7} \(page.title)"
        }
        else { w.subtitle = nav.hub?.title ?? "Home" }
    }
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
