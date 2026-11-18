import AppKit
import IOKit.hid
import RemapperCore
import SwiftUI

/// Home itself: a header with one title and one live line, anything that needs a look, the quick actions (which you can choose), and three
/// full-width rows into Presenting, Shared settings and Your devices. The rules and sizes are in docs/home-design.md.
struct HomeLanding: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var keyboards = KeyboardService.shared
    @State private var editing = HomeDemo.openEdit
    @State private var width: CGFloat = 1000
    /// Quick actions that have been pressed and have not shown their result yet: their tile shows a spinner.
    @State private var working: Set<String> = []

    /// A narrow window gets 16 pt at the sides; anything wider gets 24.
    private var side: CGFloat { width < 560 ? 16 : 24 }
    private static let columns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let state = HomeDemo.patched(AutomationService.shared.snapshot?())
                content(state)
            }
            .padding(.horizontal, side)
            .padding(.top, 20).padding(.bottom, 24)
            .frame(maxWidth: 1000 + side * 2)
            .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { TrackpadService.shared.refreshPresence() }
        .materialNativeSheet(isPresented: $editing, title: "Quick actions") { QuickActionsEditSheet(store: store) { editing = false } }
    }

    private func content(_ state: AutomationState?) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            header(state)
            searchField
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

    private func header(_ state: AutomationState?) -> some View {
        let line = HomeStatus.line(connectedDevices: devices.filter(\.connected).count, state: state, formatTime: Self.timeText)
        return HStack(alignment: .top, spacing: 12) {
            Group {
                if let icon = NSApp.applicationIconImage { Image(nsImage: icon).resizable().interpolation(.high) }
                else { Image(systemName: "bird").font(.system(size: 26)).foregroundStyle(Color.material(PerchRoles.accent)) }
            }
            .frame(width: 36, height: 36)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Perch").perchFont(.title, .bold)
                statusText(line).perchFont(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            PauseButton().padding(.top, 4)
        }
    }

    /// "3 devices connected  ·  Keep Awake until 5:00 pm", with Paused in orange.
    private func statusText(_ line: HomeStatus.Line) -> Text {
        if line.parts.isEmpty { return Text("Nothing on yet").foregroundColor(Color.perchSecondary) }
        var out = Text("")
        for (i, part) in line.parts.enumerated() {
            if i > 0 { out = out + Text("  \u{00B7}  ").foregroundColor(Color.perchTertiary) }
            out = out + Text(part).foregroundColor(i == 0 && line.paused ? Color.orange : Color.perchSecondary)
        }
        return out
    }

    // MARK: Search

    /// A field that looks like search and opens the palette (Command-K) on a click: one place to find any page, setting, command or device.
    private var searchField: some View {
        Button { nav.openPalette() } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                Text("Search settings, actions and devices").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text("\u{2318}K").perchFont(.caption).foregroundStyle(Color.perchTertiary).accessibilityHidden(true)
            }
            .perchFont(.callout)
            .foregroundStyle(Color.perchSecondary)
            .padding(.horizontal, 12).frame(height: 34)
            .perchCardSurface(radius: 12)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .perchPress(radius: 12, scale: false)
        .accessibilityLabel("Search")
        .accessibilityHint("Opens search for any page, setting or action. Command K.")
    }

    // MARK: Needs attention

    private struct Attention: Identifiable {
        let id: String
        let symbol: String
        let text: String
        var actionTitle: String?
        var action: (() -> Void)?
    }

    private func attentionItems(_ state: AutomationState?) -> [Attention] {
        var items: [Attention] = []
        if HomeDemo.showAttention { return HomeDemo.attentionItems.map { Attention(id: $0.0, symbol: $0.1, text: $0.2, actionTitle: $0.3, action: {}) } }
        func relevant(_ test: (DeviceKind) -> Bool) -> Bool { store.knownDevices.contains(where: test) }
        if store.optionsPlusRunning, relevant({ $0.isLogitech && !$0.usesStandardButtons }) {
            items.append(Attention(id: "options", symbol: "exclamationmark.triangle.fill", text: "Logi Options+ is running. It also manages Logitech devices, so a button press may do two things. Quit it to let Perch run them."))
        }
        if store.mouseAssistantRunning, relevant({ $0.isElecom }) {
            items.append(Attention(id: "assistant", symbol: "exclamationmark.triangle.fill", text: "ELECOM Mouse Assistant is running. It also takes your ELECOM mouse's buttons, so a press can do two things.",
                                   actionTitle: "Quit Mouse Assistant", action: { MouseAssistant.quit() }))
        }
        if store.gHubRunning, relevant({ $0.usesStandardButtons && $0.isLogitech }) {
            items.append(Attention(id: "ghub", symbol: "exclamationmark.triangle.fill", text: "Logitech G HUB is running. It also manages gaming mice, so settings changed here may be overwritten. Quit it to let Perch run them."))
        }
        if !HomeDemo.active {
            if !Permissions.accessibility {
                items.append(Attention(id: "ax", symbol: "lock.trianglebadge.exclamationmark", text: "Perch needs Accessibility permission to remap buttons and act on keys.",
                                       actionTitle: "Open Settings", action: { Permissions.openSettings(.accessibility) }))
            }
            if Permissions.inputMonitoring != kIOHIDAccessTypeGranted {
                items.append(Attention(id: "im", symbol: "lock.trianglebadge.exclamationmark", text: "Perch needs Input Monitoring permission to read your mouse buttons.",
                                       actionTitle: "Open Settings", action: { Permissions.openSettings(.inputMonitoring) }))
            }
            if state?.features.alwaysOnTop.on == true, !Permissions.screenRecording {
                items.append(Attention(id: "sr", symbol: "lock.trianglebadge.exclamationmark", text: "Always On Top is on, but it needs Screen Recording permission to show its live copy.",
                                       actionTitle: "Open Settings", action: { Permissions.openSettings(.screenRecording) }))
            }
        }
        return items
    }

    @ViewBuilder private func attention(_ state: AutomationState?) -> some View {
        let items = attentionItems(state)
        let hasPending = !store.pendingMice.isEmpty || !keyboards.unknown.isEmpty
        if !items.isEmpty || hasPending {
            VStack(alignment: .leading, spacing: 10) {
                Text("Needs attention").perchFont(.headline)
                ForEach(items) { item in
                    AttentionCard(symbol: item.symbol, text: item.text, actionTitle: item.actionTitle, action: item.action)
                        .perchInsertRemove()
                }
                ForEach(store.pendingMice, id: \.self) { mouse in PendingMouseCard(mouse: mouse, store: store) }
                ForEach(keyboards.unknown) { board in PendingKeyboardCard(board: board) }
            }
            .perchAnimation(PerchMotion.state, value: items.map(\.id))
        }
    }

    // MARK: Quick actions

    private func quickActions(_ state: AutomationState?) -> some View {
        let tiles = HomeCatalog.tiles(store.config.home, workspaces: store.config.workspaces)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Quick actions").perchFont(.headline)
                    Text("One click to switch things on or off").perchFont(.caption).foregroundStyle(.perchSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button { editing = true } label: { Label("Edit", systemImage: "slider.horizontal.3") }
                    .controlSize(.small)
                    .help("Choose which quick actions show here, and their order")
                    .accessibilityLabel("Edit quick actions")
            }
            if tiles.isEmpty {
                HStack {
                    Text("No quick actions. Choose Edit to add some.").perchFont(.callout).foregroundStyle(.perchSecondary)
                    Spacer()
                }
                .padding(16).frame(maxWidth: .infinity, minHeight: QuickActionTile.height)
                .perchCardSurface(radius: 14)
            } else {
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 12) {
                    ForEach(tiles) { action in
                        let s = HomeCatalog.state(of: action, in: state, formatTime: Self.timeText)
                        QuickActionTile(action: action, on: s.on, line: s.line, working: working.contains(action.id)) { run(action, wasOn: s.on) }
                            .perchInsertRemove()
                    }
                }
                .perchAnimation(PerchMotion.state, value: tiles.map(\.id))
            }
        }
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
        let presenting = HomeHubs.presenting(state: state)
        let shared = HomeHubs.shared(macros: store.config.macroList.count, automationOn: AutomationService.enabled)
        let people = HomeHubs.devices(devices, limit: width < 700 ? 6 : 8)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Your Perch").perchFont(.headline)
            HubRow(title: "Presenting", symbol: "sparkles.rectangle.stack", status: presenting.status, chips: presenting.chips, more: presenting.more,
                   open: { nav.openHub(.presenting) }, chipAction: presentingAction)
            HubRow(title: "Shared settings", symbol: "slider.horizontal.3", status: shared.status, chips: shared.chips, more: shared.more,
                   open: { nav.openHub(.shared) }, chipAction: sharedAction)
            HubRow(title: "Your devices", symbol: "computermouse", status: people.status, chips: people.chips, more: people.more,
                   open: { nav.openHub(.devices) }, chipAction: { chip in { nav.open(DeviceKind(chip.id)) } })
        }
    }

    /// A chip on the Presenting row opens the page for that tool.
    private func presentingAction(_ chip: HomeHubs.Chip) -> (() -> Void)? {
        switch chip.id {
        case "Effects", "Cursor Ring": return { nav.openEffects() }
        case "Keystrokes": return { nav.openKeystrokes() }
        case "Keep Awake": return { nav.openPresenting(.keepAwake) }
        case "Desktop": return { nav.openPresenting(.desktop) }
        case "Focus Dim": return { nav.openPresenting(.desktop, anchor: "dim.toggle") }
        case "Hide Desktop": return { nav.openPresenting(.desktop, anchor: "desktop.hide") }
        case "Mirror": return { nav.openPresenting(.mirror) }
        case "Windows": return { nav.openPresenting(.workspaces) }
        case "Cursor Wrap", "Auto Hide": return { nav.openPresenting(.pointerTools) }
        case "Find my pointer": return { nav.openPresenting(.pointerTools, anchor: "find.toggle") }
        case "Always On Top": return { nav.openPresenting(.alwaysOnTop) }
        default: return nil
        }
    }

    private func sharedAction(_ chip: HomeHubs.Chip) -> (() -> Void)? {
        switch chip.id {
        case "Pointer": return { nav.openPointer() }
        case "Wheel": return { nav.openWheel() }
        case "Macros": return { nav.openMacros() }
        case "Automation": return { nav.openAutomation() }
        case "Backup": return { nav.openBackup() }
        default: return nil
        }
    }

    // MARK: Footer

    private var footer: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return HStack(spacing: 6) {
            Text(version.isEmpty ? "Perch" : "Perch \(version)").foregroundStyle(.perchTertiary)
            Text("\u{00B7}").foregroundStyle(.quaternary)
            if let url = URL(string: "https://github.com/paul-omalley/perch/releases") { Link("What is new", destination: url).foregroundStyle(.perchSecondary).underline() }
            Spacer()
        }
        .perchFont(.caption)
    }
}
