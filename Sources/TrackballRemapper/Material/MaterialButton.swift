import AppKit
import RemapperCore
import SwiftUI

// Material 3 Expressive buttons: `MaterialButton` (filled, tonal, outlined, text, elevated; five sizes; round or square) and
// `MaterialToggleButton`. The numbers and rules are in RemapperCore (MaterialButton.swift: sizes, shapes, roles, disabled opacities,
// what VoiceOver is told), with their official sources; this file draws them.
//
// What a button does:
//   - Pressing it (on the way down, not on release) changes its shape to the pressed corner of its size, with the fast spatial spring;
//     letting go springs back. A toggle button that is on has the other shape (round becomes square, square becomes a pill). With
//     Reduce Motion on, pressing does not change the shape and nothing animates; the colours still change.
//   - Hover, keyboard focus and press each lay a wash of the label's colour over the container (8, 10 and 10 percent, one at a time).
//     Keyboard focus also draws the focus ring (3 points of secondary, 2 outside). Elevated buttons, and filled and tonal ones on hover,
//     lift by the official elevation levels.
//   - Disabled: the container is on-surface at 10 percent and the label on-surface at 38 percent.
//   - Keyboard: a button takes keyboard focus (so Tab reaches it with Full Keyboard Access, and a group can move focus to it), and Space or
//     Return activates it. VoiceOver says its title, "button"; a toggle also says "on" or "off".
//   - A button is at least 40 points tall to hit (an extra small one is drawn 32 tall with a 40 point target), and at least 64 wide.

/// A state forced for a picture. Hover, focus and a press cannot happen in a window that is never shown, so the snapshot helper
/// (`MaterialSnapshot`) draws them by passing one of these; nothing in the app does.
struct MaterialForcedState: Equatable {
    var hovered = false
    var focused = false
    var pressed = false

    static let hover = MaterialForcedState(hovered: true)
    static let focus = MaterialForcedState(focused: true)
    static let press = MaterialForcedState(hovered: true, pressed: true)
}

/// The kind of toggle button: the four styles that have a selected form (text buttons do not).
enum MaterialToggleStyle: CaseIterable {
    case filled, tonal, elevated, outlined

    var buttonStyle: MaterialButtonStyle {
        switch self {
        case .filled: return .filled
        case .tonal: return .tonal
        case .elevated: return .elevated
        case .outlined: return .outlined
        }
    }
}

// MARK: - The button

struct MaterialButton: View {
    let title: String
    var systemImage: String?
    var style: MaterialButtonStyle = .filled
    var size: MaterialButtonSize = .small
    var shape: MaterialButtonShape = .round
    var isDestructive = false
    let action: () -> Void
    /// For pictures only (see `MaterialForcedState`).
    var forcedState: MaterialForcedState?
    /// False for a button that must let Return through to a container that has its own idea of the default (a dialog's buttons): Space still
    /// presses it, and a click does. Every other button keeps both keys.
    var activatesOnReturn = true
    /// The focus state the button's keyboard focus is kept in, so a page can put focus on it (after the control that had focus went away). Added by
    /// Task 15b's review fixes (additive: nil keeps the button's own).
    var focus: FocusState<Bool>.Binding?

    /// The same button, its keyboard focus in `focus`.
    func focusBinding(_ focus: FocusState<Bool>.Binding) -> Self { var copy = self; copy.focus = focus; return copy }

    init(title: String, systemImage: String? = nil, style: MaterialButtonStyle = .filled, size: MaterialButtonSize = .small,
         shape: MaterialButtonShape = .round, isDestructive: Bool = false, forcedState: MaterialForcedState? = nil, activatesOnReturn: Bool = true,
         action: @escaping () -> Void) {
        self.title = title; self.systemImage = systemImage; self.style = style; self.size = size; self.shape = shape
        self.isDestructive = isDestructive; self.forcedState = forcedState; self.activatesOnReturn = activatesOnReturn; self.action = action
    }

    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            MaterialButtonLabel(title: title, systemImage: systemImage, size: size)
        }
        .buttonStyle(MaterialButtonChrome(style: style, size: size, shape: shape, destructive: isDestructive, selected: nil, forced: forcedState))
        .materialKeyboardActivation(action: action, activatesOnReturn: activatesOnReturn, focus: focus)
        .materialAccessibility(.button(label: title, enabled: enabled))
        // The words the button shows, for checks: a page may give the button a longer accessible name, which must still hold these (Label in Name).
        .accessibilityIdentifier(title)
    }
}

/// A button that is on or off. When it is on it has the other shape (round becomes square, square becomes a pill) and its on colours.
struct MaterialToggleButton: View {
    @Binding var isOn: Bool
    let title: String
    var systemImage: String?
    var style: MaterialToggleStyle = .filled
    var size: MaterialButtonSize = .small
    var shape: MaterialButtonShape = .round
    var isDestructive = false
    var forcedState: MaterialForcedState?

    init(isOn: Binding<Bool>, title: String, systemImage: String? = nil, style: MaterialToggleStyle = .filled, size: MaterialButtonSize = .small,
         shape: MaterialButtonShape = .round, isDestructive: Bool = false, forcedState: MaterialForcedState? = nil) {
        _isOn = isOn
        self.title = title; self.systemImage = systemImage; self.style = style; self.size = size; self.shape = shape
        self.isDestructive = isDestructive; self.forcedState = forcedState
    }

    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let toggle = { isOn.toggle() }
        Button(action: toggle) {
            MaterialButtonLabel(title: title, systemImage: systemImage, size: size)
        }
        .buttonStyle(MaterialButtonChrome(style: style.buttonStyle, size: size, shape: shape, destructive: isDestructive, selected: isOn, forced: forcedState))
        .materialKeyboardActivation(action: toggle)
        .materialAccessibility(.toggle(label: title, isOn: isOn, enabled: enabled))
    }
}

// MARK: - Label

/// The icon and title. The title wraps when the space is short (a long translated title makes the button taller, never clipped).
struct MaterialButtonLabel: View {
    let title: String
    var systemImage: String?
    let size: MaterialButtonSize
    @PerchTypeface private var interfaceFont

    var body: some View {
        let iconSize = MaterialButtonMetrics.iconSize(for: size)
        HStack(spacing: MaterialButtonMetrics.iconLabelSpace(for: size)) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize))
                    .frame(width: iconSize, height: iconSize)
            }
            Text(title)
                .font(interfaceFont.materialFont(MaterialButtonMetrics.textRole(for: size)))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, MaterialButtonMetrics.horizontalPadding(for: size))
        .padding(.vertical, 6)
        .frame(minWidth: MaterialButtonMetrics.minimumWidth, minHeight: MaterialButtonMetrics.height(for: size))
    }
}

// MARK: - The chrome

/// Draws a button's container, outline, state layer, focus ring and shadow around its label, and tracks hover. Used by the buttons, the
/// toggle buttons and (with `corners`) the members of a connected button group.
struct MaterialButtonChrome: ButtonStyle {
    let style: MaterialButtonStyle
    let size: MaterialButtonSize
    let shape: MaterialButtonShape
    let destructive: Bool
    /// nil for an ordinary button, the on or off of a toggle button.
    let selected: Bool?
    var forced: MaterialForcedState?
    /// For a member of a connected group: where it is, so its corners come from the group's rules.
    var connected: (index: Int, count: Int)?
    /// For a button that is not drawn at its size's height and corners (the Home quick tiles): the least height in points, and the corner for a
    /// selected state, a pressed state and Reduce Motion. Nil for every ordinary button, which takes both from its size and shape.
    var minimumHeight: CGFloat?
    var corner: ((_ selected: Bool, _ pressed: Bool, _ reduceMotion: Bool) -> MaterialCorner)?

    func makeBody(configuration: Configuration) -> some View {
        MaterialButtonChromeBody(configuration: configuration, style: style, size: size, shape: shape, destructive: destructive,
                                 selected: selected, forced: forced, connected: connected, minimumHeight: minimumHeight, corner: corner)
    }
}

private struct MaterialButtonChromeBody: View {
    let configuration: ButtonStyleConfiguration
    let style: MaterialButtonStyle
    let size: MaterialButtonSize
    let shape: MaterialButtonShape
    let destructive: Bool
    let selected: Bool?
    let forced: MaterialForcedState?
    let connected: (index: Int, count: Int)?
    let minimumHeight: CGFloat?
    let corner: ((_ selected: Bool, _ pressed: Bool, _ reduceMotion: Bool) -> MaterialCorner)?

    @Environment(\.material) private var material
    @MaterialReduceMotion private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.isFocused) private var isFocused
    @Environment(\.materialFocused) private var materialFocused
    @Environment(\.materialFocusReport) private var focusReport
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    @State private var measuredHeight: CGFloat = 0

    var body: some View {
        let disabled = !enabled
        let pressed = forced?.pressed ?? (configuration.isPressed && enabled)
        let hovered = (forced?.hovered ?? hovering) && enabled
        let focused = (forced?.focused ?? (isFocused || materialFocused)) && enabled
        let on = selected == true
        let roles = MaterialButtonRoles.colours(style: style, selected: selected, destructive: destructive, increasedContrast: contrast == .increased)

        let height = max(minimumHeight ?? MaterialButtonMetrics.height(for: size), measuredHeight)
        let radii = cornerRadii(height: height, selected: on, pressed: pressed)
        let outline = UnevenRoundedRectangle(cornerRadii: radii, style: .circular)
        let ringPad = MaterialStateLayer.focusRingOffset + MaterialStateLayer.focusRingThickness
        // A stroke is drawn inside its shape by half its width, and an uneven rounded rectangle whose two corners on one side add up to
        // more than its (inset) height draws a straight tick there. So the shapes that are stroked get corners kept half a stroke under half the height.
        let edgeWidth = MaterialButtonMetrics.outlineWidth(for: size) * (contrast == .increased && !disabled ? 1.5 : 1)
        let edgeShape = UnevenRoundedRectangle(cornerRadii: radii.clamped(toHeight: height, inset: edgeWidth / 2), style: .circular)
        let ringShape = UnevenRoundedRectangle(
            cornerRadii: RectangleCornerRadii(topLeading: radii.topLeading + ringPad, bottomLeading: radii.bottomLeading + ringPad,
                                              bottomTrailing: radii.bottomTrailing + ringPad, topTrailing: radii.topTrailing + ringPad)
                .clamped(toHeight: height + 2 * ringPad, inset: MaterialStateLayer.focusRingThickness / 2),
            style: .circular)

        // Colours. Disabled: on-surface at 10 percent for a container, 38 percent for the label.
        let contentColour: Color = disabled ? material.color(.onSurface).opacity(MaterialButtonMetrics.contentAlpha(disabled: true))
                                            : material.color(roles.content)
        let containerColour: Color? = roles.container.map { role in
            disabled ? material.color(.onSurface).opacity(MaterialButtonMetrics.containerAlpha(disabled: true)) : material.color(role)
        }
        // A disabled button keeps the quiet outline even with Increase Contrast, so it does not look available.
        let edgeRole: MaterialRole = contrast == .increased && !disabled ? .outline : (roles.outline ?? .outlineVariant)
        let layer = disabled ? 0 : MaterialStateLayer.opacity(hovered: hovered, focused: focused, pressed: pressed)
        let elevation = MaterialButtonRoles.elevation(style: style, hovered: hovered, disabled: disabled)

        // The label is drawn at the token height; the hit area is at least 40, so an extra small button has margin that takes a click too.
        let hitHeight = MaterialButtonMetrics.minimumHitTarget
        let visual = configuration.label
            .foregroundStyle(contentColour)
            .background { if let containerColour { outline.fill(containerColour) } }
            .overlay {
                if roles.outline != nil {
                    edgeShape.strokeBorder(material.color(edgeRole), lineWidth: edgeWidth)
                }
            }
            .overlay { outline.fill(material.color(roles.content)).opacity(layer).allowsHitTesting(false) }
            .compositingGroup()
            .shadow(color: material.color(.shadow).opacity(elevation > 0 ? 0.28 : 0), radius: elevation, y: elevation * 0.5)
            .overlay {
                if focused {
                    ringShape
                        .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                        .padding(-ringPad)
                        .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measuredHeight = $0 }
            .animation(reduceMotion ? nil : PerchMotion.morph, value: radii.topLeading)
            .animation(reduceMotion ? nil : PerchMotion.morph, value: radii.topTrailing)
            .animation(PerchMotion.quick, value: layer)
            .animation(PerchMotion.effects, value: on)
            .animation(PerchMotion.effects, value: elevation)

        visual
            .frame(minHeight: max(height, hitHeight))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onChange(of: focused) { _, now in focusReport?(now) }
    }

    /// The four corner radii in points right now: from the group's rules when this is a member of a connected group, otherwise from the
    /// size's rules for the button's shape, pressed and selected state.
    private func cornerRadii(height: CGFloat, selected: Bool, pressed: Bool) -> RectangleCornerRadii {
        if let connected {
            let c = MaterialButtonGroupLogic.connectedCorners(index: connected.index, count: connected.count, size: size, selected: selected,
                                                              pressed: pressed, reduceMotion: reduceMotion)
            let leading = c.topLeading.radius(forHeight: height), trailing = c.topTrailing.radius(forHeight: height)
            // In a right to left layout the members run the other way, and the corners follow: SwiftUI's leading and trailing do that already.
            return RectangleCornerRadii(topLeading: leading, bottomLeading: leading, bottomTrailing: trailing, topTrailing: trailing)
        }
        let resolved = corner?(selected, pressed, reduceMotion)
            ?? MaterialButtonMetrics.corner(shape: shape, size: size, selected: selected, pressed: pressed, reduceMotion: reduceMotion)
        let r = resolved.radius(forHeight: height)
        return RectangleCornerRadii(topLeading: r, bottomLeading: r, bottomTrailing: r, topTrailing: r)
    }
}

// MARK: - Keyboard and VoiceOver

/// One Tab stop that draws its focus. The Button is not a stop of its own, whichever way (with Full Keyboard Access on a plain Button joins the key view
/// loop by itself and would be a second stop beside this view's), so the outer `.focusable()` owns focus, and the focus it reports is handed to the
/// chrome as `materialFocused` (see MaterialControlSupport.swift). A control that is part of a larger one with its own stop is not a stop at all.
private struct MaterialKeyboardActivation: ViewModifier {
    let action: () -> Void
    let isFocusable: Bool
    let activatesOnReturn: Bool
    let external: FocusState<Bool>.Binding?
    @FocusState private var own: Bool

    func body(content: Content) -> some View {
        let focus = external ?? $own
        content
            .focusable(false)
            .focusable(isFocusable)
            .focused(focus)
            .environment(\.materialFocused, isFocusable && focus.wrappedValue)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in
                guard isFocusable, press.key == .space || (press.key == .return && activatesOnReturn) else { return .ignored }
                action()
                return .handled
            }
    }
}

extension View {
    /// Makes a custom control reachable and usable from the keyboard: it takes focus, and Space or Return activates it. The drawing
    /// of the focus ring is the control's own (the chrome draws it), so the system's is turned off.
    /// `isFocusable` is false for a control that is part of a larger one with its own single Tab stop (a roving group's members other than the current stop).
    func materialKeyboardActivation(action: @escaping () -> Void, isFocusable: Bool = true, activatesOnReturn: Bool = true,
                                    focus: FocusState<Bool>.Binding? = nil) -> some View {
        modifier(MaterialKeyboardActivation(action: action, isFocusable: isFocusable, activatesOnReturn: activatesOnReturn, external: focus))
    }

    /// Tells assistive technology what `MaterialAccessibilityModel` says: the label, that it is a button (and a toggle when it is), its on or
    /// off value and whether it is selected. The element is the Button itself with its content combined into one element and its label
    /// replaced, so the Button's own press action and its enabled state (from `.disabled`) are kept; making the element with
    /// `children: .ignore` instead lost the press action (found by `--material-a11y-check`: `accessibilityPerformPress` returned false).
    /// The enabled flag of the model is not applied here; see `MaterialAccessibilityModel`.
    @ViewBuilder func materialAccessibility(_ model: MaterialAccessibilityModel) -> some View {
        let base = accessibilityElement(children: .combine)
            .accessibilityLabel(model.label)
            .accessibilityAddTraits(model.traits.contains(.button) ? .isButton : [])
            .accessibilityAddTraits(model.traits.contains(.toggle) ? .isToggle : [])
            .accessibilityAddTraits(model.traits.contains(.selected) ? .isSelected : [])
        if let value = model.value { base.accessibilityValue(value) } else { base }
    }
}

extension RectangleCornerRadii {
    /// The same corners, none larger than half of `height` less `inset`, so a stroke drawn `inset` inside the shape still has corners
    /// that fit its height.
    func clamped(toHeight height: CGFloat, inset: CGFloat) -> RectangleCornerRadii {
        let limit = max(0, height / 2 - inset)
        return RectangleCornerRadii(topLeading: min(topLeading, limit), bottomLeading: min(bottomLeading, limit),
                                    bottomTrailing: min(bottomTrailing, limit), topTrailing: min(topTrailing, limit))
    }
}
