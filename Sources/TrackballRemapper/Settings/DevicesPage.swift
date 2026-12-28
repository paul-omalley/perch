import AppKit
import RemapperCore
import SwiftUI
import UniformTypeIdentifiers

/// Home: the hubs (`HomeHub`) with a line on what each is doing, and a row of quick switches for the things
/// you flip all day. Choosing a hub opens its page; a device can be opened straight from its card.
struct HomeView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var keyboards = KeyboardService.shared
    private let columns = [GridItem(.adaptive(minimum: 230, maximum: 300), spacing: 16)]

    var body: some View {
        switch nav.hub {
        case nil: landing
        case .input?:
            HubPage(title: SearchCatalog.input, detail: "What every mouse and keyboard starts from, and tools to check them.", nav: nav) {
                HubGroup("Pointer") {
                    HubTile("Pointer Speed", "How fast the pointer goes when slowed", "cursorarrow.motionlines") { nav.openPointer() }
                    HubTile("Wheel & Scrolling", "Direction, smooth scrolling and ball scroll", "arrow.up.and.down.circle") { nav.openWheel() }
                    HubTile("Pointer tools", "Cursor wrap, auto hide and Mouse Jump", "cursorarrow.rays") { nav.openPresenting(.pointerTools) }
                    HubTile("Find my pointer", "Double tap a key to light up where the pointer is", "flashlight.on.fill") { nav.openPresenting(.pointerTools, anchor: "find.toggle") }
                }
                HubGroup("Keys") {
                    HubTile("Keyboard", "Make Caps Lock or another key a Hyper key", "keyboard.badge.ellipsis") { nav.openPresenting(.keyboard) }
                    HubTile("Macros", "Lists of keys, text and clicks a button can play", "list.bullet.rectangle") { nav.openMacros() }
                    HubTile("Key Tester", "See every key, repeat speed and bouncing on any keyboard", "keyboard.badge.eye") { nav.openKeyTester() }
                    HubTile("Typing Test", "Words a minute, accuracy and the keys you miss", "text.cursor") { nav.openTypingTest() }
                }
            }
        case .presenting?:
            HubPage(title: SearchCatalog.presenting, detail: "Tools for showing your screen.", nav: nav) {
                HubGroup("Screen tools") {
                    HubTile("Effects", "Spotlight, magnifier and the cursor ring", "circle.dashed") { nav.openEffects() }
                    HubTile("Zoom and Draw", "Zoom, pan and draw on a still of the screen, and a break timer", "plus.magnifyingglass") { nav.openPresenting(.zoomDraw) }
                    HubTile("Teleprompter", "Your script over everything, at your pace or following your voice", "text.alignleft") { nav.openPresenting(.teleprompter) }
                    HubTile("Talk Timer", "Countdown timer with haptic pacing cues and a private pill", "stopwatch") { nav.openPresenting(.talkTimer) }
                }
                HubGroup("Camera, keys and setups") {
                    HubTile("Mirror", "Your camera in a small window over everything", "person.crop.circle") { nav.openPresenting(.mirror) }
                    HubTile("Keystrokes", "Key caps on screen and keyboard sounds", "keyboard") { nav.openKeystrokes() }
                    HubTile("Scenes", "Switch a bundle of presenting tools and audio devices, then restore everything", "sparkles") { nav.openPresenting(.scenes) }
                }
            }
        case .desktop?:
            HubPage(title: SearchCatalog.desktop, detail: "Arrange windows, tidy the desktop and keep the Mac awake.", nav: nav) {
                HubGroup("Windows") {
                    HubTile("Workspaces", "Open a set of apps and put their windows in place", "rectangle.3.group") { nav.openPresenting(.workspaces) }
                    HubTile("Always On Top", "Float a live copy of a window above the rest", "pin") { nav.openPresenting(.alwaysOnTop) }
                }
                HubGroup("Screen and power") {
                    HubTile("Hide Desktop", "Cover the desktop icons with your wallpaper", "rectangle.dashed") { nav.openPresenting(.desktop, anchor: "desktop.hide") }
                    HubTile("Focus Dim", "Dim everything but the window you are working in", "moon") { nav.openPresenting(.desktop, anchor: "dim.toggle") }
                    HubTile("Keep Awake", "Stop the Mac sleeping, for a time or until you say", "cup.and.saucer") { nav.openPresenting(.keepAwake) }
                }
            }
        case .media?:
            HubPage(title: SearchCatalog.media, detail: "Speakers, microphones and monitors.", nav: nav) {
                HubGroup(nil) {
                    HubTile("Audio", "Switch the speaker and microphone, and keep a device muted", "speaker.wave.2") { nav.openPresenting(.audio) }
                    HubTile("Desk KVM", "Monitor brightness, contrast, input switching and opt-in Easy-Switch", "display.2") { nav.openPresenting(.deskKvm) }
                }
            }
        case .perch?:
            HubPage(title: SearchCatalog.perch, detail: "Automation, backup and Perch's own settings.", nav: nav) {
                HubGroup(nil) {
                    HubTile("Automation", "Stream Deck, Shortcuts, scripts and links", "bolt.horizontal") { nav.openAutomation() }
                    HubTile("Backup & Sync", "Back up, and keep your Macs in step", "arrow.triangle.2.circlepath") { nav.openBackup() }
                    HubTile("Perch Settings", "Permissions, appearance and startup", "gearshape") { nav.openPerchSettings() }
                }
            }
        case .devices?:
            devicesHub
        }
    }

    // MARK: Home

    private var connected: [DeviceKind] { store.knownDevices.filter { store.isConnected($0) } }
    private var away: [DeviceKind] { store.knownDevices.filter { !store.isConnected($0) } }

    private var landing: some View { HomeLanding(store: store, nav: nav) }

    /// A new mouse or keyboard Perch has found: shown here and on Home so it is not missed (tonal cards, Home's attention card treatment).
    @ViewBuilder private var newDeviceBanners: some View {
        if !store.pendingMice.isEmpty || !keyboards.unknown.isEmpty {
            HubSectionTitle("New devices found")
            VStack(spacing: 12) {
                ForEach(store.pendingMice, id: \.self) { mouse in PendingMouseCard(mouse: mouse, store: store) }
                ForEach(keyboards.unknown) { board in PendingKeyboardCard(board: board) }
            }
        }
    }

    // MARK: Your devices

    private var devicesHub: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 12) { ConflictBanners(store: store, kind: nil) }
                newDeviceBanners

                // The trackpad is always listed, so "no devices" is about everything else.
                if store.knownDevices.allSatisfy(\.isTrackpad) && store.pendingMice.isEmpty && keyboards.unknown.isEmpty {
                    DevicesEmptyState()
                }
                if !connected.isEmpty { section("Connected", connected) }
                if !away.isEmpty { section("Not connected", away) }

                if store.ignoredCount > 0 {
                    MaterialButton(title: "Offer \(store.ignoredCount) ignored device\(store.ignoredCount == 1 ? "" : "s") again", systemImage: "arrow.uturn.backward", style: .text) {
                        store.showIgnoredAgain()
                    }
                }
            }
            .perchAnimation(PerchMotion.state, value: store.connectedDevices)
            .onAppear { TrackpadService.shared.refreshPresence() }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: ShellLayout.contentMaxWidth(for: .hub), alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageHeader("Your devices", detail: "Choose a device to change its settings, buttons and effects.", nav: nav, column: ShellLayout.headerColumn(for: .hub, side: 28), side: 56)
    }

    /// A titled grid of cards. Devices move between "Connected" and "Not connected" as they are plugged in or removed.
    private func section(_ title: String, _ kinds: [DeviceKind]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HubSectionTitle(title)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                ForEach(kinds, id: \.self) { kind in
                    DeviceCard(kind: kind, store: store) { nav.open(kind) }
                        .transition(.opacity)
                }
            }
        }
        .padding(.top, 12)
    }
}

/// A section's title on a hub page: title medium, on surface, a heading for VoiceOver.
private struct HubSectionTitle: View {
    let title: String
    @PerchTypeface private var interfaceFont
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(interfaceFont.materialFont(.titleMedium)).foregroundStyle(.material(.onSurface))
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 8)
    }
}

/// No mice or keyboards yet: a calm card that says what Perch looks for.
private struct DevicesEmptyState: View {
    @PerchTypeface private var interfaceFont
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "computermouse").font(.system(size: 36, weight: .regular))
                .foregroundStyle(.material(.onPrimaryContainer))
                .frame(width: 72, height: 72)
                .background(.material(.primaryContainer), in: Circle())
                .accessibilityHidden(true)
            Text("No mice or keyboards found").font(interfaceFont.materialFont(.titleLarge)).foregroundStyle(.material(.onSurface))
            Text("Plug in a receiver or switch a device on. Perch finds ELECOM trackballs and Logitech devices on a Lightspeed or Bolt receiver, or Bluetooth.")
                .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(.material(.surfaceContainerLow), in: RoundedRectangle(cornerRadius: DeviceMaterialMetrics.cardCorner.radius(forHeight: 0), style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A hub's page: its title and a grid of tiles.
private struct HubPage<Content: View>: View {
    let title: String
    let detail: String
    @ObservedObject var nav: SettingsNavigation
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                content
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: ShellLayout.contentMaxWidth(for: .hub), alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageHeader(title, detail: detail, nav: nav, column: ShellLayout.headerColumn(for: .hub, side: 28), side: 56)
    }
}

/// A group of tiles under a quiet heading, so a hub with many tools reads in pieces (Screen tools, Keep running, Camera and keys, Windows).
private struct HubGroup<Content: View>: View {
    let title: String?
    @ViewBuilder var content: Content
    @PerchTypeface private var interfaceFont

    init(_ title: String?, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title).font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(.material(.onSurfaceVariant))
                    .padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 460), spacing: 12)], alignment: .leading, spacing: 12) { content }
        }
    }
}

/// A tile on a hub page: a card on the standard container (large corners) with its symbol in a primary container shape that turns from a rounded
/// square to a circle under the pointer, focus or a press (Home's hub cards do the same), a state layer, and the focus ring.
private struct HubTile: View {
    let title: String
    let detail: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) {
        self.title = title; self.detail = detail; self.symbol = symbol; self.action = action
    }

    var body: some View {
        Button(action: action) { Color.clear.frame(height: 84) }
            .buttonStyle(MaterialStatefulButtonStyle { state in HubTileVisual(title: title, detail: detail, symbol: symbol, state: state) })
            .materialKeyboardActivation(action: action)
            .materialAccessibility(.button(label: "\(title). \(detail)"))
    }
}

private struct HubTileVisual: View {
    let title: String
    let detail: String
    let symbol: String
    let state: MaterialControlState
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MaterialCorner.large.radius(forHeight: 0), style: .continuous)
        let active = state.hovered || state.focused || state.pressed
        let iconCorner = HomeHubMetrics.iconCorner(active: active, reduceMotion: reduceMotion).radius(forHeight: 44)
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                .foregroundStyle(material.color(HomeHubMetrics.icon))
                .frame(width: 44, height: 44)
                .background(material.color(HomeHubMetrics.iconContainer), in: RoundedRectangle(cornerRadius: iconCorner, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(interfaceFont.materialFont(.titleSmall)).foregroundStyle(material.color(.onSurface))
                Text(detail).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: 84, alignment: .leading)
        .background(material.color(.surfaceContainer), in: shape)
        .overlay { shape.fill(material.color(.onSurface)).opacity(state.layerOpacity).allowsHitTesting(false) }
        .overlay { if state.focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: MaterialCorner.large.radius(forHeight: 0) + MaterialControlMetrics.ringPad, style: .continuous)) } }
        .animation(reduceMotion ? nil : PerchMotion.morph, value: active)
        .materialEffects(.fastEffects, value: state.interaction)
    }
}

/// A device Perch has just found, on Home and on Your devices: Home's tonal attention card in the new device tone (primary container, 28 corners), its
/// symbol, name and what Perch knows, the main step as the card's own filled button and the others as text buttons in the card's colours. Wide: the
/// buttons sit beside the words; narrow (under 560, as Home's cards): under them.
struct PendingDeviceCard<Buttons: View>: View {
    let symbol: String
    let title: String
    let detail: String
    var busy = false
    @ViewBuilder var buttons: Buttons
    @Environment(\.material) private var material
    @Environment(\.colorSchemeContrast) private var contrast
    @PerchTypeface private var interfaceFont
    @State private var width: CGFloat = 0

    var body: some View {
        let tone = HomeAttentionTone.newDevice
        let shape = RoundedRectangle(cornerRadius: HomeAttentionTone.corner.radius(forHeight: 0), style: .continuous)
        let words = HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium)).frame(width: 28, height: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(interfaceFont.materialFont(.titleMedium))
                Text(detail).font(interfaceFont.materialFont(.bodyMedium)).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
        .foregroundStyle(material.color(tone.content))
        let row = HStack(spacing: 4) {
            if busy { ProgressView().controlSize(.small).tint(material.color(tone.content)).padding(.trailing, 6) }
            buttons
        }.fixedSize()
        Group {
            if width == 0 || width >= 560 {
                HStack(alignment: .center, spacing: 16) { words; row }
            } else {
                VStack(alignment: .leading, spacing: 12) { words; HStack { Spacer(); row } }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .padding(.leading, 20).padding(.trailing, 16).padding(.vertical, 16)
        .background(material.color(tone.container), in: shape)
        .overlay { if contrast == .increased { shape.strokeBorder(material.color(.outline), lineWidth: 1) } }
        .accessibilityElement(children: .contain)
    }
}

/// A text button in a pending card's own colours (the card's content colour, a state layer of it, the focus ring): the card's lesser steps.
struct CardTextButton: View {
    let title: String
    var tone: HomeAttentionTone = .newDevice
    let action: () -> Void

    var body: some View {
        Button(action: action) { Color.clear.frame(width: 1, height: MaterialButtonMetrics.height(for: .small)) }
            .buttonStyle(MaterialStatefulButtonStyle { state in CardTextVisual(title: title, tone: tone, state: state) })
            .materialKeyboardActivation(action: action)
            .materialAccessibility(.button(label: title))
    }
}

private struct CardTextVisual: View {
    let title: String
    let tone: HomeAttentionTone
    let state: MaterialControlState
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        let height = MaterialButtonMetrics.height(for: .small)
        let shape = Capsule()
        Text(title)
            .font(interfaceFont.materialFont(MaterialButtonMetrics.textRole(for: .small)))
            .foregroundStyle(material.color(state.disabled ? .onSurface : tone.content).opacity(state.disabled ? 0.38 : 1))
            .padding(.horizontal, 12)
            .frame(minHeight: height)
            .overlay { shape.fill(material.color(tone.content)).opacity(state.layerOpacity).allowsHitTesting(false) }
            .overlay { if state.focused { MaterialFocusRing(shape: Capsule()) } }
            .materialEffects(.fastEffects, value: state.interaction)
    }
}

/// A VIA keyboard that is plugged in but has no definition yet: its keys can be read once Perch has one.
struct PendingKeyboardCard: View {
    let board: UnknownBoard
    @State private var searching = false
    @State private var message: String?

    var body: some View {
        PendingDeviceCard(symbol: "keyboard", title: board.name,
                          detail: message ?? "Perch needs this keyboard's VIA definition to show and change its keys.", busy: searching) {
            CardTextButton(title: "Choose File…") { chooseFile() }.disabled(searching)
            AttentionFixButton(title: "Find Online", tone: .newDevice) { findOnline() }.disabled(searching)
                .help("Looks for it in VIA's public list of keyboards (github.com/the-via/keyboards).")
        }
    }

    private func findOnline() {
        searching = true; message = "Looking in VIA's public list…"
        Task { @MainActor in
            defer { searching = false }
            do {
                let data = try await KeyboardDefinitionFinder.find(name: board.name, maker: board.maker, vendorID: board.vendorID, productID: board.productID)
                apply(data)
            } catch { message = error.localizedDescription }
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose the VIA definition (.json) for \(board.name)."
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        apply(data)
    }

    private func apply(_ data: Data) {
        do {
            if let ids = VIADefinition.usbIDs(in: data), ids.vendorID != board.vendorID || ids.productID != board.productID {
                message = "That definition is for a different keyboard."; return
            }
            try KeyboardDefinitions.install(data, vendorID: board.vendorID, productID: board.productID)
            KeyboardService.shared.definitionAdded(vendorID: board.vendorID, productID: board.productID)
        } catch { message = "That file isn't a VIA keyboard definition." }
    }
}

/// A mouse that is plugged in but not set up. It stays quiet until you choose to add it.
struct PendingMouseCard: View {
    let mouse: DetectedMouse
    @ObservedObject var store: SettingsStore
    @State private var settingUp = false

    var body: some View {
        PendingDeviceCard(symbol: "computermouse", title: mouse.name,
                          detail: "\(mouse.maker.isEmpty ? "Unknown maker" : mouse.maker) · \(mouse.buttonCount) buttons\(mouse.hasScrollWheel ? " · scroll wheel" : "") · \(mouse.transport)") {
            CardTextButton(title: "Ignore") { store.ignore(mouse) }
                .help("This isn't a mouse for Perch to manage (a keyboard with mouse keys, for example). It won't be offered again.")
            CardTextButton(title: "Not Now") { store.dismissedMice.insert(mouse.kind) }
            AttentionFixButton(title: "Set Up…", tone: .newDevice) { settingUp = true }
        }
        .materialNativeSheet(isPresented: $settingUp, title: MouseSetupSheet.title(editing: nil)) {
            MouseSetupSheet(store: store, detected: mouse, editing: nil) { settingUp = false }
        }
    }
}

/// A device on Your devices: a card on the standard container (extra large corners) with the product picture on a lower panel, its name, and how it is
/// connected (a primary dot, or the outline colour when away; the words say which), its battery (in error under 20 percent, with the number). The whole
/// card is one button: hover and focus outline it in primary, a press washes it.
private struct DeviceCard: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    let open: () -> Void

    var body: some View {
        Button(action: open) { Color.clear.frame(height: 240) }
            .buttonStyle(MaterialStatefulButtonStyle { state in DeviceCardVisual(kind: kind, store: store, state: state) })
            .materialKeyboardActivation(action: open)
            .materialAccessibility(.button(label: "\(kind.title), \(DeviceCardVisual.subtitle(kind: kind, store: store))"))
            .accessibilityHint("Opens this device's settings")
    }
}

private struct DeviceCardVisual: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    let state: MaterialControlState
    @ObservedObject private var trackpad = TrackpadService.shared
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    private var status: LogitechDeviceStatus? { store.logitechStatuses.first { $0.kind == kind } }
    private var connected: Bool { store.isConnected(kind) }

    @MainActor static func subtitle(kind: DeviceKind, store: SettingsStore) -> String {
        if let status = store.logitechStatuses.first(where: { $0.kind == kind }) { return status.connection + (status.batteryPercent.map { ", battery \($0) percent" } ?? "") }
        if let t = KeyboardService.shared.wirelessTransport(for: kind) { return "Connected over \(t)" }
        return store.isConnected(kind) ? "Connected" : "Not connected"
    }

    var body: some View {
        let corner = DeviceMaterialMetrics.cardCorner.radius(forHeight: 0)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let active = state.hovered || state.focused
        VStack(spacing: 12) {
            DevicePicture(kind: kind)
                .frame(height: 140)
                .opacity(connected ? 1 : 0.5)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(material.color(.surfaceContainerLow), in: RoundedRectangle(cornerRadius: corner - 10, style: .continuous))
                .scaleEffect(active && !reduceMotion ? 1.02 : 1)
            VStack(spacing: 4) {
                Text(kind.title).font(interfaceFont.materialFont(.titleMedium)).foregroundStyle(material.color(.onSurface)).lineLimit(1)
                if kind.isTrackpad {
                    TrackpadStatusChip(service: trackpad)
                } else {
                    HStack(spacing: 6) {
                        Circle().fill(material.color(connected ? DeviceMaterialMetrics.connectedDot : DeviceMaterialMetrics.awayDot)).frame(width: 8, height: 8)
                        Text(status?.connection ?? Self.subtitle(kind: kind, store: store)).foregroundStyle(material.color(.onSurfaceVariant))
                        if let pct = status?.batteryPercent {
                            let low = pct < 20 && !(status?.charging ?? false)
                            Image(systemName: (status?.charging ?? false) ? "battery.100percent.bolt" : "battery.50percent")
                                .foregroundStyle(material.color(low ? DeviceMaterialMetrics.lowBattery : .onSurfaceVariant))
                            Text("\(pct)%").monospacedDigit().foregroundStyle(material.color(low ? DeviceMaterialMetrics.lowBattery : .onSurfaceVariant))
                        }
                    }
                    .font(interfaceFont.materialFont(.bodySmall))
                    .lineLimit(1)
                }
            }
        }
        .padding(10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, minHeight: 240)
        .background(material.color(DeviceMaterialMetrics.cardTier.role), in: shape)
        .overlay { shape.fill(material.color(.onSurface)).opacity(state.pressed ? state.layerOpacity : 0).allowsHitTesting(false) }
        .overlay {
            shape.strokeBorder(material.color(DeviceMaterialMetrics.cardHoverOutline), lineWidth: state.focused ? MaterialStateLayer.focusRingThickness : 2)
                .opacity(active ? 1 : 0)
        }
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: active)
        .materialEffects(.fastEffects, value: state.interaction)
    }
}

/// The product picture, cropped to the mouse, or its symbol when there is none.
struct DevicePicture: View {
    let kind: DeviceKind

    var body: some View {
        if kind.isTrackpad {
            TrackpadIllustration()
        } else if kind.isKeyboard {
            KeyboardGlyph(kind: kind)
        } else if let image = VendorArt.cropped(for: DeviceLayout.layout(for: kind)) {
            Image(nsImage: image).resizable().scaledToFit()
                .materialElevation(6)
        } else {
            Image(systemName: kind.symbol).font(.system(size: 54)).foregroundStyle(.material(.onSurfaceVariant))
        }
    }
}

// MARK: - One device's settings

/// A device's Settings page in Material sections. The four wheel sections at the end (direction, smooth scrolling, inertia, ball scroll) are the ones the
/// Wheel & Scrolling page shows for every mouse, here for this one.
struct DeviceSettingsPage: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    let actions: SettingsActions

    private var status: LogitechDeviceStatus? { store.logitechStatuses.first { $0.kind == kind } }

    var body: some View {
        MaterialSettingsPage {
            ConflictBanners(store: store, kind: kind)

            if !kind.isBuiltIn { RegisteredMouseSection(kind: kind, store: store) }

            if let status {
                LogitechDeviceSection(store: store, status: status, actions: actions)
            } else if kind.isLogitech {
                MaterialSettingsSection(kind.title) {
                    MaterialListItem(headline: "Not connected", supporting: "Press a button or move it to wake it, or plug in its receiver.", leading: {
                        MaterialListIcon(systemImage: "moon.zzz")
                    })
                }
            } else if kind.isBuiltIn {
                MaterialSettingsSection("ELECOM \(kind.title)", footer: "ELECOM's pointer speed and buttons are set by the mouse itself and Perch's Buttons page. The settings below are Perch's.") {
                    MaterialListItem(headline: store.connectedDevices.contains(kind)
                                     ? (store.deviceSummary == "No ELECOM device found" ? "Connected" : store.deviceSummary)
                                     : "Not connected", leading: {
                        MaterialListIcon(systemImage: kind.symbol)
                    })
                }
            }

            if kind == .istPro { IstProResolutionSection(store: store, actions: actions) }
            else if !kind.isLogitech, kind.isBuiltIn { ElecomResolutionNote(kind: kind) }

            if kind.hasScrollWheel { ScrollDirectionSection(kind: kind, store: store) }
            if kind.hasScrollWheel { SmoothScrollSection(kind: kind, store: store) }
            if kind.hasScrollWheel { InertiaScrollSection(kind: kind, store: store) }
            if kind.isTrackball { ScrollModeSection(kind: kind, store: store) }
        }
    }
}

/// What Perch knows about a mouse it learned from USB, with a way to rename it or forget it.
private struct RegisteredMouseSection: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @State private var editing = false

    private var traits: DeviceTraits? { _ = store.registryRevision; return kind.traits }
    private var isKeyboardTrackball: Bool { LinkedDevices.keyboard(of: kind) != nil }

    var body: some View {
        MaterialSettingsSection(kind.title, footer: isKeyboardTrackball
                 ? "This is the trackball of the keyboard, set up with it. Buttons, scroll direction and pointer speed work on it; settings stored inside the keyboard are on its Keys page."
                 : "Perch knows this mouse from what it reports over USB. Buttons, scroll direction and pointer speed work on it; settings stored inside the mouse (resolution, onboard profiles) are not available for it.") {
            MaterialListItem(headline: store.connectedDevices.contains(kind) ? "Connected" : "Not connected", leading: { MaterialListIcon(systemImage: "computermouse") })
            if let t = traits {
                MaterialValueItem(title: "Made by", value: t.maker.isEmpty ? "Unknown" : t.maker)
                MaterialValueItem(title: "USB ID", value: String(format: "%04X:%04X", t.vendorID, t.productID))
                MaterialValueItem(title: "Buttons", value: "\(t.buttonCount)")
                MaterialValueItem(title: "Details from", value: t.source)
            }
            MaterialActionsBlock {
                MaterialButton(title: "Edit Details…", systemImage: "pencil", style: .tonal) { editing = true }
                // A keyboard's trackball is set up with its keyboard, so forgetting it would only set it up again.
                if !isKeyboardTrackball {
                    MaterialButton(title: "Forget This Mouse", systemImage: "trash", style: .text, isDestructive: true) { store.forgetWithUndo(kind) }
                }
            }
        }
        .materialNativeSheet(isPresented: $editing, title: MouseSetupSheet.title(editing: kind)) {
            MouseSetupSheet(store: store, detected: nil, editing: kind) { editing = false }
        }
    }
}

/// The IST Pro's three resolution stages, which its button cycles through. Perch sets them the way
/// ELECOM Mouse Assistant does, and the mouse keeps them, so they work without Perch running.
private struct IstProResolutionSection: View {
    @ObservedObject var store: SettingsStore
    let actions: SettingsActions

    private var stages: [Int] {
        let saved = store.config.deviceSettings(for: .istPro).cpiStages ?? ElecomIstPro.defaultStages
        return (0..<ElecomIstPro.stageCount).map { $0 < saved.count ? saved[$0] : ElecomIstPro.defaultStages[$0] }
    }

    private func stage(_ index: Int) -> Binding<Int> {
        Binding(
            get: { stages[index] },
            set: { value in
                var s = stages
                s[index] = ElecomIstPro.clamped(value)
                var settings = store.config.deviceSettings(for: .istPro)
                settings.cpiStages = s
                store.config.setDeviceSettings(settings, for: .istPro)
            })
    }

    var body: some View {
        MaterialSettingsSection("Resolution", footer: "The button on the mouse cycles through these three. They are stored in the mouse, so they stay when Perch is closed. The mouse can't be asked what it currently has, so the values shown are what Perch last set (or ELECOM's defaults). Report rate is not changed yet.") {
            ForEach(0..<ElecomIstPro.stageCount, id: \.self) { i in
                MaterialChoiceSliderItem(title: "Stage \(i + 1)", choices: ElecomIstPro.cpiChoices, value: stage(i), format: "%d CPI", anchor: i == 0 ? "device.dpi" : nil)
            }
            MaterialListBlock(spacing: 12) {
                MaterialRowNote(text: statusText, warning: store.elecomStatus.message != nil)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { sendButton; resetButton }
                    VStack(alignment: .leading, spacing: 8) { sendButton; resetButton }
                }
            }
        }
    }

    /// The section's main action: send the stages to the mouse (filled; disabled while the mouse can't be reached, and the words above say why).
    private var sendButton: some View {
        MaterialButton(title: "Send to the Mouse Again", systemImage: "arrow.up.circle", style: .filled) { actions.sendResolution() }
            .disabled(store.elecomStatus.routes.isEmpty)
    }

    private var resetButton: some View {
        MaterialButton(title: "Reset to 500 / 1000 / 1500", style: .text) {
            var settings = store.config.deviceSettings(for: .istPro)
            settings.cpiStages = ElecomIstPro.defaultStages
            store.config.setDeviceSettings(settings, for: .istPro)
        }
    }

    private var statusText: String {
        let st = store.elecomStatus
        if let message = st.message { return message }
        if st.routes.isEmpty { return "The mouse isn't reachable right now. Plug it in or wake it, and Perch will send these." }
        let via = st.routes.joined(separator: " and ")
        guard let sent = st.lastSent, let at = st.lastSentAt else {
            return "Reachable (\(via)). Change a stage and Perch will send it."
        }
        let time = at.formatted(date: .omitted, time: .shortened)
        return "Sent \(sent.map(String.init).joined(separator: " / ")) CPI at \(time) (\(via)), confirmed by the mouse."
    }
}

/// What ELECOM's own app says about a mouse's resolution. Perch cannot change it yet, so this only says what is known.
private struct ElecomResolutionNote: View {
    let kind: DeviceKind

    var body: some View {
        MaterialSettingsSection("Resolution", footer: "This is what ELECOM Mouse Assistant says the mouse offers. Perch cannot change it yet, so use Mouse Assistant for that.") {
            MaterialListItem(headline: kind == .istPro
                             ? "Three resolution settings, each from 100 to 12,000 CPI, switched with the button on the mouse. Report rate 125 to 1000 Hz (125 Hz over Bluetooth)."
                             : "ELECOM Mouse Assistant lists no adjustable resolution for the HUGE: it uses the switch on the mouse itself.", leading: {
                MaterialListIcon(systemImage: "scope")
            })
        }
    }
}

/// Warnings about other software that also runs a device: Options+ for Logitech devices, G HUB
/// for gaming mice, Mouse Assistant for ELECOM ones. `kind` nil shows whichever matter. Home's tonal attention cards (the conflict tone).
private struct ConflictBanners: View {
    @ObservedObject var store: SettingsStore
    let kind: DeviceKind?

    private func relevant(_ test: (DeviceKind) -> Bool) -> Bool {
        if let kind { return test(kind) }
        return store.knownDevices.contains(where: test)
    }

    /// Whether the Logitech program is relevant: the device's own 0x8100 decides, not its standard buttons.
    private func managed(by manager: LogitechManager) -> Bool { relevant { store.logitechManager(for: $0) == manager } }

    var body: some View {
        if store.optionsPlusRunning, managed(by: .optionsPlus) {
            ConflictCard(text: "Logi Options+ is running. It also manages Logitech devices, so settings changed here may be overwritten and button presses may do two things. Quit it to let Perch run them.")
        }
        if store.mouseAssistantRunning, relevant({ $0.isElecom }) {
            ConflictCard(text: "ELECOM Mouse Assistant is running. It also takes your ELECOM mouse's buttons, so a press can do its action as well as Perch's (a button set to a screenshot has been seen to open 1Password's Quick Access too). Quit it to let Perch run the mouse.",
                         actionTitle: "Quit Mouse Assistant") { MouseAssistant.quit() }
        }
        if store.gHubRunning, managed(by: .gHub) {
            ConflictCard(text: "Logitech G HUB is running. It also manages gaming mice, so settings changed here may be overwritten. Quit it to let Perch run them.")
        }
    }
}

/// Smooth scrolling for one mouse: each wheel click glides out like a free-spinning wheel. Off until switched on, and only for the
/// mouse it is switched on for, so a mouse that already scrolls smoothly (an MX Master in free spin) can be left alone.
struct SmoothScrollSection: View {
    /// nil edits the choice every mouse starts from.
    let kind: DeviceKind?
    @ObservedObject var store: SettingsStore

    private var shared: SmoothScrollSettings? { store.config.sharedWheel.smoothScroll }
    private var current: SmoothScrollSettings {
        guard let kind else { return shared ?? SmoothScrollSettings() }
        return store.config.smoothScroll(for: kind) ?? SmoothScrollSettings()
    }

    private func update(_ change: (inout SmoothScrollSettings) -> Void) {
        var smooth = current
        change(&smooth)
        guard let kind else {
            store.config.sharedWheel.smoothScroll = smooth == SmoothScrollSettings() ? nil : smooth
            return
        }
        var s = store.config.deviceSettings(for: kind)
        // All defaults and off: nothing to keep, unless the shared choice is on and this mouse is opting out of it.
        s.smoothScroll = smooth == SmoothScrollSettings() && shared?.enabled != true ? nil : smooth
        store.config.setDeviceSettings(s, for: kind)
    }

    private func binding<T>(_ keyPath: WritableKeyPath<SmoothScrollSettings, T>) -> Binding<T> {
        Binding(get: { current[keyPath: keyPath] }, set: { new in update { $0[keyPath: keyPath] = new } })
    }

    /// The Advanced items (Tag scrolls like a trackpad) are folded away until asked for, as the native disclosure was.
    @State private var advanced = false

    var body: some View {
        MaterialSettingsSection("Smooth scrolling", footer: "Turns each click of the wheel into a smooth glide, so any mouse can feel like an MX Master in free spin. Leave it off for a mouse that already scrolls smoothly. It only touches a plain wheel: trackpads, Magic Mouse, and scrolling with Shift, Control, Option or Command held are left alone.") {
            MaterialSwitchItem("Smooth scrolling", supporting: "Each click of the wheel glides out.", isOn: binding(\.enabled), anchor: "wheel.smooth")
            if current.enabled {
                MaterialSliderItem(title: "Glide", value: binding(\.smoothness), range: 0...1, step: 0.05, format: "%.2f",
                                   help: "Left is quick and snappy; right keeps gliding after the click, like a free-spinning wheel.")
                MaterialSliderItem(title: "Distance per click", value: binding(\.distance), range: SmoothScrollSettings.distanceRange, step: 0.1, format: "%.1fx",
                                   help: "1.0x is about 60 pixels a click.")
                MaterialSliderItem(title: "Acceleration", value: binding(\.acceleration), range: 0...1, step: 0.05, format: "%.2f",
                                   help: "How much further a fast spin of the wheel travels.")
                MaterialDisclosureItem(title: "Advanced", isExpanded: $advanced)
                if advanced {
                    MaterialSwitchItem("Tag scrolls like a trackpad",
                                       supporting: "Lets Safari and other apps rubber-band at the ends. Some web pages (Chrome on Threads and Google Photos) react badly to it, so it is off unless you want it.",
                                       isOn: binding(\.usePhases))
                }
                MaterialListBlock { SmoothScrollTryArea() }
            }
        }
    }
}

/// A short list to scroll with the mouse being set up, so the settings can be felt as they are changed: the lowest container, every other line on the high
/// one (PointerMaterialMetrics), inside the item it sits in.
struct SmoothScrollTryArea: View {
    @PerchTypeface private var interfaceFont
    @Environment(\.material) private var material

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PointerMaterialMetrics.tryAreaCorner.radius(forHeight: 150), style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Label("Try it: scroll here with this mouse", systemImage: "scroll")
                .font(interfaceFont.materialFont(.labelLarge))
                .foregroundStyle(material.color(.onSurfaceVariant))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(1...60, id: \.self) { i in
                        HStack {
                            Text("Line \(i)").foregroundStyle(material.color(.onSurface))
                            Spacer()
                            Text(String(repeating: "\u{2022}", count: i % 7 + 1)).foregroundStyle(material.color(.onSurfaceVariant))
                        }
                        .font(interfaceFont.materialFont(.bodyMedium))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(material.color(i % 2 == 0 ? PointerMaterialMetrics.tryArea : PointerMaterialMetrics.tryAreaStripe))
                    }
                }
            }
            .frame(height: 150)
            .background(shape.fill(material.color(PointerMaterialMetrics.tryArea)))
            .clipShape(shape)
            .accessibilityLabel("A list to scroll, to try the settings")
        }
    }
}

/// Which way a mouse's wheel goes. Each mouse says what it wants (the page follows the wheel like a
/// phone, or the old way), and Perch flips it only if macOS's own setting would give the other. The
/// macOS setting is one switch for the trackpad and every mouse, so it is left alone; the trackpad is
/// never touched.
struct ScrollDirectionSection: View {
    /// nil edits the choice every mouse starts from.
    let kind: DeviceKind?
    @ObservedObject var store: SettingsStore
    @ObservedObject private var system = SystemScrolling.shared

    private var preference: Binding<ScrollDirectionPreference> {
        Binding(
            get: {
                guard let kind else { return store.config.sharedWheel.scrollDirection ?? .followSystem }
                return store.config.scrollDirection(for: kind) ?? .followSystem
            },
            set: { choice in
                guard let kind else {
                    store.config.sharedWheel.scrollDirection = choice == .followSystem ? nil : choice
                    return
                }
                var s = store.config.deviceSettings(for: kind)
                // "Follow macOS" is kept only when it overrides a shared choice; otherwise it is simply no choice.
                s.scrollDirection = choice == .followSystem && store.config.sharedWheel.scrollDirection == nil ? nil : choice
                // An older "reverse" switch is replaced by the choice.
                s.reverseVerticalScroll = nil; s.reverseHorizontalScroll = nil
                if kind.reversesWheelInHardware { s.invertScroll = nil }
                store.config.setDeviceSettings(s, for: kind)
            })
    }

    var body: some View {
        MaterialSettingsSection("Scroll direction", footer: macOSNote) {
            MaterialChoiceItem(title: "Wheel direction",
                               choices: [(ScrollDirectionPreference.followSystem, "Follow macOS"), (.natural, "Natural"), (.traditional, "Traditional")],
                               selection: preference, note: meaning, anchor: "wheel.direction")
        }
    }

    private var meaning: String {
        switch preference.wrappedValue {
        case .followSystem: return kind == nil ? "Every mouse goes however macOS is set." : "This mouse goes however macOS is set."
        case .natural: return "Natural: the page follows the wheel, like dragging it with a finger. Rolling toward you moves the page down."
        case .traditional: return "Traditional: rolling the wheel toward you scrolls down the page, the old way."
        }
    }

    private var macOSNote: String {
        let state = system.isNatural ? "on" : "off"
        var text = "macOS natural scrolling is \(state) right now. It is one setting for the trackpad and every mouse, so Perch leaves it alone and flips only a mouse's wheel when its choice differs."
        if preference.wrappedValue.needsFlip(systemIsNatural: system.isNatural) {
            text += kind?.reversesWheelInHardware == true ? " This mouse is flipping it itself at the moment." : " Perch is flipping this mouse's wheel at the moment."
        }
        return text
    }
}

private struct LogitechDeviceSection: View {
    @ObservedObject var store: SettingsStore
    let status: LogitechDeviceStatus
    let actions: SettingsActions
    @State private var pickedPattern: Int?
    @State private var confirmSave = false
    @State private var saving = false
    @State private var saveResult: [String] = []

    private var kind: DeviceKind? { status.kind }

    /// A binding to one stored device setting, showing what the device reports until you choose.
    private func setting<T>(_ keyPath: WritableKeyPath<DeviceSettings, T?>, fallback: T) -> Binding<T> {
        return Binding(
            get: {
                guard let kind, let stored = store.config.deviceSettings(for: kind)[keyPath: keyPath] else { return fallback }
                return stored
            },
            set: { value in
                guard let kind else { return }
                var s = store.config.deviceSettings(for: kind)
                s[keyPath: keyPath] = value
                // A mouse with onboard profiles (0x8100) ignores these while it runs its own profile, so changing one means Perch takes charge.
                if LogitechManager.takesChargeOnEdit(hasOnboardProfiles: status.hasOnboardProfiles), s.runOnMouse == nil, keyPath != \.runOnMouse { s.runOnMouse = false }
                store.config.setDeviceSettings(s, for: kind)
            })
    }

    var body: some View {
        Group {
            mainSection
            if let easySwitch = status.easySwitch { easySwitchSection(easySwitch) }
            if status.hasHaptics { patternsSection }
            if status.hasAnalogButtons { triggersSection }
            if status.hasOnboardProfiles { onboardSection }
        }
    }

    private var patternsSection: some View {
        MaterialSettingsSection("\(status.name) haptic patterns", footer: "Click a pattern to feel it on the device. The shapes are a sketch of each one, not a measurement. Bind any of them to a button with the Haptic pulse action.") {
            MaterialListBlock {
                HapticPatternGrid(selection: pickedPattern, offered: HapticPattern.offered(devices: [status.hapticCapabilities])) { id in
                    pickedPattern = id
                    actions.playHaptic(id)
                }
            }
        }
    }

    // MARK: Gaming mice

    /// A value for one of the two main buttons, kept in the saved settings as a pair (left, right).
    private func trigger(_ keyPath: WritableKeyPath<DeviceSettings, [Int]?>, _ index: Int, currents: [Int]) -> Binding<Double> {
        let fallback = currents.indices.contains(index) ? currents[index] : 0
        return Binding(
            get: {
                guard let kind, let list = store.config.deviceSettings(for: kind)[keyPath: keyPath], list.indices.contains(index) else { return Double(fallback) }
                return Double(list[index])
            },
            set: { value in
                guard let kind else { return }
                var s = store.config.deviceSettings(for: kind)
                var list = s[keyPath: keyPath] ?? currents
                while list.count <= index { list.append(fallback) }
                list[index] = Int(value)
                s[keyPath: keyPath] = list
                if s.runOnMouse == nil { s.runOnMouse = false }
                store.config.setDeviceSettings(s, for: kind)
            })
    }

    private var triggersSection: some View {
        MaterialSettingsSection("\(status.name) triggers", footer: "The left and right buttons use hall-effect sensors, so their feel is adjustable. These apply while Perch is in charge of the mouse.") {
            ForEach(Array(status.analogButtons.indices), id: \.self) { i in
                MaterialListBlock(spacing: 12) {
                    Text(i == 0 ? "Left button" : "Right button").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                    TriggerSlider(title: "Actuation point", value: trigger(\.triggerActuation, i, currents: status.analogButtons.map(\.actuation)),
                                  range: 1...Double(status.analogMax.actuation),
                                  help: "How far the button must go down to click. 1 is a hair trigger, \(status.analogMax.actuation) is deep.")
                    TriggerSlider(title: "Rapid trigger", value: trigger(\.triggerRapid, i, currents: status.analogButtons.map(\.rapidTrigger)),
                                  range: 1...Double(status.analogMax.rapidTrigger), help: "How little you let up before it can click again. 1 is the quickest.")
                    TriggerSlider(title: "Click haptics", value: trigger(\.triggerHaptics, i, currents: status.analogButtons.map(\.haptics)),
                                  range: 0...Double(status.analogMax.haptics), help: "The strength of the buzz in each click. 0 turns it off.")
                }
            }
        }
    }

    private var onboardSection: some View {
        let onMouse = setting(\.runOnMouse, fallback: status.runsOnboard ?? false)
        return MaterialSettingsSection("Run without Perch", footer: "Only things a mouse can do alone (mouse buttons, keyboard shortcuts, media keys) can be saved. Anything else keeps its normal job on the mouse. A copy of the mouse's current profile is saved first, and the write is checked afterwards.") {
            MaterialSwitchItem("Run from the mouse's own memory", supporting: onMouse.wrappedValue
                 ? "The mouse follows the profile stored in it, so it works the same with Perch closed, or on a different computer. Perch's buttons, resolution and trigger settings are not used while this is on."
                 : "Perch is in charge: it sets the mouse up each time it connects, and runs your button actions. Turn this on to make the mouse work on its own.",
                               isOn: onMouse)
            if status.onboardFormat == 8 {
                MaterialListBlock(spacing: 8) {
                    MaterialButton(title: "Save These Buttons to the Mouse…", systemImage: "square.and.arrow.down", style: .filled) { confirmSave = true }
                        .disabled(saving)
                        .materialNativeDialog(isPresented: $confirmSave, .confirmation("Save to the mouse?", message: savePreview.joined(separator: "\n"),
                                                                                   confirmTitle: "Save to \(status.name)") { save() })
                    ForEach(saveResult, id: \.self) { MaterialRowNote(text: $0) }
                }
            } else if let format = status.onboardFormat {
                MaterialListItem(headline: "This mouse stores its profile in format \(format), which Perch cannot write yet.")
            }
        }
    }

    private var savePlan: OnboardExport.Plan {
        OnboardExport.plan(from: store.config.resolved(device: kind, app: nil))
    }

    private var savePreview: [String] {
        let names = ["Left", "Right", "Middle", "Back", "Forward"]
        var lines = ["This replaces the buttons stored on the mouse with what Perch has for it:"]
        for (i, action) in savePlan.actions.enumerated() {
            lines.append("• \(names[i]): \(OnboardExport.describe(action))")
        }
        for skipped in savePlan.skipped {
            lines.append("Kept normal (needs Perch): \(names[skipped.button - 1]), \(skipped.title)")
        }
        let s = kind.map { store.config.deviceSettings(for: $0) } ?? DeviceSettings()
        if let rate = s.reportRate { lines.append("• Report rate: \(SettingsText.hertz(rate))") }
        if let dpi = s.dpi { lines.append("• Resolution: \(dpi) DPI") }
        return lines
    }

    private func save() {
        guard let kind else { return }
        saving = true
        let s = store.config.deviceSettings(for: kind)
        let request = OnboardSave(buttons: savePlan.actions, reportRateIndex: s.reportRate, dpi: s.dpi)
        Task {
            let outcome = await actions.saveOnboard(kind, request)
            saveResult = outcome.lines
            saving = false
        }
    }

    /// How firmly the haptic panel must be pressed: one button group (one Tab stop), the four levels the mouse's own range gives. A force between the
    /// levels (set by another app) chooses none and says so; nothing is written until a level is chosen.
    private var panelPressItem: some View {
        let stored = kind.flatMap { store.config.deviceSettings(for: $0).panelPress }
        let press = Binding<PanelPressLevel?>(get: { stored ?? status.panelPress }, set: { if let level = $0 { setting(\.panelPress, fallback: .medium).wrappedValue = level } })
        return MaterialListBlock(spacing: 10) {
            Text("Panel press").accessibilityHidden(true)
            MaterialButtonGroup(label: "Panel press", items: PanelPressLevel.allCases.map { MaterialButtonGroupItem(id: $0, title: $0 == .medium ? "Medium (default)" : $0.title) },
                                selected: press)
            if press.wrappedValue == .light { MaterialRowNote(text: "A light press could cause accidental clicks.", warning: true) }
            if press.wrappedValue == nil, status.panelForce != nil {
                MaterialRowNote(text: "The panel is set between these levels, perhaps by another app. Choose one to set it.")
            }
            MaterialRowNote(text: "How firmly the haptic panel must be pressed to click.")
        }
        .searchAnchor("device.panel-press")
    }

    /// The Easy-Switch channels, read out only: the summary, then each paired channel with its connection and the computer's name. No buttons and
    /// no Tab stops; a channel the mouse said nothing about (no HostsInfo entry) is left out rather than called empty.
    private func easySwitchSection(_ easySwitch: EasySwitchStatus) -> some View {
        MaterialSettingsSection("Easy-Switch", footer: "Read from the mouse. Perch never changes channel or what a channel is paired with.") {
            MaterialListItem(headline: easySwitch.summary, leading: { MaterialListIcon(systemImage: "rectangle.connected.to.line.below") }, trailing: { EmptyView() })
            ForEach(easySwitch.hosts.filter { $0.paired && $0.bus != 0 }, id: \.index) { host in
                let channel = "Channel \(host.index + 1)"
                let place = host.index == easySwitch.current ? ", in use" : ""
                MaterialListItem(headline: host.name ?? channel, supporting: host.name == nil ? "\(host.busTitle)\(place)" : "\(channel), \(host.busTitle)\(place)",
                                 leading: { MaterialListIcon(systemImage: host.bus == 5 ? "wifi" : "dot.radiowaves.left.and.right") }, trailing: { EmptyView() })
            }
        }
        .searchAnchor("device.easy-switch")
    }

    private var mainSection: some View {
        MaterialSettingsSection(status.name, footer: kind != nil ? "Settings you change here are applied whenever the device connects. Anything you leave alone stays as the device has it." : nil) {
            MaterialListItem(headline: status.connection, leading: {
                MaterialListIcon(systemImage: status.connection == "Bluetooth" ? "dot.radiowaves.left.and.right" : "wifi")
            }, trailing: {
                if let pct = status.batteryPercent { BatteryView(percent: pct, charging: status.charging) }
            })

            if status.hasDPI {
                let dpi = setting(\.dpi, fallback: status.dpi ?? 1000)
                if status.dpiChoices.isEmpty {
                    MaterialSliderItem(title: "Pointer resolution",
                                       value: Binding(get: { Double(dpi.wrappedValue) }, set: { dpi.wrappedValue = Int($0) }),
                                       range: Double(status.dpiMin)...Double(status.dpiMax), step: Double(status.dpiStep),
                                       format: "%.0f DPI", help: "How far the pointer moves for each bit of hand movement.", anchor: "device.dpi")
                } else {
                    MaterialChoiceSliderItem(title: "Pointer resolution", choices: status.dpiChoices, value: dpi, format: "%d DPI",
                                             help: "How far the pointer moves for each bit of hand movement. The slider moves through the \(status.dpiChoices.count) settings this mouse supports.",
                                             anchor: "device.dpi")
                }
            }

            if status.hasSmartShift {
                let mode = setting(\.wheelMode, fallback: status.wheelMode ?? .ratchet)
                MaterialChoiceItem(title: "Scroll wheel", choices: [(DeviceSettings.WheelMode.ratchet, "Ratchet (clicks)"), (.freeSpin, "Free spin")], selection: mode)
                if mode.wrappedValue == .ratchet {
                    let smart = setting(\.smartShift, fallback: (status.smartShiftThreshold ?? 10) != 255)
                    MaterialSwitchItem("SmartShift", supporting: "A fast flick switches to free spin", isOn: smart)
                    if smart.wrappedValue {
                        MaterialSliderItem(title: "SmartShift sensitivity",
                                           value: Binding(get: { Double(setting(\.smartShiftThreshold, fallback: min(status.smartShiftThreshold ?? 10, 50)).wrappedValue) },
                                                          set: { setting(\.smartShiftThreshold, fallback: 10).wrappedValue = Int($0) }),
                                           range: 1...50, step: 1, format: "%.0f", help: "Lower switches to free spin on a gentler flick.")
                    }
                }
            }
            if status.hasTunableTorque {
                MaterialSliderItem(title: "Scroll force",
                                   value: Binding(get: { Double(setting(\.scrollForce, fallback: status.scrollForce ?? status.smartShiftDefaults?.defaultTorque ?? 50).wrappedValue) },
                                                  set: { setting(\.scrollForce, fallback: 50).wrappedValue = Int($0) }),
                                   range: 1...100, step: 1, format: "%.0f%%", help: "How firmly the wheel clicks in ratchet mode. Higher is a heavier click.",
                                   anchor: "device.scroll-force")
            }
            if status.hasThumbWheel {
                MaterialSwitchItem("Reverse the thumb wheel direction", isOn: setting(\.invertThumbWheel, fallback: status.invertThumbWheel ?? false))
            }

            if status.hasHaptics {
                MaterialSwitchItem("Haptic feedback", isOn: setting(\.hapticsEnabled, fallback: status.hapticsEnabled ?? true))
                if let levels = HapticLevels.named(for: kind, format: status.hapticCapabilities?.levelsFormat) {
                    // The named levels snap only when the slider is moved: a stored strength between them (40) is shown as it is and never rewritten.
                    MaterialChoiceSliderItem(title: "Haptic strength", choices: levels.map(\.value),
                                             value: setting(\.hapticLevel, fallback: status.hapticLevel ?? status.hapticCapabilities?.defaultLevel ?? 60),
                                             format: "%d%%", help: "How strong the buzz is. The slider moves through \(levels.map(\.name).joined(separator: ", ")).",
                                             label: { HapticLevels.title($0, levels: levels) }, spoken: { HapticLevels.spoken($0, levels: levels) })
                } else {
                    MaterialSliderItem(title: "Haptic strength",
                                       value: Binding(get: { Double(setting(\.hapticLevel, fallback: status.hapticLevel ?? 60).wrappedValue) },
                                                      set: { setting(\.hapticLevel, fallback: 60).wrappedValue = Int($0) }),
                                       range: 0...100, step: 5, format: "%.0f%%")
                }
                if status.hapticCapabilities?.powerSaveSupported == true {
                    MaterialSwitchItem("Turn haptics off at 10 % battery", supporting: "Saves battery when it is nearly flat. Haptics come back once the mouse is charged.",
                                       isOn: setting(\.hapticPowerSave, fallback: status.hapticPowerSave ?? false), anchor: "device.haptic-power-save")
                }
            }

            if PanelPress.mayWrite(status.forceButton) { panelPressItem }

            if status.hasReportRate {
                let wanted = setting(\.reportRate, fallback: status.reportRateIndex ?? 3)
                // Show what the mouse says it is doing, so a change it refuses is visible rather than silent.
                MaterialListBlock(spacing: 8) {
                    HStack {
                        Text("Report rate")
                        Spacer()
                        MaterialMenu(label: "Report rate", items: status.reportRateChoices.map { MaterialMenuItem(id: $0, title: SettingsText.hertz($0)) },
                                     selection: Binding(get: { status.reportRateIndex ?? wanted.wrappedValue }, set: { wanted.wrappedValue = $0 }))
                            .fixedSize()
                    }
                    if let chosen = kind.flatMap({ store.config.deviceSettings(for: $0).reportRate }), let actual = status.reportRateIndex, chosen != actual {
                        MaterialRowNote(text: "The mouse is still reporting at \(SettingsText.hertz(actual)). It has not accepted \(SettingsText.hertz(chosen)) from Perch.", warning: true)
                    } else {
                        MaterialRowNote(text: "How often the mouse reports its movement. Higher is smoother and uses more battery.")
                    }
                }
            }

            if let kind, !store.config.deviceSettings(for: kind).isEmpty {
                MaterialActionsBlock {
                    MaterialButton(title: "Stop Managing These Settings", systemImage: "arrow.uturn.backward", style: .text) {
                        store.config.setDeviceSettings(DeviceSettings(), for: kind)
                    }
                }
            }
        }
    }
}

/// A trigger's slider inside its button's block: the name and the typeable value, the Material slider, the help.
private struct TriggerSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let help: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                TypeableValue(title: title, value: value, range: range, step: 1, format: "%.0f") { value = $0 }
            }
            MaterialSlider(value: $value, in: range, step: 1, label: title, valueLabel: { String(format: "%.0f", $0) })
            MaterialRowNote(text: help)
        }
    }
}

private struct BatteryView: View {
    let percent: Int
    let charging: Bool

    private var symbol: String {
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: charging ? "battery.100percent.bolt" : symbol)
                .foregroundStyle(.material(percent < 20 && !charging ? DeviceMaterialMetrics.lowBattery : .onSurfaceVariant))
            Text("\(percent)%").monospacedDigit()
                .foregroundStyle(.material(percent < 20 && !charging ? DeviceMaterialMetrics.lowBattery : .onSurfaceVariant))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery")
        .accessibilityValue("\(percent) percent\(charging ? ", charging" : "")")
    }
}


