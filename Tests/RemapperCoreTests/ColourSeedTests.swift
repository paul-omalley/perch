import Foundation
import Testing
@testable import RemapperCore

// The colour seed setting (computer.appearance.colourSeed): its choices, its fallbacks and how the settings API treats it.

private let perchGreen = DesignColour(hex: 0x4BB04A)

private func hex(_ c: DesignColour) -> UInt32 {
    func byte(_ v: Double) -> UInt32 { UInt32((v * 255).rounded()) }
    return byte(c.r) << 16 | byte(c.g) << 8 | byte(c.b)
}

struct ColourSeedTests {
    private struct Holder: Codable { var colourSeed: ColourSeed }

    @Test func defaultSeedIsPerchGreen() throws {
        #expect(ColourSeed.default == .perchGreen)
        let d = try #require(SettingsRegistry.standard.find("computer.appearance.colourSeed"))
        #expect(d.defaultValue == .string("perchGreen"))
        #expect(d.platforms == ["mac", "windows"], "Windows has the Material look since 2.15.0")
        #expect(d.scopeKind == .computer)
    }

    @Test func theChoicesAreTheSixTheSettingNames() throws {
        #expect(ColourSeed.allCases.map(\.rawValue) == ["perchGreen", "systemAccent", "violet", "ocean", "amber", "rose"])
        let d = try #require(SettingsRegistry.standard.find("computer.appearance.colourSeed"))
        #expect(d.enumNames == ColourSeed.allCases.map(\.rawValue))
    }

    @Test func seedColoursAreTheDocumentedOnes() {
        #expect(hex(ColourSeed.perchGreen.seedColour(systemAccent: nil)) == 0x4BB04A)
        #expect(hex(ColourSeed.violet.seedColour(systemAccent: nil)) == 0x6750A4)
        #expect(hex(ColourSeed.ocean.seedColour(systemAccent: nil)) == 0x006494)
        #expect(hex(ColourSeed.amber.seedColour(systemAccent: nil)) == 0xFFC107)
        #expect(hex(ColourSeed.rose.seedColour(systemAccent: nil)) == 0x984061)
        // The colour list the scheme tests run over is this one, not a copy.
        #expect(Set(ColourSeed.presetSeedHexes) == [0x4BB04A, 0x6750A4, 0x006494, 0xFFC107, 0x984061])
        #expect(ColourSeed.presetSeedHexes.count == ColourSeed.allCases.count - 1)
    }

    @Test func aFixedSeedIgnoresTheSystemAccent() {
        let accent = DesignColour(hex: 0xFF3B30)
        for seed in ColourSeed.allCases where seed != .systemAccent {
            #expect(seed.seedColour(systemAccent: accent) == seed.seedColour(systemAccent: nil), "\(seed)")
        }
    }

    @Test func systemAccentFallsBackWhenUnavailable() {
        #expect(ColourSeed.systemAccent.seedColour(systemAccent: nil) == perchGreen)
        let accent = DesignColour(hex: 0xFF3B30)
        #expect(ColourSeed.systemAccent.seedColour(systemAccent: accent) == accent)
    }

    @Test func theSeedsAlphaIsIgnored() {
        // A translucent accent makes the same scheme as the opaque one: the scheme is built from the channels alone.
        let opaque = DesignColour(hex: 0x006494)
        let faint = DesignColour(hex: 0x006494, a: 0.2)
        #expect(MaterialScheme.make(seed: faint, dark: false, contrast: .standard) == MaterialScheme.make(seed: opaque, dark: false, contrast: .standard))
        #expect(ColourSeed.systemAccent.seedColour(systemAccent: faint).a == 1)
    }

    @Test func theThemeChoosesTheSchemeFromTheFourInputs() {
        let accent = DesignColour(hex: 0xFF3B30)
        // Increase Contrast selects the high level; otherwise the standard one. Medium is never chosen automatically.
        let standard = MaterialScheme.make(seed: .ocean, systemAccent: nil, dark: false, increaseContrast: false)
        let high = MaterialScheme.make(seed: .ocean, systemAccent: nil, dark: false, increaseContrast: true)
        #expect(standard == MaterialScheme.make(seed: DesignColour(hex: 0x006494), dark: false, contrast: .standard))
        #expect(high == MaterialScheme.make(seed: DesignColour(hex: 0x006494), dark: false, contrast: .high))
        #expect(standard != high)
        // Light and dark differ.
        #expect(standard != MaterialScheme.make(seed: .ocean, systemAccent: nil, dark: true, increaseContrast: false))
        // The accent only matters to System accent, and a missing accent means Perch green.
        #expect(MaterialScheme.make(seed: .systemAccent, systemAccent: accent, dark: true, increaseContrast: false)
                == MaterialScheme.make(seed: accent, dark: true, contrast: .standard))
        #expect(MaterialScheme.make(seed: .systemAccent, systemAccent: nil, dark: true, increaseContrast: false)
                == MaterialScheme.make(seed: .perchGreen, systemAccent: accent, dark: true, increaseContrast: false))
        #expect(MaterialScheme.make(seed: .rose, systemAccent: accent, dark: false, increaseContrast: false)
                == MaterialScheme.make(seed: .rose, systemAccent: nil, dark: false, increaseContrast: false))
        // The variant passes through.
        #expect(MaterialScheme.make(seed: .rose, systemAccent: nil, dark: false, increaseContrast: false, variant: .tonalSpot)
                == MaterialScheme.make(seed: DesignColour(hex: 0x984061), dark: false, contrast: .standard, variant: .tonalSpot))
    }

    @Test func unknownSeedDecodesToDefault() throws {
        let decoder = JSONDecoder()
        let unknown = try decoder.decode(Holder.self, from: Data(#"{"colourSeed":"chartreuse"}"#.utf8))
        #expect(unknown.colourSeed == .perchGreen)
        let wrongType = try decoder.decode(Holder.self, from: Data(#"{"colourSeed":7}"#.utf8))
        #expect(wrongType.colourSeed == .perchGreen)
        let known = try decoder.decode(Holder.self, from: Data(#"{"colourSeed":"rose"}"#.utf8))
        #expect(known.colourSeed == .rose)
        #expect(ColourSeed(tolerant: "ocean") == .ocean)
        #expect(ColourSeed(tolerant: "Ocean") == .perchGreen, "raw values are exact")
        #expect(ColourSeed(tolerant: "") == .perchGreen)
        #expect(ColourSeed(tolerant: nil) == .perchGreen)
        let encoded = try JSONEncoder().encode(Holder(colourSeed: .systemAccent))
        #expect(String(decoding: encoded, as: UTF8.self) == #"{"colourSeed":"systemAccent"}"#)
    }

    @Test func settingsApiAcceptsAndRejectsSeedValues() throws {
        let rig = TestRig(host: FakeHost(), withTestModule: false, settings: ["values": [:], "secrets": []])
        let path = "/v2/settings/computer.appearance.colourSeed"
        for seed in ColourSeed.allCases {
            let r = rig.request("PUT", path, body: ["value": .string(seed.rawValue)])
            #expect(r.status == 200, "\(seed)")
            #expect(rig.request("GET", path).json?["data"]?["value"]?.asString == seed.rawValue)
        }
        _ = rig.request("PUT", path, body: ["value": "violet"])
        for bad: JSONValue in ["chartreuse", "", "PerchGreen", 3, true] {
            let r = rig.request("PUT", path, body: ["value": bad])
            #expect(r.status == 422, "\(bad)")
            #expect(rig.request("GET", path).json?["data"]?["value"]?.asString == "violet", "a refused value changes nothing")
        }
    }
}
