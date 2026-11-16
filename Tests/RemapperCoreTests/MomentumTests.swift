import Testing
import Foundation
@testable import RemapperCore

@Suite struct MomentumTests {
    @Test func settingsRoundTripAndTolerateMissingKeys() throws {
        var s = MomentumSettings()
        s.cursor.enabled = true; s.cursor.edge = .bounce; s.cursor.stopOnKey = false
        s.cursor.tuning = .preset(.heavyBall)
        s.scroll.enabled = true; s.scroll.keepGlidingAfterBallRelease = true; s.scroll.stopOnClick = false
        s.scroll.tuning = MomentumTuning(preset: .custom, glide: 0.42, firmness: 0.31, sensitivity: 0.9)
        s.disabledApps = ["com.apple.Terminal", "com.valvesoftware.steam"]
        let back = try JSONDecoder().decode(MomentumSettings.self, from: JSONEncoder().encode(s))
        #expect(back == s)

        let empty = try JSONDecoder().decode(MomentumSettings.self, from: Data("{}".utf8))
        #expect(empty == MomentumSettings())

        let odd = try JSONDecoder().decode(MomentumSettings.self, from: Data(#"{"cursor":{"enabled":"x"},"scroll":{"tuning":{"glide":9}}}"#.utf8))
        #expect(odd.cursor.enabled == false)
        #expect(odd.scroll.tuning.clamped.glide == 1)
        // The rest of the tuning falls back to its defaults rather than the whole value being lost.
        #expect(odd.scroll.tuning.sensitivity == MomentumTuning().sensitivity)
    }

    @Test func clampsLimits() {
        var s = MomentumSettings()
        s.cursor.tuning = MomentumTuning(preset: .custom, glide: -3, firmness: 7, sensitivity: .nan)
        s.scroll.tuning = MomentumTuning(preset: .custom, glide: 2, firmness: -1, sensitivity: 0.25)
        let c = s.clamped
        #expect(c.cursor.tuning.glide == 0 && c.cursor.tuning.firmness == 1)
        #expect(c.cursor.tuning.sensitivity == MomentumTuning().sensitivity)
        #expect(c.scroll.tuning.glide == 1 && c.scroll.tuning.firmness == 0 && c.scroll.tuning.sensitivity == 0.25)
        #expect(s.clamped == s.clamped.clamped)
    }

    @Test func presetsAreDistinctAndOffIsDisabled() {
        let named: [MomentumPreset] = [.off, .lightBall, .heavyBall, .silky]
        let glides = named.map { MomentumTuning.preset($0).glide }
        #expect(Set(glides).count == 4)
        #expect(MomentumTuning.preset(.off).glide == 0)
        for p in named { #expect(MomentumTuning.preset(p).preset == p) }
        #expect(MomentumTuning.preset(.custom).preset == .custom)
        #expect(MomentumPreset.allCases.count == 5)

        let s = MomentumSettings()
        #expect(s.cursor.enabled == false && s.scroll.enabled == false)
        #expect(s.disabledApps.isEmpty)
    }
}
