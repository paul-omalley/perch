import AppKit

/// Perch is a menu bar app, so it normally has no Dock icon. While one of its windows is open (settings, the welcome window) it
/// shows one, so the icon is seen and the window behaves like any other Mac window; when the last one closes the icon goes again.
/// A person can switch this off. A real main menu goes with it, because macOS routes Copy and Paste through the Edit menu.
@MainActor
enum DockPresence {
    private static let key = "dockWhileOpen"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key); refresh() }
    }

    private static var observers: [NSObjectProtocol] = []

    static func start() {
        guard observers.isEmpty else { return }
        installMainMenu()
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                // A closing window is still visible while it announces it, so look again once it has gone.
                DispatchQueue.main.async { MainActor.assumeIsolated { refresh() } }
            })
        }
    }

    /// An ordinary window of ours: titled, not a panel (open and save panels are panels), and showing or sitting in the Dock.
    private static var hasOpenWindow: Bool {
        NSApp.windows.contains { $0.styleMask.contains(.titled) && !($0 is NSPanel) && ($0.isVisible || $0.isMiniaturized) }
    }

    static func refresh() {
        let wanted: NSApplication.ActivationPolicy = (enabled && hasOpenWindow) ? .regular : .accessory
        guard NSApp.activationPolicy() != wanted else { return }
        NSApp.setActivationPolicy(wanted)
        if wanted == .regular { NSApp.activate(ignoringOtherApps: true) }
    }

    // MARK: Main menu

    private static func installMainMenu() {
        let main = NSMenu()
        func add(_ title: String, _ items: (NSMenu) -> Void) {
            let item = NSMenuItem(); main.addItem(item)
            let menu = NSMenu(title: title); item.submenu = menu; items(menu)
        }
        add("Perch") { m in
            m.addItem(withTitle: "About Perch", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
            m.addItem(.separator())
            m.addItem(withTitle: "Hide Perch", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            let others = m.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            others.keyEquivalentModifierMask = [.command, .option]
            m.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
            m.addItem(.separator())
            m.addItem(withTitle: "Quit Perch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        }
        add("Edit") { m in
            m.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            let redo = m.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z"); redo.keyEquivalentModifierMask = [.command, .shift]
            m.addItem(.separator())
            m.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            m.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            m.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            m.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        }
        GoMenuTarget.install(in: main)
        add("Window") { m in
            m.addItem(withTitle: "Minimise", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            m.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            NSApp.windowsMenu = m
        }
        NSApp.mainMenu = main
    }
}
