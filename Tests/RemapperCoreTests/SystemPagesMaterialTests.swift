import CoreGraphics
import Testing
@testable import RemapperCore

@Suite struct SystemPagesMaterialTests {
    @Test func tonesAreTheContainerFamiliesTheyAreNamedFor() {
        #expect(SystemStatusTone.good.container == .secondaryContainer && SystemStatusTone.good.content == .onSecondaryContainer)
        #expect(SystemStatusTone.highlight.container == .primaryContainer && SystemStatusTone.highlight.content == .onPrimaryContainer)
        #expect(SystemStatusTone.info.container == .surfaceContainerHigh && SystemStatusTone.info.content == .onSurface)
        #expect(SystemStatusTone.attention.container == .tertiaryContainer && SystemStatusTone.attention.content == .onTertiaryContainer)
        #expect(SystemStatusTone.problem.container == .errorContainer && SystemStatusTone.problem.content == .onErrorContainer)
        #expect(SystemStatusTone.quiet.container == .surfaceContainerHighest && SystemStatusTone.quiet.content == .onSurfaceVariant)
    }

    @Test func stepBadgesGetStrongerAsTheyMatterMore() {
        #expect(SystemStepTone.current.container == .primary && SystemStepTone.current.content == .onPrimary)
        #expect(SystemStepTone.done.container == .primaryContainer)
        #expect(SystemStepTone.blocked.container == .errorContainer)
        #expect(SystemStepTone.upcoming.container == .surfaceContainerHighest)
    }

    @Test func aLowBatteryOnlyAsksForALookWhenItIsNotCharging() {
        #expect(SystemPagesMetrics.batteryTone(percent: 14, charging: false) == .attention)
        #expect(SystemPagesMetrics.batteryTone(percent: 14, charging: true) == .good)
        #expect(SystemPagesMetrics.batteryTone(percent: 20, charging: false) == .quiet)
        #expect(SystemPagesMetrics.batteryTone(percent: 19, charging: false) == .attention)
        #expect(SystemPagesMetrics.batteryTone(percent: 82, charging: false) == .quiet)
    }

    @Test func onlyTheChosenHistoryEntryTakesTheLoudTone() {
        #expect(SystemPagesMetrics.historyChipTone(differences: 5, chosen: false) == .quiet)
        #expect(SystemPagesMetrics.historyChipTone(differences: 0, chosen: true) == .quiet)
        #expect(SystemPagesMetrics.historyChipTone(differences: 5, chosen: true) == .highlight)
    }

    @Test func theFinishedCardsSmallWordsAreInItsOwnTonesColour() {
        for tone in SystemStatusTone.allCases { #expect(SystemPagesMetrics.finishedNote(on: tone) == tone.content) }
    }

    /// The chip tones a history row can show, on the surfaces a row can have (the standard tier, and the chosen row's secondary container with its wash):
    /// the chip draws its own container, so its words are held to 4.5 : 1 on it, and the chip's container is told apart from its row (3 : 1 is not asked of a
    /// fill: the words and the symbol carry it).
    @Test func historyChipWordsAreReadableOnTheirOwnContainer() {
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        for tone in [SystemStatusTone.quiet, .highlight] {
                            #expect(Contrast.ratio(s[tone.content], on: s[tone.container]) >= 4.5, "\(tone) chip, \(seed) \(variant) \(dark) \(contrast)")
                        }
                    }
                }
            }
        }
    }

    /// Every pair the firmware, health and history pages draw, for every seed, light and dark, Vivid and Soft, standard, medium and high contrast: text
    /// 4.5 : 1 (also under the pressed state layer where one washes over it), marks 3 : 1.
    @Test func everyPairingTheSystemPagesDrawIsReadable() {
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .medium, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        let look = "\(seed) \(variant) \(dark ? "dark" : "light") \(contrast)"
                        for pair in SystemContrastPairs.text {
                            #expect(Contrast.ratio(s[pair.text], on: s[pair.container]) >= 4.5, "\(pair.text) on \(pair.container), \(look)")
                            // The medium level (never selected by the app) is held to 4.5 only at rest (docs/material.md).
                            if let layer = pair.layer, contrast != .medium {
                                let washed = MaterialStateLayer.layered(s[layer], over: s[pair.container], opacity: MaterialStateLayer.pressed)
                                #expect(Contrast.ratio(s[pair.text], on: washed) >= 4.5, "\(pair.text) on \(pair.container) pressed, \(look)")
                            }
                        }
                        for (fg, bg) in SystemContrastPairs.marks { #expect(Contrast.ratio(s[fg], on: s[bg]) >= 3, "\(fg) on \(bg), \(look)") }
                    }
                }
            }
        }
    }
}
