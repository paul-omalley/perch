import CoreGraphics

// The Material 3 Expressive corner scale: none, extra small through extra extra large, and full.
//
// Sources (read 2026-11-18):
//   - Material Web design tokens, md.sys.shape.corner-*: github.com/material-components/material-web,
//     tokens/versions/latest/sass/_md-sys-shape.scss (design system "Google Material 3" 34.0.21, file last changed in
//     commit 763a973, 2026-04-06; repository main was c6e9a66 on 2026-11-17). It lists corner-none 0, extra-small 4,
//     small 8, medium 12, large 16, large-increased 20, extra-large 28, extra-large-increased 32, extra-extra-large 48
//     and full 9999 (px). The older tokens/versions/v0_192/_md-sys-shape.scss (c6e9a66) has the same values without
//     the three Expressive additions (large-increased, extra-large-increased, extra-extra-large).
//   - Compose Material3, github.com/androidx/androidx at androidx-main 7720c29 (2026-11-17),
//     compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/tokens/ShapeTokens.kt: the same ten
//     corners (CornerFull is CircleShape, a corner of half the shape's shorter side) and the same dp values, which
//     confirms the Expressive additions are official: CornerLargeIncreased 20, CornerExtraLargeIncreased 32 and
//     CornerExtraExtraLarge 48.
// Points here are the same numbers as dp and px in those sources. MaterialTokensTests checks every value.

/// A corner radius from the Material 3 Expressive shape scale.
public enum MaterialCorner: CaseIterable, Hashable, Sendable {
    case none, extraSmall, small, medium, large, largeIncreased, extraLarge, extraLargeIncreased, extraExtraLarge, full

    /// The corner radius in points for a shape that is `height` points tall.
    ///
    /// Every corner but `.full` is a fixed radius; `.full` is a pill, half the height. A fixed radius larger than half
    /// the shape's height is not reduced here, because SwiftUI's rounded shapes (and Compose's) clamp it themselves.
    public func radius(forHeight height: CGFloat) -> CGFloat {
        switch self {
        case .none: return 0
        case .extraSmall: return 4
        case .small: return 8
        case .medium: return 12
        case .large: return 16
        case .largeIncreased: return 20
        case .extraLarge: return 28
        case .extraLargeIncreased: return 32
        case .extraExtraLarge: return 48
        case .full: return height / 2
        }
    }
}
