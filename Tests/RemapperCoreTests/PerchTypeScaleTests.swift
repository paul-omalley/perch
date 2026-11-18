import Foundation
import Testing
@testable import RemapperCore

// Perch's text size scale (PerchTypeScale): the bounded table that makes every `perchFont` follow the window's text size.

struct PerchTypeScaleTests {
    /// Every size the type scale and the perchFont mapping can ask for, at the 12 point floor.
    private static var roleSizes: [Double] {
        MaterialTypeRole.allCases.map { Double(MaterialTextStyle.style($0).size) }
    }

    @Test func theDefaultStepLeavesEverySizeAlone() {
        #expect(PerchTextStep.standard == .large)
        #expect(PerchTypeScale.multiplier(for: .large) == 1)
        for size in Self.roleSizes { #expect(PerchTypeScale.size(base: size, step: .large) == size, "\(size)") }
    }

    @Test func theTableIsApplesBodySizesOverSeventeen() {
        // HIG "Dynamic Type sizes", body: 14 15 16 17 19 21 23, then 28 33 40 47 53.
        let expected: [(PerchTextStep, Double)] = [(.xSmall, 14), (.small, 15), (.medium, 16), (.large, 17), (.xLarge, 19), (.xxLarge, 21), (.xxxLarge, 23),
                                                   (.accessibility1, 28), (.accessibility2, 33), (.accessibility3, 40)]
        for (step, points) in expected { #expect(abs(PerchTypeScale.tableMultiplier(for: step) - points / 17) < 1e-9, "\(step)") }
        #expect(abs(PerchTypeScale.tableMultiplier(for: .accessibility5) - 53.0 / 17) < 1e-9)
    }

    @Test func theScaleNeverShrinksWhenTheStepGrowsAndIsOneAtTheDefault() {
        for base in Self.roleSizes {
            var last = 0.0
            for step in PerchTextStep.allCases {
                let size = PerchTypeScale.size(base: base, step: step)
                #expect(size >= last, "\(base) at \(step) is \(size), below \(last)")
                last = size
            }
        }
    }

    @Test func nothingIsEverBelowTheTwelvePointFloor() {
        #expect(PerchTypeScale.floor == 12)
        for base in Self.roleSizes + [8, 10, 11, 12] {
            for step in PerchTextStep.allCases {
                #expect(PerchTypeScale.size(base: base, step: step) >= 12, "\(base) at \(step)")
            }
        }
        // The smallest text is held at the floor on the small steps instead of shrinking under it.
        #expect(PerchTypeScale.size(base: 12, step: .xSmall) == 12)
        // 14 points at xSmall would be 11.5, so it is lifted to 12.
        #expect(PerchTypeScale.size(base: 14, step: .xSmall) == 12)
    }

    @Test func largerStepsAreHeldToTheLargestOneThatLaysOut() {
        let cap = PerchTextStep.largestLaidOut
        #expect(cap.rawValue < PerchTextStep.accessibility5.rawValue, "the cap is a real limit")
        for step in PerchTextStep.allCases where step > cap {
            #expect(step.used == cap)
            #expect(PerchTypeScale.multiplier(for: step) == PerchTypeScale.multiplier(for: cap))
            for base in Self.roleSizes { #expect(PerchTypeScale.size(base: base, step: step) == PerchTypeScale.size(base: base, step: cap)) }
        }
        for step in PerchTextStep.allCases where step <= cap { #expect(step.used == step) }
    }

    @Test func theBiggestTextGrowsLessThanBodyText() {
        // 14 point body text takes the whole multiplier; a 28 point headline takes about 57 percent of it.
        let step = PerchTextStep.largestLaidOut
        let body = PerchTypeScale.size(base: 14, step: step) / 14
        let headline = PerchTypeScale.size(base: 28, step: step) / 28
        #expect(abs(body - PerchTypeScale.multiplier(for: step)) < 1e-9)
        #expect(headline < body && headline > 1)
        // Ratio between two roles never inverts: a bigger role stays bigger at every step.
        let ordered = Array(Set(Self.roleSizes)).sorted()
        for step in PerchTextStep.allCases {
            let scaled = ordered.map { PerchTypeScale.size(base: $0, step: step) }
            #expect(scaled == scaled.sorted(), "\(step)")
        }
    }

    @Test func theLargestStepIsBoundedSoNoRoleExplodes() {
        // At the cap body text is about 1.65 times larger, and no role more than 1.7 times.
        let top = PerchTextStep.largestLaidOut
        for base in Self.roleSizes { #expect(PerchTypeScale.size(base: base, step: top) <= base * 1.7, "\(base)") }
    }

    @Test func everyStepHasAName() {
        #expect(PerchTextStep.allCases.count == 12)
        #expect(Set(PerchTextStep.allCases.map(\.name)).count == 12)
        #expect(PerchTextStep.allCases.first?.name == "xSmall" && PerchTextStep.allCases.last?.name == "accessibility5")
    }
}
