import AppKit
import RemapperCore
import SwiftUI

/// A floating action button: the one main action of a screen. It is a primary-container square with rounded corners, or, extended, that
/// with the label beside the icon. Sizes, corners, spacing and elevation are the official ones (`MaterialFABMetrics`).
///
/// There is no pressed shape in the official FAB tokens, so a FAB does not change shape when pressed; it has the hover, focus and press
/// wash, the focus ring, and lifts a level on hover. The `label` is required: it names the button for VoiceOver and is the tooltip when the
/// button is not extended.
struct MaterialFAB: View {
    let systemImage: String
    let label: String
    var extended = false
    var size: MaterialFABMetrics.Size = .standard
    let action: () -> Void
    /// For pictures only (see `MaterialForcedState`).
    var forcedState: MaterialForcedState?

    init(systemImage: String, label: String, extended: Bool = false, size: MaterialFABMetrics.Size = .standard,
         forcedState: MaterialForcedState? = nil, action: @escaping () -> Void) {
        self.systemImage = systemImage; self.label = label; self.extended = extended; self.size = size
        self.forcedState = forcedState; self.action = action
    }

    @Environment(\.isEnabled) private var enabled
    @Environment(\.interfaceFont) private var interfaceFont

    var body: some View {
        Button(action: action) {
            let icon = MaterialFABMetrics.iconSize(for: size)
            if extended {
                HStack(spacing: MaterialFABMetrics.extendedIconLabelSpace(for: size)) {
                    Image(systemName: systemImage).font(.system(size: icon)).frame(width: icon, height: icon)
                    Text(label)
                        .font(interfaceFont.materialFont(MaterialFABMetrics.extendedTextRole(for: size)))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, MaterialFABMetrics.extendedSideSpace(for: size))
                .padding(.vertical, 6)
                .frame(minWidth: MaterialFABMetrics.extendedHeight(for: size), minHeight: MaterialFABMetrics.extendedHeight(for: size))
            } else {
                Image(systemName: systemImage).font(.system(size: icon)).frame(width: icon, height: icon)
                    .frame(width: MaterialFABMetrics.side(for: size), height: MaterialFABMetrics.side(for: size))
            }
        }
        .buttonStyle(MaterialFABChrome(size: size, forced: forcedState))
        .help(label)
        .materialKeyboardActivation(action: action)
        .materialAccessibility(.button(label: label, enabled: enabled))
    }
}

private struct MaterialFABChrome: ButtonStyle {
    let size: MaterialFABMetrics.Size
    let forced: MaterialForcedState?

    func makeBody(configuration: Configuration) -> some View {
        MaterialFABChromeBody(configuration: configuration, size: size, forced: forced)
    }
}

private struct MaterialFABChromeBody: View {
    let configuration: ButtonStyleConfiguration
    let size: MaterialFABMetrics.Size
    let forced: MaterialForcedState?

    @Environment(\.material) private var material
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        let roles = MaterialFABMetrics.colours
        let shape = RoundedRectangle(cornerRadius: MaterialFABMetrics.corner(for: size).radius(forHeight: MaterialFABMetrics.side(for: size)), style: .circular)
        let ringPad = MaterialStateLayer.focusRingOffset + MaterialStateLayer.focusRingThickness
        let layer = disabled ? 0 : MaterialStateLayer.opacity(hovered: hovered, focused: focused, pressed: pressed)
        let elevation = disabled ? 0 : MaterialFABMetrics.elevation(hovered: hovered)

        configuration.label
            .foregroundStyle(disabled ? material.color(.onSurface).opacity(MaterialButtonMetrics.contentAlpha(disabled: true)) : material.color(roles.content))
            .background {
                shape.fill(disabled ? material.color(.onSurface).opacity(MaterialButtonMetrics.containerAlpha(disabled: true))
                                    : material.color(roles.container ?? .primaryContainer))
            }
            .overlay { shape.fill(material.color(roles.content)).opacity(layer).allowsHitTesting(false) }
            .compositingGroup()
            .shadow(color: material.color(.shadow).opacity(elevation > 0 ? 0.28 : 0), radius: elevation, y: elevation * 0.5)
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: MaterialFABMetrics.corner(for: size).radius(forHeight: MaterialFABMetrics.side(for: size)) + ringPad, style: .circular)
                        .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                        .padding(-ringPad)
                        .allowsHitTesting(false)
                }
            }
            .animation(PerchMotion.quick, value: layer)
            .animation(PerchMotion.effects, value: elevation)
            .frame(minWidth: MaterialButtonMetrics.minimumHitTarget, minHeight: MaterialButtonMetrics.minimumHitTarget)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onChange(of: focused) { _, now in focusReport?(now) }
    }
}
