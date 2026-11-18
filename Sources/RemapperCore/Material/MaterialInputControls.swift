import CoreGraphics
import Foundation

// The Material 3 Expressive slider, text field, stepper and list as numbers and rules. The drawing is in
// Sources/TrackballRemapper/Material/ (MaterialSlider, MaterialTextField, MaterialStepper, MaterialListItem).
//
// Sources (read 2026-11-18):
//   - Material Web design tokens, github.com/material-components/material-web (main c6e9a66), tokens/versions/latest/sass:
//     _md-comp-slider.scss and _md-comp-slider-{xsmall,small,medium,large,xlarge}.scss (track heights 16, 24, 40, 56, 96; handle heights
//     44, 44, 44, 68, 108; handle width 4, 2 pressed and focused; the outer track corner 8, 8, 12, 16, 28; the inner corner 2; the stop
//     indicator 4; disabled opacities 0.38, 0.38 and 0.12; the value label's colours and type), _md-comp-filled-text-field.scss and
//     _md-comp-outlined-text-field.scss (height 56, indicator 1 and 2 (filled) or 1 and 3 (outlined) thick, the colours of every state
//     including error, label 16 shrinking to 12, supporting text 12, icon 24, the disabled opacities), _md-comp-list.scss (item heights
//     56, 72, 88; leading and trailing space 16; between space 12; top and bottom space 10; icon 24; segmented gap 2; the expressive
//     corners extra small and large; every colour by state).
//   - The stepper is not a Material component. It is Perch's own, built from two icon buttons (Material icon button tokens, see
//     MaterialButton.swift), to replace the system stepper.
//
// Rules that are Perch's own, because neither source gives one for a Mac keyboard (recorded in the task report):
//   - Slider keys: Left and Down step down, Right and Up step up, by the step (or 1 percent of the range when the slider has no step);
//     Page Down and Page Up move ten steps; Home and End go to the ends. The system slider does the same.
//   - A slider's value always snaps to its step, counted from the lower bound, and never leaves its range.
//   - The error text colour is `MaterialButtonRoles.destructiveLabel` (see MaterialSelectionControls.swift).
// MaterialInputTests checks every number and that every text pairing holds 4.5 : 1 in every scheme.

// MARK: - Slider

/// The five sizes of a slider: the thickness of its track.
public enum MaterialSliderSize: CaseIterable, Hashable, Sendable {
    case extraSmall, small, medium, large, extraLarge
}

public enum MaterialSliderMetrics {
    /// The track's height in points: 16, 24, 40, 56, 96.
    public static func trackHeight(for size: MaterialSliderSize) -> CGFloat {
        switch size {
        case .extraSmall: return 16
        case .small: return 24
        case .medium: return 40
        case .large: return 56
        case .extraLarge: return 96
        }
    }

    /// The handle's height in points: 44, 44, 44, 68, 108.
    public static func handleHeight(for size: MaterialSliderSize) -> CGFloat {
        switch size {
        case .extraSmall, .small, .medium: return 44
        case .large: return 68
        case .extraLarge: return 108
        }
    }

    /// The corner at the outer end of the track in points: 8, 8, 12, 16, 28 (a pill for the thinnest).
    public static func outerCornerRadius(for size: MaterialSliderSize) -> CGFloat {
        switch size {
        case .extraSmall, .small: return 8
        case .medium: return 12
        case .large: return 16
        case .extraLarge: return 28
        }
    }

    /// The corner where the track meets the handle's gap.
    public static let innerCornerRadius: CGFloat = 2
    /// The handle's width: 4, and 2 while it is pressed or has keyboard focus.
    public static func handleWidth(interaction: MaterialInteraction) -> CGFloat { interaction == .pressed || interaction == .focused ? 2 : 4 }
    /// The empty space each side of the handle, between it and the track.
    public static let handleGap: CGFloat = 6
    public static let stopIndicatorSize: CGFloat = 4
    public static let stopIndicatorInset: CGFloat = 4
    public static let tickSize: CGFloat = 2
    /// The state layer behind the handle.
    public static let stateLayerSize: CGFloat = 40
    /// The value label's height and its space above the handle.
    public static let valueLabelHeight: CGFloat = 28
    public static let valueLabelBottomSpace: CGFloat = 12
    /// Past this many steps a slider draws no tick marks (Perch's call: more than this would be a smudge).
    public static let maximumTickMarks = 25

    /// The slider's hit height: the handle's, which is at least 40 (the track alone, 16, would be too thin to hit).
    public static func hitHeight(for size: MaterialSliderSize) -> CGFloat {
        max(handleHeight(for: size), MaterialButtonMetrics.minimumHitTarget)
    }

    public struct Colours: Equatable, Sendable {
        public let activeTrack: MaterialPaint
        public let inactiveTrack: MaterialPaint
        public let handle: MaterialPaint
        /// The stop indicator at the end of the inactive track.
        public let stopIndicator: MaterialPaint
        /// A tick mark inside the active and the inactive part.
        public let activeTick: MaterialPaint
        public let inactiveTick: MaterialPaint
        public let valueLabelContainer: MaterialRole
        public let valueLabelText: MaterialRole
    }

    public static func colours(disabled: Bool) -> Colours {
        if disabled {
            return Colours(activeTrack: MaterialPaint(.onSurface, MaterialPaint.disabledContent),
                           inactiveTrack: MaterialPaint(.onSurface, MaterialPaint.disabledContainer),
                           handle: MaterialPaint(.onSurface, MaterialPaint.disabledContent),
                           stopIndicator: MaterialPaint(.onSurface, MaterialPaint.disabledContent),
                           activeTick: MaterialPaint(.inverseOnSurface), inactiveTick: MaterialPaint(.onSurface, MaterialPaint.disabledContent),
                           valueLabelContainer: .inverseSurface, valueLabelText: .inverseOnSurface)
        }
        return Colours(activeTrack: MaterialPaint(.primary), inactiveTrack: MaterialPaint(.secondaryContainer), handle: MaterialPaint(.primary),
                       stopIndicator: MaterialPaint(.onSecondaryContainer), activeTick: MaterialPaint(.onPrimary),
                       inactiveTick: MaterialPaint(.onSecondaryContainer), valueLabelContainer: .inverseSurface, valueLabelText: .inverseOnSurface)
    }
}

/// A slider's value arithmetic and keyboard rules.
public enum MaterialSliderLogic {
    /// `value` clamped to `range` and snapped to the nearest multiple of `step` counted from the lower bound. A step that is nil, zero,
    /// negative or not a number means no snapping; a value that is not a number becomes the lower bound. The last step that does not
    /// reach the upper bound is allowed, and so is the upper bound itself (a range of 0 to 10 with step 3 allows 0, 3, 6, 9 and 10).
    public static func snapped(_ value: Double, in range: ClosedRange<Double>, step: Double?) -> Double {
        guard value.isFinite else { return range.lowerBound }
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        guard let step, step.isFinite, step > 0 else { return clamped }
        let n = ((clamped - range.lowerBound) / step).rounded()
        let snapped = min(range.lowerBound + n * step, range.upperBound)
        // The upper bound is reachable when the last step falls short of it and the value is nearer it than that last step.
        if clamped > snapped, range.upperBound - clamped < clamped - snapped { return range.upperBound }
        return tidy(snapped)
    }

    /// Removes the noise that repeated adding of a step like 0.1 leaves (0.30000000000000004), to ten decimal places.
    static func tidy(_ v: Double) -> Double { (v * 1e10).rounded() / 1e10 }

    /// Where `value` sits in `range`, 0 at the lower bound and 1 at the upper. A range with no width is 0.
    public static func fraction(of value: Double, in range: ClosedRange<Double>) -> Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0, value.isFinite else { return 0 }
        return min(max((value - range.lowerBound) / span, 0), 1)
    }

    /// The value at a fraction of the range (clamped to 0 to 1), snapped to the step.
    public static func value(atFraction fraction: Double, in range: ClosedRange<Double>, step: Double?) -> Double {
        let f = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        return snapped(range.lowerBound + f * (range.upperBound - range.lowerBound), in: range, step: step)
    }

    /// The size of one keyboard step: the step, or 1 percent of the range when there is none.
    public static func keyboardStep(in range: ClosedRange<Double>, step: Double?) -> Double {
        if let step, step.isFinite, step > 0 { return step }
        return (range.upperBound - range.lowerBound) / 100
    }

    public enum Move: Hashable, Sendable {
        case decrease, increase, largeDecrease, largeIncrease, minimum, maximum
    }

    /// The value after a keyboard move. A large move is ten steps. With a step, a move goes to the next value on the grid (the lower
    /// bound plus a whole number of steps, or the upper bound) in that direction, so it always moves unless it is at the end; with no
    /// step it moves by 1 percent of the range.
    public static func moved(_ value: Double, by move: Move, in range: ClosedRange<Double>, step: Double?) -> Double {
        let current = snapped(value, in: range, step: step)
        switch move {
        case .minimum: return range.lowerBound
        case .maximum: return range.upperBound
        case .decrease: return neighbour(of: current, up: false, in: range, step: step)
        case .increase: return neighbour(of: current, up: true, in: range, step: step)
        case .largeDecrease, .largeIncrease:
            var v = current
            for _ in 0..<10 { v = neighbour(of: v, up: move == .largeIncrease, in: range, step: step) }
            return v
        }
    }

    /// The next value above or below `value` on the slider's grid: the lower bound plus a whole number of steps, and the upper bound
    /// even when the last step falls short of it. Stays put at the end. With no step, one keyboard step (1 percent of the range) away.
    public static func neighbour(of value: Double, up: Bool, in range: ClosedRange<Double>, step: Double?) -> Double {
        guard let step, step.isFinite, step > 0 else {
            let unit = keyboardStep(in: range, step: nil)
            return tidy(min(max(value + (up ? unit : -unit), range.lowerBound), range.upperBound))
        }
        let lo = range.lowerBound, hi = range.upperBound
        let position = (min(max(value, lo), hi) - lo) / step
        let eps = 1e-9
        if up {
            if value >= hi { return hi }
            let n = (position + eps).rounded(.down) + 1
            return tidy(min(lo + n * step, hi))
        }
        if value <= lo { return lo }
        let n = (position - eps).rounded(.up) - 1
        return tidy(max(lo + n * step, lo))
    }

    /// The number of intervals between tick marks (so one more tick than that), or nil when the slider has no step or has more
    /// intervals than `MaterialSliderMetrics.maximumTickMarks`.
    public static func tickIntervals(in range: ClosedRange<Double>, step: Double?) -> Int? {
        guard let step, step.isFinite, step > 0 else { return nil }
        let n = Int(((range.upperBound - range.lowerBound) / step).rounded(.up))
        return n >= 1 && n <= MaterialSliderMetrics.maximumTickMarks ? n : nil
    }

    /// Where the handle and the two track parts are along a slider `width` wide, for a value at `fraction`. The handle stays inside the
    /// slider, so its centre runs from half its width to the width less half. The active track ends one gap before the handle, the
    /// inactive one starts one gap after it; either is empty (width 0) when the handle is too near that end to leave room.
    public struct Layout: Equatable, Sendable {
        public let handleCentre: CGFloat
        public let activeWidth: CGFloat
        public let inactiveStart: CGFloat
        public let inactiveWidth: CGFloat
    }

    public static func layout(width: CGFloat, fraction: Double, handleWidth: CGFloat, gap: CGFloat = MaterialSliderMetrics.handleGap) -> Layout {
        let w = max(width, 0)
        let f = CGFloat(fraction.isFinite ? min(max(fraction, 0), 1) : 0)
        let centre = handleWidth / 2 + f * max(w - handleWidth, 0)
        let active = max(centre - handleWidth / 2 - gap, 0)
        let start = min(centre + handleWidth / 2 + gap, w)
        return Layout(handleCentre: centre, activeWidth: active, inactiveStart: start, inactiveWidth: max(w - start, 0))
    }

    /// The fraction a pointer at `x` along a slider `width` wide means: the inverse of the handle centre above.
    public static func fraction(atX x: CGFloat, width: CGFloat, handleWidth: CGFloat) -> Double {
        let usable = width - handleWidth
        guard usable > 0, x.isFinite else { return 0 }
        return Double(min(max((x - handleWidth / 2) / usable, 0), 1))
    }
}

// MARK: - Stepper

/// The arithmetic of a stepper (a pair of buttons, plus and minus, that move a value by a step within a range).
public enum MaterialStepperLogic {
    /// The value clamped to the range and snapped to the step.
    public static func clamped(_ value: Double, in range: ClosedRange<Double>, step: Double) -> Double {
        MaterialSliderLogic.snapped(value, in: range, step: step)
    }

    /// One step up. Always moves up unless it is already at the top.
    public static func incremented(_ value: Double, in range: ClosedRange<Double>, step: Double) -> Double {
        MaterialSliderLogic.neighbour(of: clamped(value, in: range, step: step), up: true, in: range, step: step)
    }

    /// One step down. Always moves down unless it is already at the bottom.
    public static func decremented(_ value: Double, in range: ClosedRange<Double>, step: Double) -> Double {
        MaterialSliderLogic.neighbour(of: clamped(value, in: range, step: step), up: false, in: range, step: step)
    }

    public static func canIncrement(_ value: Double, in range: ClosedRange<Double>, step: Double) -> Bool {
        incremented(value, in: range, step: step) > clamped(value, in: range, step: step)
    }

    public static func canDecrement(_ value: Double, in range: ClosedRange<Double>, step: Double) -> Bool {
        decremented(value, in: range, step: step) < clamped(value, in: range, step: step)
    }
}

// MARK: - Text field

public enum MaterialTextFieldStyle: CaseIterable, Hashable, Sendable {
    case filled, outlined
}

/// What a text field shows and what colours it draws with, given what is happening to it.
public enum MaterialTextFieldLogic {
    /// The state a field is drawn in. Precedence, strongest first: disabled (nothing else shows), error (its colours replace the plain
    /// ones, and keep their focus and hover forms), focused, hovered, rest.
    public struct Visual: Equatable, Sendable {
        public let isDisabled: Bool
        public let isError: Bool
        /// `.rest`, `.hovered` or `.focused`: a text field has no pressed look.
        public let interaction: MaterialInteraction
    }

    /// An error message counts as an error only when it has something in it other than white space.
    public static func hasError(_ error: String?) -> Bool {
        guard let error else { return false }
        return !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func visual(isEnabled: Bool, error: String?, isFocused: Bool, isHovered: Bool) -> Visual {
        guard isEnabled else { return Visual(isDisabled: true, isError: false, interaction: .rest) }
        return Visual(isDisabled: false, isError: hasError(error), interaction: isFocused ? .focused : (isHovered ? .hovered : .rest))
    }

    /// The line under the field: the error message replaces the supporting text while there is an error; a disabled field shows its
    /// supporting text only (an error on a field nobody can edit is not shown). nil when there is nothing to say.
    public static func supportingLine(supporting: String?, error: String?, isEnabled: Bool) -> (text: String, isError: Bool)? {
        if isEnabled, hasError(error), let error { return (error, true) }
        if let supporting, !supporting.isEmpty { return (supporting, false) }
        return nil
    }

    /// The label sits inside the field, large, until the field has focus or something in it; then it floats to the top, small.
    public static func labelFloats(isFocused: Bool, text: String) -> Bool { isFocused || !text.isEmpty }

    /// What VoiceOver should hear after the label: the error if there is one, otherwise the supporting text.
    public static func accessibilityHint(supporting: String?, error: String?, isEnabled: Bool) -> String? {
        supportingLine(supporting: supporting, error: error, isEnabled: isEnabled)?.text
    }

    /// Every background error text can sit on: the page surfaces the supporting text is on, a filled field's container, and that container
    /// with the hover wash over it.
    static let errorTextBackgrounds: [(MaterialRole, hover: Bool)] =
        PerchRoles.textSurfaces.map { ($0, false) } + [(.surfaceContainerHighest, false), (.surfaceContainerHighest, true)]

    /// The colour of text that reports an error (the label and the message). Material uses `error`, so that is used wherever it clears 4.5 : 1
    /// on every background above in the given scheme (it does in the dark schemes, so an error there stays visibly red). Where `error` falls
    /// short (some light schemes, with the hover wash over a filled field's container) it is `MaterialButtonRoles.destructiveLabel` instead,
    /// as for the destructive buttons (on-error-container, or `error` with Increase Contrast). With no scheme to measure, the fallback.
    /// Perch's call: Material has no such fallback, see MaterialSelectionControls.swift.
    public static func errorTextRole(in scheme: MaterialScheme? = nil, increasedContrast: Bool) -> MaterialRole {
        guard let scheme else { return MaterialButtonRoles.destructiveLabel(increasedContrast: increasedContrast) }
        let clears = errorTextBackgrounds.allSatisfy { background, hover in
            let base = hover ? MaterialStateLayer.layered(scheme[.onSurface], over: scheme[background], opacity: MaterialStateLayer.hover) : scheme[background]
            return Contrast.ratio(scheme[.error], on: base) >= Contrast.minimumText
        }
        return clears ? .error : MaterialButtonRoles.destructiveLabel(increasedContrast: increasedContrast)
    }

    public struct Colours: Equatable, Sendable {
        /// The filled field's container; nil for the outlined style.
        public let container: MaterialPaint?
        /// A wash over the container while hovered (filled only), on-surface at 8 percent; nil otherwise.
        public let hoverLayer: MaterialPaint?
        /// The underline (filled) or the outline (outlined), and how thick it is.
        public let indicator: MaterialPaint
        public let indicatorWidth: CGFloat
        public let label: MaterialPaint
        public let input: MaterialPaint
        public let placeholder: MaterialPaint
        public let supporting: MaterialPaint
        public let icon: MaterialPaint
        public let caret: MaterialRole
    }

    public static func colours(style: MaterialTextFieldStyle, visual: Visual, increasedContrast: Bool = false, scheme: MaterialScheme? = nil) -> Colours {
        let filled = style == .filled
        let rest: CGFloat = 1
        if visual.isDisabled {
            let text = MaterialPaint(.onSurface, MaterialPaint.disabledContent)
            return Colours(container: filled ? MaterialPaint(.onSurface, 0.04) : nil, hoverLayer: nil,
                           indicator: MaterialPaint(.onSurface, filled ? MaterialPaint.disabledContent : MaterialPaint.disabledContainer),
                           indicatorWidth: rest, label: text, input: text, placeholder: text, supporting: text, icon: text, caret: .primary)
        }
        let focused = visual.interaction == .focused, hovered = visual.interaction == .hovered
        let width: CGFloat = focused ? (filled ? 2 : 3) : 1
        let container: MaterialPaint? = filled ? MaterialPaint(.surfaceContainerHighest) : nil
        let layer: MaterialPaint? = filled && hovered ? MaterialPaint(.onSurface, MaterialStateLayer.hover) : nil
        if visual.isError {
            let text = errorTextRole(in: scheme, increasedContrast: increasedContrast)
            return Colours(container: container, hoverLayer: layer, indicator: MaterialPaint(.error), indicatorWidth: width,
                           label: MaterialPaint(text), input: MaterialPaint(.onSurface), placeholder: MaterialPaint(.onSurfaceVariant),
                           supporting: MaterialPaint(text), icon: MaterialPaint(.error), caret: .error)
        }
        let indicatorRole: MaterialRole = focused ? .primary : (hovered ? .onSurface : (filled ? .onSurfaceVariant : .outline))
        let labelRole: MaterialRole = focused ? .primary : (hovered && !filled ? .onSurface : .onSurfaceVariant)
        return Colours(container: container, hoverLayer: layer, indicator: MaterialPaint(indicatorRole), indicatorWidth: width,
                       label: MaterialPaint(labelRole), input: MaterialPaint(.onSurface), placeholder: MaterialPaint(.onSurfaceVariant),
                       supporting: MaterialPaint(.onSurfaceVariant), icon: MaterialPaint(.onSurfaceVariant), caret: .primary)
    }
}

public enum MaterialTextFieldMetrics {
    /// The container's height in points.
    public static let height: CGFloat = 56
    public static let iconSize: CGFloat = 24
    /// The space before and after the content (Material's 16).
    public static let sideSpace: CGFloat = 16
    /// The space between the container and the supporting text under it (Material's 4).
    public static let supportingTopSpace: CGFloat = 4
    /// The label's two sizes, as type roles: body large resting, body small floated (16 and 12 points).
    public static let restingLabelRole: MaterialTypeRole = .bodyLarge
    public static let floatedLabelRole: MaterialTypeRole = .bodySmall
    public static let inputRole: MaterialTypeRole = .bodyLarge
    public static let supportingRole: MaterialTypeRole = .bodySmall
    /// How much the label shrinks when it floats: 12 over 16.
    public static var floatedLabelScale: CGFloat {
        MaterialTextStyle.style(floatedLabelRole).size / MaterialTextStyle.style(restingLabelRole).size
    }
    /// The outlined style's top corners and the filled style's: extra small (4).
    public static let corner: MaterialCorner = .extraSmall
}

// MARK: - List

/// The surface tier a list's items sit on: Perch's own choice among Material's surface containers, so a list on a card or a sheet stays
/// readable.
public enum MaterialListTier: CaseIterable, Hashable, Sendable {
    case low, standard, high

    public var role: MaterialRole {
        switch self {
        case .low: return .surfaceContainerLow
        case .standard: return .surfaceContainer
        case .high: return .surfaceContainerHigh
        }
    }
}

public enum MaterialListMetrics {
    /// The least height of an item with one, two and three lines of text: 56, 72, 88.
    public static func minimumHeight(lines: Int) -> CGFloat {
        switch lines {
        case ...1: return 56
        case 2: return 72
        default: return 88
        }
    }

    public static let leadingSpace: CGFloat = 16
    public static let trailingSpace: CGFloat = 16
    public static let betweenSpace: CGFloat = 12
    public static let verticalSpace: CGFloat = 10
    public static let iconSize: CGFloat = 24
    public static let avatarSize: CGFloat = 40
    /// The gap between the items of a segmented list.
    public static let segmentedGap: CGFloat = 2

    public static let headlineRole: MaterialTypeRole = .bodyLarge
    public static let supportingRole: MaterialTypeRole = .bodyMedium
    public static let trailingSupportingRole: MaterialTypeRole = .labelSmall
    /// The section title's role: label large (Perch's own; Material has no section title token).
    public static let sectionTitleRole: MaterialTypeRole = .labelLarge

    /// An item's corners: extra small where it touches another item, large at the outer ends of the list (the first item's top, the
    /// last's bottom), and large all round when selected or alone.
    public struct Corners: Equatable, Sendable {
        public let top: MaterialCorner
        public let bottom: MaterialCorner
    }

    public static func corners(index: Int, count: Int, selected: Bool) -> Corners {
        if selected || count <= 1 { return Corners(top: .large, bottom: .large) }
        return Corners(top: index == 0 ? .large : .extraSmall, bottom: index == count - 1 ? .large : .extraSmall)
    }

    public struct Colours: Equatable, Sendable {
        public let container: MaterialPaint
        public let headline: MaterialPaint
        public let supporting: MaterialPaint
        public let leadingIcon: MaterialPaint
        public let trailingIcon: MaterialPaint
        public let trailingText: MaterialPaint
        /// The state layer's colour, at `MaterialInteraction.layerOpacity` (disabled items carry it at 0.10).
        public let layer: MaterialRole
        public let disabledLayerOpacity: Double
    }

    public static func colours(tier: MaterialListTier, selected: Bool, disabled: Bool) -> Colours {
        let container = MaterialPaint(selected ? .secondaryContainer : tier.role)
        if disabled {
            let dim = MaterialPaint(.onSurface, MaterialPaint.disabledContent)
            return Colours(container: container, headline: dim, supporting: dim, leadingIcon: dim, trailingIcon: dim, trailingText: dim,
                           layer: .onSurface, disabledLayerOpacity: 0.10)
        }
        if selected {
            let on = MaterialPaint(.onSecondaryContainer)
            return Colours(container: container, headline: on, supporting: on, leadingIcon: on, trailingIcon: on, trailingText: on,
                           layer: .onSurface, disabledLayerOpacity: 0)
        }
        return Colours(container: container, headline: MaterialPaint(.onSurface), supporting: MaterialPaint(.onSurfaceVariant),
                       leadingIcon: MaterialPaint(.onSurfaceVariant), trailingIcon: MaterialPaint(.onSurfaceVariant),
                       trailingText: MaterialPaint(.onSurfaceVariant), layer: .onSurface, disabledLayerOpacity: 0)
    }
}
