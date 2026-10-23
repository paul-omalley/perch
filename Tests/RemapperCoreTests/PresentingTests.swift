import Foundation
import Testing
@testable import RemapperCore

@Suite("Presenting tools") struct PresentingTests {
    @Test func settingsReadAnOlderFileAndKeepTheirDefaults() throws {
        let k = try JSONDecoder().decode(KeepAwakeSettings.self, from: Data("{\"allowScreenSaver\":true}".utf8))
        #expect(k.allowScreenSaver && k.stopOnLowBattery && k.lowBatteryPercent == 20 && k.defaultMinutes == nil)
        let m = try JSONDecoder().decode(MirrorSettings.self, from: Data("{\"shape\":\"squircle\",\"size\":300,\"fromTheFuture\":1}".utf8))
        #expect(m.shape == .squircle && m.size == 300 && m.flipped && m.position == .bottomRight)
        let d = try JSONDecoder().decode(DesktopSettings.self, from: Data("{\"dimMode\":\"allWindowsOfActiveApp\"}".utf8))
        #expect(d.dimMode == .allWindowsOfActiveApp && d.dimAnimates)
        var config = AppConfig.default
        config.keepAwake.defaultMinutes = 90; config.desktop.dimStrength = 0.7; config.mirror.size = 333
        let back = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(config))
        #expect(back.keepAwake.defaultMinutes == 90 && back.desktop.dimStrength == 0.7 && back.mirror.size == 333)
        for key in ["global/keepAwake", "global/desktop", "global/mirror"] { #expect(SyncItems.globalKeys.contains(key)) }
    }

    @Test func clampingKeepsValuesSane() {
        var m = MirrorSettings(); m.size = 5000; m.opacity = 0; m.contrast = 9
        let c = m.clamped
        #expect(c.size == 900 && c.opacity == 0.2 && c.contrast == 1.5)
        #expect(KeepAwakeSettings(lowBatteryPercent: 1).clamped.lowBatteryPercent == 5)
        #expect(DesktopSettings(dimStrength: 5).clamped.dimStrength == 0.95)
        #expect(MirrorSettings(aspect: .sixteenNine, size: 300).windowSize.height == 300 / (16.0 / 9))
    }

    @Test func durationsAreSaidInWords() {
        #expect(KeepAwakeSettings.title(minutes: nil) == "Until turned off")
        #expect(KeepAwakeSettings.title(minutes: 30) == "30 minutes")
        #expect(KeepAwakeSettings.title(minutes: 60) == "1 hour")
        #expect(KeepAwakeSettings.title(minutes: 240) == "4 hours")
        #expect(KeepAwakeSettings.title(minutes: 90) == "1 h 30 min")
        #expect(KeepAwakeSettings.countdown(seconds: 3909) == "1:05:09")
        #expect(KeepAwakeSettings.countdown(seconds: 270) == "4:30")
    }

    @Test func keepAwakeLetsGoOnALockedScreenAndOnALowBattery() {
        let s = KeepAwakeSettings(lockScreenAllowsSleep: true, stopOnLowBattery: true, lowBatteryPercent: 20)
        #expect(KeepAwakeRules.shouldHold(settings: s, locked: false, batteryPercent: 80, charging: false))
        #expect(!KeepAwakeRules.shouldHold(settings: s, locked: true, batteryPercent: 80, charging: false))
        #expect(!KeepAwakeRules.shouldHold(settings: s, locked: false, batteryPercent: 15, charging: false))
        #expect(KeepAwakeRules.shouldHold(settings: s, locked: false, batteryPercent: 15, charging: true))
        #expect(KeepAwakeRules.shouldHold(settings: s, locked: false, batteryPercent: nil, charging: false))      // no battery: a desktop Mac
        #expect(KeepAwakeRules.shouldStopForBattery(settings: s, batteryPercent: 20, charging: false))
        #expect(!KeepAwakeRules.shouldStopForBattery(settings: s, batteryPercent: 21, charging: false))
        var off = s; off.lockScreenAllowsSleep = false; off.stopOnLowBattery = false
        #expect(KeepAwakeRules.shouldHold(settings: off, locked: true, batteryPercent: 3, charging: false))
    }

    @Test func focusDimSitsBehindTheActiveWindowOrTheActiveAppsWindows() {
        // Front to back: two windows of app 10, one of app 20, one more of app 10 further back, a menu-bar-level window.
        let windows = [ScreenWindow(number: 1, pid: 99, layer: 25), ScreenWindow(number: 2, pid: 10, layer: 0), ScreenWindow(number: 3, pid: 10, layer: 0),
                       ScreenWindow(number: 4, pid: 20, layer: 0), ScreenWindow(number: 5, pid: 10, layer: 0)]
        #expect(FocusDimRules.anchor(mode: .activeWindow, windows: windows, frontPid: 10)?.number == 2)
        #expect(FocusDimRules.anchor(mode: .allWindowsOfActiveApp, windows: windows, frontPid: 10)?.number == 3)      // the run at the front, not window 5
        #expect(FocusDimRules.anchor(mode: .activeWindow, windows: windows, frontPid: 30) == nil)                    // no window: nothing is dimmed
        #expect(FocusDimRules.anchor(mode: .activeWindow, windows: [], frontPid: 10) == nil)
    }
}

// MARK: - Keep Awake: typed times, schedules and the caffeinate command

import Foundation
@testable import RemapperCore
import Testing

@Suite("Keep Awake times and schedules")
struct KeepAwakeScheduleTests {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    /// Thursday 22 Oct 2026, 14:00 UTC.
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 10, day: 22, hour: 14, minute: 0))! }
    private func hm(_ d: Date?) -> String { d.map { String(format: "%02d:%02d d%d", cal.component(.hour, from: $0), cal.component(.minute, from: $0), cal.component(.day, from: $0)) } ?? "nil" }

    @Test func typedTimes() {
        #expect(hm(KeepAwakeSchedules.parseTime("5pm", now: now, calendar: cal)) == "17:00 d22")
        #expect(hm(KeepAwakeSchedules.parseTime("5:30 pm", now: now, calendar: cal)) == "17:30 d22")
        #expect(hm(KeepAwakeSchedules.parseTime("17:30", now: now, calendar: cal)) == "17:30 d22")
        #expect(hm(KeepAwakeSchedules.parseTime("9am", now: now, calendar: cal)) == "09:00 d23")      // already past today: tomorrow
        #expect(hm(KeepAwakeSchedules.parseTime("12am", now: now, calendar: cal)) == "00:00 d23")
        #expect(hm(KeepAwakeSchedules.parseTime("5", now: now, calendar: cal)) == "17:00 d22")        // bare 12 hour: next 5 o'clock
        #expect(hm(KeepAwakeSchedules.parseTime("09", now: now, calendar: cal)) == "09:00 d23")       // leading zero means 24 hour
    }

    @Test func notATime() {
        for bad in ["", "soon", "25:00", "13pm", "5:99", "0pm"] { #expect(KeepAwakeSchedules.parseTime(bad, now: now, calendar: cal) == nil, "\(bad)") }
    }

    @Test func typedSchedules() {
        #expect(KeepAwakeSchedules.parse("Monday to Friday from 09:00 to 17:00")?.days == Array(KeepAwakeSchedules.dayNames[0..<5]))
        #expect(KeepAwakeSchedules.parse("weekdays 9:00 to 17:30")?.to == "17:30")
        #expect(KeepAwakeSchedules.parse("weekdays 9:00 to 17:30")?.from == "09:00")
        #expect(KeepAwakeSchedules.parse("every day except Saturday and Sunday from 09:00 to 17:00")?.days == Array(KeepAwakeSchedules.dayNames[0..<5]))
        #expect(KeepAwakeSchedules.parse("weekends 10:00 to 12:00")?.days == ["saturday", "sunday"])
        #expect(KeepAwakeSchedules.parse("from 09:00 to 17:00")?.days.count == 7)
        #expect(KeepAwakeSchedules.parse("Monday, Wednesday 08:00 to 12:00")?.days == ["monday", "wednesday"])
        #expect(KeepAwakeSchedules.parse("Monday 09:00") == nil)                 // one time only
        #expect(KeepAwakeSchedules.parse("Monday 17:00 to 09:00") == nil)        // ends before it starts
        #expect(KeepAwakeSchedules.parse("every day except from 09:00 to 17:00") == nil)
    }

    @Test func activeWindow() {
        let weekdays = KeepAwakeSchedule(days: Array(KeepAwakeSchedules.dayNames[0..<5]), from: "09:00", to: "17:00")
        #expect(hm(KeepAwakeSchedules.activeWindowEnd([weekdays], now: now, calendar: cal)) == "17:00 d22")           // Thursday 14:00
        let early = cal.date(from: DateComponents(year: 2026, month: 10, day: 22, hour: 8, minute: 59))!
        #expect(KeepAwakeSchedules.activeWindowEnd([weekdays], now: early, calendar: cal) == nil)
        let atEnd = cal.date(from: DateComponents(year: 2026, month: 10, day: 22, hour: 17, minute: 0))!
        #expect(KeepAwakeSchedules.activeWindowEnd([weekdays], now: atEnd, calendar: cal) == nil)                    // the end is exclusive
        let saturday = cal.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 12, minute: 0))!
        #expect(KeepAwakeSchedules.activeWindowEnd([weekdays], now: saturday, calendar: cal) == nil)
        var off = weekdays; off.enabled = false
        #expect(KeepAwakeSchedules.activeWindowEnd([off], now: now, calendar: cal) == nil)
    }

    @Test func describing() {
        #expect(KeepAwakeSchedules.describe(days: KeepAwakeSchedules.dayNames) == "Every day")
        #expect(KeepAwakeSchedules.describe(days: Array(KeepAwakeSchedules.dayNames[0..<5])) == "Weekdays")
        #expect(KeepAwakeSchedules.describe(days: ["monday", "wednesday"]) == "Mon, Wed")
    }

    @Test func caffeinateArguments() {
        #expect(CaffeinateCommand.arguments(allowScreenSaver: false, seconds: nil, waitForPID: nil) == ["-di"])
        #expect(CaffeinateCommand.arguments(allowScreenSaver: true, seconds: 600, waitForPID: 42) == ["-i", "-t", "600", "-w", "42"])
    }

    @Test func settingsRoundTripAndTolerance() throws {
        var s = KeepAwakeSettings(); s.startOnLaunch = true
        s.schedules = [KeepAwakeSchedule(days: ["monday"], from: "09:00", to: "17:00")]
        let back = try JSONDecoder().decode(KeepAwakeSettings.self, from: JSONEncoder().encode(s))
        #expect(back == s)
        let old = try JSONDecoder().decode(KeepAwakeSettings.self, from: Data(#"{"stopOnLowBattery":false}"#.utf8))
        #expect(old.schedules.isEmpty && !old.startOnLaunch && !old.stopOnLowBattery)
        s.schedules.append(KeepAwakeSchedule(days: ["noday"], from: "09:00", to: "17:00"))
        #expect(s.clamped.schedules.count == 1)                                                          // an invalid window is dropped
    }
}


@Suite("Focus Dim following")
struct FocusDimFollowTests {
    @Test func firstWindowShowsAtOnce() {
        var f = DimFollower()
        #expect(f.update(candidate: 10, now: 0, settle: 0.2) == .commit(10))
        #expect(f.current == 10)
    }

    @Test func aFocusStealerForAMomentChangesNothing() {
        var f = DimFollower()
        _ = f.update(candidate: 10, now: 0, settle: 0.2)
        #expect(f.update(candidate: 99, now: 1.00, settle: 0.2) == .none)      // a prompt grabs the focus
        #expect(f.update(candidate: 99, now: 1.10, settle: 0.2) == .none)
        #expect(f.update(candidate: 10, now: 1.15, settle: 0.2) == .none)      // and gives it back
        #expect(f.current == 10)
        #expect(f.update(candidate: 10, now: 5, settle: 0.2) == .none)
    }

    @Test func aWindowThatStaysIsFollowed() {
        var f = DimFollower()
        _ = f.update(candidate: 10, now: 0, settle: 0.2)
        #expect(f.update(candidate: 20, now: 1.0, settle: 0.2) == .none)
        #expect(f.update(candidate: 20, now: 1.1, settle: 0.2) == .none)
        #expect(f.update(candidate: 20, now: 1.21, settle: 0.2) == .commit(20))
        #expect(f.current == 20)
    }

    @Test func changingYourMindRestartsTheWait() {
        var f = DimFollower()
        _ = f.update(candidate: 10, now: 0, settle: 0.2)
        _ = f.update(candidate: 20, now: 1.0, settle: 0.2)
        #expect(f.update(candidate: 30, now: 1.15, settle: 0.2) == .none)      // a different window: the clock starts again
        #expect(f.update(candidate: 30, now: 1.30, settle: 0.2) == .none)
        #expect(f.update(candidate: 30, now: 1.36, settle: 0.2) == .commit(30))
    }

    @Test func noSettleTimeFollowsAtOnce() {
        var f = DimFollower()
        _ = f.update(candidate: 10, now: 0, settle: 0)
        #expect(f.update(candidate: 20, now: 0.01, settle: 0) == .commit(20))
    }

    @Test func nothingToStandBehindIsAlsoSettled() {
        var f = DimFollower()
        _ = f.update(candidate: 10, now: 0, settle: 0.2)
        #expect(f.update(candidate: nil, now: 1, settle: 0.2) == .none)
        #expect(f.update(candidate: nil, now: 1.25, settle: 0.2) == .commit(nil))
    }

    @Test func transientApps() {
        #expect(FocusDimRules.isTransientApp(bundleID: "com.apple.SecurityAgent", regular: true))
        #expect(FocusDimRules.isTransientApp(bundleID: "com.example.launcher", regular: false))
        #expect(!FocusDimRules.isTransientApp(bundleID: "com.apple.Safari", regular: true))
        #expect(!FocusDimRules.isTransientApp(bundleID: nil, regular: true))
    }

    @Test func settingsTolerateOldConfigAndClamp() throws {
        let old = try JSONDecoder().decode(DesktopSettings.self, from: Data(#"{"dimStrength":0.4}"#.utf8))
        #expect(old.dimSettleSeconds == 0.15 && old.dimFadeSeconds == 0.3 && old.dimIgnoreSystemPrompts && old.dimStyle == .dim)
        var s = DesktopSettings(); s.dimSettleSeconds = 9; s.dimFadeSeconds = 0
        #expect(s.clamped.dimSettleSeconds == 1 && s.clamped.dimFadeSeconds == 0.05)
        s.dimBlurRadius = 99; #expect(s.clamped.dimBlurRadius == 30)
        #expect(old.dimBlurRadius == 4)
        let back = try JSONDecoder().decode(DesktopSettings.self, from: JSONEncoder().encode(DesktopSettings(dimStyle: .blur)))
        #expect(back.dimStyle == .blur)
    }
}

@Suite("Camera format choice")
struct CameraFormatChoiceTests {
    private typealias F = CameraFormatChoice.Format
    /// The Insta360 Link with portrait resolution on, as it reported itself.
    private let link: [F] = [
        F(width: 736, height: 1280, maxFrameRate: 60), F(width: 1080, height: 1920, maxFrameRate: 60), F(width: 1088, height: 1920, maxFrameRate: 60),
        F(width: 1280, height: 720, maxFrameRate: 60), F(width: 1280, height: 960, maxFrameRate: 60), F(width: 1920, height: 1080, maxFrameRate: 60),
        F(width: 1920, height: 1440, maxFrameRate: 60), F(width: 3840, height: 2160, maxFrameRate: 30),
    ]

    @Test func theLinkGetsALandscapeFormat() {
        let i = CameraFormatChoice.best(link)
        #expect(i == 3)                                   // 1280x720
        #expect(link[i!].isLandscape)
    }

    @Test func neverPortrait() {
        let onlyPortraitAndOne = [F(width: 1080, height: 1920, maxFrameRate: 60), F(width: 640, height: 480, maxFrameRate: 30)]
        #expect(CameraFormatChoice.best(onlyPortraitAndOne) == 1)             // the only landscape one, even though it is small
        #expect(CameraFormatChoice.best([F(width: 1080, height: 1920, maxFrameRate: 60), F(width: 736, height: 1280, maxFrameRate: 30)]) == nil)
        #expect(CameraFormatChoice.best([]) == nil)
    }

    @Test func prefersWideThenSmallestThatIsBigEnough() {
        let macbook = [F(width: 640, height: 480, maxFrameRate: 30), F(width: 1280, height: 720, maxFrameRate: 30), F(width: 1760, height: 1328, maxFrameRate: 30),
                       F(width: 1328, height: 1760, maxFrameRate: 30), F(width: 1920, height: 1080, maxFrameRate: 30)]
        #expect(CameraFormatChoice.best(macbook) == 1)
        let fourThreeAndWide = [F(width: 1280, height: 960, maxFrameRate: 30), F(width: 1920, height: 1080, maxFrameRate: 30)]
        #expect(CameraFormatChoice.best(fourThreeAndWide) == 1)               // 16:9 wins over a smaller 4:3
    }

    @Test func ignoresSlowFormats() {
        #expect(CameraFormatChoice.best([F(width: 1920, height: 1080, maxFrameRate: 5), F(width: 1280, height: 720, maxFrameRate: 30)]) == 1)
    }
}

@Suite("Keep Awake restore")
struct KeepAwakeRestoreTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aQuickRestartPutsItBack() {
        let untilOff = KeepAwakeRecord(lastSeen: now.addingTimeInterval(-120))
        #expect(KeepAwakeRestore.plan(untilOff, now: now) == .manual(seconds: nil))
        let timed = KeepAwakeRecord(endsAt: now.addingTimeInterval(1800), lastSeen: now.addingTimeInterval(-300))
        #expect(KeepAwakeRestore.plan(timed, now: now) == .manual(seconds: 1800))
        let app = KeepAwakeRecord(app: "Keynote", lastSeen: now.addingTimeInterval(-30))
        #expect(KeepAwakeRestore.plan(app, now: now) == .app("Keynote"))
    }

    @Test func aLongGapOrNothingStartsOff() {
        #expect(KeepAwakeRestore.plan(nil, now: now) == nil)
        #expect(KeepAwakeRestore.plan(KeepAwakeRecord(lastSeen: now.addingTimeInterval(-16 * 60)), now: now) == nil)      // beyond 15 minutes
        #expect(KeepAwakeRestore.plan(KeepAwakeRecord(lastSeen: now.addingTimeInterval(-14 * 60)), now: now) == .manual(seconds: nil))
    }

    @Test func aTimerThatHasRunOutIsNotRestored() {
        let over = KeepAwakeRecord(endsAt: now.addingTimeInterval(-10), lastSeen: now.addingTimeInterval(-60))
        #expect(KeepAwakeRestore.plan(over, now: now) == nil)
        let nearlyOver = KeepAwakeRecord(endsAt: now.addingTimeInterval(1), lastSeen: now.addingTimeInterval(-60))
        #expect(KeepAwakeRestore.plan(nearlyOver, now: now) == nil)
    }

    @Test func aClockSetBackwardsIsNotTrusted() {
        #expect(KeepAwakeRestore.plan(KeepAwakeRecord(lastSeen: now.addingTimeInterval(3600)), now: now) == nil)
    }

    @Test func recordRoundTrips() throws {
        let r = KeepAwakeRecord(app: "Zoom", endsAt: now.addingTimeInterval(60), lastSeen: now)
        let back = try JSONDecoder().decode(KeepAwakeRecord.self, from: JSONEncoder().encode(r))
        #expect(back == r)
    }
}
