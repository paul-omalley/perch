import AppKit
import RemapperCore
import SwiftUI

/// A button that is only an icon (Material 3 Expressive icon button). The `label` is required: it is what VoiceOver says and what the
/// tooltip shows, since an icon alone names nothing.
///
/// Sizes and widths are the official ones (`MaterialIconButtonMetrics`): the container is as tall as a button of the same size and as wide
/// as the icon plus the space each side (a small icon button is a 40 point square). The area that takes a click is at least 40 by 40 points
/// (an extra small one is drawn 32 tall with a 40 point target; the official touch figure is 48, see MaterialButton.swift in RemapperCore).
/// States, press shape, focus ring and keyboard are the same as `MaterialButton`.
struct MaterialIconButton: View {
    let systemImage: String
    let label: String
    var style: MaterialIconButtonStyle = .standard
    var size: MaterialButtonSize = .small
    var width: MaterialIconButtonMetrics.Width = .standard
    var shape: MaterialButtonShape = .round
    let action: () -> Void
    /// For pictures only (see `MaterialForcedState`).
    var forcedState: MaterialForcedState?
    /// False for a button that is one half of a larger control with its own Tab stop (the stepper): it is still clicked, but Tab skips it.
    var isFocusable = true
    /// The caller's focus state, so it can give this button keyboard focus (the shell gives it back to the button that opened a side sheet).
    var focus: FocusState<Bool>.Binding?

    init(systemImage: String, label: String, style: MaterialIconButtonStyle = .standard, size: MaterialButtonSize = .small,
         width: MaterialIconButtonMetrics.Width = .standard, shape: MaterialButtonShape = .round,
         forcedState: MaterialForcedState? = nil, isFocusable: Bool = true, focus: FocusState<Bool>.Binding? = nil, action: @escaping () -> Void) {
        self.systemImage = systemImage; self.label = label; self.style = style; self.size = size; self.width = width; self.shape = shape
        self.forcedState = forcedState; self.isFocusable = isFocusable; self.focus = focus; self.action = action
    }

    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            let icon = MaterialIconButtonMetrics.iconSize(for: size)
            Image(systemName: systemImage)
                .font(.system(size: icon))
                .frame(width: icon, height: icon)
                .frame(width: MaterialIconButtonMetrics.width(for: size, width: width), height: MaterialIconButtonMetrics.height(for: size))
        }
        .buttonStyle(MaterialIconButtonChrome(style: style, size: size, width: width, shape: shape, forced: forcedState))
        .help(label)
        .materialKeyboardActivation(action: action, isFocusable: isFocusable, focus: focus)
        .materialAccessibility(.button(label: label, enabled: enabled))
    }
}

private struct MaterialIconButtonChrome: ButtonStyle {
    let style: MaterialIconButtonStyle
    let size: MaterialButtonSize
    let width: MaterialIconButtonMetrics.Width
    let shape: MaterialButtonShape
    let forced: MaterialForcedState?

    func makeBody(configuration: Configuration) -> some View {
        MaterialIconButtonChromeBody(configuration: configuration, style: style, size: size, width: width, shape: shape, forced: forced)
    }
}

private struct MaterialIconButtonChromeBody: View {
    let configuration: ButtonStyleConfiguration
    let style: MaterialIconButtonStyle
    let size: MaterialButtonSize
    let width: MaterialIconButtonMetrics.Width
    let shape: MaterialButtonShape
    let forced: MaterialForcedState?

    @Environment(\.material) private var material
    @MaterialReduceMotion private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isFocused) private var isFocused
    @Environment(\.materialFocused) private var materialFocused
    @Environment(\.materialFocusReport) private var focusReport
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let disabled = !enabled
        let pressed = forced?.pressed ?? (configuration.isPressed && enabled)
        let hovered = (forced?.hovered ?? hovering) && enabled
        let focused = (forced?.focused ?? (isFocused || materialFocused)) && enabled
        let roles = MaterialIconButtonMetrics.colours(style: style)

        let height = MaterialIconButtonMetrics.height(for: size)
        let corner = MaterialButtonMetrics.corner(shape: shape, size: size, pressed: pressed, reduceMotion: reduceMotion)
        let radius = corner.radius(forHeight: height)
        let outline = RoundedRectangle(cornerRadius: radius, style: .circular)
        let ringPad = MaterialStateLayer.focusRingOffset + MaterialStateLayer.focusRingThickness

        let contentColour: Color = disabled ? material.color(.onSurface).opacity(MaterialButtonMetrics.contentAlpha(disabled: true))
                                            : material.color(roles.content)
        let layer = disabled ? 0 : MaterialStateLayer.opacity(hovered: hovered, focused: focused, pressed: pressed)
        let edgeRole: MaterialRole = contrast == .increased && !disabled ? .outline : (roles.outline ?? .outlineVariant)

        configuration.label
            .foregroundStyle(contentColour)
            .background {
                if let container = roles.container {
                    outline.fill(disabled ? material.color(.onSurface).opacity(MaterialButtonMetrics.containerAlpha(disabled: true)) : material.color(container))
                }
            }
            .overlay { if roles.outline != nil { outline.strokeBorder(material.color(edgeRole), lineWidth: contrast == .increased && !disabled ? 1.5 : 1) } }
            .overlay { outline.fill(material.color(roles.content)).opacity(layer).allowsHitTesting(false) }
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: radius + ringPad, style: .circular)
                        .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                        .padding(-ringPad)
                        .allowsHitTesting(false)
                }
            }
            .animation(reduceMotion ? nil : PerchMotion.morph, value: radius)
            .animation(PerchMotion.quick, value: layer)
            // The click area: the drawn container, grown to at least 40 by 40 points.
            .frame(minWidth: MaterialIconButtonMetrics.hitWidth(for: size, width: width), minHeight: MaterialIconButtonMetrics.hitHeight(for: size))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onChange(of: focused) { _, now in focusReport?(now) }
    }
}
