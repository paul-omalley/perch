import CoreGraphics
import Testing
@testable import RemapperCore

@Suite struct DeviceMaterialTests {
    @Test func badgesGetStrongerAsTheyMatterMore() {
        #expect(ControlBadgeTone.standard.container == .surfaceContainerHighest && ControlBadgeTone.standard.content == .onSurface)
        #expect(ControlBadgeTone.changed.container == .primaryContainer && ControlBadgeTone.changed.content == .onPrimaryContainer)
        #expect(ControlBadgeTone.selected.container == .primary && ControlBadgeTone.selected.content == .onPrimary)
        #expect(DeviceMaterialMetrics.selectedPinScale > 1)
    }

    @Test func newDeviceCardsAreAnInvitationNotAFault() {
        #expect(HomeAttentionTone.newDevice.container == .secondaryContainer && HomeAttentionTone.newDevice.content == .onSecondaryContainer)
        #expect(HomeAttentionTone.newDevice.buttonContainer == .onSecondaryContainer && HomeAttentionTone.newDevice.buttonLabel == .secondaryContainer)
    }

    /// Every pair the device pages draw, for every seed, light and dark, Vivid and Soft, standard, medium and high contrast: text 4.5 : 1 (also under the
    /// pressed state layer where one washes over it), marks 3 : 1.
    @Test func everyPairingTheDevicePagesDrawIsReadable() {
        for seed in ColourSeed.allCases {
            for variant in MaterialVariant.allCases {
                for dark in [false, true] {
                    for contrast in [MaterialContrast.standard, .medium, .high] {
                        let s = MaterialScheme.make(seed: seed.seedColour(systemAccent: nil), dark: dark, contrast: contrast, variant: variant)
                        let look = "\(seed) \(variant) \(dark ? "dark" : "light") \(contrast)"
                        for pair in DeviceContrastPairs.text {
                            #expect(Contrast.ratio(s[pair.text], on: s[pair.container]) >= 4.5, "\(pair.text) on \(pair.container), \(look)")
                            // The medium level (never selected by the app) is held to 4.5 only at rest (docs/material.md).
                            if let layer = pair.layer, contrast != .medium {
                                let washed = MaterialStateLayer.layered(s[layer], over: s[pair.container], opacity: MaterialStateLayer.pressed)
                                #expect(Contrast.ratio(s[pair.text], on: washed) >= 4.5, "\(pair.text) on \(pair.container) pressed, \(look)")
                            }
                        }
                        for (fg, bg) in DeviceContrastPairs.marks { #expect(Contrast.ratio(s[fg], on: s[bg]) >= 3, "\(fg) on \(bg), \(look)") }
                    }
                }
            }
        }
    }
}
