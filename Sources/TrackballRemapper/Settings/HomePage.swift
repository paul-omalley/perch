import AppKit
import IOKit.hid
import RemapperCore
import SwiftUI

/// Home itself, the showpiece of the Material look: a greeting in the biggest type in the app with one live line under it, anything that needs a look
/// on tonal cards, the quick tiles (large toggle buttons that change shape when on, which you can choose), and three hub cards into Presenting,
/// the other hubs. The layout rules are in docs/home-design.md; the Material numbers and roles in RemapperCore's HomeMaterial.swift.
struct HomeLanding: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var keyboards = KeyboardService.shared
    @State private var editing = HomeDemo.openEdit
    @State private var width: CGFloat = 1000
    /// Quick actions that have been pressed and have not shown their result yet: their tile shows a spinner.
    @State private var working: Set<String> = []
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    /// A narrow window gets 16 pt at the sides; anything wider gets 24.
    private var side: CGFloat { width < 560 ? 16 : 24 }

    var body: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let state = HomeDemo.patched(AutomationService.shared.snapshot?())
                content(state)
            }
            .padding(.horizontal, side)
            .padding(.top, 28).padding(.bottom, 28)
            .frame(maxWidth: ShellLayout.contentMaxWidth(for: .hub) + side * 2)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { TrackpadService.shared.refreshPresence() }
        .materialNativeSheet(isPresented: $editing, title: "Quick actions") { QuickActionsEditSheet(store: store) { editing = false } }
    }

    private func content(_ state: AutomationState?) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            // No search bar of Home's own: the navigation's Search (an icon on the rail at 640, a bar from 840) is the one way in, so there is one
            // Tab stop and one VoiceOver button called Search at every width (review I1: at 840 and up Home's bar was a second, identical one).
            header(state)
            attention(state)
            quickActions(state)
            yourPerch(state)
            footer
        }
    }

    // MARK: Devices

    private var devices: [HomeHubs.Device] {
        store.knownDevices.map { kind in
            let status = store.logitechStatuses.first { $0.kind == kind }
            return HomeHubs.Device(id: kind.rawValue, name: kind.title, connected: store.isConnected(kind), battery: status?.batteryPercent, charging: status?.charging ?? false)
        }
    }

    private static func timeText(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    // MARK: Header

    /// The bird and "Perch" (the one title, in primary), the Pause button, then the greeting in display type and the live line under it.
    private func header(_ state: AutomationState?) -> some View {
        let line = HomeStatus.line(connectedDevices: devices.filter(\.connected).count, state: state, formatTime: Self.timeText)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                HomeMark(size: 32)
                Text("Perch").font(interfaceFont.materialFont(.titleLarge, emphasised: true)).foregroundStyle(material.color(.primary))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                HomePauseButton()
            }
            Text(HomeGreeting.text(hour: Calendar.current.component(.hour, from: Date())))
                .font(interfaceFont.materialFont(HomeGreeting.greetingRole, emphasised: true))
                .foregroundStyle(material.color(.onSurface))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            statusText(line).font(interfaceFont.materialFont(HomeGreeting.statusRole)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
    }

    /// "3 devices connected  ·  Keep Awake until 5:00 pm", with Paused in tertiary (the word says it; the colour backs it up).
    private func statusText(_ line: HomeStatus.Line) -> Text {
        let quiet = Color.material(.onSurfaceVariant)
        if line.parts.isEmpty { return Text("Nothing on yet").foregroundColor(quiet) }
        var out = Text("")
        for (i, part) in line.parts.enumerated() {
            if i > 0 { out = out + Text("  \u{00B7}  ").foregroundColor(quiet) }
            out = out + (i == 0 && line.paused ? Text(part).bold().foregroundColor(Color.material(HomeGreeting.paused)) : Text(part).foregroundColor(quiet))
        }
        return out
    }

    // MARK: Needs attention

    private struct Attention: Identifiable {
        let id: String
        let symbol: String
        var tone: HomeAttentionTone = .conflict
        let text: String
        var actionTitle: String?
        var action: (() -> Void)?
    }

    private func attentionItems(_ state: AutomationState?) -> [Attention] {
        var items: [Attention] = []
        if HomeDemo.showAttention { return HomeDemo.attentionItems.map { Attention(id: $0.0, symbol: $0.1, tone: $0.0 == "demo-ax" ? .permission : .conflict, text: $0.2, actionTitle: $0.3, action: {}) } }
        func relevant(_ test: (DeviceKind) -> Bool) -> Bool { store.knownDevices.contains(where: test) }
        if store.optionsPlusRunning, store.anyDevice(managedBy: .optionsPlus) {
            items.append(Attention(id: "options", symbol: "exclamationmark.triangle.fill", text: "Logi Options+ is running. It also manages Logitech devices, so a button press may do two things. Quit it to let Perch run them."))
        }
        if store.mouseAssistantRunning, relevant({ $0.isElecom }) {
            items.append(Attention(id: "assistant", symbol: "exclamationmark.triangle.fill", text: "ELECOM Mouse Assistant is running. It also takes your ELECOM mouse's buttons, so a press can do two things.",
                                   actionTitle: "Quit Mouse Assistant", action: { MouseAssistant.quit() }))
        }
        if store.gHubRunning, store.anyDevice(managedBy: .gHub) {
            items.append(Attention(id: "ghub", symbol: "exclamationmark.triangle.fill", text: "Logitech G HUB is running. It also manages gaming mice, so settings changed here may be overwritten. Quit it to let Perch run them."))
        }
        if !HomeDemo.active {
            if !Permissions.accessibility {
                items.append(Attention(id: "ax", symbol: "lock.trianglebadge.exclamationmark", tone: .permission, text: "Perch needs Accessibility permission to remap buttons and act on keys.",
                                       actionTitle: "Open Settings", action: { Permissions.openSettings(.accessibility) }))
            }
            if Permissions.inputMonitoring != kIOHIDAccessTypeGranted {
                items.append(Attention(id: "im", symbol: "lock.trianglebadge.exclamationmark", tone: .permission, text: "Perch needs Input Monitoring permission to read your mouse buttons.",
                                       actionTitle: "Open Settings", action: { Permissions.openSettings(.inputMonitoring) }))
            }
            if state?.features.alwaysOnTop.on == true, !Permissions.screenRecording {
                items.append(Attention(id: "sr", symbol: "lock.trianglebadge.exclamationmark", tone: .permission, text: "Always On Top is on, but it needs Screen Recording permission to show its live copy.",
                                       actionTitle: "Open Settings", action: { Permissions.openSettings(.screenRecording) }))
            }
        }
        return items
    }

    @ViewBuilder private func attention(_ state: AutomationState?) -> some View {
        let items = attentionItems(state)
        let hasPending = !store.pendingMice.isEmpty || !keyboards.unknown.isEmpty
        if !items.isEmpty || hasPending {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Needs attention")
                ForEach(items) { item in
                    AttentionCard(symbol: item.symbol, tone: item.tone, text: item.text, actionTitle: item.actionTitle, action: item.action)
                        .perchInsertRemove()
                }
                ForEach(store.pendingMice, id: \.self) { mouse in PendingMouseCard(mouse: mouse, store: store) }
                ForEach(keyboards.unknown) { board in PendingKeyboardCard(board: board) }
            }
            .perchAnimation(PerchMotion.state, value: items.map(\.id))
        }
    }

    // MARK: Quick actions

    /// A section's title: headline small, emphasised, a heading for VoiceOver.
    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(interfaceFont.materialFont(.headlineSmall, emphasised: true)).foregroundStyle(material.color(.onSurface))
            .accessibilityAddTraits(.isHeader)
    }

    private func quickActions(_ state: AutomationState?) -> some View {
        let tiles = HomeCatalog.tiles(store.config.home, workspaces: store.config.workspaces, scenes: store.config.scenes, deskKvmPresets: store.config.deskKvm.presets).map { action in
            let s = HomeCatalog.state(of: action, in: state, formatTime: Self.timeText)
            return QuickTileModel(action: action, on: s.on, line: s.line, working: working.contains(action.id))
        }
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    sectionTitle("Quick actions")
                    Text("One click to switch things on or off").font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if !tiles.isEmpty {
                    MaterialButton(title: "Edit", systemImage: "slider.horizontal.3", style: .tonal, size: .small) { editing = true }
                        .help("Choose which quick actions show here, and their order")
                        .accessibilityLabel("Edit quick actions")
                }
            }
            if tiles.isEmpty {
                emptyTiles
            } else {
                QuickActionGrid(tiles: tiles) { tile in run(tile.action, wasOn: tile.on) }
                    .perchAnimation(PerchMotion.state, value: tiles.map(\.id))
            }
        }
    }

    /// No quick actions chosen: say so, and offer the way to choose some (the section's primary action, filled).
    private var emptyTiles: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "square.grid.2x2").font(.system(size: 28)).foregroundStyle(material.color(.primary)).accessibilityHidden(true)
            Text("No quick actions yet").font(interfaceFont.materialFont(.titleMedium)).foregroundStyle(material.color(.onSurface))
            Text("Choose the switches and actions you use most, and they sit here, one click away.")
                .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
            MaterialButton(title: "Choose quick actions", systemImage: "plus", style: .filled, size: .small) { editing = true }
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(material.color(.surfaceContainerLow), in: RoundedRectangle(cornerRadius: MaterialCorner.extraLarge.radius(forHeight: 0), style: .continuous))
        .accessibilityElement(children: .contain)
    }

    /// Runs the action, and shows a spinner on its tile at once. A switch keeps it until the state flips (Keep Awake starting, the camera
    /// starting) or four seconds have passed; an action that only does something keeps it a moment (a workspace, while it runs). Never less
    /// than a quarter of a second, so it does not flicker.
    private func run(_ action: HomeAction, wasOn: Bool) {
        working.insert(action.id)
        MainActor.assumeIsolated { _ = AutomationService.shared.execute?(AutomationInvocation(command: action.command, args: action.args)) }
        let started = Date()
        Task { @MainActor in
            var finished = false
            while Date().timeIntervalSince(started) < 4 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                let elapsed = Date().timeIntervalSince(started)
                guard elapsed >= PerchMotionTokens.minimumWorkingSeconds else { continue }
                if action.kind == .toggle {
                    let now = HomeCatalog.state(of: action, in: HomeDemo.patched(AutomationService.shared.snapshot?()), formatTime: Self.timeText)
                    if HapticRules.completed(wasOn: wasOn, isOn: now.on) { finished = true; break }
                } else if action.id.hasPrefix("workspace:") {
                    if WorkspaceService.shared.progress == nil, elapsed > 0.5 { finished = true; break }
                } else if elapsed > 0.6 { finished = true; break }
            }
            working.remove(action.id)
            if finished { Haptics.fire(.commandCompleted) }       // a light tap when the command is done, not when it was pressed
        }
    }

    // MARK: Your Perch

    private func yourPerch(_ state: AutomationState?) -> some View {
        let people = HomeHubs.devices(devices, limit: width < 700 ? 6 : 8)
        let rows: [(HomeHub, HomeHubs.Row)] = [
            (.devices, people),
            (.input, HomeHubs.input(state: state, macros: store.config.macroList.count)),
            (.presenting, HomeHubs.presenting(state: state)),
            (.desktop, HomeHubs.desktop(state: state)),
            (.media, HomeHubs.media()),
            (.perch, HomeHubs.perch(automationOn: AutomationService.enabled)),
        ]
        return VStack(alignment: .leading, spacing: 16) {
            sectionTitle("Your Perch")
            // Side by side when the window is wide.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 480), spacing: 8, alignment: .top)], alignment: .leading, spacing: 8) {
                ForEach(rows, id: \.0) { hub, row in
                    HubRow(title: hub.title, symbol: hub.symbol, status: row.status, chips: row.chips, more: row.more,
                           index: 0, count: 1, open: { nav.openHub(hub) },
                           chipAction: { chip in hub == .devices ? { nav.open(DeviceKind(chip.id)) } : toolAction(chip) })
                }
            }
        }
    }

    /// A tool chip opens the page for that tool.
    private func toolAction(_ chip: HomeHubs.Chip) -> (() -> Void)? {
        switch chip.id {
        case "Effects", "Cursor Ring": return { nav.openEffects() }
        case "Keystrokes": return { nav.openKeystrokes() }
        case "Keep Awake": return { nav.openPresenting(.keepAwake) }
        case "Desktop": return { nav.openPresenting(.desktop) }
        case "Focus Dim": return { nav.openPresenting(.desktop, anchor: "dim.toggle") }
        case "Hide Desktop": return { nav.openPresenting(.desktop, anchor: "desktop.hide") }
        case "Mirror": return { nav.openPresenting(.mirror) }
        case "Workspaces": return { nav.openPresenting(.workspaces) }
        case "Zoom and Draw": return { nav.openPresenting(.zoomDraw) }
        case "Teleprompter": return { nav.openPresenting(.teleprompter) }
        case "Talk Timer": return { nav.openPresenting(.talkTimer) }
        case "Scenes": return { nav.openPresenting(.scenes) }
        case "Audio": return { nav.openPresenting(.audio) }
        case "Desk KVM": return { nav.openPresenting(.deskKvm) }
        case "Pointer": return { nav.openPointer() }
        case "Wheel": return { nav.openWheel() }
        case "Pointer tools": return { nav.openPresenting(.pointerTools) }
        case "Keyboard": return { nav.openPresenting(.keyboard) }
        case "Macros": return { nav.openMacros() }
        case "Automation": return { nav.openAutomation() }
        case "Backup": return { nav.openBackup() }
        case "Settings": return { nav.openPerchSettings() }
        case "Cursor Wrap", "Auto Hide": return { nav.openPresenting(.pointerTools) }
        case "Find my pointer": return { nav.openPresenting(.pointerTools, anchor: "find.toggle") }
        case "Always On Top": return { nav.openPresenting(.alwaysOnTop) }
        default: return nil
        }
    }

    // MARK: Footer

    private var footer: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return HStack(spacing: 8) {
            Text(version.isEmpty ? "Perch" : "Perch \(version)").foregroundStyle(material.color(.onSurfaceVariant))
            Text("\u{00B7}").foregroundStyle(material.color(.onSurfaceVariant)).accessibilityHidden(true)
            if let url = URL(string: "https://github.com/paul-omalley/perch/releases") { Link("What is new", destination: url).foregroundStyle(material.color(.primary)).underline() }
            Spacer()
        }
        .font(interfaceFont.materialFont(.bodySmall))
    }
}
