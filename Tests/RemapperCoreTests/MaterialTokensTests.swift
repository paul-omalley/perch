import CoreGraphics
import Foundation
import Testing
@testable import RemapperCore

// Checks the Material 3 Expressive shape, type, size class and motion tokens against the official values.
//
// Every expected number below was read on 2026-11-18 from one of these official sources (exact files and commits are
// in the headers of MaterialShape.swift, MaterialType.swift, MaterialSizeClass.swift and MaterialMotion.swift):
//   - Material Web tokens, github.com/material-components/material-web, main at c6e9a66: tokens/versions/latest/sass
//     (_md-sys-shape, _md-sys-typescale, _md-sys-typescale-emphasized) and tokens/versions/v0_192.
//   - Compose Material3 and Window, github.com/androidx/androidx, androidx-main at 7720c29: ShapeTokens.kt,
//     TypeScaleTokens.kt, ExpressiveMotionTokens.kt and window-core WindowSizeClass.kt.

// MARK: - Shape

/// The official corner radii in points, from md.sys.shape.corner-* (Material Web) and ShapeTokens (Compose).
private let officialCornerRadii: [(MaterialCorner, CGFloat)] = [
    (.none, 0), (.extraSmall, 4), (.small, 8), (.medium, 12), (.large, 16), (.largeIncreased, 20),
    (.extraLarge, 28), (.extraLargeIncreased, 32), (.extraExtraLarge, 48),
]

@Test func cornerRadiiMatchTheOfficialShapeTokens() {
    for (corner, radius) in officialCornerRadii {
        #expect(corner.radius(forHeight: 200) == radius, "\(corner)")
        // A fixed corner does not depend on the height of the thing it rounds.
        #expect(corner.radius(forHeight: 40) == radius, "\(corner)")
    }
}

@Test func cornerScaleIsStrictlyIncreasing() {
    // Measured on a tall shape so that the full corner (half the height) sits above extra-extra-large (48).
    let radii = MaterialCorner.allCases.map { $0.radius(forHeight: 200) }
    #expect(radii.count == 10)
    for (smaller, larger) in zip(radii, radii.dropFirst()) {
        #expect(smaller < larger)
    }
    #expect(MaterialCorner.allCases.first == MaterialCorner.none)
    #expect(MaterialCorner.allCases.last == .full)
}

@Test func fullCornerIsHalfTheHeight() {
    #expect(MaterialCorner.full.radius(forHeight: 40) == 20)
    #expect(MaterialCorner.full.radius(forHeight: 56) == 28)
    #expect(MaterialCorner.full.radius(forHeight: 0) == 0)
    #expect(MaterialCorner.full.radius(forHeight: 101) == 50.5)
}

// MARK: - Type

/// size, line height, tracking, regular weight, emphasised weight, for each role. Sizes and line heights in points,
/// tracking in points (the official rem values times 16), weights as numeric font weights.
private let officialTypeScale: [(MaterialTypeRole, CGFloat, CGFloat, CGFloat, Int, Int)] = [
    (.displayLarge, 57, 64, -0.25, 400, 500), (.displayMedium, 45, 52, 0, 400, 500), (.displaySmall, 36, 44, 0, 400, 500),
    (.headlineLarge, 32, 40, 0, 400, 500), (.headlineMedium, 28, 36, 0, 400, 500), (.headlineSmall, 24, 32, 0, 400, 500),
    (.titleLarge, 22, 28, 0, 400, 500), (.titleMedium, 16, 24, 0.15, 500, 700), (.titleSmall, 14, 20, 0.1, 500, 700),
    (.bodyLarge, 16, 24, 0.5, 400, 500), (.bodyMedium, 14, 20, 0.25, 400, 500), (.bodySmall, 12, 16, 0.4, 400, 500),
    (.labelLarge, 14, 20, 0.1, 500, 700), (.labelMedium, 12, 16, 0.5, 500, 700), (.labelSmall, 11, 16, 0.5, 500, 700),
]

@Test func typeScaleMatchesTheOfficialTokens() {
    #expect(MaterialTypeRole.allCases.count == 15)
    for (role, size, lineHeight, tracking, weight, emphasisedWeight) in officialTypeScale {
        // minimumSize 0 so that nothing is raised: this is the raw official scale.
        let regular = MaterialTextStyle.style(role, minimumSize: 0)
        #expect(regular.size == size, "\(role) size")
        #expect(regular.lineHeight == lineHeight, "\(role) line height")
        #expect(abs(regular.tracking - tracking) < 1e-9, "\(role) tracking")
        #expect(regular.weight == weight, "\(role) weight")
        #expect(regular.emphasisedWeight == emphasisedWeight, "\(role) emphasised weight")

        let emphasised = MaterialTextStyle.style(role, emphasised: true, minimumSize: 0)
        #expect(emphasised.size == size, "\(role) emphasised size")
        #expect(emphasised.lineHeight == lineHeight, "\(role) emphasised line height")
        #expect(abs(emphasised.tracking - tracking) < 1e-9, "\(role) emphasised tracking")
        #expect(emphasised.weight == emphasisedWeight, "\(role) emphasised weight in effect")
    }
}

@Test func typeScaleSizesDescendWithinEachFamily() {
    let families: [[MaterialTypeRole]] = [
        [.displayLarge, .displayMedium, .displaySmall],
        [.headlineLarge, .headlineMedium, .headlineSmall],
        [.titleLarge, .titleMedium, .titleSmall],
        [.bodyLarge, .bodyMedium, .bodySmall],
        [.labelLarge, .labelMedium, .labelSmall],
    ]
    for family in families {
        // The raw scale descends strictly.
        let raw = family.map { MaterialTextStyle.style($0, minimumSize: 0).size }
        #expect(zip(raw, raw.dropFirst()).allSatisfy { $0 > $1 }, "\(family)")
        // With the default minimum it never ascends (label small is lifted to meet label medium).
        let floored = family.map { MaterialTextStyle.style($0).size }
        #expect(zip(floored, floored.dropFirst()).allSatisfy { $0 >= $1 }, "\(family)")
        // Line heights never shrink below the size they hold.
        for role in family {
            let style = MaterialTextStyle.style(role)
            #expect(style.lineHeight >= style.size, "\(role)")
        }
    }
}

@Test func minimumSizeRaisesSmallRolesTo12() {
    // Perch never sets text under 12 pt, and the default minimum is 12.
    for role in MaterialTypeRole.allCases {
        #expect(MaterialTextStyle.style(role).size >= 12, "\(role)")
        #expect(MaterialTextStyle.style(role, emphasised: true).size >= 12, "\(role)")
    }
    // The one official role under 12 is label small (11), which is raised.
    #expect(MaterialTextStyle.style(.labelSmall).size == 12)
    // Raising keeps everything else official.
    let raised = MaterialTextStyle.style(.labelSmall)
    #expect(raised.lineHeight == 16)
    #expect(raised.tracking == 0.5)
    #expect(raised.weight == 500)
    // Roles already at or over the minimum are left alone.
    #expect(MaterialTextStyle.style(.bodySmall).size == 12)
    #expect(MaterialTextStyle.style(.bodyLarge).size == 16)
    #expect(MaterialTextStyle.style(.displayLarge).size == 57)
    // A higher minimum raises more roles, a lower one raises none, and nothing is ever lowered.
    #expect(MaterialTextStyle.style(.bodySmall, minimumSize: 14).size == 14)
    #expect(MaterialTextStyle.style(.labelSmall, minimumSize: 8).size == 11)
    #expect(MaterialTextStyle.style(.displayLarge, minimumSize: 14).size == 57)
}

@Test func emphasisedIsHeavierThanRegular() {
    for role in MaterialTypeRole.allCases {
        let regular = MaterialTextStyle.style(role)
        let emphasised = MaterialTextStyle.style(role, emphasised: true)
        #expect(emphasised.weight > regular.weight, "\(role)")
        #expect(regular.emphasisedWeight == emphasised.weight, "\(role)")
        #expect(emphasised.emphasisedWeight == emphasised.weight, "\(role)")
        // Emphasis changes only the weight.
        #expect(emphasised.size == regular.size, "\(role)")
        #expect(emphasised.lineHeight == regular.lineHeight, "\(role)")
        #expect(emphasised.tracking == regular.tracking, "\(role)")
    }
}

// MARK: - Size class

@Test func sizeClassBreakpoints() {
    #expect(MaterialSizeClass.forWidth(0) == .compact)
    #expect(MaterialSizeClass.forWidth(599.9) == .compact)
    #expect(MaterialSizeClass.forWidth(600) == .medium)
    #expect(MaterialSizeClass.forWidth(839.9) == .medium)
    #expect(MaterialSizeClass.forWidth(840) == .expanded)
    #expect(MaterialSizeClass.forWidth(1199) == .expanded)
    #expect(MaterialSizeClass.forWidth(1200) == .large)
    #expect(MaterialSizeClass.forWidth(1599.9) == .large)
    #expect(MaterialSizeClass.forWidth(1600) == .extraLarge)
    #expect(MaterialSizeClass.forWidth(3840) == .extraLarge)
}

@Test func sizeClassesOrderFromNarrowToWide() {
    #expect(MaterialSizeClass.allCases == [.compact, .medium, .expanded, .large, .extraLarge])
    #expect(MaterialSizeClass.allCases.map(\.lowerBound) == [0, 600, 840, 1200, 1600])
    #expect(MaterialSizeClass.compact < .medium)
    #expect(MaterialSizeClass.large < .extraLarge)
    // A width never lands in a class whose lower bound it is under.
    for width in stride(from: CGFloat(0), through: 2000, by: 7.5) {
        #expect(MaterialSizeClass.forWidth(width).lowerBound <= width)
    }
    // Nonsense widths fall back to compact rather than crashing.
    #expect(MaterialSizeClass.forWidth(-10) == .compact)
    #expect(MaterialSizeClass.forWidth(.nan) == .compact)
}

// MARK: - Motion

/// stiffness, damping ratio per token: ExpressiveMotionTokens in Compose Material3 (androidx-main at 7720c29).
private let officialExpressiveSprings: [(MaterialMotionToken, Double, Double)] = [
    (.fastSpatial, 800, 0.6), (.defaultSpatial, 380, 0.8), (.slowSpatial, 200, 0.8),
    (.fastEffects, 3800, 1), (.defaultEffects, 1600, 1), (.slowEffects, 800, 1),
]

@Test func springsMatchTheOfficialExpressiveTokens() {
    #expect(MaterialMotionToken.allCases.count == 6)
    for (token, stiffness, dampingRatio) in officialExpressiveSprings {
        let spring = MaterialSpring.spring(token)
        #expect(spring.stiffness == stiffness, "\(token) stiffness")
        #expect(spring.dampingRatio == dampingRatio, "\(token) damping ratio")
    }
}

@Test func spatialSpringsAreUnderdampedEffectsAreCritical() {
    for token in [MaterialMotionToken.fastSpatial, .defaultSpatial, .slowSpatial] {
        let spring = MaterialSpring.spring(token)
        #expect(spring.dampingRatio < 1, "\(token) should overshoot")
        #expect(spring.dampingRatio > 0, "\(token) should settle")
    }
    for token in [MaterialMotionToken.fastEffects, .defaultEffects, .slowEffects] {
        #expect(MaterialSpring.spring(token).dampingRatio == 1, "\(token) must not overshoot")
    }
}

@Test func fasterTokensAreStiffer() {
    func stiffness(_ token: MaterialMotionToken) -> Double { MaterialSpring.spring(token).stiffness }
    #expect(stiffness(.fastSpatial) > stiffness(.defaultSpatial))
    #expect(stiffness(.defaultSpatial) > stiffness(.slowSpatial))
    #expect(stiffness(.fastEffects) > stiffness(.defaultEffects))
    #expect(stiffness(.defaultEffects) > stiffness(.slowEffects))
}
