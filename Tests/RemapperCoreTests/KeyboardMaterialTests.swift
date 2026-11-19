import Testing
@testable import RemapperCore

/// The keyboard pages in Material (Task 15a): the lock button's one control and its words, the tone of the lock state, how many layers fit in one button
/// group, a macro's few words, a half's battery, and every pairing the pages draw.
@Suite struct KeyboardMaterialTests {
    @Test func theLockButtonIsOneControlWhoseWordsFollowTheLock() {
        #expect(VialLockButton.make(lockRead: false, unlocked: false, busy: false) == VialLockButton(title: "Unlock", action: .unlock, isEnabled: false))
        #expect(VialLockButton.make(lockRead: true, unlocked: false, busy: false) == VialLockButton(title: "Unlock", action: .unlock, isEnabled: true))
        #expect(VialLockButton.make(lockRead: true, unlocked: false, busy: true) == VialLockButton(title: "Cancel", action: .cancel, isEnabled: true))
        #expect(VialLockButton.make(lockRead: true, unlocked: true, busy: false) == VialLockButton(title: "Lock", action: .lock, isEnabled: true))
        // An unlock under way wins over what the lock last said.
        #expect(VialLockButton.make(lockRead: true, unlocked: true, busy: true).action == .cancel)
    }

    @Test func theLockStateIsCalmUnlessSomethingHappens() {
        #expect(VialLockTone.tone(lockRead: false, unlocked: false, busy: false, failed: false) == .quiet)
        #expect(VialLockTone.tone(lockRead: true, unlocked: false, busy: false, failed: false) == .quiet)
        #expect(VialLockTone.tone(lockRead: true, unlocked: true, busy: false, failed: false) == .good)
        #expect(VialLockTone.tone(lockRead: true, unlocked: false, busy: true, failed: false) == .info)
        #expect(VialLockTone.tone(lockRead: true, unlocked: false, busy: false, failed: true) == .problem)
        #expect(VialLockTone.words(lockRead: false, unlocked: false) == "Checking whether it is locked")
        #expect(VialLockTone.words(lockRead: true, unlocked: true) == "Unlocked")
        #expect(VialLockTone.words(lockRead: true, unlocked: false) == "Locked")
    }

    @Test func eightLayersOrFewerAreOneGroupMoreAreRowsOfEight() {
        #expect(KeyboardLayerChoice.rows(layers: 4) == [[0, 1, 2, 3]])
        #expect(KeyboardLayerChoice.rows(layers: 8) == [Array(0..<8)])
        #expect(KeyboardLayerChoice.rows(layers: 16) == [Array(0..<8), Array(8..<16)])
        #expect(KeyboardLayerChoice.rows(layers: 10) == [Array(0..<8), [8, 9]])
        #expect(KeyboardLayerChoice.rows(layers: 0) == [])
    }

    @Test func aLayerNameMarksTheLiveOneInWordsAsWellAsTheDot() {
        #expect(KeyboardLayerChoice.title(2, name: nil, live: nil) == "Layer 2")
        #expect(KeyboardLayerChoice.title(2, name: "Windows", live: 2) == "Layer 2 · Windows ●")
        #expect(KeyboardLayerChoice.spoken(2, name: "Windows", live: 2) == "Layer 2, Windows, in use now")
        #expect(KeyboardLayerChoice.spoken(1, name: nil, live: 2) == "Layer 1")
    }

    @Test func aMacroIsSummedUpWithoutShowingWhatItTypes() {
        #expect(KeyboardMacroText.summary([]) == "Empty")
        #expect(KeyboardMacroText.summary([.text("hunter2")]) == "Types 7 characters")
        #expect(KeyboardMacroText.summary([.tap(4), .delay(50)]) == "2 steps")
        #expect(KeyboardMacroText.summary([.text("a")]) == "Types 1 character")
        #expect(KeyboardMacroText.keys(0) == nil && KeyboardMacroText.keys(1) == "1 key" && KeyboardMacroText.keys(3) == "3 keys")
    }

    @Test func aLowHalfAsksForALook() {
        #expect(KeyboardBatteryTone.tone(percent: 15) == .attention)
        #expect(KeyboardBatteryTone.tone(percent: 16) == .quiet)
        #expect(KeyboardBatteryTone.symbol(percent: 90) == "battery.100percent" && KeyboardBatteryTone.symbol(percent: 5) == "battery.0percent")
        #expect(KeyboardBatteryTone.symbol(percent: 63) == "battery.75percent" && KeyboardBatteryTone.symbol(percent: 38) == "battery.50percent")
    }

    /// Every pair the keyboard pages draw, for every seed, light and dark, Vivid and Soft, standard, medium and high contrast: text 4.5 : 1 (also under the
    /// pressed wash where one washes over it), marks 3 : 1.
    @Test func everyPairingTheKeyboardPagesDrawIsReadable() {
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .medium, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        let look = "\(seed) \(variant) \(dark ? "dark" : "light") \(contrast)"
                        for pair in KeyboardContrastPairs.text {
                            #expect(Contrast.ratio(s[pair.text], on: s[pair.container]) >= 4.5, "\(pair.text) on \(pair.container), \(look)")
                            if let layer = pair.layer, contrast != .medium {
                                let washed = MaterialStateLayer.layered(s[layer], over: s[pair.container], opacity: MaterialStateLayer.pressed)
                                #expect(Contrast.ratio(s[pair.text], on: washed) >= 4.5, "\(pair.text) on \(pair.container) pressed, \(look)")
                            }
                        }
                        for (fg, bg) in KeyboardContrastPairs.marks { #expect(Contrast.ratio(s[fg], on: s[bg]) >= 3, "\(fg) on \(bg), \(look)") }
                    }
                }
            }
        }
    }

    @Test func theListOfPairsCoversTheSurfacesThePagesUse() {
        let containers = Set(KeyboardContrastPairs.text.map(\.container))
        for role in [MaterialRole.surface, .surfaceContainer, .surfaceContainerLow, .surfaceContainerHigh, .secondaryContainer] { #expect(containers.contains(role), "\(role)") }
        #expect(KeyboardContrastPairs.marks.contains { $0.0 == KeyboardPagesMetrics.selectedKeyRing && $0.1 == KeyboardPagesMetrics.canvasTier.role })
    }
}
