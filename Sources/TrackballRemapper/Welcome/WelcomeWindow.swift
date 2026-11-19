import AppKit
import Combine
import IOKit.hid
import RemapperCore
import SwiftUI

/// The first-run window, and the place to fix permissions later (Task 15b: Material). It is a window of its own, not the settings shell: the app's icon,
/// a welcome, the permissions Perch needs as a segmented list (each with its state in words and the button that asks for it), Start at login, and the one
/// filled action. It updates itself as each permission is granted in System Settings, as before. What each button asks macOS for did not change.
final class WelcomeWindowController {
    static let shownKey = "welcomeShown"

    private var window: NSWindow?

    /// First launch, or a required permission is missing.
    static var shouldShowAtLaunch: Bool {
        !UserDefaults.standard.bool(forKey: shownKey) || !Permissions.accessibility
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: WelcomeLive(onDone: { [weak self] in self?.close() }).perchWindowRoot())
            host.sizingOptions = []
            let w = NSWindow(contentViewController: host)
            w.title = "Welcome to Perch"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 540, height: 760))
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

/// What the Welcome window shows, as plain values: read from macOS every second in the app, made up in the pictures and the check.
struct WelcomeModel: Equatable {
    var accessibility: Bool
    var inputMonitoring: Bool
    var screenRecording: Bool
    var login: LaunchAtLogin.State
    /// Logi Options+ is running (it fights with Perch over Logitech buttons).
    var logiRunning: Bool
}

/// What the Welcome window's buttons do. In the app they ask macOS; in the pictures and the check they only write a line down.
@MainActor
struct WelcomeActions {
    var allow: (Permissions.Pane) -> Void
    /// Turns Start at login on or off: nil, or the words of what went wrong.
    var setLogin: (Bool) -> String?
    var done: () -> Void

    static var recording: WelcomeActions {
        WelcomeActions(allow: { AutomationPictures.record("welcome.allow \($0)") }, setLogin: { AutomationPictures.record("welcome.login \($0)"); return nil },
                       done: { AutomationPictures.record("welcome.done") })
    }
}

/// The window on the live permissions, read again every second.
private struct WelcomeLive: View {
    let onDone: () -> Void
    @State private var model = WelcomeLive.read()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        WelcomeView(model: model, actions: WelcomeActions(allow: { pane in
            switch pane {
            case .accessibility: Permissions.requestAccessibility()
            case .inputMonitoring: Permissions.requestInputMonitoring()
            case .screenRecording: Permissions.requestScreenRecording()
            }
            Permissions.openSettings(pane)
        }, setLogin: { LaunchAtLogin.set($0) }, done: onDone))
        .onReceive(tick) { _ in model = Self.read() }
    }

    static func read() -> WelcomeModel {
        WelcomeModel(accessibility: Permissions.accessibility, inputMonitoring: Permissions.inputMonitoring == kIOHIDAccessTypeGranted,
                     screenRecording: Permissions.screenRecording, login: LaunchAtLogin.state, logiRunning: LogitechService.optionsPlusRunning())
    }
}

/// The window itself, drawn from the model.
struct WelcomeView: View {
    let model: WelcomeModel
    let actions: WelcomeActions
    @State private var login: LaunchAtLogin.State
    @State private var loginError: String?
    @PerchTypeface private var interfaceFont

    init(model: WelcomeModel, actions: WelcomeActions) {
        self.model = model; self.actions = actions
        _login = State(initialValue: model.login)
    }

    private var required: Bool { model.accessibility }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 72, height: 72)
                        .accessibilityHidden(true)
                    Text("Welcome to Perch").font(interfaceFont.materialFont(.headlineMedium, emphasised: true)).foregroundStyle(.material(.onSurface))
                        .accessibilityAddTraits(.isHeader)
                    Text("Your mice, trackballs and presenters, set up your way. Perch runs from the menu bar and replaces the vendors' own apps.")
                        .font(interfaceFont.materialFont(.bodyLarge)).foregroundStyle(.material(.onSurfaceVariant)).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420)
                }
                .padding(.top, 24)

                MaterialListSection(title: nil) {
                    PermissionItem(name: "Accessibility", detail: "Lets Perch change what a button does and hold the pointer still. Needed.", granted: model.accessibility,
                                   actionTitle: "Allow…") { actions.allow(.accessibility) }
                    PermissionItem(name: "Input Monitoring", detail: "Lets Perch hear ELECOM buttons. Logitech devices don't need it.", granted: model.inputMonitoring,
                                   actionTitle: "Allow…") { actions.allow(.inputMonitoring) }
                    PermissionItem(name: "Screen Recording", detail: "Only for the magnifier, which has to see the screen.", granted: model.screenRecording,
                                   actionTitle: "Allow…", optional: true) { actions.allow(.screenRecording) }
                    MaterialSwitchItem("Start at login", supporting: loginError ?? (login == .needsApproval
                                        ? "Approve Perch under System Settings > General > Login Items."
                                        : "So your buttons work as soon as you sit down."),
                                       isOn: Binding(get: { login == .on || login == .needsApproval }, set: { on in
                                           loginError = actions.setLogin(on)
                                           login = on ? .on : .off
                                       }))
                }

                if model.logiRunning {
                    PageNoticeCard(text: "Logi Options+ is running. Quit it so Perch can run your Logitech devices.")
                }

                VStack(spacing: 10) {
                    // ONE button whose words follow whether Accessibility is allowed, so keyboard focus stays on it as that changes.
                    MaterialButton(title: required ? "Start Using Perch" : "Continue Without Accessibility", style: .filled, size: .medium) { actions.done() }
                        .keyboardShortcut(.defaultAction)
                        .fixedSize()
                    if !required {
                        Text("Without Accessibility, Perch cannot remap anything.")
                            .font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(.material(.onSurfaceVariant))
                    }
                }
                .padding(.bottom, 22)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
        .background(.material(AutomationPagesMetrics.welcomeWindow))
        .onChange(of: model.login) { _, new in login = new }
    }
}
