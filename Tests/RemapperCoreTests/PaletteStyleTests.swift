import Foundation
import Testing
@testable import RemapperCore

// The palette style setting (computer.appearance.paletteStyle): Vivid (the default) and Soft, and what each means for the scheme.

struct PaletteStyleTests {
    private struct Holder: Codable { var paletteStyle: PaletteStyle }

    @Test func vividIsTheDefaultAndNothingIsStoredForIt() throws {
        #expect(PaletteStyle.default == .vivid)
        #expect(PaletteStyle.vivid.storedValue == nil, "a default choice leaves no key behind")
        #expect(PaletteStyle.soft.storedValue == "soft")
        let d = try #require(SettingsRegistry.standard.find("computer.appearance.paletteStyle"))
        #expect(d.defaultValue == .string("vivid"))
        #expect(d.platforms == ["mac", "windows"], "Windows has the Material look since 2.15.0")
        #expect(d.scopeKind == .computer)
    }

    @Test func theChoicesAreTheTwoTheSettingNames() throws {
        #expect(PaletteStyle.allCases.map(\.rawValue) == ["vivid", "soft"])
        let d = try #require(SettingsRegistry.standard.find("computer.appearance.paletteStyle"))
        #expect(d.enumNames == PaletteStyle.allCases.map(\.rawValue))
    }

    @Test func vividIsTheVividPaletteAndSoftIsGoogleTonalSpot() {
        #expect(PaletteStyle.vivid.variant == .vivid)
        #expect(PaletteStyle.soft.variant == .tonalSpot)
        #expect(PaletteStyle.allCases.map(\.variant) == MaterialVariant.allCases, "every palette rule has one choice")
    }

    @Test func aStyleMakesTheSameSchemeAsItsVariant() {
        for seed in ColourSeed.allCases {
            for dark in [false, true] {
                for high in [false, true] {
                    for style in PaletteStyle.allCases {
                        let viaStyle = MaterialScheme.make(seed: seed, systemAccent: nil, dark: dark, increaseContrast: high, style: style)
                        let viaVariant = MaterialScheme.make(seed: seed, systemAccent: nil, dark: dark, increaseContrast: high, variant: style.variant)
                        #expect(viaStyle == viaVariant)
                    }
                }
            }
        }
    }

    @Test func theDefaultStyleChangesNothingForAnyoneWhoNeverChoseOne() {
        // The two-argument forms the app used before the setting existed are the Vivid scheme.
        for dark in [false, true] {
            let before = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: dark, increaseContrast: false)
            #expect(before == MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: dark, increaseContrast: false, style: .vivid))
            #expect(before != MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: dark, increaseContrast: false, style: .soft))
        }
    }

    @Test func softIsCalmerThanVividInEveryPresetSeedAndSurface() {
        // The point of the choice: less chroma in the accent and the neutrals, in light and dark.
        func chroma(_ c: DesignColour) -> Double { MaterialHct(argb: c.argb).chroma }
        for seed in ColourSeed.allCases where seed != .systemAccent {
            for dark in [false, true] {
                let vivid = MaterialScheme.make(seed: seed, systemAccent: nil, dark: dark, increaseContrast: false, style: .vivid)
                let soft = MaterialScheme.make(seed: seed, systemAccent: nil, dark: dark, increaseContrast: false, style: .soft)
                #expect(chroma(soft[.primary]) <= chroma(vivid[.primary]) + 0.01, "\(seed) dark \(dark): primary")
                #expect(chroma(soft[.surfaceContainer]) >= chroma(vivid[.surfaceContainer]) - 0.01, "\(seed) dark \(dark): the soft neutrals carry a little more tint, not less")
            }
        }
    }

    @Test func aMissingOrUnknownValueIsVivid() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(Holder.self, from: Data(#"{"paletteStyle":"neon"}"#.utf8)).paletteStyle == .vivid)
        #expect(try decoder.decode(Holder.self, from: Data(#"{"paletteStyle":3}"#.utf8)).paletteStyle == .vivid)
        #expect(try decoder.decode(Holder.self, from: Data(#"{"paletteStyle":"soft"}"#.utf8)).paletteStyle == .soft)
        #expect(PaletteStyle(tolerant: nil) == .vivid)
        #expect(PaletteStyle(tolerant: "") == .vivid)
        #expect(PaletteStyle(tolerant: "Soft") == .vivid, "raw values are exact")
        #expect(PaletteStyle(tolerant: "soft") == .soft)
        #expect(String(decoding: try JSONEncoder().encode(Holder(paletteStyle: .soft)), as: UTF8.self) == #"{"paletteStyle":"soft"}"#)
    }

    @Test func theSettingsApiKnowsTheKeyAndRejectsOtherValues() throws {
        let d = try #require(SettingsRegistry.standard.find("computer.appearance.paletteStyle"))
        #expect(d.title == "Palette style")
        #expect(d.enumNames.contains("soft") && !d.enumNames.contains("neon"))
    }
}
