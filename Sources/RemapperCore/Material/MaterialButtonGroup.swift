import CoreGraphics

// Button groups: what selecting a member does, how arrow keys move focus, the spacing and the connected group's corners.
//
// Sources (read 2026-11-18): Material Web design tokens, github.com/material-components/material-web (main c6e9a66, 2026-11-17),
// tokens/versions/latest/sass/_md-comp-button-group-standard-{xsmall..xlarge}.scss (between-space 18, 12, 8, 8, 8 points) and
// _md-comp-button-group-connected-{xsmall..xlarge}.scss (between-space 2; the outer corner is full; the inner corner is small, or
// large for large and large increased for extra large; pressed inner extra small, or medium and large; the selected inner corner is
// 50 percent, a pill). Compose Material3 (androidx-main b638304) ButtonGroupSmallTokens (12) and ConnectedButtonGroupSmallTokens (2) agree.
// The standard group's pressed item grows 15 percent in width (`pressed-item-width-multiplier`); Perch does not do that, see
// MaterialButtonGroup.swift.
//
// Keyboard: the reducer and the focus arithmetic are Perch's, because neither source gives a rule for arrow keys on a Mac.
// They follow the WAI-ARIA Authoring Practices for a toolbar and for a radio group: Left and Right (Up and Down too) move focus to
// the next or previous member, skipping disabled ones, and wrap from the last to the first and back; Home and End go to the first and
// last enabled member; Space or Return activates the focused member. Wrapping is chosen because a group has no "end" the way a list
// does, and wrapping is what both APG patterns do, so a keyboard user can never get stuck at an edge.

/// How a group's members are selected.
public enum MaterialButtonGroupMode: Hashable, Sendable {
    /// No selection: the members are ordinary buttons side by side.
    case none
    /// Exactly one selected (a radio-like group), unless the group allows none.
    case single
    /// Any number selected.
    case multiple
}

/// Whether a group's members are spaced apart or joined.
public enum MaterialButtonGroupVariant: Hashable, Sendable {
    case standard, connected
}

public enum MaterialButtonGroupLogic {
    /// The selection after the member at `index` is activated. A disabled member, or an index out of range, changes nothing.
    /// - `.single` selects the member (a second activation of the selected one keeps it selected unless `allowsEmpty`).
    /// - `.multiple` toggles the member.
    /// - `.none` never selects anything.
    public static func activate(index: Int, selection: Set<Int>, mode: MaterialButtonGroupMode, enabled: [Bool], allowsEmpty: Bool = false) -> Set<Int> {
        guard enabled.indices.contains(index), enabled[index] else { return selection }
        switch mode {
        case .none:
            return selection
        case .single:
            if selection == [index] { return allowsEmpty ? [] : selection }
            return [index]
        case .multiple:
            var next = selection
            if next.contains(index) { next.remove(index) } else { next.insert(index) }
            return next
        }
    }

    /// The selection with anything that no longer fits taken out: indices out of range, and, for `.single`, all but the lowest if
    /// more than one is set (so a bad stored value cannot leave two selected). `.none` has no selection.
    public static func normalised(_ selection: Set<Int>, mode: MaterialButtonGroupMode, count: Int) -> Set<Int> {
        let inRange = selection.filter { $0 >= 0 && $0 < count }
        switch mode {
        case .none: return []
        case .single: return inRange.min().map { [$0] } ?? []
        case .multiple: return inRange
        }
    }

    public enum Step: Hashable, Sendable { case previous, next, first, last }

    /// Where focus goes from `current` for an arrow (or Home or End) key, skipping disabled members, wrapping at the ends. Returns nil
    /// when there is nowhere to go (no enabled members). From no current member (nil), next and first land on the first enabled member
    /// and previous and last on the last.
    public static func focus(from current: Int?, step: Step, enabled: [Bool]) -> Int? {
        let count = enabled.count
        guard count > 0, enabled.contains(true) else { return nil }
        switch step {
        case .first: return enabled.firstIndex(of: true)
        case .last: return enabled.lastIndex(of: true)
        case .next, .previous:
            let delta = step == .next ? 1 : -1
            guard var i = current, enabled.indices.contains(i) else { return step == .next ? enabled.firstIndex(of: true) : enabled.lastIndex(of: true) }
            for _ in 0..<count {
                i = (i + delta + count) % count
                if enabled[i] { return i }
            }
            return current        // only the current one is enabled
        }
    }

    /// The member that takes the tab stop (roving focus): the one that last had focus if it can still take it, otherwise the selected
    /// one, otherwise the first enabled one.
    public static func tabStop(lastFocused: Int?, selection: Set<Int>, enabled: [Bool]) -> Int? {
        if let lastFocused, enabled.indices.contains(lastFocused), enabled[lastFocused] { return lastFocused }
        if let selected = selection.sorted().first(where: { enabled.indices.contains($0) && enabled[$0] }) { return selected }
        return enabled.firstIndex(of: true)
    }

    // MARK: Spacing and shape

    /// The space between the buttons of a standard group, in points: 18 for extra small, 12 for small, 8 for the rest.
    public static func standardSpacing(for size: MaterialButtonSize) -> CGFloat {
        switch size {
        case .extraSmall: return 18
        case .small: return 12
        case .medium, .large, .extraLarge: return 8
        }
    }

    /// The space between the buttons of a connected group, in points: 2.
    public static let connectedSpacing: CGFloat = 2

    /// The inner corner of a connected group's members (the sides that touch a neighbour): small (8), or large (16) for large and
    /// large increased (20) for extra large.
    public static func innerCorner(for size: MaterialButtonSize) -> MaterialCorner {
        switch size {
        case .extraSmall, .small, .medium: return .small
        case .large: return .large
        case .extraLarge: return .largeIncreased
        }
    }

    /// The inner corner while that member is pressed: extra small (4), or medium (12) for large and large (16) for extra large.
    public static func pressedInnerCorner(for size: MaterialButtonSize) -> MaterialCorner {
        switch size {
        case .extraSmall, .small, .medium: return .extraSmall
        case .large: return .medium
        case .extraLarge: return .large
        }
    }

    /// The four corners of one member of a connected group.
    public struct Corners: Equatable, Sendable {
        public let topLeading: MaterialCorner, bottomLeading: MaterialCorner, bottomTrailing: MaterialCorner, topTrailing: MaterialCorner
        public init(leading: MaterialCorner, trailing: MaterialCorner) {
            topLeading = leading; bottomLeading = leading; bottomTrailing = trailing; topTrailing = trailing
        }
    }

    /// The corners of the member at `index` of `count` in a connected group: a pill at the two ends of the group (full on the outer side,
    /// the inner corner on the side that touches a neighbour), a pill all round when selected, and the pressed inner corner on the
    /// touching sides while pressed.
    public static func connectedCorners(index: Int, count: Int, size: MaterialButtonSize, selected: Bool, pressed: Bool, reduceMotion: Bool = false) -> Corners {
        if selected { return Corners(leading: .full, trailing: .full) }
        let inner = pressed && !reduceMotion ? pressedInnerCorner(for: size) : innerCorner(for: size)
        let leading: MaterialCorner = index <= 0 ? .full : inner
        let trailing: MaterialCorner = index >= count - 1 ? .full : inner
        return Corners(leading: leading, trailing: trailing)
    }
}
