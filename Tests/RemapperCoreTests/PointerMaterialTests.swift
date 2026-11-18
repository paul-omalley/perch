import CoreGraphics
import Testing
@testable import RemapperCore

@Suite struct PointerMaterialTests {
    @Test func theTrackpadChipIsStrongOnlyWhileWatching() {
        #expect(TrackpadStatusTone.watching.container == .primaryContainer && TrackpadStatusTone.watching.content == .onPrimaryContainer)
        #expect(TrackpadStatusTone.off.container == .surfaceContainerHighest)
        #expect(TrackpadStatusTone.blocked.container == .errorContainer && TrackpadStatusTone.blocked.content == .onErrorContainer)
    }

    @Test func theChosenHapticCardIsTheSelectedState() {
        #expect(PointerMaterialMetrics.hapticCardSelected == .secondaryContainer)
        #expect(PointerMaterialMetrics.hapticCardSelectedCorner.radius(forHeight: 80) > PointerMaterialMetrics.hapticCardCorner.radius(forHeight: 80))
    }

    /// The corners a section draws for each item (fix I1): the outer ends large, where items meet small, a selected or lone item large all round. The
    /// focus ring is that same shape inset, so it keeps a non-negative radius at every corner and is whole.
    @Test func sectionCornersSegmentAndTheRingFitsEveryPlace() {
        let h = MaterialListMetrics.minimumHeight(lines: 1)
        let large = MaterialCorner.large.radius(forHeight: h), small = MaterialCorner.extraSmall.radius(forHeight: h)
        for (index, count, top, bottom) in [(0, 3, large, small), (1, 3, small, small), (2, 3, small, large), (0, 1, large, large)] {
            let c = MaterialListMetrics.corners(index: index, count: count, selected: false)
            #expect(c.top.radius(forHeight: h) == top && c.bottom.radius(forHeight: h) == bottom, "item \(index) of \(count)")
            #expect(c.top.radius(forHeight: h) - MaterialStateLayer.focusRingOffset >= 0 && c.bottom.radius(forHeight: h) - MaterialStateLayer.focusRingOffset >= 0)
        }
        let selected = MaterialListMetrics.corners(index: 1, count: 3, selected: true)
        #expect(selected.top.radius(forHeight: h) == large && selected.bottom.radius(forHeight: h) == large)
    }

    // MARK: The grid's arrows

    /// Three groups of 5, 3 and 4 patterns in rows of 2: [0 1][2 3][4] | [5 6][7] | [8 9][10 11].
    private let groups = [5, 3, 4]

    @Test func leftAndRightStepThroughEveryPatternWithoutWrapping() {
        #expect(HapticGridNavigation.move(.right, from: 4, groups: groups, columns: 2) == 5)
        #expect(HapticGridNavigation.move(.left, from: 5, groups: groups, columns: 2) == 4)
        #expect(HapticGridNavigation.move(.left, from: 0, groups: groups, columns: 2) == 0)
        #expect(HapticGridNavigation.move(.right, from: 11, groups: groups, columns: 2) == 11)
        #expect(HapticGridNavigation.move(.home, from: 7, groups: groups, columns: 2) == 0)
        #expect(HapticGridNavigation.move(.end, from: 7, groups: groups, columns: 2) == 11)
    }

    @Test func upAndDownKeepTheColumnAndCrossIntoTheNextGroup() {
        #expect(HapticGridNavigation.move(.down, from: 1, groups: groups, columns: 2) == 3)
        #expect(HapticGridNavigation.move(.down, from: 3, groups: groups, columns: 2) == 4)      // the short last row: the nearest there is
        #expect(HapticGridNavigation.move(.down, from: 4, groups: groups, columns: 2) == 5)      // into the next group's first row, same column
        #expect(HapticGridNavigation.move(.down, from: 7, groups: groups, columns: 2) == 8)
        #expect(HapticGridNavigation.move(.up, from: 8, groups: groups, columns: 2) == 7)        // into the previous group's last row
        #expect(HapticGridNavigation.move(.up, from: 9, groups: groups, columns: 2) == 7)        // its last row is short: the nearest
        #expect(HapticGridNavigation.move(.up, from: 6, groups: groups, columns: 2) == 4)
        #expect(HapticGridNavigation.move(.up, from: 1, groups: groups, columns: 2) == 1)        // the top stays
        #expect(HapticGridNavigation.move(.down, from: 10, groups: groups, columns: 2) == 10)    // the bottom stays
    }

    @Test func oneColumnIsAPlainList() {
        for i in 0..<11 { #expect(HapticGridNavigation.move(.down, from: i, groups: groups, columns: 1) == i + 1) }
        #expect(HapticGridNavigation.columns(width: 460, minimum: 128, spacing: 10) == 3)
        #expect(HapticGridNavigation.columns(width: 100, minimum: 128, spacing: 10) == 1)
    }

    /// Every pair the pointer pages draw, for every seed, light and dark, Vivid and Soft, standard, medium and high contrast: text 4.5 : 1 (also under the
    /// pressed state layer where one washes over it), marks 3 : 1.
    @Test func everyPairingThePointerPagesDrawIsReadable() {
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .medium, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        let look = "\(seed) \(variant) \(dark ? "dark" : "light") \(contrast)"
                        for pair in PointerContrastPairs.text {
                            #expect(Contrast.ratio(s[pair.text], on: s[pair.container]) >= 4.5, "\(pair.text) on \(pair.container), \(look)")
                            // The medium level (never selected by the app) is held to 4.5 only at rest (docs/material.md).
                            if let layer = pair.layer, contrast != .medium {
                                let washed = MaterialStateLayer.layered(s[layer], over: s[pair.container], opacity: MaterialStateLayer.pressed)
                                #expect(Contrast.ratio(s[pair.text], on: washed) >= 4.5, "\(pair.text) on \(pair.container) pressed, \(look)")
                            }
                        }
                        for (fg, bg) in PointerContrastPairs.marks { #expect(Contrast.ratio(s[fg], on: s[bg]) >= 3, "\(fg) on \(bg), \(look)") }
                    }
                }
            }
        }
    }
}
