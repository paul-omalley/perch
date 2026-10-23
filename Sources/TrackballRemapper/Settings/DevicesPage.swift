import AppKit
import RemapperCore
import SwiftUI
import UniformTypeIdentifiers

/// Home: three hubs (Presenting, Shared settings, Your devices) with a line on what each is doing, and a row of quick switches for the things
/// you flip all day. Choosing a hub opens its page; a device can be opened straight from its card.
struct HomeView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var keyboards = KeyboardService.shared
    private let columns = [GridItem(.adaptive(minimum: 230, maximum: 300), spacing: 16)]

    var body: some View {
        switch nav.hub {
        case nil: landing
        case .presenting?:
            HubPage(title: "Presenting", detail: "Effects and tools for showing your screen: the cursor ring, key caps, Keep Awake, Hide Desktop, Focus Dim, Mirror, pointer tools, Always On Top, Zoom and Draw, and Workspaces.", nav: nav) {
                HubTile("Effects", "Spotlight, magnifier and the cursor ring", "circle.dashed") { nav.openEffects() }
                HubTile("Keystrokes", "Key caps on screen and keyboard sounds", "keyboard") { nav.openKeystrokes() }
                HubTile("Keep Awake", "Stop the Mac sleeping, for a time or until you say", "cup.and.saucer") { nav.openPresenting(.keepAwake) }
                HubTile("Desktop", "Hide the icons, and dim all but the active window", "rectangle.dashed") { nav.openPresenting(.desktop) }
                HubTile("Mirror", "Your camera in a small window over everything", "person.crop.circle") { nav.openPresenting(.mirror) }
                HubTile("Pointer tools", "Cursor wrap, auto hide, spotlight and Mouse Jump", "cursorarrow.rays") { nav.openPresenting(.pointerTools) }
                HubTile("Always On Top", "Float a live copy of a window above the rest", "pin") { nav.openPresenting(.alwaysOnTop) }
                HubTile("Zoom and Draw", "Zoom, pan and draw on a still of the screen, and a break timer", "plus.magnifyingglass") { nav.openPresenting(.zoomDraw) }
                HubTile("Workspaces", "Open a set of apps and put their windows in place", "rectangle.3.group") { nav.openPresenting(.workspaces) }
            }
        case .shared?:
            HubPage(title: "Shared settings", detail: "Change things here once, then adjust any device on its own pages.", nav: nav) {
                HubTile("Pointer Speed", "How fast the pointer goes when slowed", "cursorarrow.motionlines") { nav.openPointer() }
                HubTile("Wheel & Scrolling", "Direction, smooth scrolling and ball scroll", "arrow.up.and.down.circle") { nav.openWheel() }
                HubTile("Macros", "Lists of keys, text and clicks a button can play", "list.bullet.rectangle") { nav.openMacros() }
                HubTile("Key Tester", "See every key, repeat speed and bouncing on any keyboard", "keyboard.badge.eye") { nav.openKeyTester() }
                HubTile("Typing Test", "Words a minute, accuracy and the keys you miss", "text.cursor") { nav.openTypingTest() }
                HubTile("Automation", "Stream Deck, Shortcuts, scripts and links", "bolt.horizontal") { nav.openAutomation() }
                HubTile("Backup & Sync", "Back up, and keep your Macs in step", "arrow.triangle.2.circlepath") { nav.openBackup() }
                HubTile("Perch Settings", "Permissions, appearance and startup", "gearshape") { nav.showingGeneral = true }
            }
        case .devices?:
            devicesHub
        }
    }

    // MARK: Home

    private var connected: [DeviceKind] { store.knownDevices.filter { store.isConnected($0) } }
    private var away: [DeviceKind] { store.knownDevices.filter { !store.isConnected($0) } }

    private var landing: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Wordmark()
                    Text("Perch").perchFont(.title, .bold)
                    Text("Your devices, your presenting tools and the settings they share.").perchFont(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topTrailing) { PauseButton() }

                ConflictBanners(store: store, kind: nil)
                newDeviceBanners

                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let state = AutomationService.shared.snapshot?()
                    VStack(alignment: .leading, spacing: 20) {
                        QuickSwitches(state: state)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 400), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                            HubCard(title: "Presenting", symbol: "sparkles.rectangle.stack", status: presentingStatus(state), open: { nav.openHub(.presenting) }) {
                                Text("Effects, Keystrokes, Keep Awake, Desktop, Mirror, windows").perchFont(.caption).foregroundStyle(.secondary)
                            }
                            HubCard(title: "Shared settings", symbol: "slider.horizontal.3", status: sharedStatus, open: { nav.openHub(.shared) }) {
                                Text("Pointer, wheel, macros, automation, backup").perchFont(.caption).foregroundStyle(.secondary)
                            }
                            HubCard(title: "Your devices", symbol: "computermouse", status: devicesStatus, open: { nav.openHub(.devices) }) {
                                if connected.isEmpty {
                                    Text("Mice, keyboards and the trackpad").perchFont(.caption).foregroundStyle(.secondary)
                                } else {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(Array(connected.prefix(4)), id: \.self) { kind in
                                            Button { nav.open(kind) } label: {
                                                Label(kind.title, systemImage: kind.symbol).perchFont(.caption).lineLimit(1)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("Open \(kind.title)")
                                        }
                                        if connected.count > 4 { Text("and \(connected.count - 4) more").perchFont(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
            .onAppear { TrackpadService.shared.refreshPresence() }
        }
    }

    private func presentingStatus(_ state: AutomationState?) -> String {
        guard let f = state?.features else { return "Tools for showing your screen" }
        let on = [("Keep Awake", f.keepAwake.on), ("Focus Dim", f.focusDim.on), ("Hide Desktop", f.hideDesktop.on), ("Mirror", f.mirror.on),
                  ("Keystrokes", f.keystrokes.on), ("Cursor ring", f.cursorRing.on), ("Always On Top", f.alwaysOnTop.on)].filter { $0.1 }.map { $0.0 }
        return on.isEmpty ? "Nothing on right now" : on.joined(separator: ", ") + (on.count == 1 ? " is on" : " are on")
    }

    private var sharedStatus: String {
        let macros = store.config.macroList.count
        return "\(macros) macro\(macros == 1 ? "" : "s") · Automation \(AutomationService.enabled ? "on" : "off")"
    }

    private var devicesStatus: String {
        if store.knownDevices.isEmpty { return "No devices yet" }
        return "\(connected.count) connected" + (away.isEmpty ? "" : ", \(away.count) not connected")
    }

    /// A new mouse or keyboard Perch has found: shown on Home so it is not missed.
    @ViewBuilder private var newDeviceBanners: some View {
        if !store.pendingMice.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("New mouse found").perchFont(.headline)
                ForEach(store.pendingMice, id: \.self) { mouse in PendingMouseCard(mouse: mouse, store: store) }
            }
        }
        if !keyboards.unknown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("New keyboard found").perchFont(.headline)
                ForEach(keyboards.unknown) { board in PendingKeyboardCard(board: board) }
            }
        }
    }

    // MARK: Your devices

    private var devicesHub: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HubHeader(title: "Your devices", detail: "Choose a device to change its settings, buttons and effects.", nav: nav)

                ConflictBanners(store: store, kind: nil)
                newDeviceBanners

                if store.ignoredCount > 0 {
                    Button("\(store.ignoredCount) ignored device\(store.ignoredCount == 1 ? "" : "s"): offer again") { store.showIgnoredAgain() }
                        .buttonStyle(.link).perchFont(.caption)
                }

                // The trackpad is always listed, so "no devices" is about everything else.
                if store.knownDevices.allSatisfy(\.isTrackpad) && store.pendingMice.isEmpty && keyboards.unknown.isEmpty {
                    ContentUnavailableView("No Mice or Keyboards Found", systemImage: "computermouse",
                                           description: Text("Plug in a receiver or switch a device on. Perch finds ELECOM trackballs and Logitech devices on a Lightspeed or Bolt receiver, or Bluetooth."))
                        .padding(.vertical, 24)
                }
                if !connected.isEmpty { section("Connected", connected) }
                if !away.isEmpty { section("Not Connected", away) }
            }
            .animation(.easeInOut(duration: 0.25), value: store.connectedDevices)
            .onAppear { TrackpadService.shared.refreshPresence() }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    /// A titled grid of cards. Devices move between "Connected" and "Not Connected" as they are plugged in or removed.
    private func section(_ title: String, _ kinds: [DeviceKind]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).perchFont(.headline).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                ForEach(kinds, id: \.self) { kind in
                    DeviceCard(kind: kind, store: store) { nav.open(kind) }
                        .transition(.opacity)
                }
            }
        }
    }
}

/// The title row of a hub page, with the way back to Home.
private struct HubHeader: View {
    let title: String
    let detail: String
    @ObservedObject var nav: SettingsNavigation

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).perchFont(.title, .bold)
                Text(detail).perchFont(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button { nav.goLanding() } label: { Label("Home", systemImage: "house") }
        }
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
            VStack(alignment: .leading, spacing: 18) {
                HubHeader(title: title, detail: detail, nav: nav)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 460), spacing: 14)], alignment: .leading, spacing: 14) { content }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// One of the three big cards on Home: what it holds, and what it is doing right now.
private struct HubCard<Extra: View>: View {
    let title: String
    let symbol: String
    let status: String
    let open: () -> Void
    @ViewBuilder var extra: Extra
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.tint).frame(width: 34)
                Text(title).perchFont(.title3, .bold)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            Text(status).perchFont(.callout).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
            extra
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(hovering ? 0.09 : 0.05)))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture(perform: open)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title). \(status)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Open", open)
    }
}

/// A small control to pause Perch (every remap and effect), and to resume it. The same thing as Pause Perch in the menu bar.
private struct PauseButton: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let paused = AutomationService.shared.snapshot?().paused ?? false
            Button {
                MainActor.assumeIsolated { _ = AutomationService.shared.execute?(AutomationInvocation(command: "perch.toggle")) }
            } label: {
                Label(paused ? "Resume Perch" : "Pause", systemImage: paused ? "play.circle.fill" : "pause.circle")
                    .perchFont(.caption, paused ? .semibold : .regular)
                    .foregroundStyle(paused ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(paused ? "Perch is paused: no button remaps or effects. Click to resume." : "Pause every button remap and effect for a moment.")
            .accessibilityLabel(paused ? "Resume Perch" : "Pause Perch")
        }
    }
}

/// A row of switches for the tools you flip all day: one click, no page.
private struct QuickSwitches: View {
    let state: AutomationState?

    private struct Item: Identifiable { let id: String; let title: String; let symbol: String; let on: Bool; let command: String }

    private var items: [Item] {
        let f = state?.features
        return [
            Item(id: "ka", title: "Keep Awake", symbol: "cup.and.saucer", on: f?.keepAwake.on ?? false, command: "keep-awake.toggle"),
            Item(id: "fd", title: "Focus Dim", symbol: "moon", on: f?.focusDim.on ?? false, command: "focus-dim.toggle"),
            Item(id: "hd", title: "Hide Desktop", symbol: "rectangle.dashed", on: f?.hideDesktop.on ?? false, command: "hide-desktop.toggle"),
            Item(id: "mi", title: "Mirror", symbol: "person.crop.circle", on: f?.mirror.on ?? false, command: "mirror.toggle"),
            Item(id: "ks", title: "Keystrokes", symbol: "keyboard", on: f?.keystrokes.on ?? false, command: "keystrokes.toggle"),
            Item(id: "cr", title: "Cursor Ring", symbol: "circle.dashed", on: f?.cursorRing.on ?? false, command: "cursor-ring.toggle"),
            Item(id: "cw", title: "Cursor Wrap", symbol: "arrow.left.arrow.right", on: f?.cursorWrap.on ?? false, command: "cursor-wrap.toggle"),
            Item(id: "ah", title: "Auto Hide", symbol: "eye.slash", on: f?.autoHideCursor.on ?? false, command: "auto-hide-cursor.toggle"),
            Item(id: "pt", title: "Always On Top", symbol: "pin", on: f?.alwaysOnTop.on ?? false, command: "always-on-top.toggle"),
        ]
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { item in
                    Button {
                        MainActor.assumeIsolated { _ = AutomationService.shared.execute?(AutomationInvocation(command: item.command)) }
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .perchFont(.callout, item.on ? .semibold : .regular)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .foregroundStyle(item.on ? Color.white : Color.primary)
                            .background(Capsule().fill(item.on ? Color.accentColor : Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.title), \(item.on ? "on" : "off")")
                    .accessibilityHint("Switches it \(item.on ? "off" : "on")")
                }
            }
        }
    }
}

/// A tile on a hub page.
private struct HubTile: View {
    let title: String
    let detail: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) {
        self.title = title; self.detail = detail; self.symbol = symbol; self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title3).frame(width: 28).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).perchFont(.callout, .semibold)
                    Text(detail).perchFont(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title). \(detail)")
    }
}

/// A VIA keyboard that is plugged in but has no definition yet: its keys can be read once Perch has one.
private struct PendingKeyboardCard: View {
    let board: UnknownBoard
    @State private var searching = false
    @State private var message: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "keyboard").font(.system(size: 30)).foregroundStyle(.secondary).frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(board.name).perchFont(.headline)
                Text(message ?? "Perch needs this keyboard's VIA definition to show and change its keys.")
                    .perchFont(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if searching { ProgressView().controlSize(.small) }
            Button("Choose File…") { chooseFile() }.disabled(searching)
            Button("Find Online") { findOnline() }.buttonStyle(.borderedProminent).disabled(searching)
                .help("Looks for it in VIA's public list of keyboards (github.com/the-via/keyboards).")
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
private struct PendingMouseCard: View {
    let mouse: DetectedMouse
    @ObservedObject var store: SettingsStore
    @State private var settingUp = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "computermouse").font(.system(size: 30)).foregroundStyle(.secondary).frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(mouse.name).perchFont(.headline)
                Text("\(mouse.maker.isEmpty ? "Unknown maker" : mouse.maker) · \(mouse.buttonCount) buttons\(mouse.hasScrollWheel ? " · scroll wheel" : "") · \(mouse.transport)")
                    .perchFont(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Ignore") { store.ignore(mouse) }
                .help("This isn't a mouse for Perch to manage (a keyboard with mouse keys, for example). It won't be offered again.")
            Button("Not Now") { store.dismissedMice.insert(mouse.kind) }
            Button("Set Up…") { settingUp = true }.buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .sheet(isPresented: $settingUp) {
            MouseSetupSheet(store: store, detected: mouse, editing: nil) { settingUp = false }
        }
    }
}

private struct DeviceCard: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    let open: () -> Void
    @State private var hovering = false

    @ObservedObject private var trackpad = TrackpadService.shared
    private var status: LogitechDeviceStatus? { store.logitechStatuses.first { $0.kind == kind } }
    private var connected: Bool { store.isConnected(kind) }

    var body: some View {
        Button(action: open) {
            VStack(spacing: 12) {
                DevicePicture(kind: kind)
                    .frame(height: 150)
                    .opacity(connected ? 1 : 0.45)
                VStack(spacing: 4) {
                    Text(kind.title).perchFont(.headline)
                    if kind.isTrackpad {
                        TrackpadStatusChip(service: trackpad)
                    } else {
                        HStack(spacing: 6) {
                            Circle().fill(connected ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                            Text(subtitle).perchFont(.caption).foregroundStyle(.secondary)
                            if let pct = status?.batteryPercent {
                                Text("·").foregroundStyle(.tertiary)
                                Image(systemName: (status?.charging ?? false) ? "battery.100percent.bolt" : "battery.50percent")
                                    .foregroundStyle(pct < 20 ? .red : .secondary)
                                Text("\(pct)%").perchFont(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 232)
            .background(.quaternary.opacity(hovering ? 0.9 : 0.45), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(hovering ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel("\(kind.title), \(subtitle)")
        .accessibilityHint("Opens this device's settings")
    }

    private var subtitle: String {
        if let status { return status.connection }
        if let t = KeyboardService.shared.wirelessTransport(for: kind) { return "Connected over \(t)" }
        return connected ? "Connected" : "Not connected"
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
                .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
        } else {
            Image(systemName: kind.symbol).font(.system(size: 54)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - One device's settings

struct DeviceSettingsPage: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    let actions: SettingsActions

    private var status: LogitechDeviceStatus? { store.logitechStatuses.first { $0.kind == kind } }

    var body: some View {
        Form {
            ConflictBanners(store: store, kind: kind)

            if !kind.isBuiltIn { RegisteredMouseSection(kind: kind, store: store) }

            if let status {
                LogitechDeviceSection(store: store, status: status, actions: actions)
            } else if kind.isLogitech {
                Section {
                    Label("Not connected. Press a button or move it to wake it, or plug in its receiver.", systemImage: "moon.zzz")
                        .foregroundStyle(.secondary)
                } header: {
                    Text(kind.title)
                }
            } else if !kind.isBuiltIn {
                EmptyView()
            } else {
                Section {
                    Label(store.connectedDevices.contains(kind)
                          ? (store.deviceSummary == "No ELECOM device found" ? "Connected" : store.deviceSummary)
                          : "Not connected", systemImage: kind.symbol)
                } header: {
                    Text("ELECOM \(kind.title)")
                } footer: {
                    Text("ELECOM's pointer speed and buttons are set by the mouse itself and Perch's Buttons page. The settings below are Perch's.")
                }
            }

            if kind == .istPro { IstProResolutionSection(store: store, actions: actions) }
            else if !kind.isLogitech, kind.isBuiltIn { ElecomResolutionNote(kind: kind) }

            if kind.hasScrollWheel { ScrollDirectionSection(kind: kind, store: store) }
            if kind.hasScrollWheel { SmoothScrollSection(kind: kind, store: store) }
            if kind.isTrackball { ScrollModeSection(kind: kind, store: store) }
        }
        .formStyle(.grouped)
    }
}

/// What Perch knows about a mouse it learned from USB, with a way to rename it or forget it.
private struct RegisteredMouseSection: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @State private var editing = false
    @State private var confirmForget = false

    private var traits: DeviceTraits? { _ = store.registryRevision; return kind.traits }
    private var isKeyboardTrackball: Bool { LinkedDevices.keyboard(of: kind) != nil }

    var body: some View {
        Section {
            Label(store.connectedDevices.contains(kind) ? "Connected" : "Not connected", systemImage: "computermouse")
            if let t = traits {
                LabeledContent("Made by", value: t.maker.isEmpty ? "Unknown" : t.maker)
                LabeledContent("USB ID", value: String(format: "%04X:%04X", t.vendorID, t.productID))
                LabeledContent("Buttons", value: "\(t.buttonCount)")
                LabeledContent("Details from", value: t.source)
            }
            HStack {
                Button("Edit Details…") { editing = true }
                // A keyboard's trackball is set up with its keyboard, so forgetting it would only set it up again.
                if !isKeyboardTrackball { Button("Forget This Mouse", role: .destructive) { confirmForget = true } }
            }
        } header: {
            Text(kind.title)
        } footer: {
            Text(isKeyboardTrackball
                 ? "This is the trackball of the keyboard, set up with it. Buttons, scroll direction and pointer speed work on it; settings stored inside the keyboard are on its Keys page."
                 : "Perch knows this mouse from what it reports over USB. Buttons, scroll direction and pointer speed work on it; settings stored inside the mouse (resolution, onboard profiles) are not available for it.")
        }
        .sheet(isPresented: $editing) {
            MouseSetupSheet(store: store, detected: nil, editing: kind) { editing = false }
        }
        .confirmationDialog("Forget \(kind.title)?", isPresented: $confirmForget) {
            Button("Forget and Delete Its Settings", role: .destructive) { store.forget(kind) }
        } message: {
            Text("Its name, photo and everything you set for it in Perch are removed. It shows up as a new mouse if it is still plugged in.")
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
        Section {
            ForEach(0..<ElecomIstPro.stageCount, id: \.self) { i in
                ChoiceSliderRow(title: "Stage \(i + 1)", choices: ElecomIstPro.cpiChoices, value: stage(i), format: "%d CPI")
            }
            Text(statusText).perchFont(.caption).foregroundStyle(store.elecomStatus.message == nil ? Color.secondary : Color.orange)
            HStack {
                Button("Send to the Mouse Again") { actions.sendResolution() }
                    .disabled(store.elecomStatus.routes.isEmpty)
                Button("Reset to 500 / 1000 / 1500") {
                    var settings = store.config.deviceSettings(for: .istPro)
                    settings.cpiStages = ElecomIstPro.defaultStages
                    store.config.setDeviceSettings(settings, for: .istPro)
                }
            }
        } header: {
            Text("Resolution")
        } footer: {
            Text("The button on the mouse cycles through these three. They are stored in the mouse, so they stay when Perch is closed. The mouse can't be asked what it currently has, so the values shown are what Perch last set (or ELECOM's defaults). Report rate is not changed yet.")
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
        Section {
            switch kind {
            case .istPro:
                Label("Three resolution settings, each from 100 to 12,000 CPI, switched with the button on the mouse. Report rate 125 to 1000 Hz (125 Hz over Bluetooth).",
                      systemImage: "scope")
            default:
                Label("ELECOM Mouse Assistant lists no adjustable resolution for the HUGE: it uses the switch on the mouse itself.",
                      systemImage: "scope")
            }
        } header: {
            Text("Resolution")
        } footer: {
            Text("This is what ELECOM Mouse Assistant says the mouse offers. Perch cannot change it yet, so use Mouse Assistant for that.")
        }
    }
}

/// Warnings about other software that also runs a device: Options+ for Logitech devices, G HUB
/// for gaming mice, Mouse Assistant for ELECOM ones. `kind` nil shows whichever matter.
private struct ConflictBanners: View {
    @ObservedObject var store: SettingsStore
    let kind: DeviceKind?

    private func relevant(_ test: (DeviceKind) -> Bool) -> Bool {
        if let kind { return test(kind) }
        return store.knownDevices.contains(where: test)
    }

    var body: some View {
        if store.optionsPlusRunning, relevant({ $0.isLogitech && !$0.usesStandardButtons }) {
            banner("Logi Options+ is running. It also manages Logitech devices, so settings changed here may be overwritten and button presses may do two things. Quit it to let Perch run them.")
        }
        if store.mouseAssistantRunning, relevant({ $0.isElecom }) {
            Section {
                Label("ELECOM Mouse Assistant is running. It also takes your ELECOM mouse's buttons, so a press can do its action as well as Perch's (a button set to a screenshot has been seen to open 1Password's Quick Access too). Quit it to let Perch run the mouse.",
                      systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Button("Quit Mouse Assistant") { MouseAssistant.quit() }
            }
        }
        if store.gHubRunning, relevant({ $0.usesStandardButtons && $0.isLogitech }) {
            banner("Logitech G HUB is running. It also manages gaming mice, so settings changed here may be overwritten. Quit it to let Perch run them.")
        }
    }

    private func banner(_ text: String) -> some View {
        Section {
            Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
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

    var body: some View {
        Section {
            Toggle("Smooth scrolling", isOn: binding(\.enabled))
            if current.enabled {
                SliderRow(title: "Glide", value: binding(\.smoothness), range: 0...1, step: 0.05, format: "%.2f",
                          help: "Left is quick and snappy; right keeps gliding after the click, like a free-spinning wheel.")
                SliderRow(title: "Distance per click", value: binding(\.distance), range: SmoothScrollSettings.distanceRange, step: 0.1, format: "%.1fx",
                          help: "1.0x is about 60 pixels a click.")
                SliderRow(title: "Acceleration", value: binding(\.acceleration), range: 0...1, step: 0.05, format: "%.2f",
                          help: "How much further a fast spin of the wheel travels.")
                DisclosureGroup("Advanced") {
                    Toggle("Tag scrolls like a trackpad", isOn: binding(\.usePhases))
                    Text("Lets Safari and other apps rubber-band at the ends. Some web pages (Chrome on Threads and Google Photos) react badly to it, so it is off unless you want it.")
                        .perchFont(.caption).foregroundStyle(.secondary)
                }
                SmoothScrollTryArea()
            }
        } header: {
            Text("Smooth scrolling")
        } footer: {
            Text("Turns each click of the wheel into a smooth glide, so any mouse can feel like an MX Master in free spin. Leave it off for a mouse that already scrolls smoothly. It only touches a plain wheel: trackpads, Magic Mouse, and scrolling with Shift, Control, Option or Command held are left alone.")
        }
    }
}

/// A short list to scroll with the mouse being set up, so the settings can be felt as they are changed.
private struct SmoothScrollTryArea: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Try it: scroll here with this mouse").perchFont(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(1...60, id: \.self) { i in
                        HStack {
                            Text("Line \(i)")
                            Spacer()
                            Text(String(repeating: "\u{2022}", count: i % 7 + 1)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(i % 2 == 0 ? Color.clear : Color.primary.opacity(0.04))
                    }
                }
            }
            .frame(height: 150)
            .perchCardSurface(radius: 10)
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
        Section {
            Picker("Wheel direction", selection: preference) {
                Text("Follow macOS").tag(ScrollDirectionPreference.followSystem)
                Text("Natural").tag(ScrollDirectionPreference.natural)
                Text("Traditional").tag(ScrollDirectionPreference.traditional)
            }
            .pickerStyle(.segmented)
            Text(meaning).perchFont(.caption).foregroundStyle(.secondary)
        } header: {
            Text("Scroll direction")
        } footer: {
            Text(macOSNote)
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
                // A gaming mouse ignores these while it runs its own profile, so changing one means Perch takes charge.
                if kind.usesStandardButtons, kind.isLogitech, s.runOnMouse == nil, keyPath != \.runOnMouse { s.runOnMouse = false }
                store.config.setDeviceSettings(s, for: kind)
            })
    }

    var body: some View {
        Group {
            mainSection
            if status.hasHaptics { patternsSection }
            if status.hasAnalogButtons { triggersSection }
            if status.hasOnboardProfiles { onboardSection }
        }
    }

    private var patternsSection: some View {
        Section {
            HapticPatternGrid(selection: pickedPattern) { id in
                pickedPattern = id
                actions.playHaptic(id)
            }
            .padding(.vertical, 4)
        } header: {
            Text("\(status.name) haptic patterns")
        } footer: {
            Text("Click a pattern to feel it on the device. The shapes are a sketch of each one, not a measurement. Bind any of them to a button with the Haptic pulse action.")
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
        Section {
            ForEach(Array(status.analogButtons.indices), id: \.self) { i in
                VStack(alignment: .leading, spacing: 10) {
                    Text(i == 0 ? "Left button" : "Right button").font(.headline)
                    SliderRow(title: "Actuation point", value: trigger(\.triggerActuation, i, currents: status.analogButtons.map(\.actuation)),
                              range: 1...Double(status.analogMax.actuation), step: 1, format: "%.0f",
                              help: "How far the button must go down to click. 1 is a hair trigger, \(status.analogMax.actuation) is deep.")
                    SliderRow(title: "Rapid trigger", value: trigger(\.triggerRapid, i, currents: status.analogButtons.map(\.rapidTrigger)),
                              range: 1...Double(status.analogMax.rapidTrigger), step: 1, format: "%.0f",
                              help: "How little you let up before it can click again. 1 is the quickest.")
                    SliderRow(title: "Click haptics", value: trigger(\.triggerHaptics, i, currents: status.analogButtons.map(\.haptics)),
                              range: 0...Double(status.analogMax.haptics), step: 1, format: "%.0f",
                              help: "The strength of the buzz in each click. 0 turns it off.")
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("\(status.name) triggers")
        } footer: {
            Text("The left and right buttons use hall-effect sensors, so their feel is adjustable. These apply while Perch is in charge of the mouse.")
        }
    }

    private var onboardSection: some View {
        Section {
            let onMouse = setting(\.runOnMouse, fallback: status.runsOnboard ?? false)
            Toggle("Run from the mouse's own memory", isOn: onMouse)
            Text(onMouse.wrappedValue
                 ? "The mouse follows the profile stored in it, so it works the same with Perch closed, or on a different computer. Perch's buttons, resolution and trigger settings are not used while this is on."
                 : "Perch is in charge: it sets the mouse up each time it connects, and runs your button actions. Turn this on to make the mouse work on its own.")
                .font(.caption).foregroundStyle(.secondary)

            if status.onboardFormat == 8 {
                Button("Save These Buttons to the Mouse…") { confirmSave = true }
                    .disabled(saving)
                    .confirmationDialog("Save to the mouse?", isPresented: $confirmSave, titleVisibility: .visible) {
                        Button("Save to \(status.name)") { save() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(savePreview.joined(separator: "\n"))
                    }
                ForEach(saveResult, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            } else if let format = status.onboardFormat {
                Text("This mouse stores its profile in format \(format), which Perch cannot write yet.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Run without Perch")
        } footer: {
            Text("Only things a mouse can do alone (mouse buttons, keyboard shortcuts, media keys) can be saved. Anything else keeps its normal job on the mouse. A copy of the mouse's current profile is saved first, and the write is checked afterwards.")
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

    private var mainSection: some View {
        Section {
            HStack {
                Label(status.connection, systemImage: status.connection == "Bluetooth" ? "dot.radiowaves.left.and.right" : "wifi")
                Spacer()
                if let pct = status.batteryPercent { BatteryView(percent: pct, charging: status.charging) }
            }

            if status.hasDPI {
                let dpi = setting(\.dpi, fallback: status.dpi ?? 1000)
                if status.dpiChoices.isEmpty {
                    SliderRow(title: "Pointer resolution",
                              value: Binding(get: { Double(dpi.wrappedValue) }, set: { dpi.wrappedValue = Int($0) }),
                              range: Double(status.dpiMin)...Double(status.dpiMax), step: Double(status.dpiStep),
                              format: "%.0f DPI",
                              help: "How far the pointer moves for each bit of hand movement.")
                } else {
                    ChoiceSliderRow(title: "Pointer resolution", choices: status.dpiChoices, value: dpi, format: "%d DPI",
                                    help: "How far the pointer moves for each bit of hand movement. The slider moves through the \(status.dpiChoices.count) settings this mouse supports.")
                }
            }

            if status.hasSmartShift {
                let mode = setting(\.wheelMode, fallback: status.wheelMode ?? .ratchet)
                Picker("Scroll wheel", selection: mode) {
                    Text("Ratchet (clicks)").tag(DeviceSettings.WheelMode.ratchet)
                    Text("Free spin").tag(DeviceSettings.WheelMode.freeSpin)
                }
                .pickerStyle(.segmented)
                if mode.wrappedValue == .ratchet {
                    let smart = setting(\.smartShift, fallback: (status.smartShiftThreshold ?? 10) != 255)
                    Toggle("SmartShift: a fast flick switches to free spin", isOn: smart)
                    if smart.wrappedValue {
                        SliderRow(title: "SmartShift sensitivity",
                                  value: Binding(get: { Double(setting(\.smartShiftThreshold, fallback: min(status.smartShiftThreshold ?? 10, 50)).wrappedValue) },
                                                 set: { setting(\.smartShiftThreshold, fallback: 10).wrappedValue = Int($0) }),
                                  range: 1...50, step: 1, format: "%.0f",
                                  help: "Lower switches to free spin on a gentler flick.")
                    }
                }
            }
            if status.hasHiResWheel {
            }
            if status.hasThumbWheel {
                Toggle("Reverse the thumb wheel direction", isOn: setting(\.invertThumbWheel, fallback: status.invertThumbWheel ?? false))
            }

            if status.hasHaptics {
                Toggle("Haptic feedback", isOn: setting(\.hapticsEnabled, fallback: status.hapticsEnabled ?? true))
                SliderRow(title: "Haptic strength",
                          value: Binding(get: { Double(setting(\.hapticLevel, fallback: status.hapticLevel ?? 60).wrappedValue) },
                                         set: { setting(\.hapticLevel, fallback: 60).wrappedValue = Int($0) }),
                          range: 0...100, step: 5, format: "%.0f%%")
            }

            if status.hasReportRate {
                let wanted = setting(\.reportRate, fallback: status.reportRateIndex ?? 3)
                // Show what the mouse says it is doing, so a change it refuses is visible rather than silent.
                Picker("Report rate", selection: Binding(get: { status.reportRateIndex ?? wanted.wrappedValue }, set: { wanted.wrappedValue = $0 })) {
                    ForEach(status.reportRateChoices, id: \.self) { Text(SettingsText.hertz($0)).tag($0) }
                }
                if let chosen = kind.flatMap({ store.config.deviceSettings(for: $0).reportRate }), let actual = status.reportRateIndex, chosen != actual {
                    Label("The mouse is still reporting at \(SettingsText.hertz(actual)). It has not accepted \(SettingsText.hertz(chosen)) from Perch.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text("How often the mouse reports its movement. Higher is smoother and uses more battery.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if let kind, !store.config.deviceSettings(for: kind).isEmpty {
                Button("Stop Managing These Settings") {
                    store.config.setDeviceSettings(DeviceSettings(), for: kind)
                }
            }
        } header: {
            Label(status.name, systemImage: kind?.symbol ?? "computermouse")
        } footer: {
            if kind != nil {
                Text("Settings you change here are applied whenever the device connects. Anything you leave alone stays as the device has it.")
            }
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
                .foregroundStyle(percent < 20 && !charging ? .red : .secondary)
            Text("\(percent)%").monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery")
        .accessibilityValue("\(percent) percent\(charging ? ", charging" : "")")
    }
}


