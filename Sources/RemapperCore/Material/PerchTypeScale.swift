import Foundation

// How Perch's text grows and shrinks with the text size the window is asked to show (SwiftUI's `dynamicTypeSize`). NOTE: macOS never sets that
// for an app, so today the scale only runs where a size is forced (the gallery, the pictures, the accessibility check); in the real app it is
// always the default step. It is here so that a text size setting, when there is one, reaches every page through the one font path.
// The Material type scale
// (MaterialType.swift) gives every role one size; this scales that size by a step on a bounded table, so all of Perch's text, which is drawn
// through the one `perchFont` path, follows the setting together.
//
// Where the numbers come from: the multipliers are Apple's body text sizes for each Dynamic Type step (17 points at Large, the default) divided
// by 17: xSmall 14, Small 15, Medium 16, Large 17, xLarge 19, xxLarge 21, xxxLarge 23, then the accessibility sizes 28, 33, 40, 47 and 53
// (Human Interface Guidelines, Typography, "Dynamic Type sizes"). Two choices of Perch's own, both written where they are used below:
//   - the cap: no step is used above `PerchTextStep.largestLaidOut` (see its note on how it was chosen), and
//   - the damping: the bigger the text already is, the less it grows, as Apple's own table does (its large title grows far less than its
//     body), so headline roles do not outgrow the window.
// Nothing here is ever below `floor` (12 points), the smallest text Perch draws.

/// A step on the Dynamic Type scale, smallest to largest. The names are SwiftUI's `DynamicTypeSize` cases.
public enum PerchTextStep: Int, CaseIterable, Comparable, Sendable {
    case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
    case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

    /// The step a window shows by default: `large`, where every multiplier is 1.
    public static let standard: PerchTextStep = .large

    /// The largest step Perch lays out. Larger requests are held to it. Perch's own choice, made by drawing the gallery
    /// (`--material-snapshot-gallery`) and the real pages (`--material-snapshot`) at forced larger steps in the narrowest window (640 points wide):
    /// in those pictures at accessibility1 (text 1.65 times the default) every page drawn was laid out whole, and the components grow to hold their text. At
    /// accessibility2 and 3 the pages' own pickers (the menu bar pictures, the colour swatches, Home's tile titles) break words or cut labels,
    /// and those pages are the later migration tasks'. Raise it when they have been moved. See docs/material.md.
    public static let largestLaidOut: PerchTextStep = .accessibility1

    public static func < (a: PerchTextStep, b: PerchTextStep) -> Bool { a.rawValue < b.rawValue }

    /// The step actually used for a requested one: held to `largestLaidOut`.
    public var used: PerchTextStep { Swift.min(self, Self.largestLaidOut) }

    /// The name SwiftUI gives this size, for the snapshot file names and the docs.
    public var name: String {
        switch self {
        case .xSmall: return "xSmall"
        case .small: return "small"
        case .medium: return "medium"
        case .large: return "large"
        case .xLarge: return "xLarge"
        case .xxLarge: return "xxLarge"
        case .xxxLarge: return "xxxLarge"
        case .accessibility1: return "accessibility1"
        case .accessibility2: return "accessibility2"
        case .accessibility3: return "accessibility3"
        case .accessibility4: return "accessibility4"
        case .accessibility5: return "accessibility5"
        }
    }
}

public enum PerchTypeScale {
    /// The smallest size of any text Perch draws, in points.
    public static let floor: Double = 12

    /// The body text size at each step, in points (Apple's table). Large is 17.
    private static let bodyPoints: [PerchTextStep: Double] = [
        .xSmall: 14, .small: 15, .medium: 16, .large: 17, .xLarge: 19, .xxLarge: 21, .xxxLarge: 23,
        .accessibility1: 28, .accessibility2: 33, .accessibility3: 40, .accessibility4: 47, .accessibility5: 53,
    ]

    /// How much a step multiplies text of ordinary size: its body size over the body size at the default step. Steps above
    /// `PerchTextStep.largestLaidOut` give the multiplier of the largest laid out one.
    public static func multiplier(for step: PerchTextStep) -> Double {
        tableMultiplier(for: step.used)
    }

    /// The table itself, with no cap: Apple's body size at the step over 17. For the tests and the docs; the app uses `multiplier(for:)`.
    public static func tableMultiplier(for step: PerchTextStep) -> Double {
        (bodyPoints[step] ?? 17) / 17
    }

    /// Text at or below this size grows by the whole multiplier; larger text grows by a share of it that falls in proportion (16 over its size).
    public static let dampingStart: Double = 16

    /// The size to draw text of `base` points at, at a step: the base scaled, with larger text growing less, and never below `floor`.
    /// At the standard step this is `base` itself (or `floor` for a base below it, which the type scale does not have).
    public static func size(base: Double, step: PerchTextStep) -> Double {
        let extra = multiplier(for: step) - 1
        let share = Swift.min(1, dampingStart / Swift.max(base, 1))
        return Swift.max(floor, base * (1 + extra * share))
    }
}
