import Foundation
import Testing
@testable import RemapperCore

// What larger text does to the components whose height or width is a token: the top app bar and the navigation rail grow to hold their text, and at
// the default text size every number is the official one.

struct MaterialTextSizeLayoutTests {
    private let styles = MaterialTopAppBarStyle.allCases

    @Test func atTheDefaultStepTheBarsAreTheOfficialHeights() {
        for style in styles {
            for subtitle in [false, true] {
                #expect(MaterialTopAppBarMetrics.expandedHeight(style: style, hasSubtitle: subtitle, step: .large)
                        == MaterialTopAppBarMetrics.expandedHeight(style: style, hasSubtitle: subtitle))
            }
        }
        #expect(MaterialTopAppBarMetrics.expandedHeight(style: .small, hasSubtitle: true) == 64)
        #expect(MaterialTopAppBarMetrics.expandedHeight(style: .medium, hasSubtitle: false) == 112)
        #expect(MaterialTopAppBarMetrics.expandedHeight(style: .medium, hasSubtitle: true) == 136)
        #expect(MaterialTopAppBarMetrics.expandedHeight(style: .large, hasSubtitle: false) == 120)
        #expect(MaterialTopAppBarMetrics.expandedHeight(style: .large, hasSubtitle: true) == 152)
        #expect(MaterialTopAppBarMetrics.collapsedHeight(style: .small, hasSubtitle: true) == 64)
        #expect(MaterialTopAppBarMetrics.iconsBottom(collapsed: 64) == MaterialTopAppBarMetrics.iconsBottom)
    }

    @Test func largerTextMakesABarTallerAndNeverShorter() {
        for style in styles {
            for subtitle in [false, true] {
                var last: CGFloat = 0
                for step in PerchTextStep.allCases {
                    let height = MaterialTopAppBarMetrics.expandedHeight(style: style, hasSubtitle: subtitle, step: step)
                    #expect(height >= last, "\(style) subtitle \(subtitle) at \(step)")
                    #expect(MaterialTopAppBarMetrics.collapsedHeight(style: style, hasSubtitle: subtitle, step: step) >= 64)
                    #expect(MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: subtitle, step: step) >= 0)
                    if style == .small {
                        #expect(MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: subtitle, step: step) == 0, "a small bar never collapses (subtitle \(subtitle), \(step))")
                    }
                    last = height
                }
            }
        }
        // At the cap the bars have room for their larger lines: the small one holds a 22 point title grown by the step and its subtitle line.
        let cap = PerchTextStep.largestLaidOut
        let small = MaterialTopAppBarMetrics.expandedHeight(style: .small, hasSubtitle: true, step: cap)
        #expect(small > 64 && small >= MaterialTopAppBarMetrics.scaledLine(.titleLarge, step: cap) + MaterialTopAppBarMetrics.scaledLine(.labelMedium, step: cap))
        for style in [MaterialTopAppBarStyle.medium, .large] {
            let range = MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: false, step: cap)
            #expect(range > MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: false), "\(style) collapses over a longer distance")
        }
    }

    @Test func aSmallBarNeverCollapsesAtAnyTextSizeWithOrWithoutASubtitle() {
        for step in PerchTextStep.allCases {
            for subtitle in [false, true] {
                #expect(MaterialTopAppBarMetrics.collapseRange(style: .small, hasSubtitle: subtitle, step: step) == 0, "\(step) subtitle \(subtitle)")
                // Its height is the same scrolled or not: the one expanded height, whatever the fraction.
                let expanded = MaterialTopAppBarMetrics.expandedHeight(style: .small, hasSubtitle: subtitle, step: step)
                for fraction in [0.0, 0.5, 1.0] {
                    #expect(MaterialTopAppBarLogic.height(style: .small, hasSubtitle: subtitle, fraction: fraction, step: step) == expanded)
                }
            }
        }
        // The case the review found: a subtitle at the cap makes the row taller than 64, and still it does not shrink.
        let cap = PerchTextStep.largestLaidOut
        #expect(MaterialTopAppBarMetrics.expandedHeight(style: .small, hasSubtitle: true, step: cap) > 64)
        #expect(MaterialTopAppBarMetrics.collapseRange(style: .small, hasSubtitle: true, step: cap) == 0)
        #expect(MaterialTopAppBarMetrics.collapseRange(style: .small, hasSubtitle: true, step: .accessibility1) == 0)
        // A small bar's colour change on scroll is still driven (fraction 1 once content moves).
        #expect(MaterialTopAppBarLogic.collapsedFraction(scrollOffset: 10, style: .small, hasSubtitle: true, step: cap) == 1)
    }

    @Test func theCollapseFractionStillRunsFromZeroToOneAtEveryStep() {
        for style in [MaterialTopAppBarStyle.medium, .large] {
            for step in PerchTextStep.allCases {
                let range = MaterialTopAppBarMetrics.collapseRange(style: style, hasSubtitle: false, step: step)
                #expect(MaterialTopAppBarLogic.collapsedFraction(scrollOffset: 0, style: style, hasSubtitle: false, step: step) == 0)
                #expect(MaterialTopAppBarLogic.collapsedFraction(scrollOffset: range, style: style, hasSubtitle: false, step: step) == 1)
                let mid = MaterialTopAppBarLogic.height(style: style, hasSubtitle: false, fraction: 0.5, step: step)
                #expect(mid > MaterialTopAppBarMetrics.collapsedHeight(style: style, hasSubtitle: false, step: step))
            }
        }
    }

    @Test func theRailGrowsWithTheTextAndIsOfficialAtTheDefault() {
        #expect(MaterialNavigationMetrics.railWidth(textScale: 1) == MaterialNavigationMetrics.railWidth)
        #expect(MaterialNavigationMetrics.railItemHeight(textScale: 1) == MaterialNavigationMetrics.railItemHeight)
        let scale = PerchTypeScale.multiplier(for: PerchTextStep.largestLaidOut)
        let wide = MaterialNavigationMetrics.railWidth(textScale: scale), tall = MaterialNavigationMetrics.railItemHeight(textScale: scale)
        #expect(wide > MaterialNavigationMetrics.railWidth && wide < MaterialNavigationMetrics.railWidth * CGFloat(scale), "wider, but not in step with the text")
        #expect(tall >= MaterialNavigationMetrics.railItemHeight + 16 * CGFloat(scale - 1) - 0.001)
        // A text size below the default does not shrink the rail under the official size.
        #expect(MaterialNavigationMetrics.railWidth(textScale: 0.8) == MaterialNavigationMetrics.railWidth)
        #expect(MaterialNavigationMetrics.railItemHeight(textScale: 0.8) == MaterialNavigationMetrics.railItemHeight)
    }
}
