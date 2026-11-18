import CoreGraphics

// The Material 3 Expressive selection controls as numbers and rules: the switch, the checkbox, the radio button and the four chips. The
// drawing is in Sources/TrackballRemapper/Material/ (MaterialSwitch, MaterialCheckbox, MaterialRadio, MaterialChip).
//
// Sources (read 2026-11-18):
//   - Material Web design tokens, github.com/material-components/material-web (main c6e9a66), tokens/versions/latest/sass:
//     _md-comp-switch.scss (track 52 by 32, outline 2, handle 16 off, 24 on or with an icon, 28 pressed, icon 16, state layer 40, and every
//     handle, track, icon and outline colour by state), _md-comp-checkbox.scss (container 18, corner 2, outline 2, state layer 40, the
//     colours, including the error ones), _md-comp-radio-button.scss (icon 20, state layer 40, colours), _md-comp-assist-chip.scss,
//     _md-comp-filter-chip.scss, _md-comp-input-chip.scss and _md-comp-suggestion-chip.scss (height 32, corner small, icon 18, outline 1,
//     the container, label, icon and outline colours by state, elevation 1 for the elevated ones) and _md-comp-button.scss for the focus
//     indicator (3 thick, 2 outside, secondary).
//   - Compose Material3, github.com/androidx/androidx at androidx-main f7cfb95 (2026-11-18),
//     compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/RadioButton.kt: the dot is 12 and the ring stroke 2
//     (Material Web publishes no dot size). The same folder's Checkbox.kt draws a 20 box where Material Web says 18; Material Web's
//     18 is used, being the published token.
//
// Where Perch decided and Material has no number (each is a call, recorded in the task report): the chip's horizontal space (16 each
// side, 8 beside an icon, 8 between an icon and the label: Compose's chip padding), the chip's 40 point hit height (see
// MaterialButton.swift for why 40), and every "error text" colour, which is `MaterialButtonRoles.destructiveLabel` (`error` itself falls
// below 4.5 : 1 on some surfaces with a state layer over it, see the destructive button note).
// MaterialInputTests checks every number and that every text pairing here holds 4.5 : 1 in every scheme.

/// A colour role at an opacity: what a control paints a part of itself with. Disabled parts are on-surface at a fraction of its colour.
public struct MaterialPaint: Equatable, Sendable {
    public let role: MaterialRole
    public let opacity: Double

    public init(_ role: MaterialRole, _ opacity: Double = 1) { self.role = role; self.opacity = opacity }

    /// The share of a disabled control's content that is drawn, and of its track or container (Material's 0.38 and 0.12).
    public static let disabledContent = 0.38
    public static let disabledContainer = 0.12
}

/// What the pointer and keyboard are doing to a control right now. One at a time: pressed wins over focused, and focused over hovered,
/// the same order as `MaterialStateLayer.opacity`.
public enum MaterialInteraction: Hashable, Sendable {
    case rest, hovered, focused, pressed

    public static func resolve(hovered: Bool, focused: Bool, pressed: Bool) -> MaterialInteraction {
        if pressed { return .pressed }
        if focused { return .focused }
        if hovered { return .hovered }
        return .rest
    }

    /// The opacity of the state layer for this interaction (0, 0.08, 0.10, 0.10).
    public var layerOpacity: Double {
        MaterialStateLayer.opacity(hovered: self == .hovered, focused: self == .focused, pressed: self == .pressed)
    }
}

// MARK: - Switch

public enum MaterialSwitchMetrics {
    public static let trackWidth: CGFloat = 52
    public static let trackHeight: CGFloat = 32
    public static let trackOutlineWidth: CGFloat = 2
    public static let stateLayerSize: CGFloat = 40
    public static let iconSize: CGFloat = 16

    /// The handle's diameter: 16 when off, 24 when on or when it carries an icon, 28 while pressed.
    public static func handleSize(selected: Bool, hasIcon: Bool, pressed: Bool) -> CGFloat {
        if pressed { return 28 }
        return selected || hasIcon ? 24 : 16
    }

    /// Where the handle's centre sits along the track: 16 from the leading end when off, 16 from the trailing end when on. (A 16 handle is
    /// 8 in from the end, a 24 handle 4 in, so the centre is 16 either way.)
    public static func handleCentreX(selected: Bool) -> CGFloat { selected ? trackWidth - 16 : 16 }

    /// A switch is hit over its track, and at least 40 points tall (the track is 32).
    public static var hitHeight: CGFloat { max(trackHeight, MaterialButtonMetrics.minimumHitTarget) }
    public static var hitWidth: CGFloat { max(trackWidth, MaterialButtonMetrics.minimumHitTarget) }

    /// The icons a switch can show on its handle: a tick when on and a cross when off (Material's own icons for this).
    public static let defaultIcons = (on: "checkmark", off: "xmark")

    public struct Colours: Equatable, Sendable {
        public let track: MaterialPaint
        public let handle: MaterialPaint
        public let icon: MaterialPaint
        /// The track's outline, only an off switch has one.
        public let outline: MaterialPaint?
        /// The state layer's colour, drawn over the handle's area (a 40 circle) at `MaterialInteraction.layerOpacity`.
        public let layer: MaterialRole
    }

    /// With `increasedContrast` an on switch keeps its on-primary handle in every state (Material swaps it for primary-container on hover,
    /// focus and press, which Increase Contrast turns into a near match for the primary track, about 1.5 : 1; the state layer still shows the
    /// state). Perch's call, recorded in the task report.
    public static func colours(selected: Bool, interaction: MaterialInteraction, disabled: Bool, increasedContrast: Bool = false) -> Colours {
        if disabled {
            if selected {
                return Colours(track: MaterialPaint(.onSurface, MaterialPaint.disabledContainer), handle: MaterialPaint(.surface),
                               icon: MaterialPaint(.onSurface, MaterialPaint.disabledContent), outline: nil, layer: .onSurface)
            }
            return Colours(track: MaterialPaint(.surfaceContainerHighest, MaterialPaint.disabledContainer),
                           handle: MaterialPaint(.onSurface, MaterialPaint.disabledContent),
                           icon: MaterialPaint(.surfaceContainerHighest, MaterialPaint.disabledContent),
                           outline: MaterialPaint(.onSurface, MaterialPaint.disabledContainer), layer: .onSurface)
        }
        if selected {
            return Colours(track: MaterialPaint(.primary), handle: MaterialPaint(interaction == .rest || increasedContrast ? .onPrimary : .primaryContainer),
                           icon: MaterialPaint(.primary), outline: nil, layer: .primary)
        }
        return Colours(track: MaterialPaint(.surfaceContainerHighest), handle: MaterialPaint(interaction == .rest ? .outline : .onSurfaceVariant),
                       icon: MaterialPaint(.surfaceContainerHighest), outline: MaterialPaint(.outline), layer: .onSurface)
    }
}

// MARK: - Checkbox

/// A checkbox's value: off, on, or mixed (some of the things it stands for are on).
public enum MaterialCheckState: Hashable, Sendable {
    case off, on, mixed

    /// What activating it does: off becomes on, on becomes off, and mixed becomes on (the usual rule: a mixed box is completed, not cleared).
    public var toggled: MaterialCheckState { self == .on ? .off : .on }

    public var isChecked: Bool { self != .off }

    /// What VoiceOver says: "on", "off" or "mixed".
    public var accessibilityValue: String {
        switch self {
        case .off: return "off"
        case .on: return "on"
        case .mixed: return "mixed"
        }
    }
}

public enum MaterialCheckboxMetrics {
    public static let boxSize: CGFloat = 18
    public static let cornerRadius: CGFloat = 2
    public static let outlineWidth: CGFloat = 2
    public static let stateLayerSize: CGFloat = 40
    public static var hitSize: CGFloat { max(stateLayerSize, MaterialButtonMetrics.minimumHitTarget) }

    public struct Colours: Equatable, Sendable {
        /// The filled box (a checked or mixed box), nil when the box is only an outline.
        public let container: MaterialPaint?
        /// The outline of an unchecked box, nil when checked.
        public let outline: MaterialPaint?
        /// The tick or dash.
        public let icon: MaterialPaint
        public let layer: MaterialRole
    }

    public static func colours(state: MaterialCheckState, interaction: MaterialInteraction, disabled: Bool, error: Bool) -> Colours {
        let checked = state.isChecked
        if disabled {
            if checked {
                return Colours(container: MaterialPaint(.onSurface, MaterialPaint.disabledContent), outline: nil, icon: MaterialPaint(.surface), layer: .onSurface)
            }
            return Colours(container: nil, outline: MaterialPaint(.onSurface, MaterialPaint.disabledContent), icon: MaterialPaint(.onSurface), layer: .onSurface)
        }
        if checked {
            let layer: MaterialRole = error ? .error : (interaction == .pressed ? .onSurface : .primary)
            return Colours(container: MaterialPaint(error ? .error : .primary), outline: nil, icon: MaterialPaint(error ? .onError : .onPrimary), layer: layer)
        }
        let edge: MaterialRole = error ? .error : (interaction == .rest ? .onSurfaceVariant : .onSurface)
        let layer: MaterialRole = error ? .error : (interaction == .pressed ? .primary : .onSurface)
        return Colours(container: nil, outline: MaterialPaint(edge), icon: MaterialPaint(.onSurface), layer: layer)
    }
}

// MARK: - Radio

public enum MaterialRadioMetrics {
    public static let iconSize: CGFloat = 20
    public static let ringWidth: CGFloat = 2
    /// The dot of the selected radio (Compose `RadioButtonDotSize`; Material Web publishes no number).
    public static let dotSize: CGFloat = 12
    public static let stateLayerSize: CGFloat = 40
    public static var hitSize: CGFloat { max(stateLayerSize, MaterialButtonMetrics.minimumHitTarget) }

    public struct Colours: Equatable, Sendable {
        public let ring: MaterialPaint
        public let dot: MaterialPaint
        public let layer: MaterialRole
    }

    public static func colours(selected: Bool, interaction: MaterialInteraction, disabled: Bool) -> Colours {
        if disabled {
            let p = MaterialPaint(.onSurface, MaterialPaint.disabledContent)
            return Colours(ring: p, dot: p, layer: .onSurface)
        }
        if selected {
            return Colours(ring: MaterialPaint(.primary), dot: MaterialPaint(.primary), layer: interaction == .pressed ? .onSurface : .primary)
        }
        return Colours(ring: MaterialPaint(interaction == .rest ? .onSurfaceVariant : .onSurface), dot: MaterialPaint(.onSurface),
                       layer: interaction == .pressed ? .primary : .onSurface)
    }
}

/// How arrow keys move through a radio group, and which member takes the one Tab stop.
///
/// The rule is Perch's, from the WAI-ARIA Authoring Practices for a radio group (neither Material source gives one for a Mac): the group
/// is one Tab stop; Tab lands on the selected member, or the first enabled one if none is selected; Down and Right (Up and Left) move to the
/// next (previous) enabled member and select it, wrapping from the last to the first and back; Home and End go to the first and last
/// enabled member; Space selects the focused member. Arrow keys select as they move because that is what a native radio group does.
public enum MaterialRadioLogic {
    /// The indices arrow keys visit, in order: every enabled member.
    public static func order(enabled: [Bool]) -> [Int] { enabled.indices.filter { enabled[$0] } }

    /// The member an arrow (or Home or End) key selects from the current selection (nil for none), skipping disabled ones, wrapping at the
    /// ends. nil when no member is enabled.
    public static func arrow(from selected: Int?, step: MaterialButtonGroupLogic.Step, enabled: [Bool]) -> Int? {
        MaterialButtonGroupLogic.focus(from: selected, step: step, enabled: enabled)
    }

    /// The member that takes the Tab stop: the selected one if it can, otherwise the first enabled one.
    public static func tabStop(selected: Int?, enabled: [Bool]) -> Int? {
        if let selected, enabled.indices.contains(selected), enabled[selected] { return selected }
        return enabled.firstIndex(of: true)
    }
}

// MARK: - Chips

/// The four kinds of chip: assist (an action), filter (a toggle), input (something the person entered, with a remove button) and
/// suggestion (a proposed choice).
public enum MaterialChipKind: CaseIterable, Hashable, Sendable {
    case assist, filter, input, suggestion

    /// Filter and input chips can be selected.
    public var canBeSelected: Bool { self == .filter || self == .input }
}

public enum MaterialChipMetrics {
    public static let height: CGFloat = 32
    public static let iconSize: CGFloat = 18
    public static let outlineWidth: CGFloat = 1
    public static let corner: MaterialCorner = .small
    /// Perch's own, from Compose's chip padding: 16 each side of a label, 8 each side beside an icon, 8 between an icon and the label.
    public static let sideSpace: CGFloat = 16
    public static let sideSpaceWithIcon: CGFloat = 8
    public static let iconLabelSpace: CGFloat = 8
    public static let labelRole: MaterialTypeRole = .labelLarge
    /// A chip is drawn 32 tall and hit at least 40 tall (see MaterialButton.swift).
    public static var hitHeight: CGFloat { max(height, MaterialButtonMetrics.minimumHitTarget) }
    /// The elevation of an elevated chip in points (Material level 1).
    public static let elevatedElevation: CGFloat = 1

    public struct Colours: Equatable, Sendable {
        public let container: MaterialPaint?
        public let outline: MaterialPaint?
        public let label: MaterialPaint
        public let leadingIcon: MaterialPaint
        public let trailingIcon: MaterialPaint
        /// The state layer's colour over the container, at `MaterialInteraction.layerOpacity`.
        public let layer: MaterialRole
    }

    public static func colours(kind: MaterialChipKind, selected: Bool, elevated: Bool = false, disabled: Bool = false,
                               increasedContrast: Bool = false) -> Colours {
        let selected = selected && kind.canBeSelected
        let edge: MaterialRole = increasedContrast ? .outline : .outlineVariant
        if disabled {
            let dim = MaterialPaint(.onSurface, MaterialPaint.disabledContent)
            let container: MaterialPaint? = selected ? MaterialPaint(.onSurface, MaterialPaint.disabledContainer)
                                                     : (elevated ? MaterialPaint(.onSurface, MaterialPaint.disabledContainer) : nil)
            let outline: MaterialPaint? = (selected || elevated) ? nil : MaterialPaint(.onSurface, MaterialPaint.disabledContainer)
            return Colours(container: container, outline: outline, label: dim, leadingIcon: dim, trailingIcon: dim, layer: .onSurface)
        }
        if selected {
            // A selected filter or input chip: the secondary container, no outline. An input chip's leading icon is primary, except with
            // Increase Contrast, where primary and the secondary container come within about 1.5 : 1 of each other (Perch's call).
            let icon: MaterialRole = kind == .input && !increasedContrast ? .primary : .onSecondaryContainer
            return Colours(container: MaterialPaint(.secondaryContainer), outline: nil, label: MaterialPaint(.onSecondaryContainer),
                           leadingIcon: MaterialPaint(icon), trailingIcon: MaterialPaint(.onSecondaryContainer), layer: .onSecondaryContainer)
        }
        let label: MaterialRole = kind == .assist ? .onSurface : .onSurfaceVariant
        let leading: MaterialRole = kind == .input ? .onSurfaceVariant : .primary
        return Colours(container: elevated ? MaterialPaint(.surfaceContainerLow) : nil,
                       outline: elevated ? nil : MaterialPaint(edge),
                       label: MaterialPaint(label), leadingIcon: MaterialPaint(leading), trailingIcon: MaterialPaint(.onSurfaceVariant),
                       layer: label)
    }

    /// The elevation of a chip in points: level 1 for an elevated one that is enabled, flat otherwise.
    public static func elevation(elevated: Bool, selected: Bool, disabled: Bool) -> CGFloat {
        elevated && !disabled ? elevatedElevation : 0
    }
}
