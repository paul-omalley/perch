import Foundation
import Testing
@testable import RemapperCore

@Suite("Smooth scrolling")
struct SmoothScrollTests {
    private func settings(smoothness: Double = 0.4, distance: Double = 1, acceleration: Double = 0, phases: Bool = false) -> SmoothScrollSettings {
        SmoothScrollSettings(enabled: true, smoothness: smoothness, distance: distance, acceleration: acceleration, usePhases: phases)
    }

    /// Run a scroller to rest at a fixed frame length, returning every step it sent and how many frames it took.
    private func run(_ scroller: inout SmoothScroller, _ s: SmoothScrollSettings, frame: TimeInterval = 1.0 / 120, limit: Int = 5000) -> (steps: [SmoothScroller.Step], frames: Int) {
        var steps: [SmoothScroller.Step] = [], frames = 0
        while scroller.isActive && frames < limit {
            if let step = scroller.tick(dt: frame, settings: s) { steps.append(step) }
            frames += 1
        }
        return (steps, frames)
    }

    @Test func oneClickTravelsItsDistanceExactlyThenStops() {
        var s = SmoothScroller(); let cfg = settings()
        s.addClick(vertical: 1, at: 0, settings: cfg)
        let (steps, frames) = run(&s, cfg)
        let total = steps.map(\.dy).reduce(0, +)
        #expect(abs(total - 60) <= 1)                         // a click is 60 pixels at the default distance
        #expect(steps.allSatisfy { $0.dx == 0 })
        #expect(!s.isActive && frames < 5000)
    }

    @Test func itEasesOutInsteadOfMovingAtAConstantRate() {
        var s = SmoothScroller(); let cfg = settings(smoothness: 0.6, distance: 3)
        s.addClick(vertical: 1, at: 0, settings: cfg)
        let moves = run(&s, cfg).steps.filter { $0.phase != .ended }.map(\.dy)
        #expect(moves.count > 20)                             // spread over many frames, not one jump
        #expect(moves.first! > moves[moves.count / 2])        // it starts quick...
        #expect(moves[moves.count / 2] >= moves.last!)        // ...and slows to a stop
        #expect(moves.allSatisfy { $0 >= 0 })                 // never backwards
    }

    @Test func aFloatierGlideTakesLongerButGoesTheSameDistance() {
        func total(_ smoothness: Double) -> (Int, Int) {
            var s = SmoothScroller(); let cfg = settings(smoothness: smoothness)
            s.addClick(vertical: 1, at: 0, settings: cfg)
            let r = run(&s, cfg); return (r.steps.map(\.dy).reduce(0, +), r.frames)
        }
        let snappy = total(0), floaty = total(1)
        #expect(floaty.1 > snappy.1 * 3)
        #expect(abs(snappy.0 - floaty.0) <= 1)
        #expect(SmoothScrollSettings(smoothness: 0).glideSeconds < SmoothScrollSettings(smoothness: 1).glideSeconds)
    }

    @Test func theResultDoesNotDependOnTheFrameRate() {
        func total(frame: TimeInterval) -> Int {
            var s = SmoothScroller(); let cfg = settings(distance: 2)
            s.addClick(vertical: -3, at: 0, settings: cfg)
            return run(&s, cfg, frame: frame).steps.map(\.dy).reduce(0, +)
        }
        #expect(abs(total(frame: 1.0 / 60) - total(frame: 1.0 / 240)) <= 1)
        #expect(abs(total(frame: 1.0 / 120) - (-360)) <= 1)   // 3 clicks x 60 px x 2
    }

    @Test func distanceScalesTheClick() {
        var s = SmoothScroller(); let cfg = settings(distance: 2.5)
        s.addClick(vertical: 1, at: 0, settings: cfg)
        #expect(abs(run(&s, cfg).steps.map(\.dy).reduce(0, +) - 150) <= 1)
    }

    @Test func clicksAddUpAndKeepTheirDirection() {
        var s = SmoothScroller(); let cfg = settings()
        for i in 0..<4 { s.addClick(vertical: -1, at: Double(i) * 0.5, settings: cfg) }   // slow clicks: no boost
        #expect(abs(run(&s, cfg).steps.map(\.dy).reduce(0, +) + 240) <= 1)
    }

    @Test func turningRoundAnswersAtOnce() {
        var s = SmoothScroller(); let cfg = settings(smoothness: 1)
        s.addClick(vertical: 5, at: 0, settings: cfg)
        for _ in 0..<10 { _ = s.tick(dt: 1.0 / 120, settings: cfg) }
        s.addClick(vertical: -1, at: 0.1, settings: cfg)           // the other way
        let rest = run(&s, cfg).steps
        #expect(rest.map(\.dy).reduce(0, +) <= 0)                  // what was left going down is gone: it only goes up now
        #expect(rest.filter { $0.phase != .ended }.allSatisfy { $0.dy <= 0 })
    }

    @Test func fastSpinsTravelFurtherWhenAccelerationIsOn() {
        func total(acceleration: Double, gap: Double) -> Int {
            var s = SmoothScroller(); let cfg = settings(acceleration: acceleration)
            for i in 0..<10 { s.addClick(vertical: 1, at: Double(i) * gap, settings: cfg) }
            return run(&s, cfg).steps.map(\.dy).reduce(0, +)
        }
        let fastOn = total(acceleration: 1, gap: 0.03), fastOff = total(acceleration: 0, gap: 0.03)
        let slowOn = total(acceleration: 1, gap: 0.5)
        #expect(fastOff == 600)
        #expect(fastOn > fastOff * 2)                              // ten fast clicks go much further
        #expect(abs(slowOn - 600) <= 1)                            // slow, deliberate clicks never do
    }

    @Test func eachDirectionGlidesOnItsOwn() {
        var s = SmoothScroller(); let cfg = settings()
        s.addClick(vertical: 2, horizontal: -1, at: 0, settings: cfg)
        let steps = run(&s, cfg).steps
        #expect(abs(steps.map(\.dy).reduce(0, +) - 120) <= 1)
        #expect(abs(steps.map(\.dx).reduce(0, +) + 60) <= 1)
    }

    @Test func phasesBeginChangeThenEndOnce() {
        var s = SmoothScroller(); let cfg = settings(phases: true)
        s.addClick(vertical: 1, at: 0, settings: cfg)
        let steps = run(&s, cfg).steps
        #expect(steps.first?.phase == .began)
        #expect(steps.last?.phase == .ended && steps.last?.dy == 0 && steps.last?.dx == 0)
        #expect(steps.filter { $0.phase == .began }.count == 1 && steps.filter { $0.phase == .ended }.count == 1)
        #expect(steps.dropFirst().dropLast().allSatisfy { $0.phase == .changed })
        // A new click after it has finished starts a new gesture.
        s.addClick(vertical: 1, at: 5, settings: cfg)
        #expect(run(&s, cfg).steps.first?.phase == .began)
    }

    @Test func aClickDuringTheGlideContinuesTheSameGesture() {
        var s = SmoothScroller(); let cfg = settings(smoothness: 1)
        s.addClick(vertical: 1, at: 0, settings: cfg)
        for _ in 0..<5 { _ = s.tick(dt: 1.0 / 120, settings: cfg) }
        s.addClick(vertical: 1, at: 0.05, settings: cfg)
        let steps = run(&s, cfg).steps
        #expect(steps.filter { $0.phase == .began }.isEmpty)
        #expect(steps.filter { $0.phase == .ended }.count == 1)
    }

    @Test func aBurstCannotQueueAnUnstoppableRun() {
        var s = SmoothScroller(); let cfg = settings(distance: 3, acceleration: 1)
        for i in 0..<500 { s.addClick(vertical: 1, at: Double(i) * 0.01, settings: cfg) }
        let total = run(&s, cfg).steps.map(\.dy).reduce(0, +)
        #expect(total <= Int(SmoothScroller.queueLimit) + 2)
    }

    @Test func cancelStopsEverything() {
        var s = SmoothScroller(); let cfg = settings()
        s.addClick(vertical: 3, at: 0, settings: cfg)
        _ = s.tick(dt: 0.01, settings: cfg)
        s.cancel()
        #expect(!s.isActive && s.tick(dt: 0.01, settings: cfg) == nil)
    }

    @Test func nothingHappensWithoutClicksAndSettingsSurviveStorage() throws {
        var s = SmoothScroller()
        #expect(s.tick(dt: 0.01, settings: settings()) == nil && !s.isActive)
        let saved = SmoothScrollSettings(enabled: true, smoothness: 0.7, distance: 1.5, acceleration: 0.2, usePhases: true)
        let again = try JSONDecoder().decode(SmoothScrollSettings.self, from: JSONEncoder().encode(saved))
        #expect(again == saved)
        var device = DeviceSettings(); device.smoothScroll = saved
        #expect(!device.isEmpty)
        #expect(try JSONDecoder().decode(DeviceSettings.self, from: JSONEncoder().encode(device)).smoothScroll == saved)
    }
}

@Suite("Hardware writes")
struct HardwareWriteTests {
    private let on = SmoothScrollSettings(enabled: true)

    @Test func aSoftwareOnlySettingNeverTouchesTheHardware() {
        let before: [String: DeviceSettings] = ["mx": DeviceSettings(wheelMode: .freeSpin), "super": DeviceSettings(triggerHaptics: [3, 3])]
        var after = before
        after["super"]?.smoothScroll = on
        after["mx"]?.reverseVerticalScroll = true
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: before, to: after).isEmpty)       // nothing to send to anything
        // Switching smooth scrolling on for a mouse that has no other settings does not even make it a device to write to.
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: [:], to: ["new": DeviceSettings(smoothScroll: on)]).isEmpty)
    }

    @Test func onlyTheDeviceThatChangedIsWritten() {
        let before: [String: DeviceSettings] = ["mx": DeviceSettings(wheelMode: .freeSpin), "super": DeviceSettings(triggerHaptics: [3, 3]), "spot": DeviceSettings(hapticsEnabled: true)]
        var after = before
        after["super"]?.triggerHaptics = [4, 4]
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: before, to: after) == ["super"])
        after["mx"]?.dpi = 1600
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: before, to: after) == ["super", "mx"])
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: before, to: before).isEmpty)
    }

    @Test func aNewDeviceWithRealSettingsIsWrittenAndAClearedOneIsNot() {
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: [:], to: ["a": DeviceSettings(dpi: 800)]) == ["a"])
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: ["a": DeviceSettings(dpi: 800)], to: [:]).isEmpty)     // nothing left to say
        // A hardware setting changing alongside a software one still counts.
        var mixed = DeviceSettings(dpi: 800); mixed.smoothScroll = on
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: ["a": DeviceSettings(dpi: 400)], to: ["a": mixed]) == ["a"])
        // And the scroll direction choice is a hardware setting for devices that flip it themselves.
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: [:], to: ["a": DeviceSettings(scrollDirection: .natural)]) == ["a"])
        #expect(!DeviceSettings(dpi: 800).hardwareSettings.isEmpty && DeviceSettings(smoothScroll: on).hardwareSettings.isEmpty)
    }
}
