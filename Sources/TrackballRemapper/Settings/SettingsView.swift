import AppKit
import Combine
import IOKit.hid
import RemapperCore
import SwiftUI

/// What the settings window can ask the rest of the app to do.
struct SettingsActions {
    var preview: (EffectKind) -> Void
    var playHaptic: (Int) -> Void
    /// Send the IST Pro its resolution stages again.
    var sendResolution: () -> Void
    /// Write buttons, report rate and resolution to a gaming mouse's own memory. Returns what happened.
    var saveOnboard: (DeviceKind, OnboardSave) async -> LogitechService.OnboardOutcome
    var testSlowPointer: () -> Void
    var openConfigFile: () -> Void
    var revealConfigFile: () -> Void
    var resetToDefaults: () -> Void
}

/// The pages inside one device's workspace. Everything on them is for that device.
typealias SettingsPage = DevicePage

extension DevicePage {
    /// The groups of pages a device has: a mouse's settings, buttons and effects; a keyboard's keys; and, for a keyboard
    /// with a trackball, the ball's mouse pages after them.
    static func sections(for kind: DeviceKind) -> [WorkspaceSection] {
        // Lighting and settings only if the keyboard's definition has menus Perch can show.
        let hasMenus = kind.isKeyboard && (kind.traits.flatMap { KeyboardDefinitions.load(vendorID: $0.vendorID, productID: $0.productID) }.map { !$0.menus.isEmpty } ?? false)
        return LinkedDevices.sections(for: kind, keyboardHasMenus: hasMenus)
    }

    var title: String {
        switch self {
        case .settings: return "Settings"
        case .buttons: return "Buttons"
        case .effects: return "Effects"
        case .keys: return "Keys"
        case .macros: return "Macros"
        case .menus: return "Lighting"
        case .history, .trackballHistory: return "History"
        case .trackpad: return "Gestures"
        case .health, .trackballHealth: return "Health"
        case .firmware: return "Firmware"
        }
    }

    var symbol: String {
        switch self {
        case .settings: return "slider.horizontal.3"
        case .buttons: return "computermouse"
        case .effects: return "sparkles"
        case .keys: return "keyboard"
        case .macros: return "record.circle"
        case .menus: return "lightbulb"
        case .history, .trackballHistory: return "clock.arrow.circlepath"
        case .trackpad: return "hand.tap"
        case .health, .trackballHealth: return "waveform.path.ecg"
        case .firmware: return "cpu"
        }
    }
}

/// Where the window is, shared by the sidebar, the content pane and the inspector (three separate
/// native panes). The window opens on Home, a gallery of your devices with nothing else. Choosing
/// one opens its workspace; Home always brings you back.
final class SettingsNavigation: ObservableObject {
    /// Only changed by the screenshot test flags.
    static var initialDevice: DeviceKind?
    static var initialPage: SettingsPage = .settings
    static var initialGeneral = false
    static var initialBackup = false
    static var initialMacros = false

    /// The device whose workspace is open, or nil for Home.
    @Published var device: DeviceKind? = SettingsNavigation.initialDevice
    @Published var page: SettingsPage = SettingsNavigation.initialPage
    /// Perch's own settings (permissions, appearance, startup), opened from Home.
    @Published var showingGeneral = SettingsNavigation.initialGeneral
    /// Backup & Sync, opened from Home. It sits inside the "general" area, so the sidebar stays folded away.
    @Published var showingBackup = SettingsNavigation.initialBackup
    /// Macros, opened from Home. Like Backup & Sync, it belongs to Perch as a whole rather than to one device.
    @Published var showingMacros = SettingsNavigation.initialMacros
    @Published var selected = Trigger(.hidBit, 3)

    var isHome: Bool { device == nil && !showingGeneral }

    func openBackup() {
        showingMacros = false
        showingBackup = true
        showingGeneral = true
    }

    func openMacros() {
        showingBackup = false
        showingMacros = true
        showingGeneral = true
    }

    func open(_ kind: DeviceKind) {
        showingBackup = false
        showingMacros = false
        showingGeneral = false
        page = kind.isKeyboard ? .keys : (kind.isTrackpad ? .trackpad : .settings)
        selected = DeviceLayout.layout(for: kind).controls.first?.trigger ?? Trigger(.hidBit, 0)
        device = kind
    }

    func goHome() {
        device = nil
        showingBackup = false
        showingMacros = false
        showingGeneral = false
    }
}

/// The sidebar of a device's workspace: a way home, the device, and its pages.
struct SidebarView: View {
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject var store: SettingsStore

    var body: some View {
        List(selection: Binding<SettingsPage?>(
            get: { nav.device == nil ? nil : nav.page },
            set: { if let p = $0 { nav.page = p } })) {
            Section {
                Button { nav.goHome() } label: {
                    Label("Home", systemImage: "house")
                }
                .buttonStyle(.plain)
                .accessibilityHint("Back to all your devices")
            }
            if let kind = nav.device {
                Section {
                    SidebarDeviceCard(kind: kind, store: store)
                        .listRowSeparator(.hidden)
                }
                ForEach(Array(SettingsPage.sections(for: kind).enumerated()), id: \.offset) { _, section in
                    Section(section.heading ?? kind.title) {
                        ForEach(section.pages) { p in
                            Label(p.title, systemImage: p.symbol).tag(p)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

/// The device whose workspace is open: its picture, and whether it is connected.
private struct SidebarDeviceCard: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore

    private var status: LogitechDeviceStatus? { store.logitechStatuses.first { $0.kind == kind } }
    private var connected: Bool { store.isConnected(kind) }
    @ObservedObject private var trackpad = TrackpadService.shared
    @ObservedObject private var keyboardService = KeyboardService.shared

    var body: some View {
        VStack(spacing: 6) {
            DevicePicture(kind: kind).frame(height: 96)
            if kind.isTrackpad {
                TrackpadStatusChip(service: trackpad)
            } else {
                HStack(spacing: 5) {
                    Circle().fill(connected ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                    Text(status?.connection ?? (keyboardService.wirelessTransport(for: kind).map { "Connected over \($0). Plug in to change keys." } ?? (connected ? "Connected" : "Not connected")))
                        .perchFont(.caption).foregroundStyle(.secondary)
                    if let pct = status?.batteryPercent {
                        Text("· \(pct)%").perchFont(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// The middle pane: Home, a device's pages, or Perch's own settings.
struct SettingsContentRoot: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    let actions: SettingsActions

    var body: some View {
        Group { content }.toastHost()
    }

    @ViewBuilder private var content: some View {
        if nav.showingMacros {
            MacrosPage(store: store, nav: nav)
        } else if nav.showingBackup {
            BackupSyncPage(store: store, nav: nav)
        } else if nav.showingGeneral {
            GeneralTab(actions: actions, goHome: { nav.goHome() })
        } else if let device = nav.device {
            // On a keyboard with a trackball the mouse pages are for the ball's own mouse kind.
            let kind = LinkedDevices.target(of: nav.page, in: device)
            switch nav.page {
            case .settings: DeviceSettingsPage(kind: kind, store: store, actions: actions)
            case .buttons: ButtonsContent(store: store, nav: nav)
            case .effects: EffectsTab(kind: kind, store: store, actions: actions)
            case .keys: KeyboardKeysPage(kind: kind, store: store)
            case .macros: KeyboardMacrosPage(kind: kind)
            case .menus: KeyboardMenusPage(kind: kind)
            case .history, .trackballHistory: HistoryPage(kind: kind, store: store)
            case .trackpad: TrackpadPage(store: store)
            case .health, .trackballHealth: HealthPage(kind: kind, store: store, nav: nav)
            case .firmware: FirmwarePage(kind: kind, store: store, nav: nav)
            }
        } else {
            HomeView(store: store, nav: nav)
        }
    }
}

// MARK: - Shared controls

/// A labelled slider with its current value shown on the right.
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var format = "%.0f"
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if (range.upperBound - range.lowerBound) / step > 100 {
                // A very long range would draw hundreds of tick marks, so it slides smoothly and snaps to the step.
                Slider(value: Binding(get: { value }, set: { value = (($0 - range.lowerBound) / step).rounded() * step + range.lowerBound }), in: range)
            } else {
                Slider(value: $value, in: range, step: step)
            }
            if let help {
                Text(help).perchFont(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// A slider over a list of allowed values, such as the resolutions a mouse supports. It moves one
/// allowed value at a time, so only values the device really has can be chosen, and a list with
/// finer steps at one end (fine at low resolution, coarse at high) feels the same all along.
struct ChoiceSliderRow: View {
    let title: String
    let choices: [Int]
    @Binding var value: Int
    var format = "%d"
    var help: String?

    private var index: Binding<Double> {
        Binding(
            get: { Double(choices.firstIndex(of: DPIList.nearest(to: value, in: choices) ?? value) ?? 0) },
            set: { newIndex in
                let i = min(max(Int(newIndex.rounded()), 0), choices.count - 1)
                if choices.indices.contains(i), choices[i] != value { value = choices[i] }
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, DPIList.nearest(to: value, in: choices) ?? value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if choices.count > 30 {
                // Hundreds of stops would draw hundreds of ticks; it still moves one allowed value at a time.
                Slider(value: index, in: 0...Double(max(choices.count - 1, 1)))
            } else {
                Slider(value: index, in: 0...Double(max(choices.count - 1, 1)), step: 1)
            }
            if let help {
                Text(help).perchFont(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(String(format: format, DPIList.nearest(to: value, in: choices) ?? value))
    }
}

// MARK: - Pointer settings shared by every mouse

/// Slow pointer (sniper) speed for one mouse; a button can override it on the Buttons page.
struct SlowPointerSection: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    let actions: SettingsActions

    var body: some View {
        Section {
            SliderRow(title: "Speed while slow",
                      value: Binding(get: { store.config.pointerSpeed(for: kind).factor * 100 },
                                     set: { v in store.config.updatePointerSpeed(for: kind) { $0.factor = v / 100 } }),
                      range: 5...100, step: 1, format: "%.0f%%",
                      help: "A fraction of normal speed, applied on top of macOS's own acceleration. Lower is finer. Individual buttons can override this on the Buttons page.")
            Button("Try it for 15 seconds") { actions.testSlowPointer() }
        } header: {
            Text("Slow Pointer (Sniper)")
        }
    }
}

/// What the ball does as a scroll wheel, for one trackball.
struct ScrollModeSection: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore

    var body: some View {
        Section {
            SliderRow(title: "Speed",
                      value: store.scroll(kind, \.speed),
                      range: 0.05...1.5, step: 0.05, format: "%.2f px per count",
                      help: "How far the page scrolls for each step of the ball. Raise it for faster scrolling.")
            Toggle("Invert vertical direction", isOn: store.scroll(kind, \.invertVertical))
            Toggle("Invert horizontal direction", isOn: store.scroll(kind, \.invertHorizontal))
            Toggle("Allow sideways scrolling", isOn: store.scroll(kind, \.horizontal))
            Toggle("Lock to one direction at a time", isOn: store.scroll(kind, \.lockAxis))
            Text("Locking stops a slightly wobbly roll from drifting sideways while you scroll down a page.")
                .perchFont(.caption).foregroundStyle(.secondary)
            DisclosureGroup("Advanced") {
                Toggle("Send trackpad-style scroll gestures", isOn: store.scroll(kind, \.smoothPhases))
                Text("Off by default. Some web pages, notably Chrome on Threads and Google Photos, react badly to it.")
                    .perchFont(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Scroll Mode (the ball scrolls)")
        } footer: {
            Text("Used whenever a button is set to Scroll mode.")
        }
    }
}

// MARK: - Effects

private struct EffectsTab: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    let actions: SettingsActions

    private var effects: EffectSettings { store.config.effects(for: kind) }

    var body: some View {
        Form {
            ownSettingsBanner

            SlowPointerSection(kind: kind, store: store, actions: actions)

            Section {
                Picker("While the button is held", selection: store.effects(kind, \.pointerMode)) {
                    Text("Freeze the pointer, the effect moves (Logi's default)").tag(PointerMode.highlightFirst)
                    Text("The pointer moves, the effect follows").tag(PointerMode.cursorFirst)
                }
                .pickerStyle(.radioGroup)
                Text("Toggle mode always follows the pointer, since nothing is being held.")
                    .perchFont(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Highlighter in Hold Mode")
            }

            Section("Effects") {
                effectToggle(.vignette, title: "Spotlight (dims the screen around the pointer)")
                effectToggle(.magnifier, title: "Magnifier (a lens that magnifies the screen around the pointer)")
                Text("A double click or double press cycles through the ticked effects, in this order.")
                    .perchFont(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Preview spotlight") { actions.preview(.vignette) }
                    Button("Preview magnifier") { actions.preview(.magnifier) }
                    Text("(3 seconds, follows your pointer)").perchFont(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Spotlight") {
                SliderRow(title: "Size", value: store.effects(kind, \.vignetteDiameterPercent),
                          range: 10...100, step: 1, format: "%.0f%% of screen height")
                SliderRow(title: "Dimming", value: Binding(
                            get: { effects.vignetteColor.a * 100 },
                            set: { v in store.config.updateEffects(for: kind) { $0.vignetteColor.a = v / 100 } }),
                          range: 10...100, step: 1, format: "%.0f%%")
                ColorPicker("Colour", selection: Binding(
                    get: { effects.vignetteColor.color },
                    set: { c in store.config.updateEffects(for: kind) { $0.vignetteColor = $0.vignetteColor.withColor(c) } }),
                            supportsOpacity: false)
                Toggle("Dim only the screen the pointer is on", isOn: store.effects(kind, \.onlyCurrentScreen))
            }

            Section("Magnifier") {
                SliderRow(title: "Size", value: store.effects(kind, \.magnifierDiameterPercent),
                          range: 10...100, step: 1, format: "%.0f%% of screen height")
                SliderRow(title: "Magnification", value: store.effects(kind, \.magnification),
                          range: 1.25...6, step: 0.25, format: "%.2fx",
                          help: "Logi Options+ is fixed at 2x.")
                ColorPicker("Rim colour", selection: Binding(
                    get: { effects.magnifierColor.color },
                    set: { c in store.config.updateEffects(for: kind) { $0.magnifierColor = $0.magnifierColor.withColor(c) } }),
                            supportsOpacity: false)
                Toggle("Live: update as the screen changes", isOn: store.effects(kind, \.magnifierLive))
                if effects.magnifierLive {
                    SliderRow(title: "Frame rate", value: store.effects(kind, \.liveFrameRate),
                              range: 10...60, step: 5, format: "%.0f fps",
                              help: "Higher is smoother and uses more power. The lens follows the pointer instantly at any frame rate.")
                    Toggle("Show the pointer inside the lens", isOn: store.effects(kind, \.lensShowsCursor))
                } else {
                    Text("Off gives Logi's behaviour: a single frozen snapshot taken when the lens appears.")
                        .perchFont(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Behaviour") {
                SliderRow(title: "Fade in and out", value: store.effects(kind, \.fadeDuration),
                          range: 0.05...1.5, step: 0.05, format: "%.2f s")
                Toggle("Keep the effect after releasing the button (hold mode)", isOn: store.effects(kind, \.freeze))
                Toggle("Centre the pointer when an effect starts", isOn: store.effects(kind, \.centerOnStart))
                Toggle("Confine the effect to the screen it started on", isOn: store.effects(kind, \.boxing))
            }

            Section {
                DisclosureGroup("Timing and Sensitivity") {
                    SliderRow(title: "Movement before a held button starts the effect",
                              value: store.gate(kind, \.startDistance),
                              range: 5...100, step: 1, format: "%.0f counts",
                              help: "Logi uses 20. Counts are raw steps from the mouse, so this depends on the mouse.")
                    SliderRow(title: "Hold time before it starts on its own",
                              value: store.gate(kind, \.holdThreshold),
                              range: 0.2...1.5, step: 0.05, format: "%.2f s")
                    SliderRow(title: "Double press window (hold mode)",
                              value: store.gate(kind, \.doublePressWindow),
                              range: 0.3...2, step: 0.05, format: "%.2f s")
                    SliderRow(title: "Double click window (toggle mode)",
                              value: store.gate(kind, \.toggleClickWindow),
                              range: 0.2...1, step: 0.05, format: "%.2f s",
                              help: "Turning an effect off waits this long to see if a second click is coming.")
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Whether this mouse has settings of its own or is using the shared ones.
    private var ownSettingsBanner: some View {
        Section {
            if store.config.hasOwnSettings(kind) {
                HStack {
                    Label("These settings are just for the \(kind.title).", systemImage: "person.crop.circle.badge.checkmark")
                    Spacer()
                    Button("Use the Shared Settings") { store.config.clearOwnSettings(for: kind) }
                }
            } else {
                Label("The \(kind.title) is using the settings shared by your mice. Change anything here and it gets its own.",
                      systemImage: "person.2")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func effectToggle(_ effect: EffectKind, title: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { effects.selected.contains(effect) },
            set: { on in
                store.config.updateEffects(for: kind) { e in
                    var list = e.selected.filter { $0 != effect }
                    if on { list.append(effect) }
                    list.sort { (EffectKind.allCases.firstIndex(of: $0) ?? 0) < (EffectKind.allCases.firstIndex(of: $1) ?? 0) }
                    if list.isEmpty { list = [effect] }   // never leave nothing to show
                    e.selected = list
                }
            }))
    }
}

// MARK: - General

private struct GeneralTab: View {
    let actions: SettingsActions
    let goHome: () -> Void
    @State private var refresh = 0
    @State private var confirmReset = false
    @State private var appearance = AppearanceMode.saved
    @State private var loginState = LaunchAtLogin.state
    @State private var loginError: String?
    @State private var dockWhileOpen = DockPresence.enabled
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: goHome) { Label("Home", systemImage: "chevron.left") }
                    .buttonStyle(.borderless)
                Spacer()
                Text("Perch Settings").perchFont(.headline)
                Spacer()
                // Balances the Home button so the title sits in the middle.
                Label("Home", systemImage: "chevron.left").hidden()
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 4)
            form
        }
    }

    private var form: some View {
        Form {
            Section {
                permissionRow("Accessibility", granted: Permissions.accessibility,
                              detail: "Needed to intercept buttons and send shortcuts.", pane: .accessibility)
                permissionRow("Input Monitoring", granted: Permissions.inputMonitoring == kIOHIDAccessTypeGranted,
                              detail: "Needed to read the trackball's raw buttons and movement.", pane: .inputMonitoring)
                permissionRow("Screen Recording", granted: Permissions.screenRecording,
                              detail: "Needed only for the magnifier.", pane: .screenRecording)
                ForEach(conflicts, id: \.self) { name in
                    Label("\(name) is running and may handle the same buttons.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("After granting Input Monitoring or Screen Recording, macOS may ask you to quit and reopen the app.")
            }
            .id(refresh)

            Section {
                Picker("Appearance", selection: Binding(
                    get: { appearance },
                    set: { appearance = $0; AppearanceMode.saved = $0 })) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Appearance")
            } footer: {
                Text("System follows macOS, including the automatic switch between light and dark.")
            }

            Section {
                MenuBarIconPicker()
                Toggle("Show Perch in the Dock while its window is open", isOn: Binding(get: { dockWhileOpen }, set: { dockWhileOpen = $0; DockPresence.enabled = $0 }))
            } header: {
                Text("Menu bar and Dock")
            } footer: {
                Text("The picture in the menu bar changes straight away. The Dock icon only appears while a Perch window is open, and goes when the last one closes.")
            }

            Section {
                InterfaceFontPicker()
            } header: {
                Text("Font")
            } footer: {
                Text("Changes the typeface in this window and the welcome window. The menu bar, toolbar and pop-up menus are drawn by macOS and keep the system font.")
            }

            Section("Startup") {
                Toggle("Open Perch at login", isOn: Binding(
                    get: { loginState == .on || loginState == .needsApproval },
                    set: { on in
                        loginError = LaunchAtLogin.set(on)
                        loginState = LaunchAtLogin.state
                    }))
                if loginState == .needsApproval {
                    HStack {
                        Label("macOS needs you to approve this in Login Items.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open Login Items") { LaunchAtLogin.openSystemSettings() }
                    }
                }
                if let loginError {
                    Text(loginError).perchFont(.caption).foregroundStyle(.red)
                }
                Text("It starts quietly in the menu bar. For a stable location, copy the app to Applications first (scripts/install.sh does this).")
                    .perchFont(.caption).foregroundStyle(.secondary)
            }

            Section("Configuration File") {
                HStack {
                    Button("Open in editor") { actions.openConfigFile() }
                    Button("Show in Finder") { actions.revealConfigFile() }
                }
                Button("Reset everything to defaults…", role: .destructive) { confirmReset = true }
                    .confirmationDialog("Reset all settings and buttons?", isPresented: $confirmReset) {
                        Button("Reset", role: .destructive) { actions.resetToDefaults() }
                    } message: {
                        Text("This replaces your button bindings and every setting with the defaults.")
                    }
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in refresh += 1; loginState = LaunchAtLogin.state }
    }

    private var conflicts: [String] {
        [("jp.co.elecom.MouseAssistant", "ELECOM Mouse Assistant"),
         ("com.logi.cp-dev-mgr", "Logi Options+")]
            .filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.0).isEmpty }
            .map(\.1)
    }

    private func permissionRow(_ name: String, granted: Bool, detail: String, pane: Permissions.Pane) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(granted ? .green : .red)
            VStack(alignment: .leading) {
                Text(name)
                Text(detail).perchFont(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Open Settings") { Permissions.openSettings(pane) }
            }
        }
    }
}

/// What to put in a gaming mouse's own profile.
struct OnboardSave {
    var buttons: [OnboardButtonAction]
    var reportRateIndex: Int?
    var dpi: Int?
}
