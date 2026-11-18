import AppKit
import Combine
import RemapperCore
import SwiftUI

/// Choose which mouse and which app the buttons are for. Everything is inherited from the more
/// general choice, so a mouse or an app only stores what it does differently.
///
/// It lives in the device's top app bar (`DeviceTopBar`), on the Buttons and Gestures pages: the place, in the Material shell, for a control that
/// changes what the whole page shows (it was in the window's toolbar before the shell replaced the toolbar). The button is Material; the menu it opens
/// is AppKit's, because it has a submenu (Add App) and a file panel, which the Material menu does not do.
struct ScopeMenus: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        appMenu
            .fixedSize()
    }

    private var deviceMenu: some View {
        Menu {
            ForEach(store.offeredDevices, id: \.self) { kind in
                Button { store.scope.device = kind } label: {
                    Label(store.connectedDevices.contains(kind) ? kind.title : "\(kind.title) (not connected)",
                          systemImage: store.scope.device == kind ? "checkmark" : kind.symbol)
                }
            }
        } label: {
            let kind = store.scope.device ?? .istPro
            // An HStack, not a Label: a toolbar strips a Label down to its icon.
            HStack(spacing: 5) { Image(systemName: kind.symbol); Text(kind.title) }
        }
        .menuStyle(.button)
        .help("Which mouse these buttons are for")
        .accessibilityLabel("Mouse")
    }

    @State private var appButton = MaterialViewBox()

    /// The app picker: a tonal Material button named "App" whose value is the app chosen (VoiceOver and the Tab walk read both; the native SwiftUI Menu
    /// exposed no name to its AppKit pop-up, Task 13 fix), which opens the same choices as an AppKit menu, so the Add App submenu and the file panel stay.
    private var appMenu: some View {
        let current = store.scope.app.map(store.appName) ?? "All Apps"
        return Button { popUpAppMenu() } label: {
            HStack(spacing: 6) {
                MaterialButtonLabel(title: current, systemImage: "app.dashed", size: .small)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).padding(.trailing, 6).accessibilityHidden(true)
            }
        }
        .buttonStyle(MaterialButtonChrome(style: .tonal, size: .small, shape: .round, destructive: false, selected: nil))
        .materialKeyboardActivation(action: popUpAppMenu)
        .materialAccessibility(.button(label: "App"))
        .accessibilityValue(current)
        .background(MaterialViewReader(box: appButton).allowsHitTesting(false))
        .help("Whether these buttons apply everywhere or only in one app")
        .searchAnchor("device.app-profiles")
    }

    private func popUpAppMenu() {
        let menu = NSMenu()
        func item(_ title: String, checked: Bool = false, _ action: @escaping () -> Void) -> NSMenuItem {
            let it = ClosureMenuItem(title: title, action: action)
            it.state = checked ? .on : .off
            return it
        }
        menu.addItem(item("All Apps", checked: store.scope.app == nil) { store.scope.app = nil })
        if !store.profiledApps.isEmpty { menu.addItem(.separator()) }
        for app in store.profiledApps { menu.addItem(item(app.name, checked: store.scope.app == app.id) { store.scope.app = app.id }) }
        menu.addItem(.separator())
        let add = NSMenuItem(title: "Add App", action: nil, keyEquivalent: "")
        let sub = NSMenu(title: "Add App")
        for app in runningApps { sub.addItem(item(app.name) { store.addApp(id: app.id, name: app.name) }) }
        sub.addItem(.separator())
        sub.addItem(item("Choose from Disk…") { chooseApp() })
        add.submenu = sub
        menu.addItem(add)
        if let id = store.scope.app {
            menu.addItem(.separator())
            menu.addItem(item("Remove \(store.appName(id)) Profile") { store.removeAppProfileWithUndo(id) })
        }
        guard let view = appButton.view else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
    }

    private var runningApps: [(id: String, name: String)] {
        let known = Set(store.profiledApps.map(\.id))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { app -> (id: String, name: String)? in
                guard let id = app.bundleIdentifier, !known.contains(id) else { return nil }
                return (id, app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url),
              let id = bundle.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        store.addApp(id: id, name: name)
    }
}

/// An AppKit menu item that runs a closure (for the app picker's menu).
private final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}
