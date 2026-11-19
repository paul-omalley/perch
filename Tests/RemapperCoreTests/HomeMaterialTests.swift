import CoreGraphics
import Testing
@testable import RemapperCore

@Suite struct HomeMaterialTests {
    @Test func tilesAreLargeSquareTogglesThatTakeThePillWhenOn() {
        #expect(HomeTileMetrics.size == .large && MaterialButtonMetrics.height(for: HomeTileMetrics.size) == 96)
        #expect(HomeTileMetrics.corner(kind: .off, pressed: false, reduceMotion: false) == .extraLarge)
        #expect(HomeTileMetrics.corner(kind: .on, pressed: false, reduceMotion: false) == .full)
        #expect(HomeTileMetrics.corner(kind: .act, pressed: false, reduceMotion: false) == .extraLarge, "an action tile is never on")
        #expect(HomeTileMetrics.corner(kind: .off, pressed: true, reduceMotion: false) == .large)
        #expect(HomeTileMetrics.corner(kind: .on, pressed: true, reduceMotion: false) == .large)
        // Reduce Motion: a press does not change the shape (on and off still differ: that is a state, not a movement, and it is not animated).
        #expect(HomeTileMetrics.corner(kind: .off, pressed: true, reduceMotion: true) == .extraLarge)
        #expect(HomeTileMetrics.corner(kind: .on, pressed: true, reduceMotion: true) == .full)
    }

    @Test func tileRolesAreTheFilledToggleButtons() {
        #expect(HomeTileMetrics.roles(.on).container == .primary && HomeTileMetrics.roles(.on).title == .onPrimary)
        #expect(HomeTileMetrics.roles(.off).container == .surfaceContainer && HomeTileMetrics.roles(.off).title == .onSurface)
        #expect(HomeTileMetrics.roles(.act) == HomeTileMetrics.roles(.off), "an action tile is never lit")
    }

    @Test func gridColumnsFollowTheWidth() {
        #expect(HomeTileMetrics.columns(forWidth: 512) == 3)       // the 640 window's column
        #expect(HomeTileMetrics.columns(forWidth: 320) == 1)
        #expect(HomeTileMetrics.columns(forWidth: 336) == 2)
        #expect(HomeTileMetrics.columns(forWidth: 1000) == 6)
        #expect(HomeTileMetrics.columns(forWidth: 4000) == HomeTileMetrics.maximumColumns)
        #expect(HomeTileMetrics.columns(forWidth: 0) == 1 && HomeTileMetrics.columns(forWidth: .infinity) == 1)
        for width in stride(from: CGFloat(156), through: 1200, by: 7) {
            let n = HomeTileMetrics.columns(forWidth: width)
            let tile = (width - CGFloat(n - 1) * HomeTileMetrics.spacing) / CGFloat(n)
            #expect(tile >= HomeTileMetrics.minimumWidth - 0.001, "\(width): \(n) across leaves \(tile)")
        }
    }

    @Test func arrowsMoveThroughTheGrid() {
        // 8 tiles, 3 across:  0 1 2 / 3 4 5 / 6 7
        func t(_ i: Int, _ m: HomeGridFocus.Move) -> Int { HomeGridFocus.target(from: i, move: m, count: 8, columns: 3) }
        #expect(t(0, .right) == 1 && t(7, .right) == 0 && t(0, .left) == 7)
        #expect(t(1, .down) == 4 && t(4, .down) == 7 && t(5, .down) == 5, "no tile under 5 stays put")
        #expect(t(4, .up) == 1 && t(1, .up) == 1)
        #expect(t(5, .first) == 0 && t(1, .last) == 7)
        // A single row (the chips of a hub card): Up and Down act as Left and Right.
        #expect(HomeGridFocus.target(from: 2, move: .down, count: 3, columns: 3) == 0)
        #expect(HomeGridFocus.target(from: 0, move: .up, count: 3, columns: 3) == 2)
        #expect(HomeGridFocus.tabStop(lastFocused: 5, count: 8) == 5)
        #expect(HomeGridFocus.tabStop(lastFocused: 9, count: 8) == 0)
        #expect(HomeGridFocus.tabStop(lastFocused: nil, count: 0) == nil)
    }

    @Test func greetingFollowsTheHour() {
        #expect(HomeGreeting.text(hour: 5) == "Good morning" && HomeGreeting.text(hour: 11) == "Good morning")
        #expect(HomeGreeting.text(hour: 12) == "Good afternoon" && HomeGreeting.text(hour: 17) == "Good afternoon")
        #expect(HomeGreeting.text(hour: 18) == "Good evening" && HomeGreeting.text(hour: 2) == "Good evening")
    }

    @Test func attentionTonesAreTonalContainers() {
        #expect(HomeAttentionTone.conflict.container == .tertiaryContainer && HomeAttentionTone.conflict.content == .onTertiaryContainer)
        #expect(HomeAttentionTone.permission.container == .errorContainer && HomeAttentionTone.permission.content == .onErrorContainer)
        // The fix button belongs to its card: the card's own pair turned round (on-error-container with error-container words on a permission card,
        // on-tertiary-container with tertiary-container words on a conflict card).
        #expect(HomeAttentionTone.permission.buttonContainer == .onErrorContainer && HomeAttentionTone.permission.buttonLabel == .errorContainer)
        #expect(HomeAttentionTone.conflict.buttonContainer == .onTertiaryContainer && HomeAttentionTone.conflict.buttonLabel == .tertiaryContainer)
    }

    /// Every pair Home draws, for every seed, light and dark, Vivid and Soft, standard and high contrast: text 4.5 : 1 (also under the 10 percent
    /// state layer a hover, focus or press lays over it), marks 3 : 1.
    @Test func everyPairingHomeDrawsIsReadable() {
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        let look = "\(seed) \(variant) \(dark ? "dark" : "light") \(contrast)"
                        for pair in HomeContrastPairs.text {
                            #expect(Contrast.ratio(s[pair.text], on: s[pair.container]) >= 4.5, "\(pair.text) on \(pair.container), \(look)")
                            if let layer = pair.layer {
                                let washed = MaterialStateLayer.layered(s[layer], over: s[pair.container], opacity: MaterialStateLayer.pressed)
                                #expect(Contrast.ratio(s[pair.text], on: washed) >= 4.5, "\(pair.text) on \(pair.container) pressed, \(look)")
                            }
                        }
                        for (fg, bg) in HomeContrastPairs.marks { #expect(Contrast.ratio(s[fg], on: s[bg]) >= 3, "\(fg) on \(bg), \(look)") }
                    }
                }
            }
        }
    }
}
