import Foundation
import Testing
@testable import RemapperCore

/// The audio device switcher's settings: defaults, a tolerant decode, the clamp, and the place they hold in the config file.
struct AudioSettingsTests {
    @Test func defaultsMatchTheRulings() {
        let s = AudioSettings()
        #expect(s.enabled)
        #expect(s.keepMuted)
        #expect(s.hiddenDevices.isEmpty)
        #expect(s.mutedOutputs.isEmpty)
        #expect(s.mutedInputs.isEmpty)
    }

    @Test func decodeToleratesMissingAndWrongTypedKeys() throws {
        let json = #"{"enabled": "yes", "mutedOutputs": [1, "a"]}"#
        let s = try JSONDecoder().decode(AudioSettings.self, from: Data(json.utf8))
        #expect(s.enabled == true)
        #expect(s.keepMuted == true)
        #expect(s.mutedOutputs.isEmpty)
        #expect(s.hiddenDevices.isEmpty)
        #expect(s.mutedInputs.isEmpty)
    }

    @Test func decodeKeepsGoodValues() throws {
        let json = #"{"enabled": false, "keepMuted": false, "hiddenDevices": ["h"], "mutedOutputs": ["o1", "o2"], "mutedInputs": ["i"]}"#
        let s = try JSONDecoder().decode(AudioSettings.self, from: Data(json.utf8))
        #expect(s == AudioSettings(enabled: false, keepMuted: false, hiddenDevices: ["h"], mutedOutputs: ["o1", "o2"], mutedInputs: ["i"]))
    }

    @Test func clampedDropsEmptiesAndDuplicatesKeepingOrder() {
        let s = AudioSettings(hiddenDevices: ["b", "", "a", "b"], mutedOutputs: ["x", "x", "", "y", "x"], mutedInputs: ["", ""])
        let c = s.clamped
        #expect(c.hiddenDevices == ["b", "a"])
        #expect(c.mutedOutputs == ["x", "y"])
        #expect(c.mutedInputs.isEmpty)
        #expect(c.enabled == s.enabled && c.keepMuted == s.keepMuted)
        #expect(AudioSettings().clamped == AudioSettings())
    }

    @Test func appConfigRoundTripKeepsAudio() throws {
        var config = AppConfig.default
        config.audio = AudioSettings(enabled: false, keepMuted: false, hiddenDevices: ["h"], mutedOutputs: ["o"], mutedInputs: ["i"])
        let data = try JSONEncoder().encode(config)
        let back = try JSONDecoder().decode(AppConfig.self, from: data)
        #expect(back.audio == config.audio)
    }

    @Test func anOldConfigWithoutAudioDecodesToDefaults() throws {
        let data = try JSONEncoder().encode(AppConfig.default)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["audio"] != nil)
        object.removeValue(forKey: "audio")
        let old = try JSONSerialization.data(withJSONObject: object)
        let config = try JSONDecoder().decode(AppConfig.self, from: old)
        #expect(config.audio == AudioSettings())
    }

    @Test func aWrongTypedAudioSectionDecodesToDefaults() throws {
        let data = try JSONEncoder().encode(AppConfig.default)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["audio"] = "nonsense"
        let config = try JSONDecoder().decode(AppConfig.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(config.audio == AudioSettings())
    }
}
