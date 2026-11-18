import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive checkbox: an 18 point box with a 2 point corner, outlined when off, filled with a tick when on and with a dash
// when mixed, with a 40 point state layer and an error form. Sizes, colours and states are in RemapperCore (MaterialSelectionControls.swift).
//
// Keyboard: the checkbox takes focus, and Space or Return toggles it (off becomes on, on becomes off, mixed becomes on).
// VoiceOver: it stands in for the system's own checkbox (`accessibilityRepresentation`), so it is announced as a check box, says "on" or
// "off" (or "mixed"), and can be pressed by VoiceOver. Reduce Motion: the tick appears without being drawn in.

struct MaterialCheckbox: View {
    @Binding var state: MaterialCheckState
    /// What VoiceOver calls the checkbox. The visible words belong beside it.
    let label: String
    /// Draws the error form (the red outline or fill). The reason is the caller's to show.
    var isError = false
    /// For pictures only (see `MaterialForcedState`).
    var forcedState: MaterialForcedState?

    init(state: Binding<MaterialCheckState>, label: String, isError: Bool = false, forcedState: MaterialForcedState? = nil) {
        _state = state; self.label = label; self.isError = isError; self.forcedState = forcedState
    }

    /// A plain on or off checkbox.
    init(isOn: Binding<Bool>, label: String, isError: Bool = false, forcedState: MaterialForcedState? = nil) {
        self.init(state: Binding(get: { isOn.wrappedValue ? .on : .off }, set: { isOn.wrappedValue = $0 == .on }),
                  label: label, isError: isError, forcedState: forcedState)
    }

    var body: some View {
        let toggle = { state = state.toggled }
        Button(action: toggle) { Color.clear.frame(width: MaterialCheckboxMetrics.boxSize, height: MaterialCheckboxMetrics.boxSize) }
            .buttonStyle(MaterialStatefulButtonStyle(forced: forcedState,
                                                     minimumHit: CGSize(width: MaterialCheckboxMetrics.hitSize, height: MaterialCheckboxMetrics.hitSize)) { control in
                MaterialCheckboxVisual(check: state, isError: isError, control: control)
            })
            .materialKeyboardActivation(action: toggle)
            .accessibilityRepresentation {
                // The native toggle flips what it shows; a mixed box is completed, not cleared, so it is `toggled` that decides.
                let native = Toggle(label, isOn: Binding(get: { state.isChecked }, set: { _ in state = state.toggled }))
                if state == .mixed { native.accessibilityValue("mixed") } else { native }
            }
    }
}

/// The box and its glyph, also used by the radio-like rows of a list. Drawn inside a 40 point state layer.
struct MaterialCheckboxVisual: View {
    let check: MaterialCheckState
    let isError: Bool
    let control: MaterialControlState

    @Environment(\.material) private var material
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let colours = MaterialCheckboxMetrics.colours(state: check, interaction: control.interaction, disabled: control.disabled, error: isError)
        let box = MaterialCheckboxMetrics.boxSize
        let corner = MaterialCheckboxMetrics.cornerRadius
        let layer = MaterialCheckboxMetrics.stateLayerSize
        ZStack {
            Circle().fill(material.color(colours.layer)).opacity(control.layerOpacity).frame(width: layer, height: layer)
            ZStack {
                if let container = colours.container { RoundedRectangle(cornerRadius: corner, style: .circular).fill(material.color(container)) }
                if let outline = colours.outline {
                    // The outline is drawn inside the box, as Material does, so the box stays 18 wide.
                    RoundedRectangle(cornerRadius: corner, style: .circular)
                        .strokeBorder(material.color(outline), lineWidth: MaterialCheckboxMetrics.outlineWidth)
                }
                CheckGlyph(mixed: check == .mixed)
                    .trim(from: 0, to: check.isChecked ? 1 : 0)
                    .stroke(material.color(colours.icon), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(width: box, height: box)
            }
            .frame(width: box, height: box)
            .overlay { if control.focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: corner + MaterialControlMetrics.ringPad, style: .circular)) } }
        }
        .frame(width: layer, height: layer)
        .animation(reduceMotion ? nil : PerchMotion.animation(.defaultEffects), value: check)
        .materialEffects(.fastEffects, value: control.interaction)
    }
}

/// A tick, or a dash for a mixed box, in an 18 point square.
private struct CheckGlyph: Shape {
    var mixed: Bool

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let s = min(rect.width, rect.height) / 18
        let o = CGPoint(x: rect.midX - 9 * s, y: rect.midY - 9 * s)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        if mixed {
            p.move(to: pt(4.5, 9)); p.addLine(to: pt(13.5, 9))
        } else {
            p.move(to: pt(4.2, 9.4)); p.addLine(to: pt(7.6, 12.8)); p.addLine(to: pt(13.8, 5.6))
        }
        return p
    }
}
