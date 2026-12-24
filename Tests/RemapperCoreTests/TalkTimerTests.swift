import Foundation
import Testing
@testable import RemapperCore

@Suite("Talk Timer")
struct TalkTimerTests {
    @Test func settingsNormalizeAndParseWarnings() {
        let s = TalkTimerSettings(
            durationMinutes: 999,
            halfwayWaveform: -4,
            warningMinutes: [1, 5, 2, 5, 0, 240, 10],
            warningWaveform: 99,
            overtimeRepeatMinutes: 60,
            pillOpacity: 0.1
        ).normalized()

        #expect(s.durationMinutes == 240)
        #expect(s.halfwayWaveform == 0)
        #expect(s.warningMinutes == [10, 5, 2, 1])
        #expect(s.warningWaveform == 27)
        #expect(s.overtimeRepeatMinutes == 30)
        #expect(s.pillOpacity == 0.4)
        #expect(!s.syncWithTeleprompter)
        #expect(s.excludeFromCapture)
        #expect(TalkTimerSettings.parseWarningMinutes("1, 5; 2 10 5 0 240 abc") == [10, 5, 2, 1])
        #expect(TalkTimerSettings.formatWarningMinutes([2, 10, 1, 5, 5]) == "10, 5, 2, 1")
    }

    @Test func tolerantDecodeFallsBackOnBadTypes() throws {
        let data = Data("""
        {
          "durationMinutes": "oops",
          "halfwayCue": false,
          "warningMinutes": [2, 15, 2, 0],
          "hapticTarget": "mxMaster4",
          "pillPosition": "bottomRight",
          "pillOpacity": 0.85,
          "syncWithTeleprompter": true
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(TalkTimerSettings.self, from: data)
        #expect(decoded.durationMinutes == 30)
        #expect(!decoded.halfwayCue)
        #expect(decoded.warningMinutes == [15, 2])
        #expect(decoded.hapticTarget == .mxMaster4)
        #expect(decoded.pillPosition == .bottomRight)
        #expect(decoded.syncWithTeleprompter)
    }

    @Test func engineCuesPauseAdjustAndOvertimeRepeat() {
        let s = TalkTimerSettings(
            durationMinutes: 20,
            halfwayCue: true,
            halfwayWaveform: 12,
            warningMinutes: [5, 2, 1],
            warningWaveform: 18,
            endWaveform: 11,
            overtimeRepeatMinutes: 2,
            hapticTarget: .spotlight2
        )
        let engine = TalkTimerEngine()
        engine.start(minutes: 20, settings: s, now: 100)
        #expect(engine.status(settings: s, now: 100).clockText == "20:00")
        #expect(engine.tick(settings: s, now: 699).isEmpty)

        let half = engine.tick(settings: s, now: 700)
        #expect(half.count == 1)
        #expect(half[0].kind == .halfway)
        #expect(half[0].deviceKind == .spotlight2)

        #expect(engine.pause(now: 700))
        #expect(engine.status(settings: s, now: 900).displayText == "Paused 10:00")
        #expect(engine.resume(now: 900))

        let w5 = engine.tick(settings: s, now: 1200)
        #expect(w5.first?.minutesRemaining == 5)
        #expect(engine.adjust(minutes: 2, settings: s, now: 1200))
        #expect(engine.status(settings: s, now: 1200).displayText == "7:00 left")

        let end = engine.tick(settings: s, now: 1620)
        #expect(end.first?.kind == .overtime)
        #expect(engine.status(settings: s, now: 1620).displayText == "0:00 over")

        let rep = engine.tick(settings: s, now: 1740)
        #expect(rep.first?.kind == .overtimeRepeat)
        #expect(engine.status(settings: s, now: 1740).displayText == "2:00 over")
    }

    @Test func addingTimeDoesNotAnnounceAWarningThatNeverApplied() {
        let s = TalkTimerSettings(durationMinutes: 5, halfwayCue: false, warningMinutes: [5, 2, 1])
        let engine = TalkTimerEngine()
        engine.start(settings: s, now: 0)
        _ = engine.tick(settings: s, now: 200)                // 1:40 left: the 2 minute warning
        #expect(engine.adjust(minutes: 1, settings: s, now: 200))
        #expect(engine.tick(settings: s, now: 201).isEmpty)   // not "5 min left" with 2:39 to go
        #expect(engine.tick(settings: s, now: 241).map(\.minutesRemaining) == [2])
    }

    @Test func unknownSettingsSurviveASave() throws {
        let data = Data(#"{"durationMinutes": 20, "futureSetting": {"a": 1}}"#.utf8)
        let settings = try JSONDecoder().decode(TalkTimerSettings.self, from: data)
        let again = try JSONDecoder().decode(TalkTimerSettings.self, from: JSONEncoder().encode(settings))
        #expect(again == settings)
        #expect(again.extra["futureSetting"] == .object(["a": .number(1)]))
    }

    @Test func homeTileAutomationAndSyncRoundTrip() {
        #expect(SyncItems.globalKeys.contains("global/talkTimer"))
        var cfg = AppConfig.default
        cfg.talkTimer = TalkTimerSettings(durationMinutes: 45, halfwayCue: false, warningMinutes: [10, 5], hapticTarget: .mxMaster4, syncWithTeleprompter: true)
        let items = SyncItems.items(config: cfg, registry: [:], keyboards: [:])
        var copy = AppConfig.default
        SyncItems.apply(items, to: &copy)
        #expect(copy.talkTimer == cfg.talkTimer)

        #expect(Automation.problem(with: AutomationInvocation(command: "talk-timer.adjust")) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "talk-timer.adjust", args: ["minutes": .num(0)])) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "talk-timer.adjust", args: ["minutes": .num(5)])) == nil)
    }
}
