import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive slider: a thick track split at a thin handle, filled with primary up to the handle and quiet after it, with a
// gap each side of the handle, a stop dot at the end (or tick marks when there are few steps), and a value label above the handle while it
// is being used. Sizes, colours and the value arithmetic are in RemapperCore (MaterialInputControls.swift).
//
// Mouse: click or drag anywhere on the slider; the value follows the pointer and snaps to the step. The handle narrows from 4 to 2 points while held.
// Keyboard: the slider takes focus (one Tab stop). Left and Down step down, Right and Up step up (by the step, or 1 percent of the range with no
// step); Page Down and Page Up move ten steps; Home and End go to the ends. In a right to left layout Left and Right swap. Holding a key repeats.
// VoiceOver: the slider stands in for the system's own slider (`accessibilityRepresentation`), so it is announced as a slider with the label
// and `valueLabel`'s text, and VoiceOver's increment and decrement move it by the step.
// The value label (the bubble) shows while dragging or focused. Reduce Motion: nothing here animates position anyway; the handle width and
// state layer change with a plain colour fade.

struct MaterialSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// nil means no snapping: the value is free (the keyboard then moves it 1 percent).
    let step: Double?
    /// What VoiceOver calls the slider.
    let label: String
    /// The text for a value: the bubble above the handle and what VoiceOver says.
    let valueLabel: (Double) -> String
    var size: MaterialSliderSize = .extraSmall
    /// For pictures only (see `MaterialForcedState`): `.press` draws it being held, with the value label.
    var forcedState: MaterialForcedState?
    /// Told when a drag starts (true) and ends (false), for a value that is sent once when the slider is let go (a keyboard's setting). Keyboard steps and
    /// VoiceOver's increments change the value without it. Added by Task 15a (additive: nil does nothing).
    var editingChanged: ((Bool) -> Void)?

    /// The same slider, told when a drag starts and ends.
    func onEditingChanged(_ change: @escaping (Bool) -> Void) -> Self { var copy = self; copy.editingChanged = change; return copy }

    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil, label: String,
         valueLabel: @escaping (Double) -> String = { String(format: "%g", $0) }, size: MaterialSliderSize = .extraSmall,
         forcedState: MaterialForcedState? = nil) {
        _value = value; self.range = range; self.step = step; self.label = label; self.valueLabel = valueLabel
        self.size = size; self.forcedState = forcedState
    }

    @FocusState private var isFocused: Bool
    @State private var hovering = false
    @State private var dragging = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let hit = MaterialSliderMetrics.hitHeight(for: size)
        GeometryReader { geo in
            MaterialSliderVisual(value: snappedValue, range: range, step: step, size: size, width: geo.size.width, valueLabel: valueLabel,
                                 interaction: interaction, showsLabel: showsLabel, disabled: !enabled)
                .frame(width: geo.size.width, height: hit)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { drag in
                        guard enabled else { return }
                        if !dragging { dragging = true; editingChanged?(true) }
                        set(atX: drag.location.x, width: geo.size.width)
                    }
                    .onEnded { _ in if dragging { dragging = false; editingChanged?(false) } })
        }
        .frame(height: hit)
        .onHover { hovering = $0 && enabled }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .pageUp, .pageDown, .home, .end], phases: [.down, .repeat]) { press in
            guard enabled, let move = move(for: press.key) else { return .ignored }
            value = MaterialSliderLogic.moved(value, by: move, in: range, step: step)
            return .handled
        }
        .accessibilityRepresentation {
            Group {
                if let step { Slider(value: $value, in: range, step: step) } else { Slider(value: $value, in: range) }
            }
            .accessibilityLabel(label)
            .accessibilityValue(valueLabel(snappedValue))
        }
    }

    private var snappedValue: Double { MaterialSliderLogic.snapped(value, in: range, step: step) }

    private var interaction: MaterialInteraction {
        .resolve(hovered: forcedState?.hovered ?? hovering, focused: forcedState?.focused ?? (isFocused && enabled), pressed: forcedState?.pressed ?? dragging)
    }

    private var showsLabel: Bool { enabled && (forcedState != nil ? (forcedState!.pressed || forcedState!.focused) : (dragging || isFocused)) }

    private func set(atX x: CGFloat, width: CGFloat) {
        let handle = MaterialSliderMetrics.handleWidth(interaction: .pressed)
        var f = MaterialSliderLogic.fraction(atX: x, width: width, handleWidth: handle)
        if layoutDirection == .rightToLeft { f = 1 - MaterialSliderLogic.fraction(atX: x, width: width, handleWidth: handle) }
        let next = MaterialSliderLogic.value(atFraction: f, in: range, step: step)
        if next != value { value = next }
    }

    private func move(for key: KeyEquivalent) -> MaterialSliderLogic.Move? {
        let rtl = layoutDirection == .rightToLeft
        switch key {
        case .leftArrow: return rtl ? .increase : .decrease
        case .rightArrow: return rtl ? .decrease : .increase
        case .downArrow: return .decrease
        case .upArrow: return .increase
        case .pageDown: return .largeDecrease
        case .pageUp: return .largeIncrease
        case .home: return .minimum
        case .end: return .maximum
        default: return nil
        }
    }
}

private struct MaterialSliderVisual: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double?
    let size: MaterialSliderSize
    let width: CGFloat
    let valueLabel: (Double) -> String
    let interaction: MaterialInteraction
    let showsLabel: Bool
    let disabled: Bool

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let colours = MaterialSliderMetrics.colours(disabled: disabled)
        let trackHeight = MaterialSliderMetrics.trackHeight(for: size)
        let handleHeight = MaterialSliderMetrics.handleHeight(for: size)
        let handleWidth = MaterialSliderMetrics.handleWidth(interaction: interaction)
        let hit = MaterialSliderMetrics.hitHeight(for: size)
        let outer = min(MaterialSliderMetrics.outerCornerRadius(for: size), trackHeight / 2), inner = MaterialSliderMetrics.innerCornerRadius
        let fraction = MaterialSliderLogic.fraction(of: value, in: range)
        let layout = MaterialSliderLogic.layout(width: width, fraction: fraction, handleWidth: handleWidth)
        let ticks = MaterialSliderLogic.tickIntervals(in: range, step: step)
        let layerSize = MaterialSliderMetrics.stateLayerSize
        let y = (hit - trackHeight) / 2

        let rtl = layoutDirection == .rightToLeft
        ZStack(alignment: .topLeading) {
          // The parts are laid out from the left; in a right to left layout the whole group is mirrored (the value label is not).
          ZStack(alignment: .topLeading) {
            // Active track: a pill at its outer end, a small corner where it meets the gap.
            if layout.activeWidth > 0 {
                UnevenRoundedRectangle(cornerRadii: .init(topLeading: outer, bottomLeading: outer, bottomTrailing: inner, topTrailing: inner), style: .circular)
                    .fill(material.color(colours.activeTrack))
                    .frame(width: layout.activeWidth, height: trackHeight)
                    .offset(y: y)
            }
            if layout.inactiveWidth > 0 {
                UnevenRoundedRectangle(cornerRadii: .init(topLeading: inner, bottomLeading: inner, bottomTrailing: outer, topTrailing: outer), style: .circular)
                    .fill(material.color(colours.inactiveTrack))
                    .frame(width: layout.inactiveWidth, height: trackHeight)
                    .offset(x: layout.inactiveStart, y: y)
            }
            // The stop dot at the end of the inactive track, or tick marks when the slider has few steps.
            if let ticks {
                ForEach(0...ticks, id: \.self) { i in
                    let f = Double(i) / Double(ticks)
                    let cx = handleWidth / 2 + CGFloat(f) * max(width - handleWidth, 0)
                    let inGap = cx > layout.activeWidth && cx < layout.inactiveStart
                    if !inGap {
                        Circle().fill(material.color(f <= fraction ? colours.activeTick : colours.inactiveTick))
                            .frame(width: MaterialSliderMetrics.tickSize, height: MaterialSliderMetrics.tickSize)
                            .offset(x: cx - MaterialSliderMetrics.tickSize / 2, y: hit / 2 - MaterialSliderMetrics.tickSize / 2)
                    }
                }
            } else if layout.inactiveWidth > MaterialSliderMetrics.stopIndicatorSize + MaterialSliderMetrics.stopIndicatorInset {
                Circle().fill(material.color(colours.stopIndicator))
                    .frame(width: MaterialSliderMetrics.stopIndicatorSize, height: MaterialSliderMetrics.stopIndicatorSize)
                    .offset(x: width - MaterialSliderMetrics.stopIndicatorInset - MaterialSliderMetrics.stopIndicatorSize,
                            y: hit / 2 - MaterialSliderMetrics.stopIndicatorSize / 2)
            }
            // The state layer, then the handle.
            Circle().fill(material.color(colours.handle.role)).opacity(disabled ? 0 : interaction.layerOpacity)
                .frame(width: layerSize, height: layerSize)
                .offset(x: layout.handleCentre - layerSize / 2, y: hit / 2 - layerSize / 2)
            Capsule().fill(material.color(colours.handle))
                .frame(width: handleWidth, height: handleHeight)
                .offset(x: layout.handleCentre - handleWidth / 2, y: (hit - handleHeight) / 2)
            if interaction == .focused {
                RoundedRectangle(cornerRadius: (handleWidth + 2 * MaterialControlMetrics.ringPad) / 2, style: .circular).strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                    .frame(width: handleWidth + 2 * MaterialControlMetrics.ringPad, height: handleHeight + 2 * MaterialControlMetrics.ringPad)
                    .offset(x: layout.handleCentre - handleWidth / 2 - MaterialControlMetrics.ringPad, y: (hit - handleHeight) / 2 - MaterialControlMetrics.ringPad)
                    .allowsHitTesting(false)
            }
          }
          .frame(width: width, height: hit, alignment: .topLeading)
          .scaleEffect(x: rtl ? -1 : 1, y: 1)
            if showsLabel {
                valueBubble(colours: colours, centre: rtl ? width - layout.handleCentre : layout.handleCentre, handleHeight: handleHeight, hit: hit)
            }
        }
        .frame(width: width, height: hit, alignment: .topLeading)
        .materialEffects(.fastEffects, value: interaction)
    }

    /// The label above the handle: inverse surface with inverse on-surface text, label large, 28 tall.
    private func valueBubble(colours: MaterialSliderMetrics.Colours, centre: CGFloat, handleHeight: CGFloat, hit: CGFloat) -> some View {
        let height = MaterialSliderMetrics.valueLabelHeight
        return Text(valueLabel(value))
            .font(interfaceFont.materialFont(.labelLarge))
            .foregroundStyle(material.color(colours.valueLabelText))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(minWidth: height, minHeight: height)
            .background(Capsule().fill(material.color(colours.valueLabelContainer)))
            .fixedSize()
            .position(x: centre, y: (hit - handleHeight) / 2 - MaterialSliderMetrics.valueLabelBottomSpace - height / 2)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}
