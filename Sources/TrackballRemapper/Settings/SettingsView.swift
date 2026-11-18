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
        // A Vial keyboard also has the settings its definition lists, and the tap dance, combo and similar slots it says it has.
        var vialSettings = false, dynamicEntries = false, vialAdvanced = false
        if kind.isKeyboard, let t = kind.traits {
            if let board = KeyboardService.shared.board(for: kind), board.isVial {
                vialSettings = board.hasVialSettings
                dynamicEntries = !board.dynamicKinds.isEmpty
                vialAdvanced = !board.advancedGroups.isEmpty
            } else if let cached = KeyboardDefinitions.cachedVial(vendorID: t.vendorID, productID: t.productID) {
                vialSettings = !cached.extras.settings.isEmpty         // unplugged: the settings page still shows what was last read
            }
        }
        return LinkedDevices.sections(for: kind, keyboardHasMenus: hasMenus, vialSettings: vialSettings, dynamicEntries: dynamicEntries, vialAdvanced: vialAdvanced)
    }

    var title: String {
        switch self {
        case .settings: return "Settings"
        case .buttons: return "Buttons"
        case .effects: return "Effects"
        case .keys: return "Keys"
        case .macros: return "Macros"
        case .menus: return "Lighting"
        case .vialSettings: return "Keyboard Settings"
        case .dynamicEntries: return "Combos & More"
        case .vialAdvanced: return "Advanced"
        case .keyTester: return "Key Tester"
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
        case .vialSettings: return "gearshape.2"
        case .dynamicEntries: return "square.stack.3d.up"
        case .vialAdvanced: return "slider.horizontal.below.rectangle"
        case .keyTester: return "keyboard.badge.eye"
        case .history, .trackballHistory: return "clock.arrow.circlepath"
        case .trackpad: return "hand.tap"
        case .health, .trackballHealth: return "waveform.path.ecg"
        case .firmware: return "cpu"
        }
    }
}

/// The presenting tools that have a page of their own.
enum PresentingPage {
    case keepAwake, desktop, mirror, pointerTools, alwaysOnTop, workspaces, zoomDraw, audio
    var title: String {
        switch self {
        case .keepAwake: return "Keep Awake"
        case .desktop: return "Hide Desktop and Focus Dim"
        case .mirror: return "Mirror"
        case .pointerTools: return "Pointer tools"
        case .alwaysOnTop: return "Always On Top"
        case .workspaces: return "Workspaces"
        case .zoomDraw: return "Zoom and Draw"
        case .audio: return "Audio"
        }
    }
}

/// The screen showing in the content pane. A device's own pages are all one screen (switching between them is a tab change, not a trip).
enum NavScreen: Hashable {
    case home
    case hub(HomeHub)
    case device(DeviceKind)
    case presenting(PresentingPage)
    case effects, pointer, wheel, macros, backup, keystrokes, automation, keyTester, typingTest, perchSettings
    /// The hidden components gallery (PERCH_GALLERY=1 or Command-Option-Shift-G): in no menu or list.
    case gallery

    /// What a back button that leads here says.
    var title: String {
        switch self {
        case .home: return "Home"
        case .hub(let h): return h.title
        case .device(let k): return k.title
        case .presenting(let p): return p.title
        case .effects: return "Effects"
        case .pointer: return "Pointer Speed"
        case .wheel: return "Wheel & Scrolling"
        case .macros: return "Macros"
        case .backup: return "Backup & Sync"
        case .keystrokes: return "Keystrokes"
        case .automation: return "Automation"
        case .keyTester: return "Key Tester"
        case .typingTest: return "Typing Test"
        case .perchSettings: return "Perch Settings"
        case .gallery: return "Components gallery"
        }
    }
}

/// Where the window is, shared by the sidebar, the content pane and the inspector (three separate
/// native panes). The window opens on Home, with the quick actions and the three hubs. Choosing
/// one opens it; the back button on every page, Command-[ and the house in the toolbar lead back.
///
/// Every move to a new screen records the one it left on a back stack (`NavigationBackStack`), so Back returns to where you were rather than
/// to a fixed parent, and the button can say where that is ("Presenting", "Home", "Your devices").
final class SettingsNavigation: ObservableObject {
    /// Only changed by the screenshot test flags.
    static var initialDevice: DeviceKind?
    static var initialPage: SettingsPage = .settings
    static var initialGeneral = false
    static var initialBackup = false
    static var initialMacros = false
    static var initialHub: HomeHub?
    static var initialKeystrokes = false
    static var initialKeyTester = false
    static var initialTypingTest = false
    static var initialPresenting: PresentingPage?
    static var initialPointer = false
    static var initialWheel = false
    static var initialAutomation = false
    static var initialEffects = false
    /// The hidden components gallery: opened at once by PERCH_GALLERY=1 (and by the screenshot code).
    static var initialGallery = ProcessInfo.processInfo.environment["PERCH_GALLERY"] == "1"

    /// The window that is showing this navigation, so the menu commands (Back, Go to Home, the hubs) can reach it.
    nonisolated(unsafe) static weak var current: SettingsNavigation?

    /// The device whose workspace is open, or nil for Home.
    @Published var device: DeviceKind? = SettingsNavigation.initialDevice
    @Published var page: SettingsPage = SettingsNavigation.initialPage {
        didSet { if let device { lastPages[device] = page } }
    }
    /// The page each device was on, so coming back to a device (Back from a shared page opened from its Effects page) returns to the same page.
    private var lastPages: [DeviceKind: SettingsPage] = [:]
    /// Perch's own settings (permissions, appearance, startup), opened from Home.
    @Published var showingGeneral = SettingsNavigation.initialGeneral || SettingsNavigation.initialGallery
    /// Backup & Sync, opened from Home. It sits inside the "general" area, so the sidebar stays folded away.
    @Published var showingBackup = SettingsNavigation.initialBackup
    /// Macros, opened from Home. Like Backup & Sync, it belongs to Perch as a whole rather than to one device.
    @Published var showingMacros = SettingsNavigation.initialMacros
    /// The cursor ring and its magnifier, opened from Home. Like Macros, it belongs to Perch as a whole.
    @Published var showingEffects = SettingsNavigation.initialEffects
    /// The slow pointer and scroll mode every device starts from, opened from Home.
    @Published var showingPointer = SettingsNavigation.initialPointer
    /// The wheel direction, smooth scrolling and ball scrolling every device starts from, opened from Home.
    @Published var showingWheel = SettingsNavigation.initialWheel
    /// Keystrokes (key caps and keyboard sounds), opened from Home.
    @Published var showingKeystrokes = SettingsNavigation.initialKeystrokes
    /// Automation (the control server, links and the perch tool), opened from Home.
    @Published var showingAutomation = SettingsNavigation.initialAutomation
    /// The key tester (any keyboard, through macOS) and the typing test, opened from Shared settings.
    @Published var showingKeyTester = SettingsNavigation.initialKeyTester
    @Published var showingTypingTest = SettingsNavigation.initialTypingTest
    /// The hidden components gallery (see `NavScreen.gallery`).
    @Published var showingGallery = SettingsNavigation.initialGallery
    /// Keep Awake, Desktop (Hide Desktop and Focus Dim) or Mirror, opened from Home.
    @Published var presentingPage: PresentingPage? = SettingsNavigation.initialPresenting
    @Published var selected = Trigger(.hidBit, 3)
    /// Which of the three Home hubs is open (Presenting, Shared settings, Your devices), or nil for Home itself.
    @Published var hub: HomeHub? = SettingsNavigation.initialHub
    /// Whether the search palette (Command-K) is showing over the window.
    @Published var paletteOpen = HomeDemo.openSearch
    /// Where Back goes, newest last.
    @Published private(set) var backStack = NavigationBackStack<NavScreen>()
    /// Which way the last move went, read while the screens slide so the one leaving and the one arriving agree (see `PageTransition`).
    let direction = NavDirection()

    /// The screen showing now.
    var screen: NavScreen {
        if showingGallery { return .gallery }
        if let presentingPage { return .presenting(presentingPage) }
        if showingKeyTester { return .keyTester }
        if showingTypingTest { return .typingTest }
        if showingAutomation { return .automation }
        if showingKeystrokes { return .keystrokes }
        if showingWheel { return .wheel }
        if showingPointer { return .pointer }
        if showingEffects { return .effects }
        if showingMacros { return .macros }
        if showingBackup { return .backup }
        if showingGeneral { return .perchSettings }
        if let device { return .device(device) }
        if let hub { return .hub(hub) }
        return .home
    }

    /// Where Back goes now: the screen you came from, or, with no history (the window was opened straight onto a page), the hub it belongs to or Home.
    var backTarget: NavScreen {
        if let top = backStack.top { return top }
        if case .hub = screen { return .home }
        if case .home = screen { return .home }
        return hub.map { .hub($0) } ?? .home
    }

    /// What the back button on a page says.
    var backTitle: String { backTarget.title }
    var canGoBack: Bool { screen != .home }
    var isHome: Bool { device == nil && !showingGeneral }
    /// Home itself, not a hub.
    var isRootHome: Bool { screen == .home }

    // MARK: Moving

    private var restoring = false

    /// Runs a move to another screen and, if it went somewhere new, remembers where it came from.
    private func move(forward: Bool = true, _ change: () -> Void) {
        let before = screen
        direction.forward = forward
        change()
        if !restoring, screen != before { backStack.push(before) }
    }

    /// Perch-wide pages (Effects, Pointer & Scrolling, Macros, Backup & Sync) sit in the general area; one is showing at a time.
    private func openGeneralPage(presenting: PresentingPage? = nil, effects: Bool = false, pointer: Bool = false, wheel: Bool = false, macros: Bool = false, backup: Bool = false, keystrokes: Bool = false, automation: Bool = false, keyTester: Bool = false, typingTest: Bool = false, gallery: Bool = false) {
        move {
            device = nil
            showingGallery = gallery
            showingAutomation = automation
            showingKeyTester = keyTester
            showingTypingTest = typingTest
            showingKeystrokes = keystrokes
            presentingPage = presenting
            showingEffects = effects
            showingPointer = pointer
            showingWheel = wheel
            showingMacros = macros
            showingBackup = backup
            showingGeneral = true
        }
    }

    func openBackup() { openGeneralPage(backup: true) }
    func openMacros() { openGeneralPage(macros: true) }
    func openEffects() { openGeneralPage(effects: true) }
    func openPointer() { openGeneralPage(pointer: true) }
    func openWheel() { openGeneralPage(wheel: true) }
    func openKeystrokes() { openGeneralPage(keystrokes: true) }
    func openAutomation() { openGeneralPage(automation: true) }
    func openKeyTester() { openGeneralPage(keyTester: true) }
    func openTypingTest() { openGeneralPage(typingTest: true) }
    /// The hidden components gallery.
    func openGallery() { openGeneralPage(gallery: true) }
    func openPresenting(_ page: PresentingPage) { openGeneralPage(presenting: page) }
    /// Perch's own settings (permissions, appearance, startup).
    func openPerchSettings() { openGeneralPage() }

    func open(_ kind: DeviceKind) {
        move {
            clearGeneral()
            page = kind.isKeyboard ? .keys : (kind.isTrackpad ? .trackpad : .settings)
            selected = DeviceLayout.layout(for: kind).controls.first?.trigger ?? Trigger(.hidBit, 0)
            device = kind
        }
    }

    /// Open one of the three hubs from Home.
    func openHub(_ h: HomeHub) { move { clearScreens(); hub = h } }

    /// All the way to Home (the quick actions and the three hubs), from anywhere. The screen it leaves goes on the back stack.
    func goLanding() { move(forward: false) { clearScreens(); hub = nil } }

    /// One step back: to the screen you came from.
    func back() {
        let target = backStack.pop() ?? backTarget
        restoring = true
        defer { restoring = false }
        move(forward: false) { show(target) }
    }

    /// Kept for the callers that say "go home" meaning "leave this page": it is Back.
    func goHome() { back() }
    var homeTitle: String { backTitle }

    /// Opens the Presenting, Shared settings or Your devices hub (Command-Option-1, 2, 3).
    func openHubByNumber(_ n: Int) {
        let hubs: [HomeHub] = [.presenting, .shared, .devices]
        if hubs.indices.contains(n - 1) { openHub(hubs[n - 1]) }
    }

    private func clearGeneral() {
        showingBackup = false
        showingMacros = false
        showingEffects = false
        showingPointer = false
        showingWheel = false
        showingKeystrokes = false
        showingAutomation = false
        showingKeyTester = false
        showingTypingTest = false
        showingGallery = false
        presentingPage = nil
        showingGeneral = false
    }

    private func clearScreens() {
        device = nil
        clearGeneral()
    }

    /// Puts the window on a screen without recording anything (Back uses it).
    private func show(_ screen: NavScreen) {
        switch screen {
        case .home: clearScreens(); hub = nil
        case .hub(let h): clearScreens(); hub = h
        case .device(let k):
            let keepPage = device == k
            clearGeneral()
            device = k
            if !keepPage { page = lastPages[k] ?? (k.isKeyboard ? .keys : (k.isTrackpad ? .trackpad : .settings)) }
        case .presenting(let p): openGeneralPageUnrecorded(presenting: p)
        case .effects: openGeneralPageUnrecorded(effects: true)
        case .pointer: openGeneralPageUnrecorded(pointer: true)
        case .wheel: openGeneralPageUnrecorded(wheel: true)
        case .macros: openGeneralPageUnrecorded(macros: true)
        case .backup: openGeneralPageUnrecorded(backup: true)
        case .keystrokes: openGeneralPageUnrecorded(keystrokes: true)
        case .automation: openGeneralPageUnrecorded(automation: true)
        case .keyTester: openGeneralPageUnrecorded(keyTester: true)
        case .typingTest: openGeneralPageUnrecorded(typingTest: true)
        case .perchSettings: openGeneralPageUnrecorded()
        case .gallery: openGeneralPageUnrecorded(gallery: true)
        }
    }

    private func openGeneralPageUnrecorded(presenting: PresentingPage? = nil, effects: Bool = false, pointer: Bool = false, wheel: Bool = false, macros: Bool = false, backup: Bool = false, keystrokes: Bool = false, automation: Bool = false, keyTester: Bool = false, typingTest: Bool = false, gallery: Bool = false) {
        device = nil
        showingGallery = gallery
        showingAutomation = automation
        showingKeyTester = keyTester
        showingTypingTest = typingTest
        showingKeystrokes = keystrokes
        presentingPage = presenting
        showingEffects = effects
        showingPointer = pointer
        showingWheel = wheel
        showingMacros = macros
        showingBackup = backup
        showingGeneral = true
    }
}

/// A flag the sliding pages read while they move. It is a class so the page that is leaving, which was drawn before the move was decided,
/// still sees which way it is going.
final class NavDirection {
    var forward = true
}

/// The three groups on Home.
enum HomeHub: String {
    case presenting, shared, devices
    var title: String { switch self { case .presenting: return "Presenting"; case .shared: return "Shared settings"; case .devices: return "Your devices" } }
}

/// The sidebar of a device's workspace: a way back, the device, and its pages.
struct SidebarView: View {
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject var store: SettingsStore

    var body: some View {
        List(selection: Binding<SettingsPage?>(
            get: { nav.device == nil ? nil : nav.page },
            set: { if let p = $0 { nav.page = p } })) {
            Section {
                // The same back button every page has, named for where it goes.
                Button { nav.back() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        Text(nav.backTitle).perchFont(.callout, .medium)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color.material(PerchRoles.accent))
                    .padding(.vertical, 2)
                }
                .perchPress(radius: 8)
                .help("Back to \(nav.backTitle)   \u{2318}[")
                .accessibilityLabel("Back to \(nav.backTitle)")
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
        .background { VibrantSidebarBackground() }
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
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    if let pct = status?.batteryPercent {
                        Text("· \(pct)%").perchFont(.caption).monospacedDigit().foregroundStyle(.perchSecondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// The middle pane: Home, a device's pages, or Perch's own settings. Moving between screens slides: the new one arrives from the trailing
/// edge, the old one drifts away, and going back runs the same path in reverse (a cross-fade with Reduce Motion on). The sidebar and the
/// toolbar stay where they are. It is a spring, so a second move can start before the first has finished.
struct SettingsContentRoot: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    let actions: SettingsActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 800

    var body: some View {
        ZStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.material(PerchRoles.window))
                .id(nav.screen)
                .transition(.perchPage(nav.direction, reduceMotion: reduceMotion))
        }
        .clipped()
        .environment(\.perchPageWidth, width)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(reduceMotion ? PerchMotion.reducedFade : PerchMotion.page, value: nav.screen)
        .overlay {
            if nav.paletteOpen {
                SearchPaletteHost(store: store, nav: nav)
                    .perchTransition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    .zIndex(2)
            }
        }
        .perchAnimation(PerchMotion.state, value: nav.paletteOpen)
        .task { if let anchor = HomeDemo.jumpAnchor { SearchFocus.shared.jump(to: anchor) } }      // a picture of a search result arriving (PERCH_DEMO_JUMP)
        .toastHost()
        // The hidden way to the components gallery. A button that is never seen, never focused and never read out: only its shortcut is live.
        .background { MaterialGalleryShortcut { nav.openGallery() } }
    }

    @ViewBuilder private var content: some View {
        if nav.showingGallery {
            MaterialGalleryPage(nav: nav)
        } else if let page = nav.presentingPage {
            switch page {
            case .keepAwake: KeepAwakePage(store: store, nav: nav)
            case .desktop: DesktopPage(store: store, nav: nav)
            case .mirror: MirrorPage(store: store, nav: nav)
            case .pointerTools: PointerToolsPage(store: store, nav: nav)
            case .alwaysOnTop: AlwaysOnTopPage(store: store, nav: nav)
            case .workspaces: WorkspacesPage(store: store, nav: nav)
            case .zoomDraw: ZoomDrawPage(store: store, nav: nav)
            case .audio: AudioPage(store: store, nav: nav)
            }
        } else if nav.showingKeyTester {
            KeyTesterPage(nav: nav)
        } else if nav.showingTypingTest {
            TypingTestPage(nav: nav)
        } else if nav.showingAutomation {
            AutomationPage(store: store, nav: nav)
        } else if nav.showingKeystrokes {
            KeystrokesPage(store: store, nav: nav)
        } else if nav.showingWheel {
            SharedWheelPage(store: store, nav: nav)
        } else if nav.showingPointer {
            SharedPointerPage(store: store, nav: nav, actions: actions)
        } else if nav.showingEffects {
            EffectsTab(kind: nil, store: store, nav: nav, actions: actions)
        } else if nav.showingMacros {
            MacrosPage(store: store, nav: nav)
        } else if nav.showingBackup {
            BackupSyncPage(store: store, nav: nav)
        } else if nav.showingGeneral {
            GeneralTab(actions: actions, nav: nav)
        } else if let device = nav.device {
            // On a keyboard with a trackball the mouse pages are for the ball's own mouse kind.
            let kind = LinkedDevices.target(of: nav.page, in: device)
            switch nav.page {
            case .settings: DeviceSettingsPage(kind: kind, store: store, actions: actions)
            case .buttons: ButtonsContent(store: store, nav: nav)
            case .effects: EffectsTab(kind: kind, store: store, nav: nav, actions: actions)
            case .keys: KeyboardKeysPage(kind: kind, store: store)
            case .macros: KeyboardMacrosPage(kind: kind)
            case .menus: KeyboardMenusPage(kind: kind)
            case .vialSettings: VialSettingsPage(kind: kind)
            case .dynamicEntries: VialDynamicPage(kind: kind)
            case .vialAdvanced: VialAdvancedPage(kind: kind)
            case .keyTester: MatrixTesterPage(kind: kind)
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
    /// What follows the number while it is being typed, for a row whose format has no number in it ("none", "Click or Esc").
    var unit: String?
    var help: String?
    /// The id a search result scrolls to and lights (see `SearchCatalog`).
    var anchor: String?
    /// What the value is when nothing has been changed. Arriving at it gives one light tap on a Force Touch trackpad (never on every tick).
    var defaultValue: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                // The number is also a field: click it and type, and it is read, kept in range and moved to the step.
                TypeableValue(title: title, value: value, range: range, step: step, format: format, unit: unit) { value = $0 }
            }
            if (range.upperBound - range.lowerBound) / step > 100 {
                // A very long range would draw hundreds of tick marks, so it slides smoothly and snaps to the step.
                Slider(value: Binding(get: { value }, set: { value = (($0 - range.lowerBound) / step).rounded() * step + range.lowerBound }), in: range)
                    .accessibilityLabel(title).accessibilityValue(String(format: format, value))
            } else {
                Slider(value: $value, in: range, step: step)
                    .accessibilityLabel(title).accessibilityValue(String(format: format, value))
            }
            if let help {
                Text(help).perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        .onChange(of: value) { old, new in
            if let defaultValue, HapticRules.arrivedAtDefault(old: old, new: new, default: defaultValue, tolerance: step / 2) { Haptics.fire(.snapToDefault) }
        }
        .searchAnchor(anchor)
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
    var anchor: String?

    /// The number is a field as well as a label: click it, type a number and press Return. It snaps to the nearest value the device really has.
    @State private var editing = false
    @State private var typed = ""
    @State private var snappedNote: String?
    @FocusState private var focused: Bool

    private var index: Binding<Double> {
        Binding(
            get: { Double(choices.firstIndex(of: DPIList.nearest(to: value, in: choices) ?? value) ?? 0) },
            set: { newIndex in
                let i = min(max(Int(newIndex.rounded()), 0), choices.count - 1)
                if choices.indices.contains(i), choices[i] != value { value = choices[i]; snappedNote = nil }
            })
    }

    private var shown: Int { DPIList.nearest(to: value, in: choices) ?? value }
    /// What follows the number ("DPI", "CPI"), from the format.
    private var unit: String { format.replacingOccurrences(of: "%d", with: "").trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                if editing {
                    HStack(spacing: 4) {
                        TextField("", text: $typed)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 76)
                            .focused($focused)
                            .onAppear { DispatchQueue.main.async { focused = true } }       // type straight away
                            .onSubmit(commit)
                            .onExitCommand { editing = false }                 // Escape: leave it as it was
                            .onChange(of: focused) { _, now in if !now && editing { commit() } }
                        if !unit.isEmpty { Text(unit).foregroundStyle(.perchSecondary) }
                    }
                } else {
                    Button { typed = String(shown); editing = true } label: {
                        Text(String(format: format, shown))
                            .monospacedDigit()
                            .foregroundStyle(.perchSecondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    }
                    .perchPress(radius: 6)
                    .help("Click to type a number")
                    .accessibilityHint("Type a value instead of using the slider")
                }
            }
            if choices.count > 30 {
                // Hundreds of stops would draw hundreds of ticks; it still moves one allowed value at a time.
                Slider(value: index, in: 0...Double(max(choices.count - 1, 1)))
            } else {
                Slider(value: index, in: 0...Double(max(choices.count - 1, 1)), step: 1)
            }
            if let snappedNote {
                Text(snappedNote).perchFont(.caption).foregroundStyle(.orange)
            }
            if let help {
                Text(help).perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(String(format: format, shown))
        .searchAnchor(anchor)
    }

    /// Take what was typed: the nearest value this device supports. Anything that is not a number leaves it as it was.
    private func commit() {
        defer { editing = false }
        guard let snap = DPIList.snap(typed: typed, in: choices) else { snappedNote = nil; return }
        let (nearest, exact) = (snap.value, snap.exact)
        let wanted = Int(typed.filter(\.isNumber)) ?? nearest
        if nearest != value { value = nearest }
        if !exact { Haptics.fire(.snapToStep) }        // what was typed had to move to a step the mouse really has
        snappedNote = exact ? nil : "\(wanted) is not a setting this mouse has: using the closest, \(String(format: format, nearest))."
    }
}

// MARK: - Pointer settings shared by every mouse

/// Slow pointer (sniper) speed for one mouse; a button can override it on the Buttons page.
struct SlowPointerSection: View {
    let kind: DeviceKind?
    @ObservedObject var store: SettingsStore
    let actions: SettingsActions

    var body: some View {
        Section {
            SliderRow(title: "Speed while slow",
                      value: Binding(get: { store.config.pointerSpeed(for: kind).factor * 100 },
                                     set: { v in store.config.updatePointerSpeed(for: kind) { $0.factor = v / 100 } }),
                      range: 5...100, step: 1, format: "%.0f%%",
                      help: "A fraction of normal speed, applied on top of macOS's own acceleration. Lower is finer. Individual buttons can override this on the Buttons page.",
                      anchor: "pointer.slow")
            Button("Try it for 15 seconds") { actions.testSlowPointer() }
        } header: {
            Text("Slow Pointer (Sniper)")
        }
    }
}

/// What the ball does as a scroll wheel, for one trackball.
struct ScrollModeSection: View {
    let kind: DeviceKind?
    @ObservedObject var store: SettingsStore

    var body: some View {
        Section {
            SliderRow(title: "Speed",
                      value: store.scroll(kind, \.speed),
                      range: 0.05...1.5, step: 0.05, format: "%.2f px per count",
                      help: "How far the page scrolls for each step of the ball. Raise it for faster scrolling.",
                      anchor: "wheel.ball")
            Toggle("Invert vertical direction", isOn: store.scroll(kind, \.invertVertical))
                .searchAnchor("wheel.invert")
            Toggle("Invert horizontal direction", isOn: store.scroll(kind, \.invertHorizontal))
            Toggle("Allow sideways scrolling", isOn: store.scroll(kind, \.horizontal))
            Toggle("Lock to one direction at a time", isOn: store.scroll(kind, \.lockAxis))
            Text("Locking stops a slightly wobbly roll from drifting sideways while you scroll down a page.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
            DisclosureGroup("Advanced") {
                Toggle("Send trackpad-style scroll gestures", isOn: store.scroll(kind, \.smoothPhases))
                Text("Off by default. Some web pages, notably Chrome on Threads and Google Photos, react badly to it.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        } header: {
            Text("Scroll Mode (the ball scrolls)")
        } footer: {
            Text("Used whenever a button is set to Scroll mode.")
        }
    }
}

// MARK: - Effects

struct EffectsTab: View {
    /// nil is the shared settings every mouse and the trackpad start from.
    let kind: DeviceKind?
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    let actions: SettingsActions

    private var effects: EffectSettings { store.config.effects(for: kind) }

    /// The overview lists the effects; each one's own settings are on a page of their own, with a way back.
    enum Page: String { case spotlight = "Spotlight", magnifier = "Magnifier", ring = "Cursor Ring" }
    @State private var page: Page?
    @ObservedObject private var focus = SearchFocus.shared

    /// A search result for one of the effects' own settings opens that effect's page first (the ring, the magnifier), or the list.
    private func followSearch() {
        guard let target = focus.target else { return }
        if target.hasPrefix("ring.") { page = .ring }
        else if target.hasPrefix("magnifier.") { page = .magnifier }
        else if target.hasPrefix("effects.") { page = nil }
    }

    /// The ring's preview stays at the foot of its page while its settings scroll above it.
    @ViewBuilder private func docked<V: View>(_ view: V) -> some View {
        if page == .ring {
            view.previewDock {
                RingPreview(settings: store.config.ring).frame(height: 120).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .frame(maxWidth: 560).accessibilityHidden(true)
            }
        } else { view }
    }

    var body: some View {
        let form = Form {
            if let page {
                if kind != nil { backBar(page) }
                switch page {
                case .spotlight: spotlightSettings
                case .magnifier: magnifierSettings
                case .ring: CursorRingSections(store: store)
                }
            } else {
                overview
            }
        }
        .formStyle(.grouped)
        .searchScroll()
        .onAppear(perform: followSearch)
        .onChange(of: focus.request) { _, _ in followSearch() }
        // The shared Effects page has the one page header; a device's Effects page has the device's sidebar (and its back button) instead.
        if kind == nil {
            docked(form).pageHeader(page?.rawValue ?? "Effects",
                            detail: page == nil ? "Spotlight, magnifier and the cursor ring." : (page == .ring ? "The cursor ring is the same on every device." : nil),
                            nav: nav,
                            back: page.map { _ in PageBack(title: "Effects") { perchWithAnimation { self.page = nil } } }) {
                if let page { Button("Preview") { actions.preview(page == .spotlight ? .vignette : (page == .magnifier ? .magnifier : .ring)) } }
            }
        } else {
            docked(form)
        }
    }

    /// Inside a device's Effects page: a step back to the list of effects, the effect's name and its Preview.
    private func backBar(_ page: Page) -> some View {
        Section {
            HStack {
                PageBackButton("Effects") { perchWithAnimation { self.page = nil } }.padding(.leading, -8)
                Spacer()
                Text(page.rawValue).perchFont(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Preview") { actions.preview(page == .spotlight ? .vignette : (page == .magnifier ? .magnifier : .ring)) }
            }
            if page == .ring { Text("The cursor ring is the same on every device.").perchFont(.caption).foregroundStyle(.perchSecondary) }
        }
    }

    @ViewBuilder private var overview: some View {
        ownSettingsBanner

        if kind != nil { SlowPointerSection(kind: kind, store: store, actions: actions) }

        Section {
            Picker("While the button is held", selection: store.effects(kind, \.pointerMode)) {
                Text("Freeze the pointer, the effect moves (Logi's default)").tag(PointerMode.highlightFirst)
                Text("The pointer moves, the effect follows").tag(PointerMode.cursorFirst)
            }
            .pickerStyle(.radioGroup)
            Text("Toggle mode always follows the pointer, since nothing is being held.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
        } header: {
            Text("Highlighter in Hold Mode")
        }

        Section {
            effectRow(.vignette, "Spotlight", "Dims the screen around the pointer", .spotlight).searchAnchor("effects.spotlight")
            effectRow(.magnifier, "Magnifier", "A lens that magnifies the screen around the pointer", .magnifier).searchAnchor("effects.magnifier")
            effectRow(.ring, "Cursor ring", ringAlwaysOn ? "On all the time, so it is not one of the effects that take turns" : "A ring around the pointer, with its own magnifier", .ring)
            Text("A double click or double press cycles through the ticked effects, in this order. Open an effect's settings with its Settings button.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
        } header: {
            Text("Effects")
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

    private var ringAlwaysOn: Bool { store.config.ring.alwaysOn }

    /// One effect: whether it takes part in the cycle, a preview, and a way to its own settings.
    private func effectRow(_ effect: EffectKind, _ title: String, _ detail: String, _ page: Page) -> some View {
        let toggle = effectToggle(effect, title: title).disabled(effect == .ring && ringAlwaysOn)
        let buttons = HStack(spacing: 10) {
            Button("Preview") { actions.preview(effect) }
            Button { self.page = page } label: { Label("Settings", systemImage: "chevron.right").labelStyle(.titleAndIcon) }
        }
        // Wide: everything on one line. Narrow: the buttons stay on the line and the words move under it, so nothing is cut off.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                toggle
                Spacer(minLength: 8)
                Text(detail).perchFont(.caption).foregroundStyle(.perchSecondary).lineLimit(1).multilineTextAlignment(.trailing)
                buttons
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) { toggle; Spacer(minLength: 8); buttons }
                Text(detail).perchFont(.caption).foregroundStyle(.perchSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var spotlightSettings: some View {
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
    }

    @ViewBuilder private var magnifierSettings: some View {
        Section("Magnifier") {
            Picker("Lens shape", selection: store.effects(kind, \.magnifierShape)) {
                Text("Circle").tag(LensShape.circle)
                Text("Rounded square").tag(LensShape.roundedSquare)
                Text("Squircle").tag(LensShape.squircle)
                Text("Diamond").tag(LensShape.rhombus)
            }
            .pickerStyle(.segmented)
            Picker("Scroll wheel or two-finger scroll changes the zoom", selection: Binding(
                get: { effects.magnifierScrollMode },
                set: { m in store.config.updateEffects(for: kind) { $0.magnifierScrollMode = m; $0.magnifierScrollZoom = m == .whileOpen } })) {
                Text("Never").tag(ScrollZoomMode.off)
                Text("Only while Shift is held").tag(ScrollZoomMode.withShift)
                Text("Whenever the lens is open").tag(ScrollZoomMode.whileOpen)
            }
            SliderRow(title: "Size", value: store.effects(kind, \.magnifierDiameterPercent),
                      range: 10...100, step: 1, format: "%.0f%% of screen height", anchor: "magnifier.size")
            SliderRow(title: "Magnification", value: store.effects(kind, \.magnification),
                      range: 1.25...8, step: 0.25, format: "%.2fx",
                      help: "Logi Options+ is fixed at 2x.", anchor: "magnifier.magnification", defaultValue: EffectSettings().magnification)
            ColorPicker("Rim colour", selection: Binding(
                get: { effects.magnifierColor.color },
                set: { c in store.config.updateEffects(for: kind) { $0.magnifierColor = $0.magnifierColor.withColor(c) } }),
                        supportsOpacity: false)
            Toggle("Live: update as the screen changes", isOn: store.effects(kind, \.magnifierLive))
                .searchAnchor("magnifier.live")
            if effects.magnifierLive {
                SliderRow(title: "Frame rate", value: store.effects(kind, \.liveFrameRate),
                          range: 10...60, step: 5, format: "%.0f fps",
                          help: "Higher is smoother and uses more power. The lens follows the pointer instantly at any frame rate.")
                Toggle("Show the pointer inside the lens", isOn: store.effects(kind, \.lensShowsCursor))
            } else {
                Text("Off gives Logi's behaviour: a single frozen snapshot taken when the lens appears.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
    }

    /// Whether this mouse has settings of its own or is using the shared ones.
    private var ownSettingsBanner: some View {
        Section {
            if let kind {
                if store.config.hasOwnSettings(kind) {
                    HStack {
                        Label("These settings are just for the \(kind.title).", systemImage: "person.crop.circle.badge.checkmark")
                        Spacer()
                        Button("Use the Shared Settings") { store.config.clearOwnSettings(for: kind) }
                    }
                } else {
                    HStack {
                        Label("The \(kind.title) is using the shared settings. Change anything here and it gets its own.", systemImage: "person.2")
                            .foregroundStyle(.perchSecondary)
                        Spacer()
                        Button("Edit the Shared Settings") { nav.openEffects() }
                    }
                }
            } else {
                Label("These are the shared settings. Every mouse and the trackpad uses them until you change something on its own Effects page.",
                      systemImage: "person.2")
                    .foregroundStyle(.perchSecondary)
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
    @ObservedObject var nav: SettingsNavigation
    @State private var refresh = 0
    @State private var confirmReset = false
    @State private var appearance = AppearanceMode.saved
    @State private var loginState = LaunchAtLogin.state
    @State private var loginError: String?
    @State private var dockWhileOpen = DockPresence.enabled
    @State private var haptics = Haptics.enabled
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View { form }

    private var form: some View {
        Form {
            Section {
                permissionRow("Accessibility", granted: Permissions.accessibility,
                              detail: "Needed to intercept buttons and send shortcuts.", pane: .accessibility)
                    .searchAnchor("settings.permissions")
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
                .searchAnchor("settings.appearance")
            } header: {
                Text("Appearance")
            } footer: {
                Text("System follows macOS, including the automatic switch between light and dark.")
            }

            Section {
                MenuBarIconPicker()
                    .searchAnchor("settings.menubar")
                Toggle("Show Perch in the Dock while its window is open", isOn: Binding(get: { dockWhileOpen }, set: { dockWhileOpen = $0; DockPresence.enabled = $0 }))
                    .searchAnchor("settings.dock")
            } header: {
                Text("Menu bar and Dock")
            } footer: {
                Text("The picture in the menu bar changes straight away. The Dock icon only appears while a Perch window is open, and goes when the last one closes.")
            }

            Section {
                ColourSeedPicker()
                    .searchAnchor("settings.colour")
            } header: {
                Text("Colour")
            } footer: {
                Text("The colour Perch's windows are built from. System accent follows the accent colour in System Settings; the others stay the same whatever the Mac uses.")
            }

            Section {
                PaletteStylePicker()
                    .searchAnchor("settings.palette")
            } header: {
                Text("Palette style")
            } footer: {
                Text("Vivid keeps the colour at full strength. Soft is calmer, with a gentler accent and softer greys. It changes straight away, and works with every colour above.")
            }

            Section {
                InterfaceFontPicker()
                    .searchAnchor("settings.font")
            } header: {
                Text("Font")
            } footer: {
                Text("Changes the typeface in this window and the welcome window. The menu bar, toolbar and pop-up menus are drawn by macOS and keep the system font.")
            }

            Section {
                Toggle("Haptic feedback", isOn: Binding(get: { haptics }, set: { haptics = $0; Haptics.enabled = $0; if $0 { Haptics.snap() } }))
                    .searchAnchor("settings.haptic")
            } header: {
                Text("Feel")
            } footer: {
                Text("A light tap on a Force Touch trackpad when a value snaps to a step or its default, a quick action finishes, or you undo something. Never on every slider tick. A mouse or a Mac without a Force Touch trackpad feels nothing. This is separate from the haptic motor in an MX Master 3S, which is set on that mouse's own Settings page.")
            }

            Section("Startup") {
                Toggle("Open Perch at login", isOn: Binding(
                    get: { loginState == .on || loginState == .needsApproval },
                    set: { on in
                        loginError = LaunchAtLogin.set(on)
                        loginState = LaunchAtLogin.state
                    }))
                    .searchAnchor("settings.login")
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
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }

            Section("Configuration File") {
                HStack {
                    Button("Open in editor") { actions.openConfigFile() }
                    Button("Show in Finder") { actions.revealConfigFile() }
                }
                .searchAnchor("settings.config")
                Button("Reset everything to defaults…", role: .destructive) { confirmReset = true }
                    .searchAnchor("settings.reset")
                    .confirmationDialog("Reset all settings and buttons?", isPresented: $confirmReset) {
                        Button("Reset", role: .destructive) { actions.resetToDefaults() }
                    } message: {
                        Text("This replaces your button bindings and every setting with the defaults.")
                    }
            }
        }
        .formStyle(.grouped)
        .searchScroll()
        .pageHeader("Perch Settings", detail: "Permissions, appearance, the menu bar and Dock, the font, feel, and login.", nav: nav)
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
                Text(detail).perchFont(.caption).foregroundStyle(.perchSecondary)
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


/// How fast the pointer goes when slowed, for every mouse and the trackpad until one is given its own.
struct SharedPointerPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    let actions: SettingsActions

    var body: some View {
        Form {
            SlowPointerSection(kind: nil, store: store, actions: actions)
        }
        .formStyle(.grouped)
        .searchScroll()
        .pageHeader("Pointer Speed", detail: "Shared by every mouse and the trackpad until a device gets its own.", nav: nav)
    }
}

/// The wheel and the ball: direction, smooth scrolling and scroll mode, for every mouse until one is given its own choice.
struct SharedWheelPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation

    var body: some View {
        Form {
            ScrollDirectionSection(kind: nil, store: store)
            SmoothScrollSection(kind: nil, store: store)
            InertiaScrollSection(kind: nil, store: store)
            ScrollModeSection(kind: nil, store: store)
        }
        .formStyle(.grouped)
        .searchScroll()
        .pageHeader("Wheel & Scrolling", detail: "Shared by every mouse until one gets its own. Nothing here is written to a mouse.", nav: nav)
    }
}
