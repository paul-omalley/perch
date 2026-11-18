import CoreGraphics

// The Material 3 Expressive top app bar as numbers and rules: the three sizes, how far each collapses, the collapse fraction for a scroll
// offset, how the two titles cross-fade, how the container changes colour and rises, and what Reduce Motion does. The drawing is in
// Sources/TrackballRemapper/Material/MaterialTopAppBar.swift.
//
// Sources (read 2026-11-18):
//   - Material Web design tokens, github.com/material-components/material-web (main c6e9a66), tokens/versions/latest/sass:
//       _md-comp-app-bar.scss          the flexible app bar family: icons 24, 4 leading and trailing space, container surface, container
//                                      on scroll surface-container at elevation level 2, title on-surface, subtitle on-surface-variant,
//                                      leading icon on-surface, trailing icons on-surface-variant;
//       _md-comp-app-bar-small.scss    container 64 tall; title title large, subtitle label medium;
//       _md-comp-app-bar-medium-flexible.scss  container 112 (136 with a subtitle); title headline medium, subtitle label large;
//       _md-comp-app-bar-large-flexible.scss   container 120 (152 with a subtitle); title display small, subtitle title medium;
//       _md-comp-top-app-bar-{small,medium,large}.scss  the earlier tokens (64, 112 and 152 tall; titles title large, headline small and
//                                      headline medium), which the flexible ones replace in Material 3 Expressive.
//   - Compose Material3, github.com/androidx/androidx at androidx-main c623b7e (2026-11-18),
//     compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/AppBar.kt: the collapsed fraction is the scroll
//     offset over the distance between the expanded and collapsed heights (clamped to 0...1); the container colour is
//     lerp(container, scrolledContainer, FastOutLinearInEasing(fraction)); the expanded title's alpha is 1 - fraction; the collapsed title's
//     alpha is TopTitleAlphaEasing(fraction) = cubic-bezier(0.8, 0, 0.8, 0.15); the collapsed title's semantics are hidden below a
//     fraction of 0.5 and the expanded title's from 0.5 up; a small bar changes colour as soon as content scrolls under it (an overlap
//     over 0.01, not a collapse); the title bottom padding is 24 (medium) or 28 (large), the horizontal padding 4 and the title inset
//     16 less that 4. animation-core Easing.kt, same commit: FastOutLinearInEasing = cubic-bezier(0.4, 0, 1, 1).
//
// Perch's own calls (each is recorded in the task report): with Reduce Motion on, the bar does not interpolate (it is expanded or
// collapsed, switching at half way, and the titles swap instead of cross-fading); the elevation shadow is the level 2 height (3) scaled
// by the same fraction as the container colour.
// MaterialContainerTests checks every number and that every text pairing here holds 4.5 : 1 in every scheme.

/// The three top app bar sizes.
public enum MaterialTopAppBarStyle: CaseIterable, Hashable, Sendable {
    case small, medium, large
}

public enum MaterialTopAppBarMetrics {
    /// The height every bar has when collapsed (and a small bar always).
    public static let collapsedHeight: CGFloat = 64
    public static let iconSize: CGFloat = 24
    /// The space at each end, and the title's inset from the leading edge (Compose: 16 less the 4 end space).
    public static let horizontalPadding: CGFloat = 4
    public static let titleInset: CGFloat = 12
    /// Where the icons (40 points, centred in the 64 point top row) end. The big title is clipped above this line, so as the bar collapses it never rides
    /// over the navigation icon, the actions or the small title (the two-row bar of Compose clips its bottom row the same way).
    public static let iconsBottom: CGFloat = (collapsedHeight + 40) / 2
    public static let mediumTitleBottomPadding: CGFloat = 24
    public static let largeTitleBottomPadding: CGFloat = 28
    /// The rise of the container once content scrolls under it: Material's level 2.
    public static let scrolledElevation: CGFloat = 3

    /// The bar's height when it is fully expanded. `step` is the text size: larger text makes the lines taller, so the bar grows to hold them
    /// (Perch's own rule; the official numbers are the heights at the default step, which this returns exactly).
    public static func expandedHeight(style: MaterialTopAppBarStyle, hasSubtitle: Bool, step: PerchTextStep = .standard) -> CGFloat {
        let base: CGFloat
        switch style {
        case .small: return collapsedHeight(style: style, hasSubtitle: hasSubtitle, step: step)
        case .medium: base = hasSubtitle ? 136 : 112
        case .large: base = hasSubtitle ? 152 : 120
        }
        // The official height is the icons' bottom edge, the title and subtitle lines and the space under them, plus a few points of the
        // spec's own. At a larger step every one of those that holds text grows by its line, and the icons' row with the small title.
        let defaultLines = lineHeights(style: style, hasSubtitle: hasSubtitle, step: .standard)
        let lines = lineHeights(style: style, hasSubtitle: hasSubtitle, step: step)
        let spec = base - (iconsBottom + defaultLines + titleBottomPadding(style: style))
        return iconsBottom(collapsed: collapsedHeight(style: style, hasSubtitle: false, step: step)) + lines + titleBottomPadding(style: style) + spec
    }

    /// The height of the collapsed bar, and of a small one: 64 at the default text size, taller when the title (and a small bar's subtitle) need it.
    public static func collapsedHeight(style: MaterialTopAppBarStyle, hasSubtitle: Bool, step: PerchTextStep = .standard) -> CGFloat {
        let title = scaledLine(.titleLarge, step: step)
        let smallSubtitle = style == .small && hasSubtitle
        let content = title + (smallSubtitle ? scaledLine(.labelMedium, step: step) : 0)
        // 64 holds a 28 point title with 36 around it, or a title and a 16 point subtitle with 20 around them.
        return max(collapsedHeight, content + (smallSubtitle ? 20 : 36))
    }

    /// Where the 40 point icons end in a collapsed row `height` tall (they are centred in it): 52 in 64.
    public static func iconsBottom(collapsed height: CGFloat) -> CGFloat { (height + 40) / 2 }

    /// A role's line height at a text size step: the official line height grown by the same ratio as its size.
    static func scaledLine(_ role: MaterialTypeRole, step: PerchTextStep) -> CGFloat {
        let style = MaterialTextStyle.style(role)
        return style.lineHeight * CGFloat(PerchTypeScale.size(base: Double(style.size), step: step) / Double(style.size))
    }

    /// The expanded title's line and the expanded subtitle's, at a step.
    private static func lineHeights(style: MaterialTopAppBarStyle, hasSubtitle: Bool, step: PerchTextStep) -> CGFloat {
        scaledLine(titleRole(style: style, expanded: true), step: step) + (hasSubtitle ? scaledLine(subtitleRole(style: style, expanded: true), step: step) : 0)
    }

    /// How far a bar collapses: the distance between its expanded and collapsed heights (0 for a small bar, which does not collapse).
    public static func collapseRange(style: MaterialTopAppBarStyle, hasSubtitle: Bool, step: PerchTextStep = .standard) -> CGFloat {
        // A small bar never collapses, at any text size: its expanded height (a title, and a subtitle if it has one) is its only height.
        guard style != .small else { return 0 }
        return max(0, expandedHeight(style: style, hasSubtitle: hasSubtitle, step: step) - collapsedHeight(style: style, hasSubtitle: false, step: step))
    }

    /// The type role of the title: the collapsed one is title large; the expanded one is headline medium (medium) or display small (large).
    public static func titleRole(style: MaterialTopAppBarStyle, expanded: Bool) -> MaterialTypeRole {
        guard expanded else { return .titleLarge }
        switch style {
        case .small: return .titleLarge
        case .medium: return .headlineMedium
        case .large: return .displaySmall
        }
    }

    /// The type role of the subtitle: label medium on a small or collapsed bar, label large (medium) or title medium (large) expanded.
    public static func subtitleRole(style: MaterialTopAppBarStyle, expanded: Bool) -> MaterialTypeRole {
        guard expanded else { return .labelMedium }
        switch style {
        case .small: return .labelMedium
        case .medium: return .labelLarge
        case .large: return .titleMedium
        }
    }

    public static func titleBottomPadding(style: MaterialTopAppBarStyle) -> CGFloat {
        style == .large ? largeTitleBottomPadding : mediumTitleBottomPadding
    }

    public static let containerRole: MaterialRole = .surface
    public static let scrolledContainerRole: MaterialRole = .surfaceContainer
    public static let titleRole: MaterialRole = .onSurface
    public static let subtitleRole: MaterialRole = .onSurfaceVariant
    public static let leadingIconRole: MaterialRole = .onSurface
    public static let trailingIconRole: MaterialRole = .onSurfaceVariant
}

/// What a bar looks like for a scroll offset.
public enum MaterialTopAppBarLogic {
    /// How collapsed the bar is for content scrolled `scrollOffset` points (0 at rest, growing as the content moves up), from 0 (fully
    /// expanded) to 1 (fully collapsed). A negative offset (the rubber band) is 0; a small bar has no range, so it is 0 until the content moves and
    /// 1 after (which is what changes its container colour). Not a number is 0.
    public static func collapsedFraction(scrollOffset: CGFloat, style: MaterialTopAppBarStyle, hasSubtitle: Bool, step: PerchTextStep = .standard) -> Double {
        guard scrollOffset.isFinite, scrollOffset > 0 else { return 0 }
        let range = MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: hasSubtitle, step: step)
        guard range > 0 else { return 1 }
        return min(1, Double(scrollOffset / range))
    }

    /// The fraction the bar is drawn at. With Reduce Motion on nothing interpolates: it is 0 or 1, switching at half way.
    public static func displayedFraction(_ fraction: Double, reduceMotion: Bool) -> Double {
        guard reduceMotion else { return fraction }
        return fraction >= 0.5 ? 1 : 0
    }

    /// The bar's height at a displayed fraction.
    public static func height(style: MaterialTopAppBarStyle, hasSubtitle: Bool, fraction: Double, step: PerchTextStep = .standard) -> CGFloat {
        let expanded = MaterialTopAppBarMetrics.expandedHeight(style: style, hasSubtitle: hasSubtitle, step: step)
        let range = MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: hasSubtitle, step: step)
        return expanded - range * CGFloat(min(1, max(0, fraction)))
    }

    /// How far the container has moved from `surface` toward `surface-container`: FastOutLinearIn of the fraction.
    public static func containerMix(fraction: Double) -> Double {
        MaterialCurves.cubicBezier(0.4, 0, 1, 1, at: min(1, max(0, fraction)))
    }

    /// The expanded title's opacity: 1 less the fraction.
    public static func expandedTitleOpacity(fraction: Double) -> Double { 1 - min(1, max(0, fraction)) }

    /// The collapsed title's opacity: cubic-bezier(0.8, 0, 0.8, 0.15) of the fraction (it stays hidden until the bar is nearly collapsed).
    public static func collapsedTitleOpacity(fraction: Double) -> Double {
        MaterialCurves.cubicBezier(0.8, 0, 0.8, 0.15, at: min(1, max(0, fraction)))
    }

    /// Which title is in the accessibility tree: the collapsed one from half way, the expanded one before (so a heading is not read twice).
    public static func collapsedTitleIsAccessible(fraction: Double) -> Bool { fraction >= 0.5 }

    /// The container colour: `surface` mixed toward `surface-container` by `containerMix`.
    public static func containerColour(in scheme: MaterialScheme, fraction: Double) -> DesignColour {
        mix(scheme[MaterialTopAppBarMetrics.containerRole], scheme[MaterialTopAppBarMetrics.scrolledContainerRole], containerMix(fraction: fraction))
    }

    /// The container's elevation in points.
    public static func elevation(fraction: Double) -> CGFloat {
        MaterialTopAppBarMetrics.scrolledElevation * CGFloat(containerMix(fraction: fraction))
    }

    /// A colour a fraction `t` of the way from `a` to `b`, channel by channel.
    static func mix(_ a: DesignColour, _ b: DesignColour, _ t: Double) -> DesignColour {
        DesignColour(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t, a: a.a + (b.a - a.a) * t)
    }
}
