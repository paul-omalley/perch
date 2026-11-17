import CoreGraphics

// The Material 3 type scale, with the Expressive emphasised weights: display, headline, title, body and label, each in
// large, medium and small.
//
// Sources (read 2026-11-18):
//   - Material Web design tokens, github.com/material-components/material-web (main c6e9a66, 2026-11-17),
//     tokens/versions/latest/sass/_md-sys-typescale.scss (the regular scale) and _md-sys-typescale-emphasized.scss (the
//     emphasised scale). Both are design system "Google Material 3" 34.0.21, last changed in commit 763a973 (2026-04-06).
//     Sizes, line heights and tracking are in rem there (1 rem = 16); the points below are those numbers times 16.
//     The emphasised file has the same sizes, line heights and tracking as the regular one and changes only the weight,
//     so emphasis here changes only the weight.
//   - Cross-check: Compose Material3, github.com/androidx/androidx at androidx-main 7720c29 (2026-11-17),
//     compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/tokens/TypeScaleTokens.kt. Its
//     sizes, line heights and weights (regular and emphasised) all agree with Material Web.
//
//   Where the official sources differ (tracking only; Material Web is used, being the published token export):
//     role            Material Web   Compose
//     displayLarge       -0.25         -0.2
//     bodyMedium          0.25          0.2
//     titleMedium         0.15          0.2
//   Compose also gives its emphasised body, title medium and title small tracking values that differ from its regular
//   ones (for example bodyLarge 0.15 against 0.5); that block is marked "TODO update with the generated tokens once
//   available" in the Compose source, so it is provisional and is not used.
//
//                    size  line  tracking  weight  emphasised
//   displayLarge      57    64    -0.25     400      500
//   displayMedium     45    52     0        400      500
//   displaySmall      36    44     0        400      500
//   headlineLarge     32    40     0        400      500
//   headlineMedium    28    36     0        400      500
//   headlineSmall     24    32     0        400      500
//   titleLarge        22    28     0        400      500
//   titleMedium       16    24     0.15     500      700
//   titleSmall        14    20     0.1      500      700
//   bodyLarge         16    24     0.5      400      500
//   bodyMedium        14    20     0.25     400      500
//   bodySmall         12    16     0.4      400      500
//   labelLarge        14    20     0.1      500      700
//   labelMedium       12    16     0.5      500      700
//   labelSmall        11    16     0.5      500      700
//
// The one official size under 12 points is labelSmall (11). Perch never sets text under 12, so style(_:) raises any
// size below its minimumSize (default 12) up to it, and never lowers one. Line height, tracking and weight stay official.
// MaterialTokensTests checks every number above.
//
// The typeface (Roboto in the official tokens, Roboto Flex or the system font in Perch) is chosen elsewhere; these are
// the metrics only. Weights are numeric (400 regular, 500 medium, 700 bold) so this file stays free of any UI framework.

/// A role in the Material 3 type scale.
public enum MaterialTypeRole: CaseIterable, Hashable, Sendable {
    case displayLarge, displayMedium, displaySmall
    case headlineLarge, headlineMedium, headlineSmall
    case titleLarge, titleMedium, titleSmall
    case bodyLarge, bodyMedium, bodySmall
    case labelLarge, labelMedium, labelSmall
}

/// The metrics of one role in the type scale.
public struct MaterialTextStyle: Equatable, Sendable {
    /// Font size in points.
    public let size: CGFloat
    /// Line height in points.
    public let lineHeight: CGFloat
    /// Letter spacing in points.
    public let tracking: CGFloat
    /// The weight in effect for this style: the role's regular weight, or its emphasised weight if emphasised was asked for.
    public let weight: Int
    /// The role's emphasised weight, whichever of the two `weight` is.
    public let emphasisedWeight: Int

    /// The style for a role. Sizes below `minimumSize` are raised to it, never lowered.
    public static func style(_ role: MaterialTypeRole, emphasised: Bool = false, minimumSize: CGFloat = 12) -> MaterialTextStyle {
        let row = scale(role)
        return MaterialTextStyle(
            size: max(row.size, minimumSize),
            lineHeight: row.lineHeight,
            tracking: row.tracking,
            weight: emphasised ? row.emphasisedWeight : row.weight,
            emphasisedWeight: row.emphasisedWeight)
    }

    private struct Row {
        let size: CGFloat, lineHeight: CGFloat, tracking: CGFloat, weight: Int, emphasisedWeight: Int
    }

    private static func scale(_ role: MaterialTypeRole) -> Row {
        switch role {
        case .displayLarge: return Row(size: 57, lineHeight: 64, tracking: -0.25, weight: 400, emphasisedWeight: 500)
        case .displayMedium: return Row(size: 45, lineHeight: 52, tracking: 0, weight: 400, emphasisedWeight: 500)
        case .displaySmall: return Row(size: 36, lineHeight: 44, tracking: 0, weight: 400, emphasisedWeight: 500)
        case .headlineLarge: return Row(size: 32, lineHeight: 40, tracking: 0, weight: 400, emphasisedWeight: 500)
        case .headlineMedium: return Row(size: 28, lineHeight: 36, tracking: 0, weight: 400, emphasisedWeight: 500)
        case .headlineSmall: return Row(size: 24, lineHeight: 32, tracking: 0, weight: 400, emphasisedWeight: 500)
        case .titleLarge: return Row(size: 22, lineHeight: 28, tracking: 0, weight: 400, emphasisedWeight: 500)
        case .titleMedium: return Row(size: 16, lineHeight: 24, tracking: 0.15, weight: 500, emphasisedWeight: 700)
        case .titleSmall: return Row(size: 14, lineHeight: 20, tracking: 0.1, weight: 500, emphasisedWeight: 700)
        case .bodyLarge: return Row(size: 16, lineHeight: 24, tracking: 0.5, weight: 400, emphasisedWeight: 500)
        case .bodyMedium: return Row(size: 14, lineHeight: 20, tracking: 0.25, weight: 400, emphasisedWeight: 500)
        case .bodySmall: return Row(size: 12, lineHeight: 16, tracking: 0.4, weight: 400, emphasisedWeight: 500)
        case .labelLarge: return Row(size: 14, lineHeight: 20, tracking: 0.1, weight: 500, emphasisedWeight: 700)
        case .labelMedium: return Row(size: 12, lineHeight: 16, tracking: 0.5, weight: 500, emphasisedWeight: 700)
        case .labelSmall: return Row(size: 11, lineHeight: 16, tracking: 0.5, weight: 500, emphasisedWeight: 700)
        }
    }
}
