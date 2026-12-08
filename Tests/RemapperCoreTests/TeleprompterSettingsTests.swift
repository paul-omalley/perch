import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterSettingsTests {
    @Test func defaultsAreOffWithNoHotKeys() {
        let d = TeleprompterSettings()
        #expect(d.keys.isEmpty && d.mode == .manual && d.wpm == 150 && d.opacity == 0.9)
        #expect(d.fontSize == 56 && d.lineSpacing == 1.4 && d.sideMargin == 40)
        #expect(d.textColor == RGBA(1, 1, 1, 1) && d.backgroundColor == RGBA(0, 0, 0, 1))
        #expect(!d.mirror && d.guideBand && !d.clickThrough && d.excludeFromCapture && d.countdown && !d.snapToTop && d.clickerStepsBySentence)
        #expect(d.voiceModel.isEmpty && d.microphoneID.isEmpty)
        #expect(d.cleaner == CleanerOptions())
        #expect(d.cleaner.frontMatter && d.cleaner.comments && d.cleaner.callouts && d.cleaner.codeAndQueries && d.cleaner.wikiLinks)
        #expect(d.cleaner.markdown && d.cleaner.directions && d.cleaner.tagsAndTasks && d.cleaner.relatedSections && d.cleaner.speakerLabels)
        #expect(d.cleaner.relatedHeadings == ["Related", "Links", "References"] && d.cleaner.scriptCalloutTitles == ["Script", "Say"])
        #expect(AppConfig.default.teleprompter == d)
    }

    @Test func aCleanerWrittenBeforeSpeakerLabelsExistedReadsThemAsOn() throws {
        let old = try JSONDecoder().decode(TeleprompterSettings.self, from: Data(#"{"cleaner":{"frontMatter":false,"relatedSections":false}}"#.utf8))
        #expect(old.cleaner.speakerLabels && !old.cleaner.frontMatter && !old.cleaner.relatedSections)
        let off = try JSONDecoder().decode(TeleprompterSettings.self, from: Data(#"{"cleaner":{"speakerLabels":false}}"#.utf8))
        #expect(!off.cleaner.speakerLabels && off.cleaner.markdown)
        let odd = try JSONDecoder().decode(TeleprompterSettings.self, from: Data(#"{"cleaner":{"speakerLabels":"no"}}"#.utf8))
        #expect(odd.cleaner.speakerLabels)
    }

    @Test func settingsRoundTrip() throws {
        var s = TeleprompterSettings()
        s.keys["show"] = TeleprompterKey(keyCode: 17, modifiers: ["control", "option"])
        s.keys["playPause"] = TeleprompterKey(keyCode: 49, modifiers: [])
        s.mode = .voice; s.wpm = 180; s.opacity = 0.6; s.fontSize = 72; s.lineSpacing = 1.8; s.sideMargin = 90
        s.textColor = RGBA(0.9, 0.9, 0.2, 1); s.backgroundColor = RGBA(0.1, 0.1, 0.3, 1)
        s.mirror = true; s.guideBand = false; s.clickThrough = true; s.excludeFromCapture = false; s.countdown = false
        s.snapToTop = true; s.clickerStepsBySentence = false; s.voiceModel = "small"; s.microphoneID = "mic-1"
        s.cleaner.comments = false; s.cleaner.relatedHeadings = ["See also"]; s.cleaner.scriptCalloutTitles = ["Talk"]
        #expect(try JSONDecoder().decode(TeleprompterSettings.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func missingAndOddKeysFallBackToDefaults() throws {
        #expect(try JSONDecoder().decode(TeleprompterSettings.self, from: Data("{}".utf8)) == TeleprompterSettings())
        let odd = try JSONDecoder().decode(TeleprompterSettings.self, from: Data(#"{"wpm":"fast","fontSize":9999}"#.utf8))
        #expect(odd.wpm == 150)
        #expect(odd.clamped.fontSize == 160)
        let more = try JSONDecoder().decode(TeleprompterSettings.self, from: Data(#"{"mode":"telepathy","mirror":"yes","keys":5,"textColor":3,"somethingNew":1,"cleaner":{"comments":false,"relatedHeadings":7}}"#.utf8))
        #expect(more.mode == .manual && !more.mirror && more.keys.isEmpty && more.textColor == RGBA(1, 1, 1, 1))
        #expect(!more.cleaner.comments && more.cleaner.relatedHeadings == ["Related", "Links", "References"] && more.cleaner.frontMatter)
        let decimals = try JSONDecoder().decode(TeleprompterSettings.self, from: Data(#"{"wpm":200.0,"keys":{"show":{"keyCode":17.0,"modifiers":["control"]},"bad":{"keyCode":"x"}}}"#.utf8))
        #expect(decimals.wpm == 200 && decimals.keys["show"] == TeleprompterKey(keyCode: 17, modifiers: ["control"]))
        #expect(decimals.keys["bad"] == TeleprompterKey(keyCode: nil, modifiers: []))
    }

    @Test func clampingLimits() {
        var s = TeleprompterSettings()
        s.wpm = 10; s.opacity = 0; s.fontSize = 1; s.lineSpacing = 0; s.sideMargin = -5
        let low = s.clamped
        #expect(low.wpm == 60 && low.opacity == 0.2 && low.fontSize == 24 && low.lineSpacing == 1.0 && low.sideMargin == 0)
        s.wpm = 999; s.opacity = 5; s.fontSize = 9999; s.lineSpacing = 9; s.sideMargin = 900
        let high = s.clamped
        #expect(high.wpm == 300 && high.opacity == 1 && high.fontSize == 160 && high.lineSpacing == 2.5 && high.sideMargin == 200)
        s.opacity = .nan; s.fontSize = .infinity
        #expect(s.clamped.opacity == 0.9 && s.clamped.fontSize == 56)
        s.keys = ["show": TeleprompterKey(keyCode: 17, modifiers: ["Shift", "banana", "control", "control"]), "bogus": TeleprompterKey(keyCode: 1, modifiers: [])]
        s.textColor = RGBA(4, -1, 0.5, 0.2); s.backgroundColor = RGBA(.nan, 0, 0, 1)
        let c = s.clamped
        #expect(c.keys["show"]?.modifiers == ["control", "shift"] && c.keys["bogus"] == nil)
        #expect(c.textColor == RGBA(1, 0, 0.5, 1) && c.backgroundColor == RGBA(0, 0, 0, 1))
    }

    @Test func syncItemRoundTrips() {
        var config = AppConfig.default
        config.teleprompter.keys["show"] = TeleprompterKey(keyCode: 17, modifiers: ["control"])
        config.teleprompter.wpm = 170; config.teleprompter.mode = .pace
        let items = SyncItems.items(config: config, registry: [:], keyboards: [:])
        #expect(items["global/teleprompter"] != nil && SyncItems.globalKeys.contains("global/teleprompter"))
        var other = AppConfig.default
        SyncItems.apply(items, to: &other)
        #expect(other.teleprompter == config.teleprompter)
        #expect(SyncItems.title("global/teleprompter", deviceName: { $0 }) == "Teleprompter")
    }

    @Test func configFileWithoutTheKeyStillLoads() throws {
        let data = try ConfigStore.encode(AppConfig.default)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object.removeValue(forKey: "teleprompter")
        #expect(try ConfigStore.decode(JSONSerialization.data(withJSONObject: object)).teleprompter == TeleprompterSettings())
        object["teleprompter"] = "nonsense"
        #expect(try ConfigStore.decode(JSONSerialization.data(withJSONObject: object)).teleprompter == TeleprompterSettings())
    }

    @Test func healthCheckFlagsOutOfRange() throws {
        var config = AppConfig.default
        config.teleprompter.wpm = 999
        #expect(ConfigHealth.problems(in: try ConfigStore.encode(config)).contains { $0.contains("\"teleprompter\"") })
        #expect(ConfigHealth.problems(in: try ConfigStore.encode(AppConfig.default)).isEmpty)
    }
}
