import SwiftUI

/// The few shared pieces of Perch's look, so every page agrees: a quiet card with a hairline edge, a pill for status, a button that
/// answers the press, and the spaced wordmark.

private struct CardSurface: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View {
        content
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.primary.opacity(0.07), lineWidth: 1))
    }
}

extension View {
    /// The card background used across pages: a soft tone with a hairline edge. The caller sets the padding.
    func perchCardSurface(radius: CGFloat = 16) -> some View { modifier(CardSurface(radius: radius)) }
    /// A padded card.
    func perchCard(radius: CGFloat = 16) -> some View { padding(16).perchCardSurface(radius: radius) }
}

/// A small pill: a dot (or symbol) and a few words.
struct StatusChip: View {
    enum Tone { case neutral, good, warning, bad, info }
    let text: String
    var tone: Tone = .neutral
    var symbol: String?

    private var colour: Color {
        switch tone {
        case .neutral: return .secondary
        case .good: return .green
        case .warning: return .orange
        case .bad: return .red
        case .info: return .accentColor
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).imageScale(.small) } else { Circle().fill(colour).frame(width: 6, height: 6) }
            Text(text)
        }
        .perchFont(.caption)
        .foregroundStyle(tone == .neutral ? Color.secondary : colour)
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(colour.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// Settles slightly and dims while pressed, then lets go quickly. Honours Reduce Motion by only dimming.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(configuration.isPressed ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// "P E R C H": the quiet signature above a page's title.
struct Wordmark: View {
    var body: some View {
        Text("P E R C H")
            .font(.system(size: 11, weight: .light))
            .tracking(3)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Perch")
    }
}

/// How long ago, in the plainest words. "Just now", "4 minutes ago", "yesterday".
func plainAgo(_ date: Date, now: Date = Date()) -> String {
    let seconds = now.timeIntervalSince(date)
    if seconds < 45 { return "just now" }
    let f = RelativeDateTimeFormatter(); f.unitsStyle = .full; f.dateTimeStyle = .named
    return f.localizedString(for: date, relativeTo: now)
}
