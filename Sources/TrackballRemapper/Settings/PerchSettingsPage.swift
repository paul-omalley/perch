import AppKit
import Combine
import IOKit.hid
import RemapperCore
import SwiftUI

// Perch Settings (Task 15b: Material, moved here from SettingsView.swift): the permissions, the appearance, the menu bar and Dock, the colour, the
// palette style, the font, the feel, login and the configuration file. What each setting does did not change (the same stores and the same calls); what
// changed is the look: segmented sections instead of a native form, each permission an item with its state in words and its fix, and the pickers as
// choice cards that are each ONE Tab stop. The page is a thin wrapper that reads the live stores into plain values (`PerchSettingsModel`) every second (a
// permission granted in System Settings shows up, as before) and hands each change to an action, so the pictures and the accessibility check draw it with
// made-up values and actions that only write a line down: no preference, login item or System Settings pane is touched.

/// What the Perch Settings page shows, as plain values.
struct PerchSettingsModel: Equatable {
    var accessibility: Bool
    var inputMonitoring: Bool
    var screenRecording: Bool
    /// Other apps that may handle the same buttons and are running now (ELECOM Mouse Assistant, Logi Options+).
    var conflicts: [String]
    var appearance: AppearanceMode
    var menuBarIcon: MenuBarIcon
    var awakeIcon: AwakeIconStyle
    var dockWhileOpen: Bool
    var colourSeed: ColourSeed
    var paletteStyle: PaletteStyle
    var font: InterfaceFont
    var haptics: Bool
    var login: LaunchAtLogin.State
}

/// What the page's controls do. In the app they write the saved choices; in the pictures and the check they only write a line down.
@MainActor
struct PerchSettingsActions {
    var openPermission: (Permissions.Pane) -> Void
    var setAppearance: (AppearanceMode) -> Void
    var setMenuBarIcon: (MenuBarIcon) -> Void
    var setAwakeIcon: (AwakeIconStyle) -> Void
    var setDock: (Bool) -> Void
    var setColourSeed: (ColourSeed) -> Void
    var setPaletteStyle: (PaletteStyle) -> Void
    var setFont: (InterfaceFont) -> Void
    var setHaptics: (Bool) -> Void
    /// Turns open-at-login on or off: nil, or the words of what went wrong.
    var setLogin: (Bool) -> String?
    var openLoginItems: () -> Void
    var openConfigFile: () -> Void
    var revealConfigFile: () -> Void
    var resetToDefaults: () -> Void

    static var recording: PerchSettingsActions {
        PerchSettingsActions(openPermission: { AutomationPictures.record("settings.permission \($0)") },
                             setAppearance: { AutomationPictures.record("settings.appearance \($0.rawValue)") },
                             setMenuBarIcon: { AutomationPictures.record("settings.menuBarIcon \($0.rawValue)") },
                             setAwakeIcon: { AutomationPictures.record("settings.awakeIcon \($0.rawValue)") },
                             setDock: { AutomationPictures.record("settings.dock \($0)") },
                             setColourSeed: { AutomationPictures.record("settings.colour \($0.rawValue)") },
                             setPaletteStyle: { AutomationPictures.record("settings.palette \($0.rawValue)") },
                             setFont: { AutomationPictures.record("settings.font \($0.rawValue)") },
                             setHaptics: { AutomationPictures.record("settings.haptics \($0)") },
                             setLogin: { AutomationPictures.record("settings.login \($0)"); return nil },
                             openLoginItems: { AutomationPictures.record("settings.loginItems") },
                             openConfigFile: { AutomationPictures.record("settings.openConfig") },
                             revealConfigFile: { AutomationPictures.record("settings.revealConfig") },
                             resetToDefaults: { AutomationPictures.record("settings.reset") })
    }
}

struct GeneralTab: View {
    let actions: SettingsActions
    @ObservedObject var nav: SettingsNavigation
    @State private var live = GeneralTab.read()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if let demo = AutomationPictures.perchSettings {
                // Pictures and the accessibility check: made-up values; nothing saved is changed.
                PerchSettingsContent(model: demo, actions: .recording)
            } else {
                PerchSettingsContent(model: live, actions: liveActions)
                    .onReceive(timer) { _ in live = Self.read() }
            }
        }
        .pageHeader("Perch Settings", detail: "Permissions, appearance, the menu bar and Dock, the font, feel, and login.", nav: nav)
    }

    private static func read() -> PerchSettingsModel {
        PerchSettingsModel(accessibility: Permissions.accessibility, inputMonitoring: Permissions.inputMonitoring == kIOHIDAccessTypeGranted,
                           screenRecording: Permissions.screenRecording,
                           conflicts: [("jp.co.elecom.MouseAssistant", "ELECOM Mouse Assistant"), ("com.logi.cp-dev-mgr", "Logi Options+")]
                               .filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.0).isEmpty }.map(\.1),
                           appearance: AppearanceMode.saved, menuBarIcon: MenuBarIcon.saved, awakeIcon: AwakeIconStyle.saved, dockWhileOpen: DockPresence.enabled,
                           colourSeed: ColourSeedStore.shared.selected, paletteStyle: PaletteStyleStore.shared.selected, font: InterfaceFontStore.shared.selected,
                           haptics: Haptics.enabled, login: LaunchAtLogin.state)
    }

    private var liveActions: PerchSettingsActions {
        PerchSettingsActions(openPermission: { Permissions.openSettings($0) },
                             setAppearance: { AppearanceMode.saved = $0 },
                             setMenuBarIcon: { MenuBarIcon.saved = $0 },
                             setAwakeIcon: { AwakeIconStyle.saved = $0 },
                             setDock: { DockPresence.enabled = $0 },
                             setColourSeed: { ColourSeedStore.shared.selected = $0 },
                             setPaletteStyle: { PaletteStyleStore.shared.selected = $0 },
                             setFont: { InterfaceFontStore.shared.selected = $0 },
                             setHaptics: { Haptics.enabled = $0; if $0 { Haptics.snap() } },
                             setLogin: { LaunchAtLogin.set($0) },
                             openLoginItems: { LaunchAtLogin.openSystemSettings() },
                             openConfigFile: actions.openConfigFile,
                             revealConfigFile: actions.revealConfigFile,
                             resetToDefaults: actions.resetToDefaults)
    }
}

/// The page itself, drawn from the model. A change is shown at once (the model it was drawn from is a second old) and handed to the actions.
struct PerchSettingsContent: View {
    let model: PerchSettingsModel
    let actions: PerchSettingsActions
    @State private var shown: PerchSettingsModel
    @State private var loginError: String?
    @State private var confirmReset = false

    init(model: PerchSettingsModel, actions: PerchSettingsActions) {
        self.model = model; self.actions = actions
        _shown = State(initialValue: model)
    }

    /// A binding to one choice of the shown model that hands every change to `set`.
    private func bind<V: Equatable>(_ path: WritableKeyPath<PerchSettingsModel, V>, _ set: @escaping (V) -> Void) -> Binding<V> {
        Binding(get: { shown[keyPath: path] }, set: { new in if shown[keyPath: path] != new { shown[keyPath: path] = new; set(new) } })
    }

    var body: some View {
        MaterialSettingsPage {
            ForEach(shown.conflicts, id: \.self) { ConflictCard(text: "\($0) is running and may handle the same buttons.") }
            MaterialSettingsSection("Permissions", footer: "After granting Input Monitoring or Screen Recording, macOS may ask you to quit and reopen the app.") {
                PermissionItem(name: "Accessibility", detail: "Needed to intercept buttons and send shortcuts.", granted: shown.accessibility) { actions.openPermission(.accessibility) }
                    .searchAnchor("settings.permissions")
                PermissionItem(name: "Input Monitoring", detail: "Needed to read the trackball's raw buttons and movement.", granted: shown.inputMonitoring) { actions.openPermission(.inputMonitoring) }
                PermissionItem(name: "Screen Recording", detail: "Needed only for the magnifier.", granted: shown.screenRecording) { actions.openPermission(.screenRecording) }
            }
            MaterialSettingsSection(nil, footer: "System follows macOS, including the automatic switch between light and dark.") {
                MaterialChoiceItem(title: "Appearance", choices: AppearanceMode.allCases.map { ($0, $0.title) }, selection: bind(\.appearance, actions.setAppearance),
                                   anchor: "settings.appearance")
            }
            MaterialSettingsSection("Menu bar and Dock", footer: "The picture in the menu bar changes straight away. The Dock icon only appears while a Perch window is open, and goes when the last one closes.") {
                MaterialListBlock(spacing: 8) {
                    Text("Menu bar picture").accessibilityHidden(true)
                    MenuBarIconPicker(icon: bind(\.menuBarIcon, actions.setMenuBarIcon), awake: bind(\.awakeIcon, actions.setAwakeIcon))
                }
                .searchAnchor("settings.menubar")
                MaterialSwitchItem("Show Perch in the Dock while its window is open", isOn: bind(\.dockWhileOpen, actions.setDock), anchor: "settings.dock")
            }
            MaterialSettingsSection("Colour", footer: "The colour Perch's windows are built from. System accent follows the accent colour in System Settings; the others stay the same whatever the Mac uses.") {
                MaterialListBlock { ColourSeedPicker(selection: bind(\.colourSeed, actions.setColourSeed)) }
                    .searchAnchor("settings.colour")
            }
            MaterialSettingsSection("Palette style", footer: "Vivid keeps the colour at full strength. Soft is calmer, with a less saturated accent. It changes straight away, and works with every colour above.") {
                MaterialListBlock { PaletteStyleGroup(selected: bind(\.paletteStyle, actions.setPaletteStyle)) }
                    .searchAnchor("settings.palette")
            }
            MaterialSettingsSection("Font", footer: "Changes the typeface in this window, the welcome window and the menu bar panel. The menu bar itself and the system's pop-up menus are drawn by macOS and keep the system font.") {
                MaterialListBlock { InterfaceFontPicker(selection: bind(\.font, actions.setFont)) }
                    .searchAnchor("settings.font")
            }
            MaterialSettingsSection("Feel", footer: "A light tap on a Force Touch trackpad when a value snaps to a step or its default, a quick action finishes, or you undo something. Never on every slider tick. A mouse or a Mac without a Force Touch trackpad feels nothing. This is separate from the haptic motor in an MX Master 3S, which is set on that mouse's own Settings page.") {
                MaterialSwitchItem("Haptic feedback", isOn: bind(\.haptics, actions.setHaptics), anchor: "settings.haptic")
            }
            startup
            ShortcutTranslationSection()
            MaterialSettingsSection("Updates", footer: "Asks GitHub for a newer version, only when you press this.") {
                MaterialActionsBlock {
                    MaterialButton(title: "Check for Updates", style: .tonal, size: .small) { Updates.check() }
                }
            }
            .searchAnchor("settings.updates")
            MaterialSettingsSection("Configuration file") {
                SystemActionsBlock {
                    MaterialButton(title: "Open in editor", style: .tonal, size: .small) { actions.openConfigFile() }
                        .accessibilityLabel("Open in editor: the configuration file")
                    MaterialButton(title: "Show in Finder", style: .tonal, size: .small) { actions.revealConfigFile() }
                        .accessibilityLabel("Show in Finder: the configuration file")
                }
                .searchAnchor("settings.config")
                SystemActionsBlock {
                    MaterialButton(title: "Reset everything to defaults…", style: .text, size: .small, isDestructive: true) { confirmReset = true }
                        .materialNativeDialog(isPresented: $confirmReset, .confirmation(
                            "Reset all settings and buttons?",
                            message: "This replaces your button bindings and every setting with the defaults.",
                            confirmTitle: "Reset", isDestructive: true) { actions.resetToDefaults() })
                }
                .searchAnchor("settings.reset")
            }
        }
        .onChange(of: model) { _, new in shown = new }
    }

    /// Open at login: ONE switch, whose words under it follow whether macOS still needs you to approve it, so keyboard focus stays on it as that changes.
    private var startup: some View {
        let needsApproval = shown.login == .needsApproval
        return MaterialSettingsSection("Startup", footer: "It starts quietly in the menu bar. For a stable location, copy the app to Applications first (scripts/install.sh does this).") {
            MaterialSwitchItem("Open Perch at login", supporting: needsApproval ? "macOS needs you to approve this in Login Items." : nil,
                               isOn: Binding(get: { shown.login == .on || needsApproval }, set: { on in
                                   loginError = actions.setLogin(on)
                                   shown.login = on ? .on : .off
                               }), anchor: "settings.login")
            if needsApproval {
                MaterialButtonItem(headline: "Approve it in Login Items", supporting: "System Settings > General > Login Items.") {
                    MaterialButton(title: "Open Login Items", style: .tonal, size: .small) { actions.openLoginItems() }.fixedSize()
                }
            }
            if let loginError { MaterialNoteItem(text: loginError, warning: true) }
        }
    }
}
