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
}

// MARK: - The graphic

/// A schematic of one pattern: bursts of vibration along a time line, in the style of an audio
/// waveform. Taller means stronger. `progress` (0...1) sweeps a playhead across it while it plays.
struct HapticWaveformView: View {
    let pattern: HapticPattern
    var progress: Double?

    private static let barWidth: CGFloat = 2
    private static let barGap: CGFloat = 1.5

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let step = Self.barWidth + Self.barGap
            let bars = max(1, Int(size.width / step))

            // The time line.
            var line = Path()
            line.move(to: CGPoint(x: 0, y: mid)); line.addLine(to: CGPoint(x: size.width, y: mid))
            context.stroke(line, with: .color(.secondary.opacity(0.25)), lineWidth: 0.5)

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
                context.stroke(bar, with: .color(played ? context.environment.material.color(PerchRoles.accent) : Color.secondary.opacity(0.45)),
                               style: StrokeStyle(lineWidth: Self.barWidth, lineCap: .round))
            }

            if let progress {
                var head = Path()
                let x = size.width * min(max(progress, 0), 1)
                head.move(to: CGPoint(x: x, y: 0)); head.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(head, with: .color(.primary.opacity(0.5)), lineWidth: 1)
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

/// Every pattern, grouped by purpose, as a grid of cards. Clicking a card selects it and plays it.
struct HapticPatternGrid: View {
    var selection: Int?
    var onPick: (Int) -> Void

    private let columns = [GridItem(.adaptive(minimum: 128, maximum: 180), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(HapticPattern.Category.allCases, id: \.self) { category in
                VStack(alignment: .leading, spacing: 6) {
                    Text(category.title).perchFont(.subheadline, .semibold).foregroundStyle(.perchSecondary)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                        ForEach(HapticPattern.patterns(in: category)) { pattern in
                            HapticPatternCard(pattern: pattern, isSelected: selection == pattern.id) { onPick(pattern.id) }
                        }
                    }
                }
            }
        }
    }
}

private struct HapticPatternCard: View {
    let pattern: HapticPattern
    let isSelected: Bool
    let action: () -> Void

    @State private var playStart: Date?
    private static let duration = 1.4

    var body: some View {
        Button {
            playStart = Date()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                TimelineView(.animation(paused: playStart == nil)) { timeline in
                    HapticWaveformView(pattern: pattern,
                                       progress: playStart.map { min(1, timeline.date.timeIntervalSince($0) / Self.duration) })
                }
                .frame(height: 34)
                HStack(spacing: 4) {
                    Text(pattern.title).perchFont(.callout).lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(pattern.id)").perchFont(.caption).monospacedDigit().foregroundStyle(.perchTertiary)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(isSelected ? 0.9 : 0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.material(PerchRoles.accent) : .clear, lineWidth: 1.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .perchPress(radius: 10)
        .help("\(pattern.suits)\n(Logitech's name: \(pattern.logiName))")
        .accessibilityLabel("\(pattern.title), pattern \(pattern.id)")
        .accessibilityHint(pattern.suits)
        .task(id: playStart) {
            guard playStart != nil else { return }
            try? await Task.sleep(for: .seconds(Self.duration + 0.1))
            playStart = nil
        }
    }
}

// MARK: - The choice inside a button's action

/// The pattern chosen for a Haptic pulse action: its graphic and name, opening the full grid.
struct HapticPatternChooser: View {
    @Binding var waveform: Int
    @Environment(\.playHaptic) private var playHaptic
    @State private var showing = false

    private var pattern: HapticPattern? { HapticPattern.named(waveform) }

    var body: some View {
        Button { showing.toggle() } label: {
            HStack(spacing: 10) {
                if let pattern {
                    HapticWaveformView(pattern: pattern).frame(width: 64, height: 24)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(pattern?.title ?? "Pattern \(waveform)")
                    if let pattern { Text(pattern.suits).perchFont(.caption).foregroundStyle(.perchSecondary).lineLimit(2) }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").perchFont(.caption).foregroundStyle(.perchSecondary)
            }
            .contentShape(Rectangle())
        }
        .perchPress(radius: 10)
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            ScrollView {
                HapticPatternGrid(selection: waveform) { id in
                    waveform = id
                    playHaptic(id)
                }
                .padding(14)
            }
            .frame(width: 460, height: 420)
        }
    }
}
