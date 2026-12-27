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

/// For the pictures and the accessibility check only: the pad's state shown in place of the real service's, and the page does not start reading the pad
/// (starting it would read the real trackpad and mark a start in the app's defaults). Nothing in the app sets it.
@MainActor
enum TrackpadPictures {
    static var active = false
    static var watching = true
    static var present = true
    static var fingers = 2
}

/// "Watching" while Perch reads the pad (the strong tone, with a live dot that breathes while Reduce Motion is off), "Off" when nothing is bound, and a
/// plain word in the error container when it cannot. `large` is the Trackpad page's header; the small one sits on device cards.
struct TrackpadStatusChip: View {
    @ObservedObject var service: TrackpadService
    var large = false
    @PerchTypeface private var interfaceFont
    @Environment(\.material) private var material

    private var state: (text: String, tone: TrackpadStatusTone) {
        if !service.available { return ("Not available", .blocked) }
        if service.turnedOffAfterCrash { return ("Turned off", .blocked) }
        if service.watching || (TrackpadPictures.active && TrackpadPictures.watching) { return ("Watching", .watching) }
        return ("Off", .off)
    }

    var body: some View {
        let (text, tone) = state
        HStack(spacing: 6) {
            if tone == .watching { LiveDot(colour: material.color(tone.content)) }
            else { Image(systemName: tone == .blocked ? "exclamationmark.circle" : "pause.circle").font(.system(size: large ? 13 : 11, weight: .semibold)) }
            Text(text)
        }
        .font(interfaceFont.materialFont(large ? .labelLarge : .labelMedium))
        .foregroundStyle(material.color(tone.content))
        .padding(.horizontal, large ? 12 : 10)
        .frame(minHeight: large ? 32 : 24)
        .background(material.color(tone.container), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Trackpad: \(text)")
    }
}

/// A dot that breathes, for something live (the pad being read). Still with Reduce Motion.
private struct LiveDot: View {
    let colour: Color
    @MaterialReduceMotion private var reduceMotion
    @State private var breathing = false

    var body: some View {
        Circle().fill(colour).frame(width: 8, height: 8)
            .overlay { Circle().stroke(colour, lineWidth: 2).scaleEffect(breathing ? 2.2 : 1).opacity(breathing ? 0 : 0.6) }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { breathing = true }
            }
            .accessibilityHidden(true)
    }
}

/// A trackpad drawn as a rounded rectangle on the page's surface roles. With a gesture chosen, it shows where the fingers go and which way they move.
struct TrackpadIllustration: View {
    var highlight: TrackpadGesture?
    var cornerSize = 0.18
    @Environment(\.material) private var material
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: min(w, h) * 0.07, style: .continuous)
                    .fill(material.color(PointerMaterialMetrics.padFace))
                RoundedRectangle(cornerRadius: min(w, h) * 0.07, style: .continuous)
                    .strokeBorder(material.color(PointerMaterialMetrics.padEdge), lineWidth: 1.5)
                if let highlight {
                    markers(highlight, in: CGSize(width: w, height: h))
                        .id(highlight)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .materialElevation(3)
            .animation(reduceMotion ? nil : PerchMotion.animation(.defaultSpatial), value: highlight)
        }
        .aspectRatio(1.45, contentMode: .fit)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func markers(_ g: TrackpadGesture, in size: CGSize) -> some View {
        let dot = min(size.width, size.height) * 0.1
        let marker = material.color(PointerMaterialMetrics.padMarker)
        switch g.group {
        case .taps, .swipes:
            let n = g.fingerCount
            ZStack {
                ForEach(0..<n, id: \.self) { i in
                    Circle().fill(marker).frame(width: dot, height: dot)
                        .offset(x: (CGFloat(i) - CGFloat(n - 1) / 2) * dot * 1.5)
                }
                if let d = g.swipeDirection {
                    Image(systemName: g.symbol)
                        .font(.system(size: dot * 1.5, weight: .semibold))
                        .foregroundStyle(marker)
                        .offset(x: d == .left ? -dot * 3.4 : (d == .right ? dot * 3.4 : 0), y: d == .up ? -dot * 2.4 : (d == .down ? dot * 2.4 : 0))
                }
            }
        case .corners:
            let c = g.corner ?? .bottomLeft
            let zone = CGSize(width: size.width * cornerSize, height: size.height * cornerSize)
            let right = c == .bottomRight || c == .topRight, bottom = c == .bottomLeft || c == .bottomRight
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(material.color(PointerMaterialMetrics.padCornerZone))
                .frame(width: zone.width, height: zone.height)
                .overlay { Circle().fill(marker).frame(width: dot, height: dot) }
                .position(x: right ? size.width - zone.width / 2 - 4 : zone.width / 2 + 4,
                          y: bottom ? size.height - zone.height / 2 - 4 : zone.height / 2 + 4)
        }
    }
}

/// The Trackpad (Gestures) page in Material 3 Expressive, the same shape as the Buttons page: the pad on a stage (the stage's soft wash of the primary
/// colour, the pad showing the chosen gesture), the gestures as a roving list beside it (one Tab stop; the arrows choose; the chosen one is the selected
/// item, and what it does opens under it, as Material items), and the pad's own settings (the test, fine tuning, Coast, Inertia scrolling) as sections.
struct TrackpadPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject private var service = TrackpadService.shared
    @State private var selected: TrackpadGesture = .threeFingerTap
    @State private var system = TrackpadService.systemSettings()

    private var settings: TrackpadGestureSettings { store.config.trackpadSettings }

    /// Below this width the pad and the list stack, so neither is squeezed.
    @State private var compact = false

    private var stage: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            TrackpadIllustration(highlight: selected, cornerSize: settings.cornerSize)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            GestureNamePill(gesture: selected)
                .frame(maxWidth: .infinity)
        }
        .padding(compact ? 16 : 24)
        .frame(maxWidth: .infinity)
        .background { StageBackdrop() }
        .padding(compact ? 12 : 16)
    }

    /// The page's sections under the stage.
    private var details: some View {
        VStack(alignment: .leading, spacing: 28) {
            TrackpadTestSection(store: store, service: service)
            systemWarnings
            FineTuningSection(store: store)
            CoastSection(store: store, service: service)
            PadInertiaSection(store: store, service: service)
            footnote
        }
        .padding(.horizontal, compact ? 16 : 28)
        .padding(.top, 4)
        .padding(.bottom, 32)
        .frame(maxWidth: ShellLayout.contentMaxWidth(for: .form), alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    var body: some View {
        Group {
            if compact {
                ScrollView {
                    VStack(spacing: 0) {
                        stage
                        GestureList(store: store, selected: $selected, scrolls: false).padding(.horizontal, 12).padding(.bottom, 20)
                        details
                    }
                }
                .searchScroll()
            } else {
                HStack(spacing: 0) {
                    ScrollView { VStack(spacing: 0) { stage; details } }.searchScroll().frame(maxWidth: .infinity)
                    GestureList(store: store, selected: $selected, scrolls: true).frame(width: 340).padding(.trailing, 12)
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 700 } action: { compact = $0 }
        .onAppear {
            system = TrackpadService.systemSettings()
            // After this update, not during it: the service publishes changes of its own.
            if !TrackpadPictures.active { DispatchQueue.main.async { service.setTesting(true) } }
        }
        .onDisappear { if !TrackpadPictures.active { DispatchQueue.main.async { service.setTesting(false) } } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in if !TrackpadPictures.active { service.setTesting(false) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            system = TrackpadService.systemSettings()       // you may have just changed it in System Settings
        }
    }

    // MARK: The stage

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text("Trackpad").font(interfaceFont.materialFont(.headlineSmall)).foregroundStyle(.material(.onSurface)).accessibilityAddTraits(.isHeader)
                TrackpadStatusChip(service: service, large: true)
            }
            Text(statusLine).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    @PerchTypeface private var interfaceFont

    private var statusLine: String {
        if !service.available { return "This Mac does not offer the interface Perch uses to read the trackpad, so gestures are not available." }
        if service.turnedOffAfterCrash { return "Perch quit while it was starting the trackpad, so it has stayed off." }
        if let problem = service.problem { return problem }
        if !MomentumPadRules.padWanted(store.config) { return "Nothing is set below, so Perch is not reading the pad. Give a gesture an action to start." }
        if !service.watching && !(TrackpadPictures.active && TrackpadPictures.watching) { return "Perch is paused." }
        return store.config.boundTrackpadGestures.isEmpty
            ? "Perch is watching the pad for Coast and Inertia scrolling."
            : "Perch is watching the pad for the gestures you have set."
    }

    // MARK: The sections

    @ViewBuilder private var systemWarnings: some View {
        let overlaps = TrackpadSystemGestures.conflicts(bound: store.config.boundTrackpadGestures, settings: system)
        if !overlaps.isEmpty {
            AttentionCard(symbol: "exclamationmark.triangle.fill", tone: .conflict,
                          text: "macOS will also act on some of these: \(overlaps.joined(separator: "; ")). Perch watches the pad but never blocks macOS, so both would happen. Turn the macOS gesture off in System Settings > Trackpad (More Gestures, and Point & Click for taps and corners). Perch only reads those settings and never changes them.",
                          actionTitle: "Open Trackpad Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") { NSWorkspace.shared.open(url) }
            }
        }
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Perch reads the trackpad through an undocumented Apple interface (MultitouchSupport). A macOS update could change or remove it. If that happens, only the trackpad feature turns itself off; mice, keyboards and everything else keep working.")
            Text("Perch only watches. Your trackpad keeps all of its normal behaviour, so a gesture that macOS also uses will do both.")
        }
        .font(interfaceFont.materialFont(.bodySmall))
        .foregroundStyle(.material(.onSurfaceVariant))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, MaterialListMetrics.leadingSpace)
    }
}

/// The chosen gesture's name under the pad, in a pill of its own (never on the stage's wash; see PointerContrastPairs).
private struct GestureNamePill: View {
    let gesture: TrackpadGesture
    @PerchTypeface private var interfaceFont

    var body: some View {
        Label(gesture.title, systemImage: gesture.symbol)
            .font(interfaceFont.materialFont(.titleMedium))
            .foregroundStyle(.material(.onSurface))
            .padding(.horizontal, 16).frame(minHeight: 36)
            .background(.material(PointerMaterialMetrics.gestureNamePill), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Shown on the pad: \(gesture.title)")
    }
}

/// Fingers on the pad and the last gesture Perch recognised, so a setting can be tried as it is changed.
private struct TrackpadTestSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var service: TrackpadService
    @PerchTypeface private var interfaceFont

    private var watching: Bool { service.watching || (TrackpadPictures.active && TrackpadPictures.watching) }
    private var fingers: Int { TrackpadPictures.active ? TrackpadPictures.fingers : service.fingers }

    var body: some View {
        MaterialSettingsSection("Test") {
            MaterialListBlock(spacing: 10) {
                FingerDots(count: fingers)
                HStack(alignment: .firstTextBaseline) {
                    if let last = service.last {
                        Text(last.gesture.title).font(interfaceFont.materialFont(.titleSmall))
                        Text(plainAgo(last.at)).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant))
                    } else {
                        Text(watching ? "Touch the pad. The last gesture Perch recognises shows here." : "The test starts when the pad is being read.")
                            .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if watching {
                        Text(String(format: "biggest contact %.2f", service.largestSize))
                            .font(interfaceFont.materialFont(.bodySmall)).monospacedDigit().foregroundStyle(.material(.onSurfaceVariant))
                            .help("How big the largest thing on the pad is. Contacts above the palm limit under Fine tuning are ignored.")
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if service.actionsPaused {
                MaterialNoteItem(text: "Perch is paused, so gestures are recognised here but their actions do not run.", warning: true)
            }
            if service.turnedOffAfterCrash {
                MaterialActionsBlock { MaterialButton(title: "Try Again", systemImage: "arrow.clockwise", style: .filled) { service.tryAgain() } }
            }
        }
    }
}

/// Five places for fingers, lit for each finger on the pad, and the count in words.
private struct FingerDots: View {
    let count: Int
    @PerchTypeface private var interfaceFont
    @Environment(\.material) private var material
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        HStack(spacing: 14) {
            Label("Fingers", systemImage: "hand.point.up.left").font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(material.color(.onSurface))
            HStack(spacing: 6) {
                ForEach(0..<5, id: \.self) { i in
                    Circle().fill(material.color(i < count ? PointerMaterialMetrics.fingerOn : PointerMaterialMetrics.fingerOff))
                        .frame(width: PointerMaterialMetrics.fingerDot, height: PointerMaterialMetrics.fingerDot)
                        .scaleEffect(i < count && !reduceMotion ? 1.15 : 1)
                }
            }
            .accessibilityHidden(true)
            Text("\(count) finger\(count == 1 ? "" : "s")").font(interfaceFont.materialFont(.bodyMedium)).monospacedDigit().foregroundStyle(material.color(.onSurfaceVariant))
            Spacer(minLength: 0)
        }
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: count)
        .accessibilityElement(children: .combine)
    }
}

/// How taps, swipes, corners and palms are told apart, folded away until asked for.
private struct FineTuningSection: View {
    @ObservedObject var store: SettingsStore
    @State private var open = false

    private func setting(_ keyPath: WritableKeyPath<TrackpadGestureSettings, Double>) -> Binding<Double> {
        Binding(get: { store.config.trackpadSettings[keyPath: keyPath] },
                set: { store.config.trackpadSettings[keyPath: keyPath] = $0 })
    }

    var body: some View {
        MaterialSettingsSection("Fine tuning") {
            MaterialDisclosureItem(title: "Taps, swipes, corners and palms", supporting: "How Perch tells one gesture from another.", isExpanded: $open)
            if open {
                MaterialSliderItem(title: "Tap time", value: setting(\.tapTime), range: 0.1...0.5, step: 0.01, format: "%.2f s",
                                   help: "A tap is over within this long. Raise it if your taps are slow to register.")
                MaterialSliderItem(title: "Movement allowed in a tap", value: setting(\.tapTravel), range: 0.01...0.1, step: 0.005, format: "%.3f of the pad",
                                   help: "Fingers that slide further than this are not tapping.")
                MaterialSliderItem(title: "Distance for a swipe", value: setting(\.swipeDistance), range: 0.05...0.4, step: 0.01, format: "%.2f of the pad",
                                   help: "How far three or four fingers travel together. Lower is easier to trigger.")
                MaterialSliderItem(title: "Corner size", value: setting(\.cornerSize), range: 0.08...0.35, step: 0.01, format: "%.2f of the pad",
                                   help: "How much of each side counts as the corner. Choose a corner gesture in the list to see it on the pad.")
                MaterialSliderItem(title: "Ignore contacts bigger than", value: setting(\.palmSize), range: 0.5...8, step: 0.1, format: "%.1f",
                                   help: "Palms are far bigger than fingertips. Rest a palm on the pad and watch the biggest contact in the test.")
                MaterialActionsBlock {
                    MaterialButton(title: "Reset to Defaults", systemImage: "arrow.counterclockwise", style: .text) { store.config.trackpadSettings = TrackpadGestureSettings() }
                        .disabled(store.config.trackpadSettings == TrackpadGestureSettings())
                }
            }
        }
    }
}

// MARK: - The gestures

/// The gestures as a Material list that is ONE Tab stop, as the Buttons page's control list: the chosen gesture holds it (and its focus ring), Up and Down
/// (and Home, End) choose the next, a click chooses. The chosen gesture's editor opens under it as Material items (its own Tab stops), in place of the old
/// Change… popover. VoiceOver reads each row as a button with the gesture's name, what it does, and whether it is chosen; its press chooses it.
private struct GestureList: View {
    @ObservedObject var store: SettingsStore
    @Binding var selected: TrackpadGesture
    let scrolls: Bool
    @FocusState private var focused: TrackpadGesture?
    @PerchTypeface private var interfaceFont

    /// Every gesture in the order the list shows them (group by group).
    private static let order: [TrackpadGesture] = TrackpadGesture.Group.allCases.flatMap { g in TrackpadGesture.allCases.filter { $0.group == g } }

    private func choose(_ g: TrackpadGesture, focus: Bool) {
        selected = g
        if focus { DispatchQueue.main.async { focused = g } }
    }

    private func move(_ key: KeyEquivalent) -> SwiftUI.KeyPress.Result {
        let order = Self.order
        let from = order.firstIndex(of: selected) ?? 0
        let to: Int
        switch key {
        case .upArrow: to = max(from - 1, 0)
        case .downArrow: to = min(from + 1, order.count - 1)
        case .home: to = 0
        default: to = order.count - 1
        }
        choose(order[to], focus: true)
        return .handled
    }

    private var header: some View {
        let custom = TrackpadGesture.allCases.filter { store.config.isCustomised($0.trigger, in: store.scope) }.count
        let chip = custom == 0 ? DeviceMaterialMetrics.defaultChip : DeviceMaterialMetrics.changedChip
        return HStack {
            Text("\(TrackpadGesture.allCases.count) gestures").font(interfaceFont.materialFont(.titleMedium)).foregroundStyle(.material(.onSurface))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Text(custom == 0 ? "None set" : "\(custom) set")
                .font(interfaceFont.materialFont(.labelLarge))
                .foregroundStyle(.material(chip.label))
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(.material(chip.container), in: Capsule())
        }
        .padding(.horizontal, 8).padding(.top, 20).padding(.bottom, 4)
        .accessibilityElement(children: .combine)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(TrackpadGesture.Group.allCases, id: \.self) { group in
                let members = TrackpadGesture.allCases.filter { $0.group == group }
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.title)
                        .font(interfaceFont.materialFont(MaterialListMetrics.sectionTitleRole))
                        .foregroundStyle(.material(.onSurfaceVariant))
                        .padding(.horizontal, MaterialListMetrics.leadingSpace).padding(.bottom, 8)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: MaterialListMetrics.segmentedGap) {
                        ForEach(Array(members.enumerated()), id: \.element) { index, g in
                            GestureRow(gesture: g, store: store, isSelected: g == selected, isFocused: focused == g, index: index, count: members.count)
                                .id(g)
                                .contentShape(Rectangle())
                                .onTapGesture { choose(g, focus: true) }
                                .focusable(g == selected)
                                .focused($focused, equals: g)
                                .focusEffectDisabled()
                                .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { move($0.key) }
                                .accessibilityAction { choose(g, focus: false) }
                            if g == selected {
                                TrackpadGestureEditor(gesture: g, store: store)
                                    .padding(.top, 6).padding(.bottom, 8).padding(.leading, 12)
                                    .transition(.opacity)
                            }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Gestures")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if scrolls {
                ScrollViewReader { proxy in
                    ScrollView { rows.padding(.vertical, 12) }
                        .onChange(of: selected) { _, now in withAnimation(nil) { proxy.scrollTo(now) } }
                }
            } else {
                rows.padding(.top, 12)
            }
        }
    }
}

private struct GestureRow: View {
    let gesture: TrackpadGesture
    @ObservedObject var store: SettingsStore
    let isSelected: Bool
    let isFocused: Bool
    let index: Int
    let count: Int
    @State private var hovering = false
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let scope = store.scope
        let r = store.config.row(for: gesture.trigger, in: scope)
        let custom = store.config.isCustomised(gesture.trigger, in: scope)
        let source = store.config.inheritedSource(for: gesture.trigger, in: scope)
        let summary = r.summary(macros: store.config.macroList)
        let missing = r.macroIsMissing(in: store.config.macroList)
        let line = custom ? summary : source.map { "\(summary) · from \(store.name(of: $0))" } ?? "Nothing · left to macOS"
        let colours = MaterialListMetrics.colours(tier: .standard, selected: isSelected, disabled: false)
        let corners = MaterialListMetrics.corners(index: index, count: count, selected: isSelected)
        let h = MaterialListMetrics.minimumHeight(lines: 2)
        let top = corners.top.radius(forHeight: h), bottom = corners.bottom.radius(forHeight: h)
        let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top))
        let tone: ControlBadgeTone = custom ? .changed : .standard
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(material.color(tone.container))
                Image(systemName: gesture.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(material.color(tone.content))
            }
            .frame(width: 36, height: 36)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(gesture.title).font(interfaceFont.materialFont(.bodyLarge)).foregroundStyle(material.color(colours.headline))
                HStack(spacing: 4) {
                    if missing { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(isSelected ? material.color(colours.supporting) : material.color(DeviceMaterialMetrics.warningText)) }
                    Text(line).lineLimit(1).foregroundStyle(material.color(colours.supporting))
                }
                .font(interfaceFont.materialFont(.bodyMedium))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: h, alignment: .leading)
        .background(shape.fill(material.color(colours.container)))
        .overlay { shape.fill(material.color(colours.layer)).opacity(MaterialStateLayer.opacity(hovered: hovering, focused: isFocused, pressed: false)).allowsHitTesting(false) }
        .overlay {
            if isFocused {
                shape.inset(by: MaterialStateLayer.focusRingOffset)
                    .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
            }
        }
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(gesture.title)
        .accessibilityValue(missing ? "\(line). The macro is missing" : line)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// What one trackpad gesture does: the same action picker and parameter items the Buttons page's detail uses (the Material parameter items, `material: true`), the
/// hint, and the way back to nothing. Shown under the chosen gesture in the list.
struct TrackpadGestureEditor: View {
    let gesture: TrackpadGesture
    @ObservedObject var store: SettingsStore

    /// Actions that are held or toggled with a ball or a button (a trackpad gesture is over in an instant), or need a mouse.
    static let hidden: Set<String> = ["pushToTalk", "pushToMute", ActionCatalog.gesture, ActionCatalog.press, ActionCatalog.ring, ActionCatalog.haptic,
                                      ActionCatalog.slowPointer, ActionCatalog.scrollMode]

    var body: some View {
        let scope = store.scope
        let row = Binding(get: { store.config.row(for: gesture.trigger, in: scope) },
                          set: { store.config.setRow($0, for: gesture.trigger, in: scope) })
        MaterialListSection(title: nil, tier: .high) {
            MaterialListBlock(spacing: 6) {
                Text("Action").accessibilityHidden(true)
                ActionPicker(row: row, defaultID: ActionCatalog.none, hidden: Self.hidden, showsTitle: false).frame(maxWidth: .infinity, alignment: .leading)
            }
            if ParameterEditor.hasContent(row.wrappedValue.actionID) {
                ParameterEditor(row: row, globalSlowPercent: 30, macros: store.config.macroList, material: true)
            }
            MaterialNoteItem(text: hint(row.wrappedValue))
            if store.config.isCustomised(gesture.trigger, in: scope) {
                MaterialActionsBlock {
                    MaterialButton(title: scope.app == nil ? "Restore Default (Nothing)" : "Use What It Inherits", systemImage: "arrow.uturn.backward", style: .tonal) {
                        store.config.clearOwn(gesture.trigger, in: scope)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What \(gesture.title) does")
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

/// The two momentum sections share how they read and write the trackpad's momentum: whatever is edited, the whole value is stored as nothing when it
/// equals the default (see `AppConfig.editMomentum`), so switching one on and back off leaves no trace. They read and write the trackpad's own record,
/// which is what they show even while Inertia scrolling follows the shared settings.
private func padMomentum<T>(_ store: SettingsStore, _ keyPath: WritableKeyPath<MomentumSettings, T>) -> Binding<T> {
    Binding(get: { store.config.trackpadOwnMomentum[keyPath: keyPath] },
            set: { new in store.config.editMomentum(for: .trackpad) { $0[keyPath: keyPath] = new } })
}

/// Why a momentum section has no controls: this Mac cannot read the pad, or there is no pad to read.
@MainActor private func padUnavailableReason(_ service: TrackpadService) -> String? {
    if !service.available { return "This Mac does not offer the interface Perch uses to read the trackpad, so this is not available." }
    if !(service.present || (TrackpadPictures.active && TrackpadPictures.present)) {
        return "No trackpad is connected. The controls appear when one is. Anything you have already set is kept."
    }
    return nil
}

/// Cursor coast: flick the pad, lift, and the pointer keeps gliding.
private struct CoastSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var service: TrackpadService
    @ObservedObject private var momentum = MomentumService.shared
    @PerchTypeface private var interfaceFont

    private var reason: String? { padUnavailableReason(service) }
    private var enabled: Bool { store.config.momentum(for: .trackpad).cursor.enabled }

    var body: some View {
        MaterialSettingsSection("Coast", footer: "Flick and lift: the pointer keeps gliding, and touching the trackpad stops it. Mice and trackballs are never affected.") {
            if let reason {
                MaterialListItem(headline: "Coast", supporting: reason, leading: { MaterialListIcon(systemImage: "hand.raised.slash") })
                    .searchAnchor("momentum.cursor")
            } else {
                MaterialSwitchItem("Coast", supporting: "The pointer keeps gliding after you flick and lift.", isOn: padMomentum(store, \.cursor.enabled), anchor: "momentum.cursor")
                if enabled {
                    MomentumTuningControls(tuning: padMomentum(store, \.cursor.tuning), sensitivityTitle: "Flick sensitivity")
                    MaterialChoiceItem(title: "At the screen edge", choices: [(MomentumEdge.slide, "Slide"), (.bounce, "Bounce")],
                                       selection: padMomentum(store, \.cursor.edge), note: "Slide carries on along the edge. Bounce turns back with some of its speed.")
                    MaterialSwitchItem("Stop on key press", supporting: "Touching the pad always stops a glide. This also stops it when you press a key.",
                                       isOn: padMomentum(store, \.cursor.stopOnKey))
                    MomentumAppListEditor(title: "Don't coast in these apps", note: "This one list applies to both Coast and Inertia scrolling.", apps: padMomentum(store, \.disabledApps))
                    MaterialListBlock(spacing: 10) {
                        FingerDots(count: TrackpadPictures.active ? TrackpadPictures.fingers : service.fingers)
                        Group {
                            if let last = momentum.lastCoast {
                                Text("Last coast: \(Int(last.speed.rounded()).formatted()) px/s, \(plainAgo(last.at))").monospacedDigit()
                            } else {
                                Text("Flick the pad and lift. The speed of the last coast shows here.")
                            }
                        }
                        .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant))
                    }
                }
            }
        }
    }
}

/// Inertia scrolling on the pad: a two-finger scroll keeps gliding, with the friction chosen here instead of macOS's.
private struct PadInertiaSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var service: TrackpadService

    private var reason: String? { padUnavailableReason(service) }
    private var enabled: Bool { store.config.momentum(for: .trackpad).scroll.enabled }
    /// The shared Inertia scrolling settings drive the pad, so this section's own controls are hidden (and its own values kept).
    private var following: Bool { store.config.followsSharedInertia }

    var body: some View {
        MaterialSettingsSection("Inertia scrolling", footer: "Two-finger scrolls keep gliding with your own friction instead of macOS's. Touch the pad to stop.") {
            if let reason {
                MaterialListItem(headline: "Inertia scrolling", supporting: reason, leading: { MaterialListIcon(systemImage: "hand.raised.slash") })
            } else if following {
                MaterialListItem(headline: "Following the shared settings",
                                 supporting: "Set them under Wheel & Scrolling, in the Inertia scrolling section. Your own trackpad settings are kept for when you turn this off.",
                                 leading: { MaterialListIcon(systemImage: "link") })
                MaterialActionsBlock {
                    MaterialButton(title: "Use separate trackpad settings", systemImage: "link.badge.plus", style: .tonal) { store.config.setMomentumOnTrackpad(false) }
                }
                MomentumAppListEditor(title: "Don't glide in these apps",
                                      note: "This one list applies to both Coast and Inertia scrolling. Apps from the shared list are added too.",
                                      apps: padMomentum(store, \.disabledApps))
            } else {
                MaterialSwitchItem("Inertia scrolling", supporting: "A two-finger scroll keeps gliding after you lift.", isOn: padMomentum(store, \.scroll.enabled))
                if enabled {
                    MomentumTuningControls(tuning: padMomentum(store, \.scroll.tuning), sensitivityTitle: "Flick sensitivity")
                    MaterialSwitchItem("Stop on click", supporting: "Touching the pad always stops a glide. This also stops it when you click.",
                                       isOn: padMomentum(store, \.scroll.stopOnClick))
                    MomentumAppListEditor(title: "Don't glide in these apps", note: "This one list applies to both Coast and Inertia scrolling.", apps: padMomentum(store, \.disabledApps))
                }
            }
        }
    }
}
