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
