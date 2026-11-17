import Foundation

// The Material 3 Expressive motion springs: fast, default and slow, each for spatial motion (position, size, shape)
// and for effects (colour, opacity).
//
// Source (read 2026-11-18): Compose Material3, github.com/androidx/androidx at androidx-main 7720c29 (2026-11-17),
// compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/tokens/ExpressiveMotionTokens.kt
// (generated from the Material token data), which MotionScheme.expressive() in MotionScheme.kt uses for its
// defaultSpatialSpec, fastSpatialSpec, slowSpatialSpec, defaultEffectsSpec, fastEffectsSpec and slowEffectsSpec:
//
//                 stiffness   damping ratio
//   fastSpatial       800        0.6
//   defaultSpatial    380        0.8
//   slowSpatial       200        0.8
//   fastEffects      3800        1.0
//   defaultEffects   1600        1.0
//   slowEffects       800        1.0
//
// Spatial springs are underdamped (they overshoot and settle, which gives the bouncy feel); effects springs are critically
// damped (they never overshoot, so a colour or opacity does not flicker past its target).
//
// Not used here, and easy to confuse with these: the same file set has StandardMotionTokens (the calmer Standard
// scheme: spatial damping 0.9 with stiffness 700, 1400 and 300), and Material Web's
// tokens/versions/latest/sass/_md-sys-motion.scss (main c6e9a66) publishes only those Standard spring values, so
// Material Web is not a source for the Expressive numbers. The Expressive numbers are Compose's, and they differ
// from Standard only in the spatial rows (the effects rows are identical in both schemes).
//
// Stiffness and damping ratio follow Compose's spring(dampingRatio:, stiffness:) with unit mass: the natural angular
// frequency is the square root of the stiffness, and the damping coefficient is 2 * dampingRatio * sqrt(stiffness).
// MaterialTokensTests checks every number.

/// One of the six Expressive motion tokens.
public enum MaterialMotionToken: CaseIterable, Hashable, Sendable {
    case fastSpatial, defaultSpatial, slowSpatial
    case fastEffects, defaultEffects, slowEffects
}

/// A spring with the stiffness and damping ratio Material publishes, for a unit mass.
public struct MaterialSpring: Equatable, Sendable {
    /// The spring stiffness. Larger is faster and snappier.
    public let stiffness: Double
    /// 1 is critically damped (no overshoot); below 1 overshoots and settles.
    public let dampingRatio: Double

    /// The spring for an Expressive motion token.
    public static func spring(_ t: MaterialMotionToken) -> MaterialSpring {
        switch t {
        case .fastSpatial: return MaterialSpring(stiffness: 800, dampingRatio: 0.6)
        case .defaultSpatial: return MaterialSpring(stiffness: 380, dampingRatio: 0.8)
        case .slowSpatial: return MaterialSpring(stiffness: 200, dampingRatio: 0.8)
        case .fastEffects: return MaterialSpring(stiffness: 3800, dampingRatio: 1)
        case .defaultEffects: return MaterialSpring(stiffness: 1600, dampingRatio: 1)
        case .slowEffects: return MaterialSpring(stiffness: 800, dampingRatio: 1)
        }
    }
}
