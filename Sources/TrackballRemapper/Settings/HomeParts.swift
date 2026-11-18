import AppKit
import RemapperCore
import SwiftUI

// The small pieces Home is built from: a wrapping row, a chip, a quick action tile, a hub row's frame and a card for something that needs a look.
// Sizes and tones are written down in docs/home-design.md so the Windows app can match.

/// Lays its children out left to right and wraps them onto new lines, so chips never run off the edge.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    private func rows(_ subviews: Subviews, in width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.init(width: width.isFinite ? width : nil, height: nil))
            if x > 0, x + size.width > width { x = 0; y += lineHeight + lineSpacing; lineHeight = 0 }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: frames.isEmpty ? 0 : y + lineHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        rows(subviews, in: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let laid = rows(subviews, in: bounds.width)
        for (view, frame) in zip(subviews, laid.frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }
}

/// A small neutral pill on a hub row. A device's chip has a green dot for "connected" and its battery where it is known.
struct HomeChip: View {
    let chip: HomeHubs.Chip
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { label }
                .perchPress(radius: 12)
                .accessibilityLabel(accessibility)
                .accessibilityHint("Opens it")
        } else {
            label.accessibilityElement(children: .combine)
        }
    }

    private var accessibility: String {
        var text = chip.text
        if chip.tone == .connected { text += ", connected" }
        if let pct = chip.battery { text += ", battery \(pct) percent" + (chip.charging ? ", charging" : "") }
        return text
    }

    private var label: some View {
        HStack(spacing: 5) {
            if chip.tone == .connected { Circle().fill(Color.green).frame(width: 6, height: 6) }
            Text(chip.text).lineLimit(1)
            if let pct = chip.battery {
                Text("\u{00B7}").foregroundStyle(.perchTertiary)
                Image(systemName: chip.charging ? "battery.100percent.bolt" : "battery.50percent").imageScale(.small)
                    .foregroundStyle(pct < 20 ? Color.red : Color.perchSecondary)
                Text("\(pct)%").monospacedDigit().foregroundStyle(pct < 20 ? Color.red : Color.perchSecondary)
            }
        }
        .perchFont(.caption)
        .foregroundStyle(.primary.opacity(0.8))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// One quick action: 66 pt tall, a symbol, a name and what it is doing. On is filled with the accent colour; an action that only does something
/// (Zoom, a workspace) is plain, with a small play mark, and never lit.
struct QuickActionTile: View {
    let action: HomeAction
    let on: Bool
    let line: String
    /// True from the press until the state has changed (or a few seconds have passed): a spinner takes the place of the symbol.
    var working = false
    let run: () -> Void
    @State private var hovering = false

    static let height: CGFloat = 66

    var body: some View {
        Button(action: run) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .center, spacing: 0) {
                    if working { ProgressView().controlSize(.small).tint(on ? .white : nil).frame(width: 18, height: 22) }
                    else { Image(systemName: action.symbol).font(.system(size: 18)).frame(height: 22) }
                    Spacer(minLength: 4)
                    if action.kind == .act { Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(.perchTertiary) }
                    // "On" is never only a colour: a lit tile also carries a tick.
                    if action.kind == .toggle && on { Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.9)) }
                }
                Text(action.title).perchFont(.callout, .semibold).lineLimit(1).truncationMode(.tail)
                Text(line).perchFont(.caption).foregroundStyle(on ? Color.white.opacity(0.8) : Color.perchSecondary).lineLimit(1)
            }
            .foregroundStyle(on ? Color.white : Color.primary)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .topLeading)      // 66 at the default text size, taller when the text is larger (it was fixed, and clipped)
            .background {
                if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.material(PerchRoles.accent)) }
                else { Color.clear.perchCardSurface(radius: 14).opacity(hovering ? 1 : 0.9) }
            }
            .overlay { if hovering && !on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)) } }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .perchPress(radius: 14, hover: false)
        .onHover { hovering = $0 }
        .perchAnimation(PerchMotion.state, value: on)
        .perchAnimation(PerchMotion.quick, value: hovering)
        .accessibilityValue(working ? "Working" : "")
        .accessibilityLabel(action.kind == .toggle ? "\(action.title), \(on ? "on" : "off")" : "\(action.title), \(line)")
        .accessibilityHint(action.kind == .toggle ? "Switches it \(on ? "off" : "on")" : "Runs it")
        .accessibilityAddTraits(action.kind == .toggle && on ? .isSelected : [])
    }
}

/// A line that asks for a look: an icon, one or two lines, and (when there is one) the button that sorts it out.
struct AttentionCard: View {
    let symbol: String
    var tint: Color = .orange
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(tint).frame(width: 24)
            Text(text).perchFont(.callout).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let actionTitle, let action { Button(actionTitle, action: action).fixedSize() }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tint.opacity(0.25), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// One of the three full-width rows under "Your Perch". The whole card is one button (an underlay), and the chips sit above it as buttons of their own,
/// so a click on a chip opens that tool and a click anywhere else opens the hub. The card answers the press, the hover and keyboard focus.
struct HubRow: View {
    let title: String
    let symbol: String
    let status: String
    let chips: [HomeHubs.Chip]
    var more: String?
    let open: () -> Void
    let chipAction: (HomeHubs.Chip) -> (() -> Void)?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button(action: open) {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .perchCardSurface(radius: 16)
            }
            .perchPress(radius: 16, scale: false)
            .accessibilityLabel("\(title). \(status)")
            .accessibilityHint("Opens \(title)")

            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(Color.material(PerchRoles.accent))
                    .frame(width: 44, height: 44)
                    .background(Color.material(PerchRoles.accent).opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).perchFont(.title3, .semibold)
                        Text(status).perchFont(.callout).foregroundStyle(Color.perchSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    if !chips.isEmpty || more != nil {
                        ChipFlow {
                            ForEach(chips) { chip in HomeChip(chip: chip, action: chipAction(chip)) }
                            if let more { Text(more).perchFont(.caption).foregroundStyle(Color.perchSecondary).padding(.horizontal, 4).padding(.vertical, 4).allowsHitTesting(false) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(Color.perchTertiary).frame(height: 44).allowsHitTesting(false).accessibilityHidden(true)
            }
            .padding(16)
        }
        .accessibilityElement(children: .contain)
    }
}
