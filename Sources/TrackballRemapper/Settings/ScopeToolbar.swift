import AppKit
import Combine
import RemapperCore
import SwiftUI

/// Choose which mouse and which app the buttons are for. Everything is inherited from the more
/// general choice, so a mouse or an app only stores what it does differently.
///
/// It lives in the device's top app bar (`DeviceTopBar`), on the Buttons and Gestures pages: the place, in the Material shell, for a control that
/// changes what the whole page shows (it was in the window's toolbar before the shell replaced the toolbar). The menu itself stays native, because
/// it has a submenu (Add App) and a file panel, which the Material menu does not do.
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

    private var appMenu: some View {
        Menu {
            Button { store.scope.app = nil } label: {
                Label("All Apps", systemImage: store.scope.app == nil ? "checkmark" : "")
            }
            if !store.profiledApps.isEmpty { Divider() }
            ForEach(store.profiledApps, id: \.id) { app in
                Button { store.scope.app = app.id } label: {
                    Label(app.name, systemImage: store.scope.app == app.id ? "checkmark" : "")
                }
            }
            Divider()
            Menu("Add App") {
                ForEach(runningApps, id: \.id) { app in
                    Button(app.name) { store.addApp(id: app.id, name: app.name) }
                }
                Divider()
                Button("Choose from Disk…") { chooseApp() }
            }
            if let id = store.scope.app {
                Divider()
                Button("Remove \(store.appName(id)) Profile", role: .destructive) { store.removeAppProfileWithUndo(id) }
            }
        } label: {
            HStack(spacing: 5) { Image(systemName: "app.dashed"); Text(store.scope.app.map(store.appName) ?? "All Apps") }
        }
        .menuStyle(.button)
        .help("Whether these buttons apply everywhere or only in one app")
        .accessibilityLabel("App")
        .searchAnchor("device.app-profiles")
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
