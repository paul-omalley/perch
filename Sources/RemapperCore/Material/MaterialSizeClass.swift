import CoreGraphics

// Material 3 window size classes for width: compact, medium, expanded, large and extra large.
//
// Source (read 2026-11-18): the Android Jetpack window library, github.com/androidx/androidx at androidx-main 7720c29
// (2026-11-17), window/window-core/src/commonMain/kotlin/androidx/window/core/layout/WindowSizeClass.kt:
//   WIDTH_DP_MEDIUM_LOWER_BOUND = 600, WIDTH_DP_EXPANDED_LOWER_BOUND = 840,
//   WIDTH_DP_LARGE_LOWER_BOUND = 1200, WIDTH_DP_EXTRA_LARGE_LOWER_BOUND = 1600.
// A width belongs to the largest class whose lower bound it has reached (a width of exactly 600 is medium), which is
// how that file's breakpoint selection works. Compact, medium and expanded are also in Compose Material3's
// material3-window-size-class (WindowSizeClass.kt, same commit) with the same 600 and 840 bounds; that older module
// stops at expanded, and window-core adds large and extra large as the later official classes.
// Large and extra large are in that file's BREAKPOINTS_V2, which an Android app opts in to; Perch uses all five, because
// the settings window is freely resizable on a desktop.
// MaterialTokensTests checks the breakpoints at and either side of each bound.

/// The width class of a window, in points (the same numbers as dp).
public enum MaterialSizeClass: CaseIterable, Hashable, Sendable, Comparable {
    case compact, medium, expanded, large, extraLarge

    /// The smallest width, in points, that belongs to this class.
    public var lowerBound: CGFloat {
        switch self {
        case .compact: return 0
        case .medium: return 600
        case .expanded: return 840
        case .large: return 1200
        case .extraLarge: return 1600
        }
    }

    /// The class for a window `w` points wide. A width that is negative or not a number is compact.
    public static func forWidth(_ w: CGFloat) -> MaterialSizeClass {
        allCases.last { w >= $0.lowerBound } ?? .compact
    }

    public static func < (lhs: MaterialSizeClass, rhs: MaterialSizeClass) -> Bool {
        lhs.lowerBound < rhs.lowerBound
    }
}
