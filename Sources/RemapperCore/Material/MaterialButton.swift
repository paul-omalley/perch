import CoreGraphics

// The Material 3 Expressive buttons, as numbers and rules: the five sizes, the shapes a button takes at rest, pressed and
// selected, the roles each style draws with, the disabled opacities, and what VoiceOver should be told. The drawing is in
// Sources/TrackballRemapper/Material/ (MaterialButton, MaterialIconButton, MaterialButtonGroup, MaterialFAB).
//
// Sources (read 2026-11-18):
//   - Material Web design tokens, github.com/material-components/material-web (main c6e9a66, 2026-11-17),
//     tokens/versions/latest/sass: _md-comp-button-{xsmall,small,medium,large,xlarge}.scss (container height, icon size,
//     icon-label space, leading and trailing space, square, pressed and selected shapes); _md-comp-button-{filled,tonal,elevated,
//     outlined,text}.scss (colour roles, elevation levels, the disabled opacities); _md-comp-icon-button-{xsmall..xlarge}.scss
//     (icon button sizes and widths); _md-comp-button-group-{standard,connected}-{xsmall..xlarge}.scss (group spacing and
//     the connected inner corners); _md-comp-fab*.scss and _md-comp-extended-fab*.scss (floating action buttons);
//     _md-comp-button.scss (the toggle selected colours, and the focus indicator: secondary, 3 thick, 2 outside).
//   - Cross-check: Compose Material3, github.com/androidx/androidx at androidx-main b638304 (2026-11-17),
//     compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/tokens/Button{XSmall,Small,Medium,Large,XLarge}Tokens.kt,
//     ButtonGroupSmallTokens.kt, ConnectedButtonGroupSmallTokens.kt, Fab*Tokens.kt, and ButtonDefaults.textStyleFor (Button.kt)
//     for the label type role by size, which Material Web does not carry. Heights, icon sizes, shapes, pressed shapes and group
//     spacing agree with Material Web throughout.
//
// Where the sources differ, or a value was not what the brief for this work expected (each is a call, recorded here and in the
// task report):
//   - Disabled container opacity is 0.10 in the current tokens of both sources (Material Web `_md-comp-button.scss` and
//     Compose `FilledButtonTokens.DisabledContainerOpacity`). 0.12 is the deprecated value (Material Web
//     `_md-comp-filled-button.scss`, marked deprecated), so 0.10 is used. Disabled label and icon are 0.38 in both.
//   - The pressed shape is one token per size, the same for a round and a square button (extra small and small: small, 8;
//     medium: medium, 12; large and extra large: large, 16). A round button therefore goes from a pill to that corner when
//     pressed, and a square button goes one step squarer. It is not "round for square".
//   - Extra small: Material Web has a 12 point leading and trailing space (Compose's token file says 16 and carries a TODO saying
//     12 is right) and an 8 point icon-label space (Compose overrides it to 4 with a TODO). The Material Web numbers are used.
//   - Extra small standard group: Material Web publishes a 18 point space between buttons (12 for small, 8 for the larger sizes). It
//     looks odd beside the others but it is the published number, and it is used.
//   - The official minimum touch target is 48 (Material Web wraps a 48 px target around the icon button, Compose uses
//     minimumInteractiveComponentSize of 48 dp). That is the touch figure. For a Mac with a pointer, Perch keeps a 40 point
//     minimum (the small container, the smallest one Compose's pointer sizing keeps), as the brief asked.

/// The five sizes of a Material 3 Expressive button.
public enum MaterialButtonSize: CaseIterable, Hashable, Sendable {
    case extraSmall, small, medium, large, extraLarge
}

/// A button's visual style.
public enum MaterialButtonStyle: CaseIterable, Hashable, Sendable {
    case filled, tonal, outlined, text, elevated
}

/// The shape a button rests in. Round is the pill; square is the rounded rectangle for its size.
public enum MaterialButtonShape: CaseIterable, Hashable, Sendable {
    case round, square
}

/// Sizes and rules for a button of a given size.
public enum MaterialButtonMetrics {
    /// The container height in points: 32, 40, 56, 96, 136.
    public static func height(for size: MaterialButtonSize) -> CGFloat {
        switch size {
        case .extraSmall: return 32
        case .small: return 40
        case .medium: return 56
        case .large: return 96
        case .extraLarge: return 136
        }
    }

    /// The icon size in points: 20, 20, 24, 32, 40.
    public static func iconSize(for size: MaterialButtonSize) -> CGFloat {
        switch size {
        case .extraSmall, .small: return 20
        case .medium: return 24
        case .large: return 32
        case .extraLarge: return 40
        }
    }

    /// The space before and after the content, each side, in points: 12, 16, 24, 48, 64.
    public static func horizontalPadding(for size: MaterialButtonSize) -> CGFloat {
        switch size {
        case .extraSmall: return 12
        case .small: return 16
        case .medium: return 24
        case .large: return 48
        case .extraLarge: return 64
        }
    }

    /// The space between the icon and the label in points: 8, 8, 8, 12, 16.
    public static func iconLabelSpace(for size: MaterialButtonSize) -> CGFloat {
        switch size {
        case .extraSmall, .small, .medium: return 8
        case .large: return 12
        case .extraLarge: return 16
        }
    }

    /// The outline width of the outlined style in points: 1, 1, 1, 2, 3.
    public static func outlineWidth(for size: MaterialButtonSize) -> CGFloat {
        switch size {
        case .extraSmall, .small, .medium: return 1
        case .large: return 2
        case .extraLarge: return 3
        }
    }

    /// The type role of the label (Compose's `ButtonDefaults.textStyleFor`): label large for extra small and small, title medium for
    /// medium, headline small for large and headline large for extra large.
    public static func textRole(for size: MaterialButtonSize) -> MaterialTypeRole {
        switch size {
        case .extraSmall, .small: return .labelLarge
        case .medium: return .titleMedium
        case .large: return .headlineSmall
        case .extraLarge: return .headlineLarge
        }
    }

    /// A button is never narrower than this (Material Web `button` min-width 64).
    public static let minimumWidth: CGFloat = 64

    /// The least a control's hit target is, in points, on the Mac. See the header for why this is 40 and not the 48 of touch.
    public static let minimumHitTarget: CGFloat = 40

    // MARK: Disabled

    /// The share of the container drawn when disabled is on: on-surface at 10 percent of its colour, so the container alpha is 0.10 (1 when enabled).
    public static let disabledContainerOpacity = 0.10
    /// The share of the label and icon drawn when disabled: 38 percent.
    public static let disabledContentOpacity = 0.38

    /// The opacity of the container's colour: on-surface at 0.10 when disabled, the role's own colour (1) otherwise.
    public static func containerAlpha(disabled: Bool) -> Double { disabled ? disabledContainerOpacity : 1 }

    /// The opacity of the label and icon: 0.38 when disabled, 1 otherwise.
    public static func contentAlpha(disabled: Bool) -> Double { disabled ? disabledContentOpacity : 1 }

    // MARK: Shape

    /// The corner a button of this size rests in. Round is a pill; square is medium (12) for extra small and small, large (16) for medium,
    /// extra large (28) for large and extra large.
    public static func restingCorner(shape: MaterialButtonShape, size: MaterialButtonSize) -> MaterialCorner {
        switch shape {
        case .round: return .full
        case .square: return squareCorner(size)
        }
    }

    /// The corner a button takes while it is pressed. One token per size, the same for round and square: small (8) for extra small and
    /// small, medium (12) for medium, large (16) for large and extra large.
    public static func pressedCorner(size: MaterialButtonSize) -> MaterialCorner {
        switch size {
        case .extraSmall, .small: return .small
        case .medium: return .medium
        case .large, .extraLarge: return .large
        }
    }

    /// The corner a selected toggle button takes: the shape swaps. A round button becomes square (that size's square corner) and a
    /// square one becomes a pill (Material Web `selected-container-shape-round` and `-square`).
    public static func selectedCorner(shape: MaterialButtonShape, size: MaterialButtonSize) -> MaterialCorner {
        switch shape {
        case .round: return squareCorner(size)
        case .square: return .full
        }
    }

    /// The corner to draw now. Pressed beats selected beats resting; with Reduce Motion on, pressing changes nothing about the shape, so a
    /// pressed button keeps whichever corner it would have had if it were not pressed.
    public static func corner(shape: MaterialButtonShape, size: MaterialButtonSize, selected: Bool = false, pressed: Bool = false,
                              reduceMotion: Bool = false) -> MaterialCorner {
        if pressed, !reduceMotion { return pressedCorner(size: size) }
        return selected ? selectedCorner(shape: shape, size: size) : restingCorner(shape: shape, size: size)
    }

    private static func squareCorner(_ size: MaterialButtonSize) -> MaterialCorner {
        switch size {
        case .extraSmall, .small: return .medium
        case .medium: return .large
        case .large, .extraLarge: return .extraLarge
        }
    }
}

// MARK: - Colours

/// What a button draws with: the container role (nil for none), the label and icon role, and the outline role (nil for none).
public struct MaterialButtonColours: Equatable, Sendable {
    public let container: MaterialRole?
    public let content: MaterialRole
    public let outline: MaterialRole?
}

/// The roles each style uses, from the Material Web button tokens. A destructive button swaps the primary family for the error family.
///
/// Destructive roles are Perch's own call: Material has no destructive button tokens. Filled and tonal (and selected toggles) take the
/// error pairs and the error container pairs. A destructive label with no container of its own (text, outlined, elevated, an unselected
/// filled toggle) is drawn in `on-error-container` at standard contrast, not `error`: it is darker in light and lighter in dark than
/// error, still reads as red, and keeps at least 4.5 : 1 on every surface even with the 10 percent state layer of its own colour over it
/// (`error` itself fell to 4.484 : 1 on the highest surface tier in light while focused or pressed). With Increase Contrast on, Material
/// flips the container roles (the error container becomes a saturated mid tone and on-error-container white or near black, about 1.5 : 1
/// on a surface), so there the label is `error`, which the high scheme makes very dark in light and very light in dark (about 9.5 : 1).
public enum MaterialButtonRoles {
    /// The label role of a destructive button that has no container of its own, see above.
    public static func destructiveLabel(increasedContrast: Bool) -> MaterialRole { increasedContrast ? .error : .onErrorContainer }

    /// The roles for a style. `selected` is nil for an ordinary button and a state for a toggle button (text has no toggle form, so it
    /// ignores `selected`). `increasedContrast` is the Increase Contrast setting, which changes the label of a destructive button that has no container.
    public static func colours(style: MaterialButtonStyle, selected: Bool? = nil, destructive: Bool = false,
                               increasedContrast: Bool = false) -> MaterialButtonColours {
        let on = selected == true
        let destructiveLabel = destructiveLabel(increasedContrast: increasedContrast)
        switch style {
        case .filled:
            if selected == false {
                return MaterialButtonColours(container: .surfaceContainer, content: destructive ? destructiveLabel : .onSurfaceVariant, outline: nil)
            }
            return destructive ? MaterialButtonColours(container: .error, content: .onError, outline: nil)
                               : MaterialButtonColours(container: .primary, content: .onPrimary, outline: nil)
        case .tonal:
            if on { return destructive ? MaterialButtonColours(container: .error, content: .onError, outline: nil)
                                       : MaterialButtonColours(container: .secondary, content: .onSecondary, outline: nil) }
            return destructive ? MaterialButtonColours(container: .errorContainer, content: .onErrorContainer, outline: nil)
                               : MaterialButtonColours(container: .secondaryContainer, content: .onSecondaryContainer, outline: nil)
        case .elevated:
            if on { return destructive ? MaterialButtonColours(container: .error, content: .onError, outline: nil)
                                       : MaterialButtonColours(container: .primary, content: .onPrimary, outline: nil) }
            return MaterialButtonColours(container: .surfaceContainerLow, content: destructive ? destructiveLabel : .primary, outline: nil)
        case .outlined:
            if on { return destructive ? MaterialButtonColours(container: .error, content: .onError, outline: nil)
                                       : MaterialButtonColours(container: .inverseSurface, content: .inverseOnSurface, outline: nil) }
            return MaterialButtonColours(container: nil, content: destructive ? destructiveLabel : .onSurfaceVariant, outline: .outlineVariant)
        case .text:
            return MaterialButtonColours(container: nil, content: destructive ? destructiveLabel : .primary, outline: nil)
        }
    }

    /// The elevation of the container in points (Material's levels: 0, 1, 3, 6, 8, 12 for levels 0 to 5). Only elevated buttons rest above
    /// the surface; filled and tonal rise one level on hover; every button is flat while disabled.
    public static func elevation(style: MaterialButtonStyle, hovered: Bool, disabled: Bool) -> CGFloat {
        guard !disabled else { return 0 }
        switch style {
        case .elevated: return hovered ? 3 : 1
        case .filled, .tonal: return hovered ? 1 : 0
        case .outlined, .text: return 0
        }
    }
}

// MARK: - Icon buttons and floating action buttons

/// An icon button's visual style. Standard has no container.
public enum MaterialIconButtonStyle: CaseIterable, Hashable, Sendable {
    case standard, filled, tonal, outlined
}

/// Sizes of an icon button. Its container is as tall as a button of the same size, and as wide as the icon plus the space each side.
public enum MaterialIconButtonMetrics {
    /// The widths of an icon button: the default (square), narrow and wide.
    public enum Width: CaseIterable, Hashable, Sendable { case narrow, standard, wide }

    public static func height(for size: MaterialButtonSize) -> CGFloat { MaterialButtonMetrics.height(for: size) }

    /// The icon size in points: 20, 24, 24, 32, 40.
    public static func iconSize(for size: MaterialButtonSize) -> CGFloat {
        switch size {
        case .extraSmall: return 20
        case .small, .medium: return 24
        case .large: return 32
        case .extraLarge: return 40
        }
    }

    /// The space each side of the icon in points.
    public static func sideSpace(for size: MaterialButtonSize, width: Width) -> CGFloat {
        switch (size, width) {
        case (.extraSmall, .narrow): return 4
        case (.extraSmall, .standard): return 6
        case (.extraSmall, .wide): return 10
        case (.small, .narrow): return 4
        case (.small, .standard): return 8
        case (.small, .wide): return 14
        case (.medium, .narrow): return 12
        case (.medium, .standard): return 16
        case (.medium, .wide): return 24
        case (.large, .narrow): return 16
        case (.large, .standard): return 32
        case (.large, .wide): return 48
        case (.extraLarge, .narrow): return 32
        case (.extraLarge, .standard): return 48
        case (.extraLarge, .wide): return 72
        }
    }

    /// The container width in points: the icon and the space on both sides (small standard: 24 + 16 = 40, a 40 by 40 square).
    public static func width(for size: MaterialButtonSize, width: Width = .standard) -> CGFloat {
        iconSize(for: size) + 2 * sideSpace(for: size, width: width)
    }

    /// The roles an icon button draws with (Material Web `_md-comp-icon-button-{standard,filled,tonal,outlined}.scss`): the icon is
    /// on-surface-variant on standard and outlined, on-primary on primary for filled, on-secondary-container on secondary-container for tonal.
    public static func colours(style: MaterialIconButtonStyle) -> MaterialButtonColours {
        switch style {
        case .standard: return MaterialButtonColours(container: nil, content: .onSurfaceVariant, outline: nil)
        case .filled: return MaterialButtonColours(container: .primary, content: .onPrimary, outline: nil)
        case .tonal: return MaterialButtonColours(container: .secondaryContainer, content: .onSecondaryContainer, outline: nil)
        case .outlined: return MaterialButtonColours(container: nil, content: .onSurfaceVariant, outline: .outlineVariant)
        }
    }

    /// The width of the area that takes a click: at least `MaterialButtonMetrics.minimumHitTarget`, so an extra small icon button (32)
    /// is still 40 to hit. The extra area is outside the drawn container, which stays at its token size.
    public static func hitWidth(for size: MaterialButtonSize, width: Width = .standard) -> CGFloat {
        max(self.width(for: size, width: width), MaterialButtonMetrics.minimumHitTarget)
    }

    /// The height of the area that takes a click: at least the minimum hit target.
    public static func hitHeight(for size: MaterialButtonSize) -> CGFloat {
        max(height(for: size), MaterialButtonMetrics.minimumHitTarget)
    }
}

/// Sizes of a floating action button.
public enum MaterialFABMetrics {
    public enum Size: CaseIterable, Hashable, Sendable { case small, standard, medium, large }

    /// The container's side in points: 40, 56, 80, 96.
    public static func side(for size: Size) -> CGFloat {
        switch size {
        case .small: return 40
        case .standard: return 56
        case .medium: return 80
        case .large: return 96
        }
    }

    /// The icon size in points: 24, 24, 28, 36.
    public static func iconSize(for size: Size) -> CGFloat {
        switch size {
        case .small, .standard: return 24
        case .medium: return 28
        case .large: return 36
        }
    }

    /// The container corner: medium (12), large (16), large increased (20), extra large (28).
    public static func corner(for size: Size) -> MaterialCorner {
        switch size {
        case .small: return .medium
        case .standard: return .large
        case .medium: return .largeIncreased
        case .large: return .extraLarge
        }
    }

    /// An extended FAB's leading and trailing space in points. The standard one has the extended small tokens (16); medium 26; large 28.
    public static func extendedSideSpace(for size: Size) -> CGFloat {
        switch size {
        case .small, .standard: return 16
        case .medium: return 26
        case .large: return 28
        }
    }

    /// An extended FAB's space between icon and label in points: 8, 8, 12, 16.
    public static func extendedIconLabelSpace(for size: Size) -> CGFloat {
        switch size {
        case .small, .standard: return 8
        case .medium: return 12
        case .large: return 16
        }
    }

    /// The label type role of an extended FAB (Compose): title medium, title large, headline small.
    public static func extendedTextRole(for size: Size) -> MaterialTypeRole {
        switch size {
        case .small, .standard: return .titleMedium
        case .medium: return .titleLarge
        case .large: return .headlineSmall
        }
    }

    /// The container's height when extended: the same as its side, except a small one grows to the standard 56.
    public static func extendedHeight(for size: Size) -> CGFloat {
        size == .small ? side(for: .standard) : side(for: size)
    }

    /// The elevation of the container in points: level 3 (6) at rest, level 4 (8) on hover, level 3 pressed and focused.
    public static func elevation(hovered: Bool) -> CGFloat { hovered ? 8 : 6 }

    /// A FAB's roles: primary container with on-primary-container.
    public static let colours = MaterialButtonColours(container: .primaryContainer, content: .onPrimaryContainer, outline: nil)
}

// MARK: - What VoiceOver is told

/// What assistive technology should hear about a control: its name, what it is, its value and whether it is selected. The views apply the
/// label, the traits and the value from this model (`materialAccessibility` in the app). They do not apply `isEnabled`: a control is
/// enabled or not because SwiftUI's `.disabled` is set on its Button, which VoiceOver then reports; `isEnabled` here says what that state
/// must be, and the in-process check (`TrackballRemapper --material-a11y-check`) confirms the tree reports it. That check also confirms
/// the roles (button; a toggle is a check box with the toggle subrole), the on and off values and that pressing the element runs the action.
public struct MaterialAccessibilityModel: Equatable, Sendable {
    public enum Trait: Hashable, Sendable { case button, toggle, selected }

    public let label: String
    public let traits: Set<Trait>
    /// "on" or "off" for a toggle; nil for anything that is not.
    public let value: String?
    public let isEnabled: Bool

    /// An ordinary button.
    public static func button(label: String, enabled: Bool = true) -> MaterialAccessibilityModel {
        MaterialAccessibilityModel(label: label, traits: [.button], value: nil, isEnabled: enabled)
    }

    /// A toggle button: it is a button that is also a toggle, and its value says on or off.
    public static func toggle(label: String, isOn: Bool, enabled: Bool = true) -> MaterialAccessibilityModel {
        MaterialAccessibilityModel(label: label, traits: isOn ? [.button, .toggle, .selected] : [.button, .toggle],
                                   value: isOn ? "on" : "off", isEnabled: enabled)
    }

    /// A member of a button group. In a single-select group a member is a button that is selected or not (like a radio button); in a
    /// multi-select group it is a toggle with its own on or off value. Either way it keeps its own label.
    public static func groupMember(label: String, selected: Bool, mode: MaterialButtonGroupMode, enabled: Bool = true) -> MaterialAccessibilityModel {
        switch mode {
        case .multiple:
            return toggle(label: label, isOn: selected, enabled: enabled)
        case .single, .none:
            return MaterialAccessibilityModel(label: label, traits: selected ? [.button, .selected] : [.button], value: nil, isEnabled: enabled)
        }
    }
}
