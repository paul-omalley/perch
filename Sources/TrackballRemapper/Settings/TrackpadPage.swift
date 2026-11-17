import AppKit
import RemapperCore
import SwiftUI

extension DeviceLayout {
    /// The trackpad: its controls are gestures, listed in the order the Trackpad page shows them. It has no picture or pins; the
    /// page draws the pad itself.
    static let trackpad = DeviceLayout(
        name: "Trackpad", imageName: "", crop: CGRect(x: 0, y: 0, width: 1, height: 1),
        controls: TrackpadGesture.allCases.map {
            ControlSpec(trigger: $0.trigger, name: $0.title, label: nil, symbol: $0.symbol, artOffset: .zero, drawnPosition: .zero)
        },
        illustration: .symmetricMouse)
}

extension TrackpadGesture {
    var symbol: String {
        switch group {
        case .taps: return "hand.tap"
        case .swipes:
            switch swipeDirection {
            case .up: return "arrow.up"
            case .down: return "arrow.down"
            case .left: return "arrow.left"
            case .right, nil: return "arrow.right"
            }
        case .corners: return "square.dashed"
        }
    }
}

/// "Watching" while Perch reads the pad, "Off" when nothing is bound, and a plain word when it cannot.
struct TrackpadStatusChip: View {
    @ObservedObject var service: TrackpadService

    var body: some View {
        if !service.available {
            StatusChip(text: "Not available", tone: .warning)
        } else if service.turnedOffAfterCrash {
            StatusChip(text: "Turned off", tone: .warning)
        } else if service.watching {
            StatusChip(text: "Watching", tone: .good)
        } else {
            StatusChip(text: "Off", tone: .neutral)
        }
    }
}

/// A trackpad drawn as a rounded rectangle. With a gesture chosen, it shows where the fingers go and which way they move.
struct TrackpadIllustration: View {
    var highlight: TrackpadGesture?
    var cornerSize = 0.18

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: min(w, h) * 0.07, style: .continuous)
                    .fill(.quaternary.opacity(0.55))
                RoundedRectangle(cornerRadius: min(w, h) * 0.07, style: .continuous)
                    .strokeBorder(.primary.opacity(0.18), lineWidth: 1.5)
                if let highlight { markers(highlight, in: CGSize(width: w, height: h)) }
            }
            .shadow(color: .black.opacity(0.14), radius: 10, y: 6)
        }
        .aspectRatio(1.45, contentMode: .fit)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func markers(_ g: TrackpadGesture, in size: CGSize) -> some View {
        let dot = min(size.width, size.height) * 0.1
        switch g.group {
        case .taps, .swipes:
            let n = g.fingerCount
            ZStack {
                ForEach(0..<n, id: \.self) { i in
                    Circle().fill(Color.material(PerchRoles.accent).opacity(0.85)).frame(width: dot, height: dot)
                        .offset(x: (CGFloat(i) - CGFloat(n - 1) / 2) * dot * 1.5, y: g.group == .swipes ? 0 : 0)
                }
                if let d = g.swipeDirection {
                    Image(systemName: g.symbol)
                        .font(.system(size: dot * 1.5, weight: .semibold))
                        .foregroundStyle(Color.material(PerchRoles.accent))
                        .offset(x: d == .left ? -dot * 3.4 : (d == .right ? dot * 3.4 : 0), y: d == .up ? -dot * 2.4 : (d == .down ? dot * 2.4 : 0))
                }
            }
        case .corners:
            let c = g.corner ?? .bottomLeft
            let zone = CGSize(width: size.width * cornerSize, height: size.height * cornerSize)
            let right = c == .bottomRight || c == .topRight, bottom = c == .bottomLeft || c == .bottomRight
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.material(PerchRoles.accent).opacity(0.25))
                .frame(width: zone.width, height: zone.height)
                .overlay { Circle().fill(Color.material(PerchRoles.accent).opacity(0.85)).frame(width: dot, height: dot) }
                .position(x: right ? size.width - zone.width / 2 - 3 : zone.width / 2 + 3,
                          y: bottom ? size.height - zone.height / 2 - 3 : zone.height / 2 + 3)
        }
    }
}

/// The Trackpad page: the pad drawn on the left with a live test strip, and every gesture on the right with what it does.
struct TrackpadPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject private var service = TrackpadService.shared
    @State private var selected: TrackpadGesture = .threeFingerTap
    @State private var editing: TrackpadGesture?
    @State private var system = TrackpadService.systemSettings()

    private var settings: TrackpadGestureSettings { store.config.trackpadSettings }
    private var scope: BindingScope { store.scope }

    /// Below this width the pad and the list stack, so neither is squeezed.
    @State private var compact = false

    private var padColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            TrackpadIllustration(highlight: selected, cornerSize: settings.cornerSize)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            Text(selected.title).perchFont(.headline).frame(maxWidth: .infinity)
            testStrip
            systemWarnings
            fineTuning
            CoastCard(store: store, service: service)
            InertiaScrollCard(store: store, service: service)
            footnote
        }
        .padding(compact ? 16 : 24)
    }

    private var gestureList: some View {
        VStack(spacing: 0) {
            listHeader
            List(selection: Binding<TrackpadGesture?>(get: { selected }, set: { if let g = $0 { selected = g } })) {
                ForEach(TrackpadGesture.Group.allCases, id: \.self) { group in
                    Section(group.title) {
                        ForEach(TrackpadGesture.allCases.filter { $0.group == group }) { g in
                            row(g).tag(g)
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    var body: some View {
        Group {
            if compact {
                ScrollView {
                    VStack(spacing: 0) {
                        padColumn
                        Divider()
                        gestureList.frame(height: 560)
                    }
                }
                .searchScroll()
            } else {
                HStack(spacing: 0) {
                    ScrollView { padColumn }.searchScroll().frame(maxWidth: .infinity)
                    Divider()
                    gestureList.frame(width: 340)
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 700 } action: { compact = $0 }
        .onAppear {
            system = TrackpadService.systemSettings()
            // After this update, not during it: the service publishes changes of its own.
            DispatchQueue.main.async { service.setTesting(true) }
        }
        .onDisappear { DispatchQueue.main.async { service.setTesting(false) } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in service.setTesting(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            system = TrackpadService.systemSettings()       // you may have just changed it in System Settings
        }
    }

    // MARK: Left: the pad

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("Trackpad").perchFont(.title2, .semibold)
                TrackpadStatusChip(service: service)
            }
            Text(statusLine).perchFont(.callout).foregroundStyle(.perchSecondary)
        }
    }

    private var statusLine: String {
        if !service.available { return "This Mac does not offer the interface Perch uses to read the trackpad, so gestures are not available." }
        if service.turnedOffAfterCrash { return "Perch quit while it was starting the trackpad, so it has stayed off." }
        if let problem = service.problem { return problem }
        if !MomentumPadRules.padWanted(store.config) { return "Nothing is set below, so Perch is not reading the pad. Give a gesture an action to start." }
        if !service.watching { return "Perch is paused." }
        return store.config.boundTrackpadGestures.isEmpty
            ? "Perch is watching the pad for Coast and Inertia scrolling."
            : "Perch is watching the pad for the gestures you have set."
    }

    private var testStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Label("Test", systemImage: "hand.point.up.left").perchFont(.subheadline, .semibold)
                HStack(spacing: 5) {
                    ForEach(0..<5, id: \.self) { i in
                        Circle().fill(i < service.fingers ? Color.material(PerchRoles.accent) : Color.secondary.opacity(0.25)).frame(width: 11, height: 11)
                    }
                }
                Text("\(service.fingers) finger\(service.fingers == 1 ? "" : "s")").perchFont(.callout).monospacedDigit()
                Spacer(minLength: 0)
            }
            Divider()
            HStack {
                if let last = service.last {
                    Text(last.gesture.title).perchFont(.callout, .medium)
                    Text(plainAgo(last.at)).perchFont(.callout).foregroundStyle(.perchSecondary)
                } else {
                    Text(service.watching ? "Touch the pad. The last gesture Perch recognises shows here." : "The test starts when the pad is being read.")
                        .perchFont(.callout).foregroundStyle(.perchSecondary)
                }
                Spacer(minLength: 0)
                if service.watching {
                    Text(String(format: "biggest contact %.2f", service.largestSize)).perchFont(.caption).monospacedDigit().foregroundStyle(.perchSecondary)
                        .help("How big the largest thing on the pad is. Contacts above the palm limit under Fine tuning are ignored.")
                }
            }
            if service.actionsPaused {
                Label("Perch is paused, so gestures are recognised here but their actions do not run.", systemImage: "pause.circle")
                    .perchFont(.caption).foregroundStyle(.orange)
            }
            if service.turnedOffAfterCrash {
                Button("Try Again") { service.tryAgain() }
            }
        }
        .perchCard()
    }

    @ViewBuilder private var systemWarnings: some View {
        let overlaps = TrackpadSystemGestures.conflicts(bound: store.config.boundTrackpadGestures, settings: system)
        if !overlaps.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("macOS will also act on some of these", systemImage: "exclamationmark.triangle.fill")
                    .perchFont(.callout, .semibold).foregroundStyle(.orange)
                ForEach(overlaps, id: \.self) { Text("• \($0)").perchFont(.callout).foregroundStyle(.perchSecondary) }
                Text("Perch watches the pad but never blocks macOS, so both would happen. Turn the macOS gesture off in System Settings > Trackpad (More Gestures, and Point & Click for taps and corners). Perch only reads those settings and never changes them.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
                Button("Open Trackpad Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") { NSWorkspace.shared.open(url) }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var fineTuning: some View {
        DisclosureGroup("Fine tuning") {
            VStack(alignment: .leading, spacing: 12) {
                SliderRow(title: "Tap time", value: setting(\.tapTime), range: 0.1...0.5, step: 0.01, format: "%.2f s",
                          help: "A tap is over within this long. Raise it if your taps are slow to register.")
                SliderRow(title: "Movement allowed in a tap", value: setting(\.tapTravel), range: 0.01...0.1, step: 0.005, format: "%.3f of the pad",
                          help: "Fingers that slide further than this are not tapping.")
                SliderRow(title: "Distance for a swipe", value: setting(\.swipeDistance), range: 0.05...0.4, step: 0.01, format: "%.2f of the pad",
                          help: "How far three or four fingers travel together. Lower is easier to trigger.")
                SliderRow(title: "Corner size", value: setting(\.cornerSize), range: 0.08...0.35, step: 0.01, format: "%.2f of the pad",
                          help: "How much of each side counts as the corner. Pick a gesture on the right to see it.")
                SliderRow(title: "Ignore contacts bigger than", value: setting(\.palmSize), range: 0.5...8, step: 0.1, format: "%.1f",
                          help: "Palms are far bigger than fingertips. Rest a palm on the pad and watch the biggest contact in the test strip.")
                Button("Reset to Defaults") { store.config.trackpadSettings = TrackpadGestureSettings() }
                    .disabled(settings == TrackpadGestureSettings())
            }
            .padding(.top, 8)
        }
        .perchCard()
    }

    private func setting(_ keyPath: WritableKeyPath<TrackpadGestureSettings, Double>) -> Binding<Double> {
        Binding(get: { store.config.trackpadSettings[keyPath: keyPath] },
                set: { store.config.trackpadSettings[keyPath: keyPath] = $0 })
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Perch reads the trackpad through an undocumented Apple interface (MultitouchSupport). A macOS update could change or remove it. If that happens, only the trackpad feature turns itself off; mice, keyboards and everything else keep working.")
            Text("Perch only watches. Your trackpad keeps all of its normal behaviour, so a gesture that macOS also uses will do both.")
        }
        .perchFont(.caption).foregroundStyle(.perchSecondary)
    }

    // MARK: Right: the gestures

    private var listHeader: some View {
        let custom = TrackpadGesture.allCases.filter { store.config.isCustomised($0.trigger, in: scope) }.count
        return HStack {
            Text("\(TrackpadGesture.allCases.count) gestures").perchFont(.subheadline, .semibold)
            Spacer()
            Text(custom == 0 ? "None set" : "\(custom) set")
                .perchFont(.caption, .medium)
                .foregroundStyle(custom == 0 ? Color.perchSecondary : Color.material(PerchRoles.accent))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(custom == 0 ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.material(PerchRoles.accent).opacity(0.14)), in: Capsule())
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }

    private func row(_ g: TrackpadGesture) -> some View {
        let r = store.config.row(for: g.trigger, in: scope)
        let custom = store.config.isCustomised(g.trigger, in: scope)
        let source = store.config.inheritedSource(for: g.trigger, in: scope)
        return HStack(spacing: 10) {
            Image(systemName: g.symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(custom ? AnyShapeStyle(Color.material(PerchRoles.accent)) : AnyShapeStyle(.quaternary), in: Circle())
                .foregroundStyle(custom ? Color.white : Color.primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(g.title).perchFont(.body)
                let summary = r.summary(macros: store.config.macroList)
                Text(custom ? summary
                     : source.map { "\(summary) · from \(store.name(of: $0))" } ?? "Nothing · left to macOS")
                    .perchFont(.caption)
                    .foregroundStyle(r.macroIsMissing(in: store.config.macroList) ? Color.orange : (custom ? Color.material(PerchRoles.accent) : Color.perchSecondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button("Change…") { selected = g; editing = g }
                .buttonStyle(.borderless)
                .popover(isPresented: Binding(get: { editing == g }, set: { if !$0, editing == g { editing = nil } }), arrowEdge: .leading) {
                    GestureActionEditor(gesture: g, store: store)
                }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }
}

/// What one gesture does, in the same action picker the buttons use.
private struct GestureActionEditor: View {
    let gesture: TrackpadGesture
    @ObservedObject var store: SettingsStore

    /// Actions that are held or toggled with a ball or a button (a trackpad gesture is over in an instant), or need a mouse.
    private static let hidden: Set<String> = [ActionCatalog.gesture, ActionCatalog.press, ActionCatalog.haptic,
                                              ActionCatalog.slowPointer, ActionCatalog.scrollMode]

    var body: some View {
        let scope = store.scope
        let row = Binding(get: { store.config.row(for: gesture.trigger, in: scope) },
                          set: { store.config.setRow($0, for: gesture.trigger, in: scope) })
        Form {
            Section {
                ActionPicker(row: row, defaultID: ActionCatalog.none, hidden: Self.hidden)
                ParameterEditor(row: row, globalSlowPercent: 30, macros: store.config.macroList)
            } header: {
                Text(gesture.title)
            } footer: {
                Text(hint(row.wrappedValue))
            }
            if store.config.isCustomised(gesture.trigger, in: scope) {
                Section {
                    Button(scope.app == nil ? "Restore Default (Nothing)" : "Use What It Inherits") {
                        store.config.clearOwn(gesture.trigger, in: scope)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 360)
    }

    private func hint(_ row: ButtonRow) -> String {
        if row.actionID == ActionCatalog.customShortcut && row.keyCode == nil {
            return "Record a shortcut above. Until you do, this gesture does nothing."
        }
        if [ActionCatalog.launch, ActionCatalog.shell, ActionCatalog.typeText].contains(row.actionID) && row.target.isEmpty {
            return "Fill in the field above. Until you do, this gesture does nothing."
        }
        if row.actionID == ActionCatalog.macro && row.target.isEmpty {
            return "Choose a macro above. Until you do, this gesture does nothing."
        }
        if row.actionID == ActionCatalog.macro {
            return "Plays the macro once each time the gesture happens. A repeat-while-held macro plays once, because a gesture is over in an instant."
        }
        if store.config.isCustomised(gesture.trigger, in: store.scope) {
            return "macOS's own gesture, if it has one, still happens as well."
        }
        return "Nothing is set, so the gesture is left to macOS. Choose an action to give it a job."
    }
}

// MARK: - Momentum

/// The two momentum cards share how they read and write the trackpad's momentum: whatever is edited, the whole value is stored as
/// nothing when it equals the default (see `AppConfig.editMomentum`), so switching a card on and back off leaves no trace. They read
/// and write the trackpad's own record, which is what they show even while Inertia scrolling follows the shared settings.
private func padMomentum<T>(_ store: SettingsStore, _ keyPath: WritableKeyPath<MomentumSettings, T>) -> Binding<T> {
    Binding(get: { store.config.trackpadOwnMomentum[keyPath: keyPath] },
            set: { new in store.config.editMomentum(for: .trackpad) { $0[keyPath: keyPath] = new } })
}

/// A card's header: a switch with the card's name, or just the name when this Mac has no pad to read. Either way it carries the
/// search anchor, when it has one.
private struct MomentumCardHeader: View {
    let title: String
    let summary: String
    let isOn: Binding<Bool>
    let usable: Bool
    var anchor: String?

    var body: some View {
        Group {
            if usable {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).perchFont(.headline)
                        Text(summary).perchFont(.callout).foregroundStyle(.perchSecondary)
                    }
                    Spacer(minLength: 8)
                    Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).perchFont(.headline)
                    Text(summary).perchFont(.callout).foregroundStyle(.perchSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .searchAnchor(anchor)
    }
}

/// Why a momentum card has no controls: this Mac cannot read the pad, or there is no pad to read.
@MainActor private func padUnavailableReason(_ service: TrackpadService) -> String? {
    if !service.available { return "This Mac does not offer the interface Perch uses to read the trackpad, so this is not available." }
    if !service.present { return "No trackpad is connected. The controls appear when one is. Anything you have already set is kept." }
    return nil
}

private func momentumFooter(_ text: String) -> some View {
    Text(text).perchFont(.caption).foregroundStyle(.perchSecondary)
}

/// Cursor coast: flick the pad, lift, and the pointer keeps gliding.
private struct CoastCard: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var service: TrackpadService
    @ObservedObject private var momentum = MomentumService.shared

    private var reason: String? { padUnavailableReason(service) }
    private var enabled: Bool { store.config.momentum(for: .trackpad).cursor.enabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MomentumCardHeader(title: "Coast", summary: "The pointer keeps gliding after you flick and lift.",
                               isOn: padMomentum(store, \.cursor.enabled), usable: reason == nil, anchor: "momentum.cursor")
            if let reason {
                momentumFooter(reason)
            } else if enabled {
                MomentumTuningControls(tuning: padMomentum(store, \.cursor.tuning), sensitivityTitle: "Flick sensitivity")
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("At the screen edge")
                        Spacer(minLength: 12)
                        Picker("At the screen edge", selection: padMomentum(store, \.cursor.edge)) {
                            Text("Slide").tag(MomentumEdge.slide)
                            Text("Bounce").tag(MomentumEdge.bounce)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    momentumFooter("Slide carries on along the edge. Bounce turns back with some of its speed.")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Stop on key press", isOn: padMomentum(store, \.cursor.stopOnKey))
                    momentumFooter("Touching the pad always stops a glide. This also stops it when you press a key.")
                }
                MomentumAppListEditor(title: "Don't coast in these apps", note: "This one list applies to both Coast and Inertia scrolling.", apps: padMomentum(store, \.disabledApps))
                testStrip
            }
            momentumFooter("Flick and lift: the pointer keeps gliding, and touching the trackpad stops it. Mice and trackballs are never affected.")
        }
        .perchCard()
    }

    /// Fingers on the pad, and the speed of the last glide that launched, so a setting can be tried and felt.
    private var testStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 14) {
                Label("Test", systemImage: "hand.point.up.left").perchFont(.subheadline, .semibold)
                HStack(spacing: 5) {
                    ForEach(0..<5, id: \.self) { i in
                        Circle().fill(i < service.fingers ? Color.material(PerchRoles.accent) : Color.secondary.opacity(0.25)).frame(width: 11, height: 11)
                    }
                }
                Text("\(service.fingers) finger\(service.fingers == 1 ? "" : "s")").perchFont(.callout).monospacedDigit()
                Spacer(minLength: 0)
            }
            if let last = momentum.lastCoast {
                HStack(spacing: 6) {
                    Text("Last coast: \(Int(last.speed.rounded()).formatted()) px/s").perchFont(.callout, .medium).monospacedDigit()
                    Text(plainAgo(last.at)).perchFont(.callout).foregroundStyle(.perchSecondary)
                }
            } else {
                Text("Flick the pad and lift. The speed of the last coast shows here.").perchFont(.callout).foregroundStyle(.perchSecondary)
            }
        }
    }
}

/// Inertia scrolling on the pad: a two-finger scroll keeps gliding, with the friction chosen here instead of macOS's.
private struct InertiaScrollCard: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var service: TrackpadService

    private var reason: String? { padUnavailableReason(service) }
    private var enabled: Bool { store.config.momentum(for: .trackpad).scroll.enabled }
    /// The shared Inertia scrolling settings drive the pad, so this card's own controls are hidden (and its own values kept).
    private var following: Bool { store.config.followsSharedInertia }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MomentumCardHeader(title: "Inertia scrolling", summary: "A two-finger scroll keeps gliding after you lift.",
                               isOn: padMomentum(store, \.scroll.enabled), usable: reason == nil && !following)
            if let reason {
                momentumFooter(reason)
            } else if following {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Following the shared settings").perchFont(.callout, .medium)
                    momentumFooter("Set them under Wheel & Scrolling, in the Inertia scrolling section. Your own trackpad settings are kept for when you turn this off.")
                    Button("Use separate trackpad settings") { store.config.setMomentumOnTrackpad(false) }
                }
                MomentumAppListEditor(title: "Don't glide in these apps",
                                      note: "This one list applies to both Coast and Inertia scrolling. Apps from the shared list are added too.",
                                      apps: padMomentum(store, \.disabledApps))
            } else if enabled {
                MomentumTuningControls(tuning: padMomentum(store, \.scroll.tuning), sensitivityTitle: "Flick sensitivity")
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Stop on click", isOn: padMomentum(store, \.scroll.stopOnClick))
                    momentumFooter("Touching the pad always stops a glide. This also stops it when you click.")
                }
                MomentumAppListEditor(title: "Don't glide in these apps", note: "This one list applies to both Coast and Inertia scrolling.", apps: padMomentum(store, \.disabledApps))
            }
            momentumFooter("Two-finger scrolls keep gliding with your own friction instead of macOS's. Touch the pad to stop.")
        }
        .perchCard()
    }
}
