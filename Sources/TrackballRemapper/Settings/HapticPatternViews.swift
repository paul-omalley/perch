import RemapperCore
import SwiftUI

// MARK: - Playing a pattern from anywhere in the settings window

private struct PlayHapticKey: EnvironmentKey {
    static let defaultValue: (Int) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Buzz the connected haptic device with a pattern. The settings window sets this.
    var playHaptic: (Int) -> Void {
        get { self[PlayHapticKey.self] }
        set { self[PlayHapticKey.self] = newValue }
    }

    /// The patterns the connected haptic devices can play (`HapticPattern.offered(devices:)`), for the Haptic pulse editor. The settings window
    /// sets this; with nothing set, every pattern.
    var hapticOffered: [HapticPattern] {
        get { self[HapticOfferedKey.self] }
        set { self[HapticOfferedKey.self] = newValue }
    }
}

private struct HapticOfferedKey: EnvironmentKey {
    static let defaultValue: [HapticPattern] = HapticPattern.all
}

// MARK: - The graphic

/// A schematic of one pattern: bursts of vibration along a time line, in the style of an audio waveform. Taller means stronger. `progress` (0...1) sweeps a
/// playhead across it while it plays; what is still to play is drawn thinner (and, on a card at rest, in the outline colour). Colours are roles
/// (`PointerMaterialMetrics`): the chosen card draws it in its own content colour.
struct HapticWaveformView: View {
    let pattern: HapticPattern
    var progress: Double?
    var selected = false

    private static let barWidth: CGFloat = 2
    private static let barGap: CGFloat = 1.5

    var body: some View {
        Canvas { context, size in
            let scheme = context.environment.material
            let mid = size.height / 2
            let step = Self.barWidth + Self.barGap
            let bars = max(1, Int(size.width / step))

            // The time line.
            var line = Path()
            line.move(to: CGPoint(x: 0, y: mid)); line.addLine(to: CGPoint(x: size.width, y: mid))
            context.stroke(line, with: .color(scheme.color(PointerMaterialMetrics.waveformTimeline)), lineWidth: 1)

            for i in 0..<bars {
                let t = (Double(i) + 0.5) / Double(bars)
                let amplitude = Self.amplitude(of: pattern, at: t)
                guard amplitude > 0.02 else { continue }
                // A touch of alternation so a flat buzz reads as vibration, not a solid block.
                let wobble = i % 2 == 0 ? 1.0 : 0.72
                let half = max(1.5, amplitude * wobble * (size.height / 2 - 2))
                let x = CGFloat(i) * step + Self.barWidth / 2
                var bar = Path()
                bar.move(to: CGPoint(x: x, y: mid - half)); bar.addLine(to: CGPoint(x: x, y: mid + half))
                let played = progress.map { t <= $0 } ?? true
                let role = played ? PointerMaterialMetrics.waveformPlayed(selected: selected) : PointerMaterialMetrics.waveformPending(selected: selected)
                context.stroke(bar, with: .color(scheme.color(role)), style: StrokeStyle(lineWidth: played ? Self.barWidth : 1, lineCap: .round))
            }

            if let progress {
                var head = Path()
                let x = size.width * min(max(progress, 0), 1)
                head.move(to: CGPoint(x: x, y: 0)); head.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(head, with: .color(scheme.color(PointerMaterialMetrics.hapticCardText(selected: selected))), lineWidth: 1.5)
            }
        }
        .accessibilityHidden(true)
    }

    /// How strong the pattern is at time `t` (0...1), from its bursts.
    static func amplitude(of pattern: HapticPattern, at t: Double) -> Double {
        var best = 0.0
        for burst in pattern.bursts where t >= burst.start && t <= burst.start + burst.length {
            let u = (t - burst.start) / burst.length
            let shape: Double
            switch burst.envelope {
            case .fall: shape = u < 0.08 ? u / 0.08 : pow(1 - (u - 0.08) / 0.92, 1.4)
            case .rise: shape = pow(u, 1.3)
            case .swell: shape = sin(.pi * u)
            case .flat: shape = min(1, min(u, 1 - u) * 12)
            }
            best = max(best, shape * burst.strength)
        }
        return best
    }
}

// MARK: - The picker grid

/// Every pattern, grouped by purpose, as a grid of cards. The grid is ONE Tab stop (roving focus, as the navigation is): Tab lands on the chosen
/// pattern (or the first), the arrows move the focus through the grid without choosing (Up and Down keep the column, `HapticGridNavigation`), Space or
/// Return chooses the focused card and plays it, a click chooses and plays. VoiceOver: a group named Haptic patterns of buttons, the chosen one selected.
struct HapticPatternGrid: View {
    var selection: Int?
    /// The patterns to show (a device's offered list, `HapticPattern.offered`); nil is every pattern. A group with none offered is left out.
    var offered: [HapticPattern]? = nil
    var onPick: (Int) -> Void

    private static let minimum: CGFloat = 128
    private static let spacing: CGFloat = 10
    private let columns = [GridItem(.adaptive(minimum: HapticPatternGrid.minimum, maximum: 180), spacing: HapticPatternGrid.spacing)]

    /// The shown patterns by group, in the order the grid shows them, and that order flat, for the arrows.
    private struct Group: Identifiable {
        let category: HapticPattern.Category
        let patterns: [HapticPattern]
        var id: HapticPattern.Category { category }
    }
    private var groups: [Group] {
        let shown = offered ?? HapticPattern.all
        return HapticPattern.Category.allCases.map { c in Group(category: c, patterns: HapticPattern.patterns(in: c).filter { p in shown.contains { $0.id == p.id } }) }
            .filter { !$0.patterns.isEmpty }
    }
    private var order: [HapticPattern] { groups.flatMap(\.patterns) }

    @FocusState private var focused: Int?
    /// The card that holds the grid's Tab stop: the last one the focus was on, else the chosen one, else the first.
    @State private var roving: Int?
    @State private var width: CGFloat = 460
    /// How many times each card has been chosen from the keyboard, so the card sweeps its playhead as a click does.
    @State private var keyPicks: [Int: Int] = [:]
    @PerchTypeface private var interfaceFont

    /// The card that holds the Tab stop: the roving one, else the chosen one, else the first, each only while it is shown.
    private var tabStop: Int {
        let order = order
        for id in [roving, selection] { if let id, order.contains(where: { $0.id == id }) { return id } }
        return order.first?.id ?? 0
    }

    private func step(_ move: HapticGridNavigation.Move) -> SwiftUI.KeyPress.Result {
        let order = order
        guard !order.isEmpty else { return .ignored }
        let from = order.firstIndex { $0.id == (focused ?? tabStop) } ?? 0
        let cols = HapticGridNavigation.columns(width: width, minimum: Self.minimum, spacing: Self.spacing)
        let to = HapticGridNavigation.move(move, from: from, groups: groups.map(\.patterns.count), columns: cols)
        let id = order[to].id
        roving = id
        DispatchQueue.main.async { focused = id }
        return .handled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.category.title)
                        .font(interfaceFont.materialFont(.titleSmall))
                        .foregroundStyle(.material(.onSurfaceVariant))
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: Self.spacing) {
                        ForEach(group.patterns) { pattern in
                            HapticPatternCard(pattern: pattern, isSelected: selection == pattern.id, isFocused: focused == pattern.id, keyPicks: keyPicks[pattern.id] ?? 0) {
                                roving = pattern.id
                                onPick(pattern.id)
                            }
                            .focusable(pattern.id == tabStop)
                            .focused($focused, equals: pattern.id)
                            .focusEffectDisabled()
                            .onKeyPress(keys: [.space, .return]) { _ in
                                roving = pattern.id
                                keyPicks[pattern.id, default: 0] += 1
                                onPick(pattern.id)
                                return .handled
                            }
                        }
                    }
                }
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
            switch press.key {
            case .leftArrow: return step(.left)
            case .rightArrow: return step(.right)
            case .upArrow: return step(.up)
            case .downArrow: return step(.down)
            case .home: return step(.home)
            default: return step(.end)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Haptic patterns")
    }
}

/// One pattern: its waveform, name and number on a card. At rest the high container; chosen, the selected state (secondary container, larger corners).
/// Hover and press wash it; the grid's focus draws the ring. Choosing it sweeps a playhead across the waveform while the pattern plays (still drawn with
/// Reduce Motion, which only drops the corner morph and the press bounce).
private struct HapticPatternCard: View {
    let pattern: HapticPattern
    let isSelected: Bool
    let isFocused: Bool
    /// Bumped each time the card is chosen from the keyboard (the Button's own action only runs on a click).
    var keyPicks = 0
    let action: () -> Void

    @State private var playStart: Date?
    private static let duration = 1.4
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        Button {
            playStart = Date()
            action()
        } label: { Color.clear.frame(height: 72) }
            .buttonStyle(MaterialStatefulButtonStyle { state in visual(state) })
            .focusable(false)
            .help("\(pattern.suits)\n(Logitech's name: \(pattern.logiName))")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(pattern.title), pattern \(pattern.id)")
            .accessibilityHint(pattern.suits)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .onChange(of: keyPicks) { playStart = Date() }
            .task(id: playStart) {
                guard playStart != nil else { return }
                try? await Task.sleep(for: .seconds(Self.duration + 0.1))
                playStart = nil
            }
    }

    private func visual(_ state: MaterialControlState) -> some View {
        let corner = (isSelected ? PointerMaterialMetrics.hapticCardSelectedCorner : PointerMaterialMetrics.hapticCardCorner).radius(forHeight: 72)
        let shape = RoundedRectangle(cornerRadius: state.pressed && !reduceMotion ? corner * 0.6 : corner, style: .continuous)
        let focused = isFocused || state.focused
        return VStack(alignment: .leading, spacing: 6) {
            TimelineView(.animation(paused: playStart == nil)) { timeline in
                HapticWaveformView(pattern: pattern, progress: playStart.map { min(1, timeline.date.timeIntervalSince($0) / Self.duration) }, selected: isSelected)
            }
            .frame(height: 30)
            HStack(spacing: 4) {
                if isSelected { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
                Text(pattern.title).font(interfaceFont.materialFont(.labelLarge)).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(pattern.id)").font(interfaceFont.materialFont(.labelSmall)).monospacedDigit()
                    .foregroundStyle(material.color(PointerMaterialMetrics.hapticCardQuiet(selected: isSelected)))
            }
            .foregroundStyle(material.color(PointerMaterialMetrics.hapticCardText(selected: isSelected)))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(material.color(isSelected ? PointerMaterialMetrics.hapticCardSelected : PointerMaterialMetrics.hapticCard)))
        .overlay { shape.fill(material.color(isSelected ? .onSecondaryContainer : .onSurface)).opacity(MaterialStateLayer.opacity(hovered: state.hovered, focused: focused, pressed: state.pressed)).allowsHitTesting(false) }
        .overlay { if focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: corner + MaterialControlMetrics.ringPad, style: .continuous)) } }
        .contentShape(shape)
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: isSelected)
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: state.pressed)
    }
}

// MARK: - The choice inside a button's action

/// The pattern chosen for a Haptic pulse action: its graphic and name in a Material field-like button, opening the full grid in a popover on the
/// Material surface. Choosing a card there sets it and plays it on the connected haptic device.
struct HapticPatternChooser: View {
    @Binding var waveform: Int
    @Environment(\.playHaptic) private var playHaptic
    @Environment(\.hapticOffered) private var offered
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @State private var showing = false

    private var pattern: HapticPattern? { HapticPattern.named(waveform) }

    /// Said under the chooser when the stored pattern is one no connected haptic device can play (an MX Master 4 has no Deep breath): it stays
    /// as chosen, nothing is changed behind the person's back.
    private var unplayableNote: String? {
        guard !offered.contains(where: { $0.id == waveform }) else { return nil }
        return "No connected device can play \(pattern?.title ?? "pattern \(waveform)"). It stays chosen; pick one of the patterns shown to feel it."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            chooser
            if let unplayableNote { MaterialRowNote(text: unplayableNote, warning: true) }
        }
    }

    private var chooser: some View {
        Button { showing.toggle() } label: { Color.clear.frame(height: 56) }
            .buttonStyle(MaterialStatefulButtonStyle { state in visual(state) })
            .materialKeyboardActivation(action: { showing.toggle() })
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Pattern")
            .accessibilityValue(pattern.map { "\($0.title). \($0.suits)" } ?? "Pattern \(waveform)")
            .accessibilityHint("Opens the patterns")
            .accessibilityAddTraits(.isButton)
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                ScrollView {
                    HapticPatternGrid(selection: waveform, offered: offered) { id in
                        waveform = id
                        playHaptic(id)
                    }
                    .padding(16)
                }
                .frame(width: 480, height: 440)
                .background(material.color(.surfaceContainer))
            }
    }

    private func visual(_ state: MaterialControlState) -> some View {
        let shape = RoundedRectangle(cornerRadius: MaterialCorner.large.radius(forHeight: 56), style: .continuous)
        return HStack(spacing: 12) {
            if let pattern { HapticWaveformView(pattern: pattern).frame(width: 64, height: 26) }
            VStack(alignment: .leading, spacing: 0) {
                Text(pattern?.title ?? "Pattern \(waveform)").font(interfaceFont.materialFont(.bodyLarge)).foregroundStyle(material.color(.onSurface))
                if let pattern {
                    Text(pattern.suits).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant)).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(material.color(.onSurfaceVariant))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(shape.fill(material.color(.surfaceContainerHighest)))
        .overlay { shape.fill(material.color(.onSurface)).opacity(state.layerOpacity).allowsHitTesting(false) }
        .overlay { if state.focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: MaterialCorner.large.radius(forHeight: 56) + MaterialControlMetrics.ringPad, style: .continuous)) } }
        .contentShape(shape)
    }
}
