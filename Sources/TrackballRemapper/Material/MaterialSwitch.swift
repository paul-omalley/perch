import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive switch: a 52 by 32 track with a handle that is small when off, grows when on (or when it carries an icon) and
// swells while pressed, springing between them. Sizes, colours and states are in RemapperCore (MaterialSelectionControls.swift).
//
// Keyboard: the switch takes keyboard focus (Tab, with Full Keyboard Access on, like any control), and Space or Return toggles it.
// VoiceOver: the switch stands in for the system's own switch (`accessibilityRepresentation`), so it is announced as a switch, says
// "on" or "off", is dimmed when disabled, and can be pressed by VoiceOver, exactly like a native `Toggle`.
// Reduce Motion: the handle moves and resizes with no spring; the colours still change.

/// The icons a switch shows on its handle: one when on, one when off.
struct MaterialSwitchIcons: Equatable {
    let on: String
    let off: String

    /// A tick when on and a cross when off, the icons Material uses.
    static let checkmark = MaterialSwitchIcons(on: MaterialSwitchMetrics.defaultIcons.on, off: MaterialSwitchMetrics.defaultIcons.off)
}

struct MaterialSwitch: View {
    @Binding var isOn: Bool
    /// What VoiceOver calls the switch. A switch is only the control; the visible words belong beside it.
    let label: String
    var icons: MaterialSwitchIcons?
    /// For pictures only (see `MaterialForcedState`).
    var forcedState: MaterialForcedState?

    init(isOn: Binding<Bool>, label: String, icons: MaterialSwitchIcons? = nil, forcedState: MaterialForcedState? = nil) {
        _isOn = isOn; self.label = label; self.icons = icons; self.forcedState = forcedState
    }

    var body: some View {
        let toggle = { isOn.toggle() }
        Button(action: toggle) { Color.clear.frame(width: MaterialSwitchMetrics.trackWidth, height: MaterialSwitchMetrics.trackHeight) }
            .buttonStyle(MaterialStatefulButtonStyle(
                forced: forcedState,
                minimumHit: CGSize(width: MaterialSwitchMetrics.hitWidth, height: MaterialSwitchMetrics.hitHeight)) { state in
                MaterialSwitchVisual(isOn: isOn, icons: icons, state: state)
            })
            .materialKeyboardActivation(action: toggle)
            .accessibilityRepresentation { Toggle(label, isOn: $isOn).toggleStyle(.switch).labelsHidden().accessibilityLabel(label) }
    }
}

private struct MaterialSwitchVisual: View {
    let isOn: Bool
    let icons: MaterialSwitchIcons?
    let state: MaterialControlState

    @Environment(\.material) private var material
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let colours = MaterialSwitchMetrics.colours(selected: isOn, interaction: state.interaction, disabled: state.disabled,
                                                    increasedContrast: contrast == .increased)
        let handle = MaterialSwitchMetrics.handleSize(selected: isOn, hasIcon: icons != nil, pressed: state.pressed)
        let centre = MaterialSwitchMetrics.handleCentreX(selected: isOn)
        let width = MaterialSwitchMetrics.trackWidth, height = MaterialSwitchMetrics.trackHeight
        let layerSize = MaterialSwitchMetrics.stateLayerSize

        ZStack(alignment: .topLeading) {
            Capsule().fill(material.color(colours.track)).frame(width: width, height: height)
            if let outline = colours.outline {
                // Stroked on the centre line, 1 point in from the edge, so the 2 point line sits inside the track.
                RoundedRectangle(cornerRadius: height / 2, style: .circular).stroke(material.color(outline), lineWidth: MaterialSwitchMetrics.trackOutlineWidth)
                    .frame(width: width - MaterialSwitchMetrics.trackOutlineWidth, height: height - MaterialSwitchMetrics.trackOutlineWidth)
                    .offset(x: MaterialSwitchMetrics.trackOutlineWidth / 2, y: MaterialSwitchMetrics.trackOutlineWidth / 2)
            }
            // The state layer is a 40 point circle over the handle (it is bigger than the track, so it sticks out above and below).
            Circle().fill(material.color(colours.layer)).opacity(state.layerOpacity)
                .frame(width: layerSize, height: layerSize)
                .offset(x: centre - layerSize / 2, y: (height - layerSize) / 2)
            Circle().fill(material.color(colours.handle))
                .frame(width: handle, height: handle)
                .overlay {
                    if let icons {
                        Image(systemName: isOn ? icons.on : icons.off)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(material.color(colours.icon))
                            .frame(width: MaterialSwitchMetrics.iconSize, height: MaterialSwitchMetrics.iconSize)
                    }
                }
                .offset(x: centre - handle / 2, y: (height - handle) / 2)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .overlay { if state.focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: height / 2 + MaterialControlMetrics.ringPad, style: .circular)) } }
        .materialSpatial(value: handle, reduceMotion: reduceMotion)
        .materialSpatial(value: centre, reduceMotion: reduceMotion)
        .materialEffects(value: isOn)
        .materialEffects(.fastEffects, value: state.interaction)
    }
}
