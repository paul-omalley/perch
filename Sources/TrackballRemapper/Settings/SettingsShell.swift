import AppKit
import RemapperCore
import SwiftUI

// The settings window's adaptive shell (Material 3 Expressive): one SwiftUI root in place of the old three native panes.
//
//   [navigation] [content: the page with its top app bar] [supporting pane, only where the page has detail, from expanded up]
//
// The navigation is a rail (icons with labels under them) at compact and medium widths, the expanded rail (labels beside the icons, the groups'
// headlines) at expanded and large, and the full drawer at extra large; which one, and every width, is `ShellLayout` (RemapperCore, tested). It holds
// the four places Home has (Home, Presenting, Shared settings, Your devices) and, inside a device's workspace, that device's pages in their groups,
// as the old sidebar did. Above it sits Search (Command-K). The page's own top app bar (title, back button, actions; it collapses as the page scrolls)
// is `PageHeader` for Perch's pages and `DeviceTopBar` for a device's.
//
// A page's detail (the Buttons page's chosen control, the old inspector pane) is a supporting pane beside the content from the expanded width up and a
// side sheet over it below that (call C5); no page depends on a third pane. Command-K shows the Material search view over everything, and keeps
// keyboard focus in its field until it closes; the side sheet keeps focus inside itself (its guards send Tab round to its Close button).
//
// Keyboard: Tab goes navigation (one stop: the arrow keys rove its items, Return or Space chooses), the search button, then the page's top app bar
// and the page, then the supporting pane. VoiceOver: the three columns are groups named "Navigation", "Content" and "Control details".

/// Where the shell's navigation can take you.
enum ShellDestination: Hashable, Sendable {
    case home
    case hub(HomeHub)
    /// One of the open device's pages (a tab change, as the old sidebar was).
    case page(DevicePage)
}

extension SettingsNavigation {
    /// Whether the page showing has detail to edit beside it. Only the Buttons page has (the control chosen on it), as the old inspector did.
    var pageHasDetail: Bool { device != nil && !showingGeneral && page == .buttons }

    /// Which navigation item is lit: the open device's page, the hub (or Home) a page belongs to, or Home.
    var shellSelection: ShellDestination? {
        switch screen {
        case .home: return .home
        case .hub(let h): return .hub(h)
        case .device: return .page(page)
        default: return hub.map { .hub($0) } ?? .home
        }
    }

    /// Goes where an item leads: Home and the hubs are moves (on the back stack); a device's page is a tab change inside the device.
    func go(_ destination: ShellDestination) {
        switch destination {
        case .home: goLanding()
        case .hub(let h): openHub(h)
        case .page(let p): page = p
        }
    }

    /// The lit item chosen again: from a page inside a hub, back to the hub itself (or to Home). A device's page is already where it leads.
    func reselect(_ destination: ShellDestination) {
        switch destination {
        case .home: if screen != .home { goLanding() }
        case .hub(let h): if screen != .hub(h) { openHub(h) }
        case .page: break
        }
    }

    /// The navigation's items: Home's four places, then the open device's pages in their groups.
    var shellItems: [NavigationItem<ShellDestination>] {
        var items: [NavigationItem<ShellDestination>] = [
            NavigationItem(id: .home, title: "Home", systemImage: "house", selectedSystemImage: "house.fill"),
            NavigationItem(id: .hub(.presenting), title: HomeHub.presenting.title, systemImage: "sparkles.rectangle.stack", selectedSystemImage: "sparkles.rectangle.stack.fill"),
            NavigationItem(id: .hub(.shared), title: HomeHub.shared.title, systemImage: "slider.horizontal.3"),
            NavigationItem(id: .hub(.devices), title: HomeHub.devices.title, systemImage: "computermouse", selectedSystemImage: "computermouse.fill"),
        ]
        if let kind = device, !showingGeneral {
            for section in SettingsPage.sections(for: kind) {
                for p in section.pages {
                    items.append(NavigationItem(id: .page(p), title: p.title, systemImage: p.symbol, section: section.heading ?? kind.title))
                }
            }
        }
        return items
    }
}

/// The whole settings window.
struct SettingsShell: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    let actions: SettingsActions
    /// The width laid out before the window has reported one (and the width of a picture).
    var initialWidth: CGFloat = 1280

    @State private var measured: CGFloat?
    @Environment(\.dynamicTypeSize) private var textSize
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let width = measured ?? initialWidth
        let mode = ShellLayout.mode(forWidth: width)
        let detail = ShellLayout.detail(forWidth: width, pageHasDetail: nav.pageHasDetail)
        let scale = PerchTypeScale.multiplier(for: PerchTextStep(textSize))
        let sheetShowing = nav.detailOpen && detail == .sideSheet
        HStack(spacing: 0) {
            ShellNavigationColumn(store: store, nav: nav, mode: mode, width: ShellLayout.navigationWidth(for: mode, textScale: scale))
            SettingsContentRoot(store: store, nav: nav, actions: actions, detail: detail)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Content")
            if detail == .supportingPane, !nav.paneHidden {
                ShellSupportingPane(store: store, nav: nav)
                    .frame(width: ShellLayout.supportingPaneWidth(forWidth: width))
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        // Behind everything, so a control wins; an empty spot of the title bar strip zooms the window on a double-click (see TitleBarStrip.swift).
        .titleBarDoubleClick()
        .animation(reduceMotion ? PerchMotion.reducedFade : PerchMotion.animation(.defaultSpatial), value: detail == .supportingPane && !nav.paneHidden)
        // While the side sheet shows, the shell behind it is out of the window's key view loop (disabled), so Tab goes round the sheet alone, native
        // controls and all; the sheet then needs no focus guards (see `MaterialSheet.trapsFocus`). Focus goes back to the opener when it closes.
        .disabled(sheetShowing)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in if new > 0, measured != new { measured = new } }
        .materialSheet(isPresented: Binding(get: { sheetShowing }, set: { nav.detailOpen = $0 }),
                       kind: .side, title: ControlInspector.title(store: store, nav: nav), trapsFocus: false) {
            ControlInspector(store: store, nav: nav)
                .background { ShellEnvironmentProbe(place: "side sheet") }
        }
        .modifier(ShellSearchOverlay(store: store, nav: nav))
        .toastHost()
        // The hidden way to the components gallery. A button that is never seen, never focused and never read out: only its shortcut is live.
        .background { MaterialGalleryShortcut { nav.openGallery() } }
        // Outermost, so the side sheet and the search view (overlays added by the modifiers above, outside the HStack) get the real closure too: the
        // inspector's haptic pattern previews play through it (review I1: inside, the sheet got the default that does nothing).
        .environment(\.playHaptic, actions.playHaptic)
        // What the connected haptic devices can play, for the Haptic pulse editor (one not yet read offers everything).
        .environment(\.hapticOffered, HapticPattern.offered(devices: store.logitechStatuses.filter(\.hasHaptics).map(\.hapticCapabilities)))
        // The side sheet belongs to a narrow window and to the Buttons page: it goes when either does (the pane takes over in a wide window).
        .onChange(of: detail) { _, now in if now != .sideSheet, nav.detailOpen { nav.detailOpen = false } }
        .onChange(of: nav.pageHasDetail) { _, has in if !has, nav.detailOpen { nav.detailOpen = false } }
    }
}

// MARK: - Navigation

/// The rail, the expanded rail or the drawer, with Search above it. One Tab stop for the items (they rove), one for Search.
struct ShellNavigationColumn: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    let mode: ShellLayout.Mode
    let width: CGFloat

    /// The room left at the top for the window's close, minimise and zoom buttons (the title bar is part of the content).
    static let titleBarClearance: CGFloat = MaterialNavigationMetrics.railTopSpace

    var body: some View {
        let items = nav.shellItems
        let selection = Binding<ShellDestination?>(get: { nav.shellSelection }, set: { if let d = $0 { nav.go(d) } })
        ScrollView(.vertical) {
            switch mode {
            case .rail:
                // The rail keeps its own 44 points at the top, which is where the window's buttons sit.
                MaterialNavigationRail(items: items, selection: selection, label: "Navigation", onReselect: { nav.reselect($0) }) {
                    MaterialIconButton(systemImage: "magnifyingglass", label: "Search", style: .tonal, size: .small) { nav.openPalette() }
                        .help("Search settings, actions and devices   \u{2318}K")
                }
            case .railExpanded, .drawer:
                VStack(alignment: .leading, spacing: 0) {
                    MaterialSearchBar(text: .constant(""), placeholder: "Search", label: "Search", shortcutHint: "\u{2318}K", onActivate: { nav.openPalette() })
                        .help("Search settings, actions and devices   \u{2318}K")
                        .padding(.horizontal, MaterialNavigationMetrics.drawerItemInset)
                    MaterialNavigationDrawer(items: items, selection: selection, label: "Navigation", width: width, onReselect: { nav.reselect($0) })
                    if let kind = nav.device, !nav.showingGeneral {
                        ShellDeviceCard(kind: kind, store: store)
                            .padding(.horizontal, MaterialNavigationMetrics.drawerItemInset + 4)
                            .padding(.vertical, 12)
                    }
                }
                .padding(.top, Self.titleBarClearance)
            }
        }
        .scrollIndicators(.automatic)
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.material(MaterialNavigationMetrics.containerRole))
        .ignoresSafeArea(edges: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigation")
    }
}

/// The open device in the drawer: its picture, and whether it is connected (what the old sidebar's card showed).
struct ShellDeviceCard: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @ObservedObject private var trackpad = TrackpadService.shared
    /// Observed so "Connected over Bluetooth" follows the keyboard's transport live (the old sidebar card did the same; review minor 2).
    @ObservedObject private var keyboards = KeyboardService.shared
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(spacing: 6) {
            DevicePicture(kind: kind).frame(height: 88)
            if kind.isTrackpad {
                TrackpadStatusChip(service: trackpad)
            } else {
                Text(DeviceTopBar.status(kind: kind, store: store))
                    .font(interfaceFont.materialFont(.labelMedium))
                    .foregroundStyle(.material(.onSurfaceVariant))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The device's top app bar

/// The small top app bar over a device's pages: the back button, the page's name with the device (and how it is connected) under it, the app picker on
/// the pages whose buttons can differ by app, and, on the Buttons page, the button that shows the chosen control's detail.
struct DeviceTopBar: View {
    let kind: DeviceKind
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject var store: SettingsStore
    let detail: MaterialInspectorPresentation?
    /// Observed so the subtitle's connection follows a keyboard's transport live (see `ShellDeviceCard`).
    @ObservedObject private var keyboards = KeyboardService.shared
    /// The detail button's focus: the side sheet disables the shell behind it, which drops SwiftUI's focus, so when the sheet closes focus is put back here.
    @FocusState private var detailFocused: Bool

    /// "Connected · 80%", "Not connected", "Connected over Bluetooth. Plug in to change keys."
    static func status(kind: DeviceKind, store: SettingsStore) -> String {
        let status = store.logitechStatuses.first { $0.kind == kind }
        let base = status?.connection
            ?? KeyboardService.shared.wirelessTransport(for: kind).map { "Connected over \($0). Plug in to change keys." }
            ?? (store.isConnected(kind) ? "Connected" : "Not connected")
        return status?.batteryPercent.map { "\(base) \u{00B7} \($0)%" } ?? base
    }

    var body: some View {
        let ball = LinkedDevices.isTrackballPage(nav.page, in: kind) ? " \u{00B7} \(LinkedDevices.trackballHeading)" : ""
        let subtitle = kind.isTrackpad ? "\(kind.title)\(ball)" : "\(kind.title)\(ball) \u{00B7} \(Self.status(kind: kind, store: store))"
        let scoped = nav.page == .buttons || nav.page == .trackpad
        MaterialTopAppBar(
            title: nav.page.title, subtitle: subtitle,
            navigationIcon: MaterialAppBarAction(systemImage: "arrow.left", label: "Back to \(nav.backTitle)") { nav.back() },
            actions: detailAction.map { [$0] } ?? [],
            style: .small,
            trailingContent: scoped ? AnyView(ScopeMenus(store: store)) : nil)
            .onChange(of: nav.detailOpen) { was, now in
                guard was, !now, detail == .sideSheet else { return }
                // A moment after the shell is enabled again, and once more in case the first is too early.
                for delay in [0.08, 0.25] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { if !nav.detailOpen { detailFocused = true } } }
            }
    }

    private var detailAction: MaterialAppBarAction? {
        switch detail {
        case .sideSheet?:
            return MaterialAppBarAction(id: "detail", systemImage: "sidebar.right", label: "Edit the chosen control", focus: $detailFocused) { nav.detailOpen = true }
        case .supportingPane?:
            return MaterialAppBarAction(id: "detail", systemImage: "sidebar.right", label: nav.paneHidden ? "Show the control's details" : "Hide the control's details") {
                nav.paneHidden.toggle()
            }
        case nil:
            return nil
        }
    }
}

// MARK: - The supporting pane

/// The chosen control's detail beside the Buttons page, from the expanded width up: a rounded pane on the low container, with its own title row.
struct ShellSupportingPane: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @PerchTypeface private var interfaceFont

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MaterialCorner.large.radius(forHeight: 0), style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(ControlInspector.title(store: store, nav: nav))
                    .font(interfaceFont.materialFont(MaterialSheetMetrics.titleRole))
                    .foregroundStyle(.material(.onSurface))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                MaterialIconButton(systemImage: "sidebar.right", label: "Hide the control's details", style: .standard, size: .small) { nav.paneHidden = true }
            }
            .padding(.leading, 20).padding(.trailing, 8)
            .frame(minHeight: MaterialSheetMetrics.headerHeight)
            ControlInspector(store: store, nav: nav)
                .background { ShellEnvironmentProbe(place: "supporting pane") }
        }
        .background(shape.fill(.material(MaterialSheetMetrics.container(kind: .side))))
        .clipShape(shape)
        .padding(.vertical, 8)
        .padding(.trailing, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Control details")
    }
}

// MARK: - Command-K

/// The Material search view over the whole window while `nav.paletteOpen`: everything behind it takes no click and is hidden from VoiceOver, its field
/// keeps keyboard focus (Tab and Shift-Tab stay in it), and when it closes focus goes back to where it was.
private struct ShellSearchOverlay: ViewModifier {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @State private var focusReturn = MaterialFocusReturn()
    @State private var viewBox = MaterialViewBox()
    @MaterialReduceMotion private var reduceMotion

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!nav.paletteOpen)
            .accessibilityHidden(nav.paletteOpen)
            .background(MaterialViewReader(box: viewBox).allowsHitTesting(false))
            .overlay {
                if nav.paletteOpen {
                    SearchPaletteHost(store: store, nav: nav)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                        .zIndex(2)
                }
            }
            .animation(reduceMotion ? PerchMotion.reducedFade : PerchMotion.state, value: nav.paletteOpen)
            .onChange(of: nav.paletteOpen) { _, open in
                if open { focusReturn.capture(in: viewBox.window) } else { focusReturn.restore() }
            }
    }
}

extension ControlInspector {
    /// The detail's title: the chosen control's name.
    @MainActor static func title(store: SettingsStore, nav: SettingsNavigation) -> String {
        store.layout.controls.first { $0.trigger == nav.selected }?.name ?? "Control"
    }
}

/// For the shell check only: reads the environment where the inspector is drawn and hands it to `ShellEnvironmentProbe.inspect`, so the check can prove
/// the side sheet and the pane get the real haptic closure. Draws nothing; `inspect` is nil in the app, so it does nothing there.
struct ShellEnvironmentProbe: View {
    let place: String
    nonisolated(unsafe) static var inspect: ((String, EnvironmentValues) -> Void)?
    @Environment(\.self) private var environment

    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onAppear { Self.inspect?(place, environment) }
    }
}
