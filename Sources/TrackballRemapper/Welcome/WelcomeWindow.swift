import AppKit
import Combine
import IOKit.hid
import RemapperCore
import SwiftUI

/// The first-run window, and the place to fix permissions later. It floats a few Liquid Glass
/// cards over a soft backdrop and updates itself as each permission is granted in System Settings.
final class WelcomeWindowController {
    static let shownKey = "welcomeShown"

    private var window: NSWindow?

    /// First launch, or a required permission is missing.
    static var shouldShowAtLaunch: Bool {
        !UserDefaults.standard.bool(forKey: shownKey) || !Permissions.accessibility
    }

    func show() {
        if window == nil {
            // It draws its own backdrop, so it does not fill the surface.
            let host = NSHostingController(rootView: WelcomeView(onDone: { [weak self] in self?.close() }).perchWindowRoot(fillsSurface: false))
            host.sizingOptions = []
            let w = NSWindow(contentViewController: host)
            w.title = "Welcome to Perch"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 540, height: 660))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        UserDefaults.standard.set(true, forKey: Self.shownKey)
        window?.close()
    }
}

private struct WelcomeView: View {
    let onDone: () -> Void

    @State private var accessibility = Permissions.accessibility
    @State private var inputMonitoring = Permissions.inputMonitoring == kIOHIDAccessTypeGranted
    @State private var screenRecording = Permissions.screenRecording
    @State private var loginState = LaunchAtLogin.state
    @State private var loginError: String?
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var required: Bool { accessibility }

    var body: some View {
        ZStack {
            Backdrop()

            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 92, height: 92)
                        .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                    Text("Welcome to Perch").perchFont(.largeTitle, .bold)
                    Text("Your mice, trackballs and presenters, set up your way. Perch runs from the menu bar and replaces the vendors' own apps.")
                        .perchFont(.body).foregroundStyle(.perchSecondary).multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                }
                .padding(.top, 34)

                GlassEffectContainer(spacing: 14) {
                    VStack(spacing: 12) {
                        PermissionCard(symbol: "accessibility", title: "Accessibility",
                                       detail: "Lets Perch change what a button does and hold the pointer still. Needed.",
                                       granted: accessibility) { Permissions.requestAccessibility(); Permissions.openSettings(.accessibility) }
                        PermissionCard(symbol: "keyboard", title: "Input Monitoring",
                                       detail: "Lets Perch hear ELECOM buttons. Logitech devices don't need it.",
                                       granted: inputMonitoring) { Permissions.requestInputMonitoring(); Permissions.openSettings(.inputMonitoring) }
                        PermissionCard(symbol: "rectangle.on.rectangle", title: "Screen Recording",
                                       detail: "Only for the magnifier, which has to see the screen. Optional.",
                                       granted: screenRecording, optional: true) { Permissions.requestScreenRecording(); Permissions.openSettings(.screenRecording) }
                        LoginCard(state: loginState, error: loginError) { on in
                            loginError = LaunchAtLogin.set(on)
                            loginState = LaunchAtLogin.state
                        }
                    }
                }
                .padding(.horizontal, 28)

                Spacer(minLength: 0)

                VStack(spacing: 10) {
                    if LogitechOptionsNote.isRunning {
                        Label("Logi Options+ is running. Quit it so Perch can run your Logitech devices.", systemImage: "exclamationmark.triangle.fill")
                            .perchFont(.callout).foregroundStyle(.orange)
                    }
                    Button(action: onDone) {
                        Text(required ? "Start Using Perch" : "Continue Without Accessibility")
                            .frame(maxWidth: 260)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Color.material(PerchRoles.accent).mix(with: .black, by: 0.3))   // keeps the white label legible
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    if !required {
                        Text("Without Accessibility, Perch cannot remap anything.")
                            .perchFont(.caption).foregroundStyle(.perchSecondary)
                    }
                }
                .padding(.bottom, 26)
            }
        }
        .onReceive(tick) { _ in
            accessibility = Permissions.accessibility
            inputMonitoring = Permissions.inputMonitoring == kIOHIDAccessTypeGranted
            screenRecording = Permissions.screenRecording
            loginState = LaunchAtLogin.state
        }
    }
}

/// A soft wash of the accent colour for the glass to bend.
private struct Backdrop: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            RadialGradient(colors: [Color.material(PerchRoles.accent).opacity(0.30), .clear],
                           center: UnitPoint(x: 0.5, y: 0.0), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Color.material(PerchRoles.accent).opacity(0.14), .clear],
                           center: UnitPoint(x: 1.0, y: 1.0), startRadius: 0, endRadius: 460)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct PermissionCard: View {
    let symbol: String
    let title: String
    let detail: String
    let granted: Bool
    var optional = false
    let action: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .perchFont(.title2).frame(width: 34)
                .foregroundStyle(granted ? Color.green : Color.material(PerchRoles.accent))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).perchFont(.headline)
                    if optional { Text("Optional").perchFont(.caption2, .medium).foregroundStyle(.perchSecondary)
                        .padding(.horizontal, 6).padding(.vertical, 1).background(.quaternary, in: Capsule()) }
                }
                Text(detail).perchFont(.callout).foregroundStyle(.perchSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if granted {
                Image(systemName: "checkmark.circle.fill").perchFont(.title2).foregroundStyle(.green)
                    .accessibilityLabel("Granted")
            } else {
                Button("Allow…", action: action).buttonStyle(.glass)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .accessibilityValue(granted ? "Granted" : "Not granted")
    }
}

private struct LoginCard: View {
    let state: LaunchAtLogin.State
    let error: String?
    let set: (Bool) -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "power").perchFont(.title2).frame(width: 34).foregroundStyle(Color.material(PerchRoles.accent))
            VStack(alignment: .leading, spacing: 2) {
                Text("Start at login").perchFont(.headline)
                Text(error ?? (state == .needsApproval
                               ? "Approve Perch under System Settings > General > Login Items."
                               : "So your buttons work as soon as you sit down."))
                    .perchFont(.callout).foregroundStyle(error == nil ? Color.perchSecondary : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("Start at login", isOn: Binding(get: { state == .on || state == .needsApproval }, set: set))
                .labelsHidden().toggleStyle(.switch)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

/// Is Logi Options+ running? (It fights with Perch over Logitech buttons.)
private enum LogitechOptionsNote {
    static var isRunning: Bool { LogitechService.optionsPlusRunning() }
}
