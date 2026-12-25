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

    // MARK: Release-velocity estimator

    /// Evenly spaced samples: `count` of them `step` seconds apart, moving (`stepX`, `stepY`) per sample.
    private func samples(count: Int, from t0: Double = 0, step: Double = 0.01, x0: Double = 0, y0: Double = 0,
                         stepX: Double, stepY: Double = 0, pinned: Bool = false,
                         fingers: (Int) -> Bool = { _ in true }) -> [MotionSample] {
        (0..<count).map { i in
            MotionSample(x: pinned ? x0 : x0 + stepX * Double(i), y: pinned ? y0 : y0 + stepY * Double(i),
                         dx: stepX, dy: stepY, time: t0 + step * Double(i), fingersDown: fingers(i))
        }
    }

    @Test func steadyFlickGivesReleaseSpeed() throws {
        var e = ReleaseVelocityEstimator()
        for s in samples(count: 12, stepX: 100) { e.add(s) }       // 100 px per 10 ms
        let v = try #require(e.release(now: 0.11))
        #expect(abs(v.vx - 10_000) <= 500)
        #expect(abs(v.vy) < 1e-6)
        #expect(v.touched && !v.captured)
        #expect(abs(v.age) < 0.001)
    }

    @Test func fastStartSlowEndUsesRecentMotion() throws {
        var e = ReleaseVelocityEstimator()
        for s in samples(count: 10, stepX: 100) { e.add(s) }        // fast: 10000 px/s up to x = 900 at t = 0.09
        for s in samples(count: 12, from: 0.10, x0: 905, stepX: 5) { e.add(s) }   // then slow: 500 px/s
        let v = try #require(e.release(now: 0.21))
        #expect(v.vx > 400 && v.vx < 700)
    }

    @Test func stalePauseReportsLargeAge() throws {
        var e = ReleaseVelocityEstimator()
        for s in samples(count: 6, stepX: 100) { e.add(s) }         // newest sample at t = 0.05
        let v = try #require(e.release(now: 0.30))
        #expect(abs(v.age - 0.25) < 1e-9)
        #expect(v.age > 0.08)                                       // beyond Coast's stale-sample cut-off
    }

    @Test func mixedContactMajorityVote() throws {
        func touched(down: Int) throws -> Bool {
            var e = ReleaseVelocityEstimator()
            for s in samples(count: 6, stepX: 10, fingers: { $0 < down }) { e.add(s) }   // all six inside the window
            return try #require(e.release(now: 0.06)).touched
        }
        #expect(try touched(down: 4))       // 4 of 6 under contact
        #expect(try touched(down: 3))       // an exact tie counts as touched, as in Coast
        #expect(try touched(down: 2) == false)
        #expect(try touched(down: 0) == false)
    }

    @Test func pinnedPositionWithMovingDeltasIsCaptured() throws {
        var e = ReleaseVelocityEstimator()
        // An app has grabbed the mouse: the position never moves but the deltas keep reporting motion.
        for s in samples(count: 12, x0: 500, y0: 300, stepX: 40, stepY: -20, pinned: true) { e.add(s) }
        let v = try #require(e.release(now: 0.11))
        #expect(v.captured)
        #expect(abs(v.vx - 4_000) <= 300)
        #expect(abs(v.vy + 2_000) <= 200)
    }

    @Test func positionAgreeingWithDeltasIsNotCaptured() throws {
        var e = ReleaseVelocityEstimator()
        for s in samples(count: 12, stepX: 40, stepY: -20) { e.add(s) }
        let v = try #require(e.release(now: 0.11))
        #expect(!v.captured)
        #expect(abs(v.vx - 4_000) <= 300)
    }

    @Test func tinyDeltaMotionIsNeverCaptured() throws {
        var e = ReleaseVelocityEstimator()
        // Deltas under 120 px/s (Coast's 1 px per frame at 120 Hz) are noise, not a grabbed mouse.
        for s in samples(count: 12, x0: 500, y0: 300, stepX: 0.5, pinned: true) { e.add(s) }
        let v = try #require(e.release(now: 0.11))
        #expect(!v.captured)
        #expect(abs(v.vx) < 1e-9)
    }

    @Test func batchedEventsCannotInflateSpeed() throws {
        var e = ReleaseVelocityEstimator()
        // Event timestamps say 100 px in 10 ms, but the samples were all processed within 2 ms of each other.
        // The larger of the two elapsed times is used, so the speed follows the event clock here.
        for i in 0..<6 {
            e.add(MotionSample(x: 100 * Double(i), y: 0, dx: 100, dy: 0, time: 0.01 * Double(i),
                               fingersDown: true, processedTime: 0.0004 * Double(i)))
        }
        let v = try #require(e.release(now: 0.002))
        #expect(abs(v.vx - 10_000) <= 500)
        // And the other way round: event stamps bunched up, processing spread out.
        var f = ReleaseVelocityEstimator()
        for i in 0..<6 {
            f.add(MotionSample(x: 100 * Double(i), y: 0, dx: 100, dy: 0, time: 0.0004 * Double(i),
                               fingersDown: true, processedTime: 0.01 * Double(i)))
        }
        let w = try #require(f.release(now: 0.05))
        #expect(abs(w.vx - 10_000) <= 500)
    }

    @Test func gapClearsBuffer() {
        var e = ReleaseVelocityEstimator()
        for s in samples(count: 6, stepX: 100) { e.add(s) }
        #expect(e.release(now: 0.06) != nil)
        e.noteGap(wallDelta: 5, monotonicDelta: 0.1)               // a 5 s wall jump against 0.1 s monotonic: a sleep
        #expect(e.release(now: 0.06) == nil)
    }

    @Test func gapClearsBufferAfterSleep() {
        var e = ReleaseVelocityEstimator()
        for s in samples(count: 6, stepX: 100) { e.add(s) }
        e.noteGap(wallDelta: 30, monotonicDelta: 0.01)
        #expect(e.release(now: 0.06) == nil)
    }

    @Test func agreeingClocksKeepTheBuffer() {
        var e = ReleaseVelocityEstimator()
        for s in samples(count: 6, stepX: 100) { e.add(s) }
        e.noteGap(wallDelta: 0.5, monotonicDelta: 0.01)            // difference 0.49: not past the 0.5 s threshold
        e.noteGap(wallDelta: 3, monotonicDelta: 2.6)               // a long but honest pause is not a sleep
        #expect(e.release(now: 0.06) != nil)
    }

    @Test func resetClears() {
        var e = ReleaseVelocityEstimator()
        for s in samples(count: 6, stepX: 100) { e.add(s) }
        e.reset()
        #expect(e.release(now: 0.06) == nil)
        for s in samples(count: 3, from: 1, stepX: 100) { e.add(s) }   // and it keeps working afterwards
        #expect(e.release(now: 1.03) != nil)
    }

    @Test func singleSampleIsNil() {
        var e = ReleaseVelocityEstimator()
        #expect(e.release(now: 0) == nil)
        e.add(MotionSample(x: 0, y: 0, dx: 1, dy: 0, time: 0, fingersDown: true))
        #expect(e.release(now: 0.01) == nil)
    }

    @Test func historyIsCappedAndTwoSamplesStillWorkOutsideTheWindow() throws {
        var e = ReleaseVelocityEstimator(window: 0.08, historyLength: 4)
        for s in samples(count: 40, stepX: 100) { e.add(s) }       // only the newest four are kept
        let v = try #require(e.release(now: 0.40))
        #expect(abs(v.vx - 10_000) <= 500)
        // Two samples further apart than the window: the newest pair is used rather than nothing.
        var g = ReleaseVelocityEstimator()
        g.add(MotionSample(x: 0, y: 0, dx: 0, dy: 0, time: 0, fingersDown: true))
        g.add(MotionSample(x: 100, y: 0, dx: 100, dy: 0, time: 0.5, fingersDown: true))
        let w = try #require(g.release(now: 0.5))
        #expect(abs(w.vx - 200) < 1e-6)
    }

    // MARK: Launch policy

    private let cleanVelocity = ReleaseVelocity(vx: 3_000, vy: -1_000, captured: false, touched: true, age: 0.01)
    private let cleanContext = LaunchContext(padLive: true, fingersDown: false, buttonHeld: false,
                                             secondsSinceMouseMotion: 5, appDisabled: false, busy: false)
    private var enabledCursor: CursorMomentum { CursorMomentum(enabled: true) }

    @Test func launchesOnCleanFlick() throws {
        let l = try #require(CoastLaunchPolicy.launch(cleanVelocity, cleanContext, enabledCursor))
        #expect(l.vx == 3_000 && l.vy == -1_000)
    }

    @Test func palmRestingWhileMouseMovesNeverLaunches() {
        // A palm on the pad can look like a flick while a real mouse is moving the pointer. Recent mouse motion vetoes.
        var c = cleanContext
        c.secondsSinceMouseMotion = 0.05
        #expect(CoastLaunchPolicy.launch(cleanVelocity, c, enabledCursor) == nil)
        c.secondsSinceMouseMotion = 0.249
        #expect(CoastLaunchPolicy.launch(cleanVelocity, c, enabledCursor) == nil)
        c.secondsSinceMouseMotion = 0.25
        #expect(CoastLaunchPolicy.launch(cleanVelocity, c, enabledCursor) != nil)
    }

    @Test func noLaunchWhileButtonHeld() {
        var c = cleanContext
        c.buttonHeld = true
        #expect(CoastLaunchPolicy.launch(cleanVelocity, c, enabledCursor) == nil)
    }

    @Test func noLaunchWithStalePad() {
        var c = cleanContext
        c.padLive = false
        #expect(CoastLaunchPolicy.launch(cleanVelocity, c, enabledCursor) == nil)
        // The velocity itself being stale (the pointer paused before the lift) also never launches.
        var old = cleanVelocity
        old.age = 0.121
        #expect(CoastLaunchPolicy.launch(old, cleanContext, enabledCursor) == nil)
        old.age = 0.12
        #expect(CoastLaunchPolicy.launch(old, cleanContext, enabledCursor) != nil)
    }

    @Test func noLaunchWhenPausedOrAppDisabledOrBusyOrTouchedOrFingersDown() {
        var c = cleanContext
        c.appDisabled = true
        #expect(CoastLaunchPolicy.launch(cleanVelocity, c, enabledCursor) == nil)
        c = cleanContext; c.busy = true
        #expect(CoastLaunchPolicy.launch(cleanVelocity, c, enabledCursor) == nil)
        c = cleanContext; c.fingersDown = true
        #expect(CoastLaunchPolicy.launch(cleanVelocity, c, enabledCursor) == nil)
        var notTouched = cleanVelocity
        notTouched.touched = false
        #expect(CoastLaunchPolicy.launch(notTouched, cleanContext, enabledCursor) == nil)
        #expect(CoastLaunchPolicy.launch(nil, cleanContext, enabledCursor) == nil)
    }

    @Test func highSensitivityAcceptsGentlerFlick() {
        let gentle = ReleaseVelocity(vx: 600, vy: 0, captured: false, touched: true, age: 0.01)
        var low = enabledCursor, high = enabledCursor
        low.tuning.sensitivity = 0.1
        high.tuning.sensitivity = 0.9
        #expect(CoastLaunchPolicy.launch(gentle, cleanContext, low) == nil)
        #expect(CoastLaunchPolicy.launch(gentle, cleanContext, high) != nil)
        // The minimum falls steadily as sensitivity rises.
        #expect(CoastLaunchPolicy.minimumSpeed(sensitivity: 0) > CoastLaunchPolicy.minimumSpeed(sensitivity: 0.5))
        #expect(CoastLaunchPolicy.minimumSpeed(sensitivity: 0.5) > CoastLaunchPolicy.minimumSpeed(sensitivity: 1))
        // Coast's 20 px per frame (Low) to 2 (High), at 120 frames per second.
        #expect(abs(CoastLaunchPolicy.minimumSpeed(sensitivity: 0) - 2_400) < 1e-6)
        #expect(abs(CoastLaunchPolicy.minimumSpeed(sensitivity: 1) - 240) < 1e-6)
    }

    @Test func capsAbsurdSpeed() {
        // Faster than any human flick is a glitch (a jump, a captured-mouse blip), not a launch.
        let absurd = ReleaseVelocity(vx: CoastLaunchPolicy.maximumSpeed + 1, vy: 0, captured: false, touched: true, age: 0.01)
        #expect(CoastLaunchPolicy.launch(absurd, cleanContext, enabledCursor) == nil)
        let top = ReleaseVelocity(vx: CoastLaunchPolicy.maximumSpeed, vy: 0, captured: false, touched: true, age: 0.01)
        #expect(CoastLaunchPolicy.launch(top, cleanContext, enabledCursor) != nil)
        // The speed is the length of the vector, not one axis.
        let diagonal = ReleaseVelocity(vx: 60_000, vy: 60_000, captured: false, touched: true, age: 0.01)
        #expect(CoastLaunchPolicy.launch(diagonal, cleanContext, enabledCursor) == nil)
    }

    @Test func disabledNeverLaunches() {
        var s = enabledCursor
        s.enabled = false
        #expect(CoastLaunchPolicy.launch(cleanVelocity, cleanContext, s) == nil)
        // Out-of-range or non-numeric sensitivity must not crash or launch from nothing.
        var odd = enabledCursor
        odd.tuning.sensitivity = .nan
        let still = ReleaseVelocity(vx: 0, vy: 0, captured: false, touched: true, age: 0.01)
        #expect(CoastLaunchPolicy.launch(still, cleanContext, odd) == nil)
    }

    // MARK: Config plumbing

    private var onMomentum: MomentumSettings {
        var m = MomentumSettings()
        m.cursor.enabled = true; m.cursor.edge = .bounce
        m.scroll.enabled = true; m.scroll.tuning = .preset(.silky)
        m.disabledApps = ["com.apple.Terminal"]
        return m
    }

    @Test func deviceMomentumRoundTripsInConfig() throws {
        var c = AppConfig(bindings: [])
        c.setDeviceSettings(DeviceSettings(momentum: onMomentum), for: .trackpad)
        c.sharedWheel.momentum = onMomentum
        let back = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(back == c)
        #expect(back.deviceSettings(for: .trackpad).momentum == onMomentum)
        #expect(back.sharedWheel.momentum == onMomentum)
        // A device that chose only momentum is not "empty", so it is kept rather than dropped.
        #expect(DeviceSettings(momentum: onMomentum).isEmpty == false)
        #expect(SharedWheelSettings(momentum: onMomentum).isEmpty == false)
        #expect(DeviceSettings().isEmpty && SharedWheelSettings().isEmpty)
    }

    @Test func momentumDoesNotCountAsHardwareSetting() {
        let old = [DeviceKind.mxMaster3S.rawValue: DeviceSettings(dpi: 1600)]
        // Changing only momentum on a device that already has hardware settings: nothing to write.
        var changed = old
        changed[DeviceKind.mxMaster3S.rawValue]?.momentum = onMomentum
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: old, to: changed).isEmpty)
        // A device with only momentum has nothing to send either.
        let onlyMomentum = [DeviceKind.trackpad.rawValue: DeviceSettings(momentum: onMomentum)]
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: [:], to: onlyMomentum).isEmpty)
        #expect(DeviceSettings(momentum: onMomentum).hardwareSettings.momentum == nil)
        // A real hardware change still goes through.
        var dpiChanged = changed
        dpiChanged[DeviceKind.mxMaster3S.rawValue]?.dpi = 3200
        #expect(DeviceSettings.devicesNeedingHardwareUpdate(from: changed, to: dpiChanged) == [DeviceKind.mxMaster3S.rawValue])
    }

    @Test func trackpadIgnoresSharedWheelMomentum() {
        var c = AppConfig(bindings: [])
        c.sharedWheel.momentum = onMomentum
        #expect(c.momentum(for: .trackpad) == MomentumSettings())
        // Its own choice still wins.
        var own = MomentumSettings()
        own.cursor.enabled = true
        c.setDeviceSettings(DeviceSettings(momentum: own), for: .trackpad)
        #expect(c.momentum(for: .trackpad) == own)
    }

    @Test func mouseFallsBackToSharedWheel() {
        var c = AppConfig(bindings: [])
        #expect(c.momentum(for: .mxMaster3S) == MomentumSettings())
        c.sharedWheel.momentum = onMomentum
        #expect(c.momentum(for: .mxMaster3S) == onMomentum)
        // A mouse that made its own choice keeps it.
        var own = MomentumSettings()
        own.scroll.enabled = true
        c.setDeviceSettings(DeviceSettings(momentum: own), for: .mxMaster3S)
        #expect(c.momentum(for: .mxMaster3S) == own)
        #expect(c.momentum(for: .proX2Superstrike) == onMomentum)
    }

    @Test func oldConfigWithoutMomentumDecodes() throws {
        var c = AppConfig(bindings: [])
        c.setDeviceSettings(DeviceSettings(dpi: 1600, smoothScroll: SmoothScrollSettings(enabled: true)), for: .mxMaster3S)
        c.sharedWheel.scrollDirection = .natural
        let data = try ConfigStore.encode(c)
        // The file as an earlier build wrote it: no momentum key anywhere.
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("momentum") == false)
        let back = try ConfigStore.decode(data)
        #expect(back == c)
        #expect(back.deviceSettings(for: .mxMaster3S).momentum == nil)
        #expect(back.sharedWheel.momentum == nil)
        #expect(back.momentum(for: .mxMaster3S) == MomentumSettings())
    }

    // MARK: Glide physics

    /// Runs a glide to the end at a fixed tick rate and returns the whole-pixel distance and how many ticks it took.
    private func run(_ glide: inout MomentumGlide, hz: Double, maxSeconds: Double = 60) -> (dx: Int, dy: Int, ticks: Int) {
        var dx = 0, dy = 0, ticks = 0
        let dt = 1 / hz
        while ticks < Int(maxSeconds * hz), let step = glide.tick(dt: dt) { dx += step.dx; dy += step.dy; ticks += 1 }
        return (dx, dy, ticks)
    }

    @Test func distanceIndependentOfTickSize() {
        let tuning = MomentumTuning(preset: .custom, glide: 0.6, firmness: 0.5, sensitivity: 0.7)
        var slow = MomentumGlide(tuning: tuning), fast = MomentumGlide(tuning: tuning)
        slow.launch(vx: 2400, vy: -900); fast.launch(vx: 2400, vy: -900)
        let a = run(&slow, hz: 60), b = run(&fast, hz: 240)
        #expect(a.dx > 1000)
        #expect(abs(Double(a.dx - b.dx)) <= Double(a.dx) * 0.01)
        #expect(abs(Double(a.dy - b.dy)) <= abs(Double(a.dy)) * 0.01)
    }

    @Test func higherGlideTravelsFurther() {
        var distances: [Int] = []
        for glide in [0.0, 0.5, 1.0] {
            var g = MomentumGlide(tuning: MomentumTuning(preset: .custom, glide: glide, firmness: 0.3, sensitivity: 0.7))
            g.launch(vx: 1500, vy: 0)
            distances.append(run(&g, hz: 120).dx)
        }
        #expect(distances[0] < distances[1] && distances[1] < distances[2])
    }

    @Test func firmnessEndsTailSooner() {
        var soft = MomentumGlide(tuning: MomentumTuning(preset: .custom, glide: 0.8, firmness: 0, sensitivity: 0.7))
        var firm = MomentumGlide(tuning: MomentumTuning(preset: .custom, glide: 0.8, firmness: 1, sensitivity: 0.7))
        soft.launch(vx: 2000, vy: 0); firm.launch(vx: 2000, vy: 0)
        let s = run(&soft, hz: 120), f = run(&firm, hz: 120)
        #expect(f.ticks < s.ticks)
        #expect(f.dx < s.dx)
        // A firm stop is a handful of seconds at most, where the lazy tail drifts on for many.
        #expect(Double(f.ticks) / 120 < 3)
    }

    @Test func fractionIsCarriedNotLost() {
        let tuning = MomentumTuning(preset: .custom, glide: 1, firmness: 0, sensitivity: 0.7)
        // 30 px/s is half a pixel per 60 Hz tick. Truncating each tick would move nothing at all.
        var g = MomentumGlide(tuning: tuning)
        g.launch(vx: 30, vy: 0)
        var total = 0
        for _ in 0..<60 { total += g.tick(dt: 1.0 / 60)?.dx ?? 0 }
        #expect(total >= 23 && total <= 26)   // 30 * (1 - e^-0.4) / 0.4 is about 24.7
        // The same second in coarser ticks lands within a pixel, so nothing is lost to rounding.
        var coarse = MomentumGlide(tuning: tuning)
        coarse.launch(vx: 30, vy: 0)
        var coarseTotal = 0
        for _ in 0..<20 { coarseTotal += coarse.tick(dt: 0.05)?.dx ?? 0 }
        #expect(abs(total - coarseTotal) <= 1)
    }

    @Test func impulseAgainstDirectionReversesAtOnce() {
        var g = MomentumGlide(tuning: MomentumTuning())
        g.launch(vx: 1000, vy: 0)
        g.addImpulse(vx: 400, vy: 0)
        #expect(g.velocity.x == 1400)
        g.addImpulse(vx: -1000, vy: 0)
        #expect(g.velocity.x == 400)
        g.addImpulse(vx: -1500, vy: 0)
        #expect(g.velocity.x == -1100)
        #expect(g.isActive)
        let step = g.tick(dt: 1.0 / 60)
        #expect((step?.dx ?? 0) < 0)
        // An impulse on an idle glide starts one.
        var idle = MomentumGlide(tuning: MomentumTuning())
        idle.addImpulse(vx: 0, vy: 600)
        #expect(idle.isActive && idle.velocity.y == 600)
    }

    @Test func cancelStopsImmediately() {
        var g = MomentumGlide(tuning: MomentumTuning())
        g.launch(vx: 1500, vy: 1500)
        _ = g.tick(dt: 1.0 / 60)
        g.cancel()
        #expect(g.isActive == false)
        #expect(g.velocity.x == 0 && g.velocity.y == 0)
        #expect(g.tick(dt: 1.0 / 60) == nil)
    }

    @Test func stalledTickIsCapped() {
        let tuning = MomentumTuning()
        var stalled = MomentumGlide(tuning: tuning), capped = MomentumGlide(tuning: tuning)
        stalled.launch(vx: 3000, vy: -1000); capped.launch(vx: 3000, vy: -1000)
        let a = stalled.tick(dt: 2), b = capped.tick(dt: MomentumGlide.maxTick)
        #expect(a?.dx == b?.dx && a?.dy == b?.dy)
        #expect(stalled.velocity.x == capped.velocity.x)
        // Nonsense time never moves the cursor or breaks the glide.
        var odd = MomentumGlide(tuning: tuning)
        odd.launch(vx: 500, vy: 0)
        #expect(odd.tick(dt: -1)?.dx == 0)
        #expect(odd.tick(dt: .nan)?.dx == 0)
        #expect(odd.isActive)
    }

    @Test func endsBelowMinSpeed() {
        var g = MomentumGlide(tuning: MomentumTuning(preset: .custom, glide: 0.6, firmness: 0, sensitivity: 0.7))
        g.launch(vx: 1200, vy: 0)
        var lastSpeed = Double.infinity
        var ticks = 0
        while g.isActive, ticks < 100_000 {
            _ = g.tick(dt: 1.0 / 120); ticks += 1
            lastSpeed = hypot(g.velocity.x, g.velocity.y)
        }
        #expect(g.isActive == false)
        #expect(ticks < 100_000)
        #expect(lastSpeed < MomentumGlide.minimumSpeed || lastSpeed == 0)
        #expect(g.tick(dt: 1.0 / 120) == nil)
        // A launch that is already too slow never starts.
        var slow = MomentumGlide(tuning: MomentumTuning())
        slow.launch(vx: MomentumGlide.minimumSpeed / 2, vy: 0)
        #expect(slow.isActive == false)
    }

    @Test func diagonalGlideKeepsItsDirection() {
        var g = MomentumGlide(tuning: MomentumTuning(preset: .custom, glide: 0.6, firmness: 1, sensitivity: 0.7))
        g.launch(vx: 2000, vy: 1000)
        let r = run(&g, hz: 120)
        #expect(abs(Double(r.dx) / Double(r.dy) - 2) < 0.05)
    }

    // MARK: Screen edges

    private let screen = [CGRect(x: 0, y: 0, width: 1000, height: 800)]

    @Test func slideDropsPinnedAxisKeepsOther() {
        let r = MomentumEdgeRules.resolve(position: CGPoint(x: 995, y: 400), step: CGVector(dx: 20, dy: 6),
                                          velocity: CGVector(dx: 1200, dy: 360), bounds: screen, mode: .slide)
        #expect(r.position.x == 999)               // held at the edge, Geometry.clamp's one point inset
        #expect(r.position.y == 406)
        #expect(r.velocity.dx == 0)
        #expect(r.velocity.dy == 360)
    }

    @Test func bounceReversesAxisWithLoss() {
        let r = MomentumEdgeRules.resolve(position: CGPoint(x: 5, y: 400), step: CGVector(dx: -20, dy: 6),
                                          velocity: CGVector(dx: -1200, dy: 360), bounds: screen, mode: .bounce)
        #expect(r.position.x == 0)
        let kept = CGFloat(1200 * MomentumEdgeRules.bounceRetention)
        #expect(r.velocity.dx == kept)
        #expect(r.velocity.dy == 360)
        #expect(MomentumEdgeRules.bounceRetention > 0 && MomentumEdgeRules.bounceRetention < 1)
    }

    @Test func crossesGapBetweenAdjacentDisplays() {
        let two = [CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 1000, y: 0, width: 1000, height: 800)]
        let v = CGVector(dx: 1500, dy: 0)
        let r = MomentumEdgeRules.resolve(position: CGPoint(x: 995, y: 300), step: CGVector(dx: 25, dy: 0), velocity: v, bounds: two, mode: .slide)
        #expect(r.position == CGPoint(x: 1020, y: 300))
        #expect(r.velocity == v)
        let bounce = MomentumEdgeRules.resolve(position: CGPoint(x: 995, y: 300), step: CGVector(dx: 25, dy: 0), velocity: v, bounds: two, mode: .bounce)
        #expect(bounce.position == CGPoint(x: 1020, y: 300))
        #expect(bounce.velocity == v)
        // The far end of the layout is still an edge.
        let end = MomentumEdgeRules.resolve(position: CGPoint(x: 1995, y: 300), step: CGVector(dx: 25, dy: 0), velocity: v, bounds: two, mode: .slide)
        #expect(end.position.x == 1999 && end.velocity.dx == 0)
    }

    @Test func noBoundsLeavesStepAlone() {
        let v = CGVector(dx: 800, dy: -200)
        let r = MomentumEdgeRules.resolve(position: CGPoint(x: -50, y: 9000), step: CGVector(dx: 40, dy: -10), velocity: v, bounds: [], mode: .bounce)
        #expect(r.position == CGPoint(x: -10, y: 8990))
        #expect(r.velocity == v)
    }

    @Test func fractionalPositionAcrossSeamIsNotAnEdge() {
        let v = CGVector(dx: 900, dy: 300)
        // Side by side: 995.4 plus 4.1 is 999.5, inside display A's half-open width though past clamp's one point inset.
        let side = [CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 1000, y: 0, width: 1000, height: 800)]
        for mode in [MomentumEdge.slide, .bounce] {
            let r = MomentumEdgeRules.resolve(position: CGPoint(x: 995.4, y: 300), step: CGVector(dx: 4.1, dy: 0), velocity: v, bounds: side, mode: mode)
            #expect(abs(r.position.x - 999.5) < 1e-9 && r.position.y == 300)
            #expect(r.velocity == v)
        }
        // Stacked: the same strip on the y seam.
        let stacked = [CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 0, y: 800, width: 1000, height: 800)]
        for mode in [MomentumEdge.slide, .bounce] {
            let r = MomentumEdgeRules.resolve(position: CGPoint(x: 300, y: 795.4), step: CGVector(dx: 0, dy: 4.1), velocity: v, bounds: stacked, mode: mode)
            #expect(r.position.x == 300 && abs(r.position.y - 799.5) < 1e-9)
            #expect(r.velocity == v)
        }
        // A true outer edge still holds one point short.
        let end = MomentumEdgeRules.resolve(position: CGPoint(x: 1995.4, y: 300), step: CGVector(dx: 4.6, dy: 0), velocity: v, bounds: side, mode: .slide)
        #expect(end.position.x == 1999 && end.velocity.dx == 0 && end.velocity.dy == 300)
    }

    @Test func absurdSpeedIsHeldAndNeverTraps() {
        for (x, y) in [(1e300, 0.0), (1e200, -1e200), (Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude), (3e30, 4e30)] {
            var g = MomentumGlide(tuning: MomentumTuning())
            g.launch(vx: x, vy: y)
            #expect(g.isActive)
            #expect(hypot(g.velocity.x, g.velocity.y) <= MomentumGlide.maxSpeed * (1 + 1e-12))
            let step = g.tick(dt: 1)
            #expect(abs(step?.dx ?? 0) <= Int(MomentumGlide.maxSpeed) && abs(step?.dy ?? 0) <= Int(MomentumGlide.maxSpeed))
        }
        // Direction is kept when the speed is held.
        var g = MomentumGlide(tuning: MomentumTuning())
        g.launch(vx: 6e30, vy: 8e30)
        #expect(abs(g.velocity.y / g.velocity.x - 4.0 / 3.0) < 1e-9)
        // Impulses are held to the same maximum, so stacking huge ones cannot overflow.
        var o = MomentumGlide(tuning: MomentumTuning())
        o.launch(vx: 1000, vy: 0)
        o.addImpulse(vx: Double.greatestFiniteMagnitude, vy: 0)
        o.addImpulse(vx: Double.greatestFiniteMagnitude, vy: 0)
        #expect(o.isActive && o.velocity.x == MomentumGlide.maxSpeed)
        _ = o.tick(dt: 1.0 / 60)
        // A non-number impulse ends the glide rather than poisoning it.
        o.addImpulse(vx: .nan, vy: 0)
        #expect(o.isActive == false)
    }

    @Test func nonFiniteLaunchEndsAGlideInFlight() {
        var g = MomentumGlide(tuning: MomentumTuning())
        g.launch(vx: 1500, vy: 0)
        g.launch(vx: .nan, vy: 0)
        #expect(g.isActive == false && g.tick(dt: 1.0 / 60) == nil)
        g.launch(vx: 1500, vy: 0)
        g.launch(vx: .infinity, vy: 1)
        #expect(g.isActive == false)
    }

    // MARK: Wheel flywheel

    private static let smooth = SmoothScrollSettings(enabled: true)
    private static var inertia: ScrollMomentum { ScrollMomentum(enabled: true) }

    /// Runs a flywheel and a lone smooth scroller side by side over `seconds` at `fps`, clicks given as (time, vertical, horizontal).
    private func runBoth(clicks: [(Double, Double, Double)], seconds: Double, fps: Double = 120, momentum: ScrollMomentum) -> (flywheel: [SmoothScroller.Step?], plain: [SmoothScroller.Step?]) {
        var fw = WheelFlywheel(), sc = SmoothScroller()
        var a: [SmoothScroller.Step?] = [], b: [SmoothScroller.Step?] = []
        var pending = clicks.sorted { $0.0 < $1.0 }[...]
        let dt = 1 / fps
        var now = 0.0
        while now < seconds {
            while let c = pending.first, c.0 <= now {
                fw.addClick(vertical: c.1, horizontal: c.2, at: c.0, smooth: Self.smooth, momentum: momentum)
                sc.addClick(vertical: c.1, horizontal: c.2, at: c.0, settings: Self.smooth)
                pending = pending.dropFirst()
            }
            a.append(fw.tick(dt: dt, smooth: Self.smooth, momentum: momentum))
            b.append(sc.tick(dt: dt, settings: Self.smooth))
            now += dt
        }
        return (a, b)
    }

    /// Feeds a flywheel the given clicks and ticks it at 60 fps until it falls idle, returning every step.
    private func run(_ fw: inout WheelFlywheel, clicks: [(Double, Double)], from start: Double = 0, fps: Double = 60, limit: Double = 15) -> [SmoothScroller.Step] {
        var steps: [SmoothScroller.Step] = []
        var pending = clicks[...]
        let dt = 1 / fps
        var now = start
        while now < start + limit {
            while let c = pending.first, c.0 <= now {
                fw.addClick(vertical: c.1, horizontal: 0, at: c.0, smooth: Self.smooth, momentum: Self.inertia)
                pending = pending.dropFirst()
            }
            if let s = fw.tick(dt: dt, smooth: Self.smooth, momentum: Self.inertia) { steps.append(s) }
            if pending.isEmpty, !fw.isActive { break }
            now += dt
        }
        return steps
    }

    @Test func slowClicksMatchSmoothScrollerExactly() {
        // Gaps of 0.35 s or more are a few clicks a second: well under the spin threshold at the default sensitivity.
        let clicks: [(Double, Double, Double)] = [(0.0, -1, 0), (0.4, -1, 0), (0.8, 0, 1), (0.9, -2, 0)]
        for momentum in [Self.inertia, ScrollMomentum(enabled: false)] {
            let r = runBoth(clicks: clicks, seconds: 1.0, momentum: momentum)
            #expect(r.flywheel == r.plain)
            #expect(r.flywheel.contains { $0 != nil })
        }
        // A slow reversal, too: the smooth scroller turns round at once on its own.
        let back = runBoth(clicks: [(0.0, -1, 0), (0.5, 1, 0)], seconds: 1.0, momentum: Self.inertia)
        #expect(back.flywheel == back.plain)
    }

    @Test func momentumOffIsASmoothScrollerEvenForAFastSpin() {
        let spin = (0..<12).map { (Double($0) * 0.04, -1.0, 0.0) }
        let r = runBoth(clicks: spin, seconds: 3.0, momentum: ScrollMomentum(enabled: false))
        #expect(r.flywheel == r.plain)
    }

    @Test func fastSpinTravelsMoreThanFourClicksWorth() {
        var fw = WheelFlywheel()
        let spin = (0..<12).map { (Double($0) * 0.04, -1.0) }       // 25 clicks a second
        let steps = run(&fw, clicks: spin)
        let travelled = steps.reduce(0) { $0 + $1.dy }
        #expect(travelled < -Int(4 * SmoothScrollSettings.pixelsPerClick))
        // It is a glide, not a jump: it keeps moving after the last click (at 0.44 s), and everything went one way.
        #expect(steps.allSatisfy { $0.dy <= 0 && $0.dx == 0 })
        #expect(steps.count > 40)
        // Against the same spin with no momentum: the flywheel carries the page further.
        var plain = SmoothScroller()
        var plainTravel = 0
        var now = 0.0, i = 0
        while now < 15 {
            while i < spin.count, spin[i].0 <= now { plain.addClick(vertical: spin[i].1, at: spin[i].0, settings: Self.smooth); i += 1 }
            plainTravel += plain.tick(dt: 1.0 / 60, settings: Self.smooth)?.dy ?? 0
            now += 1.0 / 60
        }
        #expect(travelled < plainTravel)
    }

    @Test func aGentleSpinBelowTheThresholdIsNotMadeIntoInertia() {
        // 5 clicks a second at the default sensitivity: unhurried scrolling. Same as today.
        let clicks = (0..<6).map { (Double($0) * 0.2, -1.0, 0.0) }
        let r = runBoth(clicks: clicks, seconds: 4.0, momentum: Self.inertia)
        #expect(r.flywheel == r.plain)
    }

    @Test func higherSensitivityEngagesAtASlowerSpin() {
        let hard = WheelFlywheel.spinThreshold(sensitivity: 0)
        let mid = WheelFlywheel.spinThreshold(sensitivity: 0.7)
        let gentle = WheelFlywheel.spinThreshold(sensitivity: 1)
        #expect(hard > mid && mid > gentle)
        #expect(abs(mid - 8.6) < 0.2)
        #expect(WheelFlywheel.spinThreshold(sensitivity: .nan) == mid)
        #expect(WheelFlywheel.spinThreshold(sensitivity: 5) == gentle)

        // 7 clicks a second (a 0.14 s gap), 12 clicks: a sustained spin for a gentle setting, plain smooth scrolling at the default.
        let clicks = (0..<12).map { (Double($0) * 0.14, -1.0, 0.0) }
        var sensitive = ScrollMomentum(enabled: true)
        sensitive.tuning.sensitivity = 1
        let ordinary = runBoth(clicks: clicks, seconds: 6.0, momentum: Self.inertia)
        #expect(ordinary.flywheel == ordinary.plain)
        let engaged = runBoth(clicks: clicks, seconds: 6.0, momentum: sensitive)
        func travelled(_ steps: [SmoothScroller.Step?]) -> Int { -steps.reduce(0) { $0 + ($1?.dy ?? 0) } }     // up the page is negative
        // Real difference: the spin builds speed and carries far further than the same clicks do as plain smooth scrolling.
        #expect(travelled(engaged.flywheel) > travelled(engaged.plain) * 3 / 2)
    }

    @Test func aShortBurstTravelsAtLeastAsFarAsPlainSmoothScrolling() {
        // Ordinary quick flicks must not lose distance to the glide, at any gap between fast and brisk.
        for count in [2, 3, 4, 6, 12] {
            for gap in [0.08, 0.09, 0.10] {
                let clicks = (0..<count).map { (Double($0) * gap, -1.0, 0.0) }
                let r = runBoth(clicks: clicks, seconds: 12, momentum: Self.inertia)
                let flywheel = -r.flywheel.reduce(0) { $0 + ($1?.dy ?? 0) }
                let plain = -r.plain.reduce(0) { $0 + ($1?.dy ?? 0) }
                // Whole pixels: a click's last fraction can round either way, so a pixel or two is not a shortfall.
                #expect(flywheel >= plain - 2, "\(count) clicks \(gap) s apart: flywheel \(flywheel) vs plain \(plain)")
                if count <= 3 { #expect(r.flywheel == r.plain) }          // not yet a sustained spin
            }
        }
    }

    @Test func launchSpeedDeliversTheRequestedDistance() {
        let tunings = [MomentumTuning(glide: 0, firmness: 0, sensitivity: 0.7), MomentumTuning(), MomentumTuning(glide: 1, firmness: 1, sensitivity: 0.7),
                       MomentumTuning(glide: 0.3, firmness: 0.1, sensitivity: 0.7), MomentumTuning(glide: 0.9, firmness: 0.9, sensitivity: 0.7)]
        for tuning in tunings {
            for distance in [6.0, 60.0, 200.0, 1500.0] {
                var g = MomentumGlide(tuning: tuning)
                g.launch(vx: 0, vy: -MomentumGlide.launchSpeed(forDistance: distance, tuning: tuning))
                var total = 0, ticks = 0
                while g.isActive, ticks < 10_000 { total += -(g.tick(dt: 1.0 / 60)?.dy ?? 0); ticks += 1 }
                #expect(abs(Double(total) - distance) <= 3, "glide \(tuning.glide) firmness \(tuning.firmness) distance \(distance): travelled \(total)")
            }
        }
        let t = MomentumTuning()
        #expect(MomentumGlide.launchSpeed(forDistance: 0, tuning: t) == 0)
        #expect(MomentumGlide.launchSpeed(forDistance: -5, tuning: t) == 0)
        #expect(MomentumGlide.launchSpeed(forDistance: .nan, tuning: t) == 0)
        #expect(MomentumGlide.launchSpeed(forDistance: 1e12, tuning: t) == MomentumGlide.maxSpeed)
        #expect(MomentumGlide.launchSpeed(forDistance: 100, tuning: t) > MomentumGlide.launchSpeed(forDistance: 50, tuning: t))
    }

    @Test func oppositeClickReversesAtOnce() {
        var fw = WheelFlywheel()
        for i in 0..<12 { fw.addClick(vertical: -1, horizontal: 0, at: Double(i) * 0.04, smooth: Self.smooth, momentum: Self.inertia) }
        var now = 0.44
        var before = 0
        for _ in 0..<12 {
            before += fw.tick(dt: 1.0 / 60, smooth: Self.smooth, momentum: Self.inertia)?.dy ?? 0
            now += 1.0 / 60
        }
        #expect(before < -100)
        // One click the other way, and the very next tick already moves back, as strongly as a lone smooth scroller's turn-round.
        fw.addClick(vertical: 1, horizontal: 0, at: now, smooth: Self.smooth, momentum: Self.inertia)
        var lone = SmoothScroller()
        lone.addClick(vertical: 1, at: now, settings: Self.smooth)
        let loneFirst = lone.tick(dt: 1.0 / 60, settings: Self.smooth)
        let first = fw.tick(dt: 1.0 / 60, smooth: Self.smooth, momentum: Self.inertia)
        #expect((loneFirst?.dy ?? 0) > 3)
        #expect((first?.dy ?? 0) >= (loneFirst?.dy ?? 0) / 2)
        #expect((first?.dy ?? 0) > 3)
        #expect(first?.phase == .changed)          // the gesture carries on, it is not closed and reopened
        var rest: [SmoothScroller.Step] = []
        for _ in 0..<2000 where fw.isActive {
            if let s = fw.tick(dt: 1.0 / 60, smooth: Self.smooth, momentum: Self.inertia) { rest.append(s) }
        }
        #expect(rest.allSatisfy { $0.dy >= 0 })
        #expect(rest.last?.phase == .ended)
        #expect(fw.isActive == false)
    }

    @Test func oppositeClickDropsTheQueueAndTheGlideTogether() {
        // A sustained spin (its first clicks still easing out in the smooth scroller, the rest in the glide), then one click the other
        // way: none of the old travel survives.
        var fw = WheelFlywheel()
        for i in 0..<8 { fw.addClick(vertical: -1, horizontal: 0, at: Double(i) * 0.04, smooth: Self.smooth, momentum: Self.inertia) }
        for _ in 0..<3 { _ = fw.tick(dt: 1.0 / 60, smooth: Self.smooth, momentum: Self.inertia) }
        fw.addClick(vertical: 1, horizontal: 0, at: 0.4, smooth: Self.smooth, momentum: Self.inertia)
        var steps: [SmoothScroller.Step] = []
        for _ in 0..<1200 { if let s = fw.tick(dt: 1.0 / 60, smooth: Self.smooth, momentum: Self.inertia) { steps.append(s) } }
        #expect(!steps.isEmpty && steps.allSatisfy { $0.dy >= 0 })
        #expect(fw.isActive == false)
    }

    @Test func cancelDropsEverything() {
        var fw = WheelFlywheel()
        for i in 0..<12 { fw.addClick(vertical: -1, horizontal: 0, at: Double(i) * 0.04, smooth: Self.smooth, momentum: Self.inertia) }
        for _ in 0..<10 { _ = fw.tick(dt: 1.0 / 60, smooth: Self.smooth, momentum: Self.inertia) }
        #expect(fw.isActive)
        fw.cancel()
        #expect(fw.isActive == false)
        #expect(fw.tick(dt: 1.0 / 60, smooth: Self.smooth, momentum: Self.inertia) == nil)
        // A fresh gesture after a cancel opens normally.
        fw.addClick(vertical: -1, horizontal: 0, at: 5, smooth: Self.smooth, momentum: Self.inertia)
        #expect(fw.tick(dt: 1.0 / 60, smooth: Self.smooth, momentum: Self.inertia)?.phase == .began)
    }

    @Test func endsWithEndedPhase() {
        // The same rule as the smooth scroller: began, then changed, then exactly one ended, last. For a lone click and for a spin.
        for clicks in [[(0.0, -1.0)], (0..<12).map { (Double($0) * 0.04, -1.0) }, (0..<12).map { (Double($0) * 0.04, -1.0) } + [(0.7, 1.0)]] {
            var fw = WheelFlywheel()
            let steps = run(&fw, clicks: clicks)
            #expect(steps.first?.phase == .began)
            #expect(steps.last?.phase == .ended)
            #expect(steps.filter { $0.phase == .began }.count == 1)
            #expect(steps.filter { $0.phase == .ended }.count == 1)
            #expect(steps.dropFirst().dropLast().allSatisfy { $0.phase == .changed })
            #expect(fw.isActive == false)
        }
    }

    @Test func aGlideThatRunsOutEndsWithOneEndedAndGoesIdle() {
        var fw = WheelFlywheel()
        let steps = run(&fw, clicks: (0..<20).map { (Double($0) * 0.03, 2.0) })
        #expect(steps.last?.phase == .ended && steps.last?.dy == 0)
        #expect(fw.isActive == false)
        #expect(fw.tick(dt: 1.0 / 60, smooth: Self.smooth, momentum: Self.inertia) == nil)
    }

    // MARK: Settings table (CLI and API v2)

    @Test func momentumKeysAreInTheSettingsTable() throws {
        let registry = SettingsRegistry.standard
        let d = MomentumSettings()
        // Every key, with what the model holds for it at its defaults.
        let scroll: [(String, JSONValue)] = [
            ("scroll.enabled", .bool(d.scroll.enabled)), ("scroll.preset", .string(d.scroll.tuning.preset.rawValue)),
            ("scroll.glide", .number(d.scroll.tuning.glide)), ("scroll.firmness", .number(d.scroll.tuning.firmness)), ("scroll.sensitivity", .number(d.scroll.tuning.sensitivity)),
            ("scroll.keepGlidingAfterBallRelease", .bool(d.scroll.keepGlidingAfterBallRelease)), ("scroll.stopOnClick", .bool(d.scroll.stopOnClick)),
        ]
        let cursor: [(String, JSONValue)] = [
            ("cursor.enabled", .bool(d.cursor.enabled)), ("cursor.preset", .string(d.cursor.tuning.preset.rawValue)),
            ("cursor.glide", .number(d.cursor.tuning.glide)), ("cursor.firmness", .number(d.cursor.tuning.firmness)), ("cursor.sensitivity", .number(d.cursor.tuning.sensitivity)),
            ("cursor.edge", .string(d.cursor.edge.rawValue)), ("cursor.stopOnKey", .bool(d.cursor.stopOnKey)),
        ]
        let keys = [("device.momentum", scroll + cursor + [("disabledApps", .array([]))]), ("sharedWheel.momentum", scroll + [("disabledApps", .array([]))])]
        var seen = 0
        for (prefix, fields) in keys {
            for (field, expected) in fields {
                let key = "\(prefix).\(field)"
                let desc = try #require(registry.find(key), "\(key) is not in the settings table")
                #expect(desc.platforms == ["mac", "windows"], "\(key)")
                #expect(desc.tier == .safe, "\(key)")
                #expect(ConfigSettings.same(desc.defaultValue, expected), "\(key): table default \(desc.defaultValue.jsonText), model default \(expected.jsonText)")
                if field.hasSuffix("glide") || field.hasSuffix("firmness") || field.hasSuffix("sensitivity") {
                    #expect(desc.type == .number && desc.min == 0 && desc.max == 1, "\(key) is a 0 to 1 slider")
                }
                if field.hasSuffix("preset") { #expect(Set(desc.enumNames) == Set(MomentumPreset.allCases.map(\.rawValue)), "\(key)") }
                if field == "cursor.edge" { #expect(Set(desc.enumNames) == ["slide", "bounce"], "\(key)") }
                if field == "disabledApps" { #expect(desc.type == .list && desc.itemType == .string, "\(key)") }
                seen += 1
            }
        }
        #expect(seen == 15 + 8, "device carries 15 keys and the shared wheel default 8")
        // The shared wheel default is for the wheel and the ball: cursor coast is the trackpad's own.
        #expect(registry.find("sharedWheel.momentum.cursor.enabled") == nil)
    }

    @Test func momentumKeysReadAndWriteThroughTheConfig() throws {
        let registry = SettingsRegistry.standard
        func change(_ key: String, _ value: JSONValue, device: String? = nil, in config: inout AppConfig) throws {
            let desc = try #require(registry.find(key))
            guard case .success(let checked) = SettingValidation.check(desc, value) else { Issue.record("\(key): \(value.jsonText) is not allowed"); return }
            let applied = try ConfigSettings.apply([(desc, SettingRef(key, device: device), checked)], to: &config)
            #expect(ConfigSettings.same(applied[0].value, checked), "\(key) read back \(applied[0].value.jsonText)")
        }
        // A trackpad's own cursor coast: the slider lands in the tuning, and the rest of the group keeps its defaults.
        var config = AppConfig.default
        try change("device.momentum.cursor.enabled", true, device: "trackpad", in: &config)
        try change("device.momentum.cursor.glide", 0.8, device: "trackpad", in: &config)
        try change("device.momentum.cursor.edge", "bounce", device: "trackpad", in: &config)
        try change("device.momentum.cursor.preset", "silky", device: "trackpad", in: &config)
        var expected = MomentumSettings()
        expected.cursor.enabled = true; expected.cursor.tuning.glide = 0.8; expected.cursor.edge = .bounce; expected.cursor.tuning.preset = .silky
        #expect(config.deviceSettings["trackpad"]?.momentum == expected)
        // The shared wheel default.
        try change("sharedWheel.momentum.scroll.enabled", true, in: &config)
        try change("sharedWheel.momentum.scroll.sensitivity", 0.25, in: &config)
        try change("sharedWheel.momentum.disabledApps", ["com.apple.Terminal"], in: &config)
        var shared = MomentumSettings()
        shared.scroll.enabled = true; shared.scroll.tuning.sensitivity = 0.25; shared.disabledApps = ["com.apple.Terminal"]
        #expect(config.sharedWheel.momentum == shared)
        // Out of range is refused before it gets near the config.
        let glide = try #require(registry.find("device.momentum.scroll.glide"))
        if case .success = SettingValidation.check(glide, 1.5) { Issue.record("a glide of 1.5 was accepted") }
        // And the changed keys name what moved.
        #expect(ConfigSettings.changedKeys(old: .default, new: config).contains("device.momentum.cursor.glide"))
        #expect(ConfigSettings.changedKeys(old: .default, new: config).contains("sharedWheel.momentum.scroll.enabled"))
    }

    @Test func searchFindsMomentumByItsOtherNames() {
        let index = SearchCatalog.all
        for word in ["inertia", "coast", "flywheel", "glide", "trackball"] {
            let ids = SearchEngine.search(word, in: index, recents: [], limit: 30).map(\.entry.id)
            #expect(ids.contains("setting:momentum.cursor"), "\(word) does not find Cursor coast")
            #expect(ids.contains("setting:momentum.scroll"), "\(word) does not find Inertia scrolling")
        }
        let cursor = SearchCatalog.settings.first { $0.id == "setting:momentum.cursor" }
        #expect(cursor?.destination == .device("trackpad", page: "trackpad"))
        #expect(SearchCatalog.settings.first { $0.id == "setting:momentum.scroll" }?.destination == .page("wheel"))
    }

    private func set(_ key: String, _ value: JSONValue, device: String? = nil, in config: inout AppConfig) throws {
        let desc = try #require(SettingsRegistry.standard.find(key))
        guard case .success(let checked) = SettingValidation.check(desc, value) else { Issue.record("\(key): \(value.jsonText) is not allowed"); return }
        _ = try ConfigSettings.apply([(desc, SettingRef(key, device: device), checked)], to: &config)
    }

    @Test func switchingMomentumOnAndOffLeavesNoRecordBehind() throws {
        var config = AppConfig.default
        for device in ["trackpad", "istPro"] {
            try set("device.momentum.cursor.enabled", true, device: device, in: &config)
            #expect(config.deviceSettings[device]?.momentum?.cursor.enabled == true)
            try set("device.momentum.cursor.enabled", false, device: device, in: &config)
            #expect(config.deviceSettings[device] == nil, "\(device) kept an all-default record")
        }
        try set("sharedWheel.momentum.scroll.enabled", true, in: &config)
        #expect(config.sharedWheel.momentum?.scroll.enabled == true)
        try set("sharedWheel.momentum.scroll.enabled", false, in: &config)
        #expect(config.sharedWheel.momentum == nil)
        #expect(config == AppConfig.default)
    }

    @Test func aMouseKeepsWhatItInheritsWhenItFirstWritesMomentum() throws {
        var config = AppConfig.default
        try set("sharedWheel.momentum.scroll.enabled", true, in: &config)
        try set("sharedWheel.momentum.scroll.glide", 0.9, in: &config)
        let desc = try #require(SettingsRegistry.standard.find("device.momentum.scroll.enabled"))
        // Before any write the mouse reads the shared value, and the trackpad (which never inherits) reads the default.
        #expect(ConfigSettings.read(desc, in: config, device: "istPro").value == true)
        #expect(ConfigSettings.read(desc, in: config, device: "trackpad").value == false)
        // Setting one slider on the mouse does not drop the rest of what it inherits.
        try set("device.momentum.scroll.firmness", 0.2, device: "istPro", in: &config)
        let own = try #require(config.deviceSettings["istPro"]?.momentum)
        #expect(own.scroll.enabled == true && own.scroll.tuning.glide == 0.9 && own.scroll.tuning.firmness == 0.2)
        // The trackpad starts from the defaults, not from the shared wheel.
        try set("device.momentum.scroll.firmness", 0.2, device: "trackpad", in: &config)
        #expect(config.deviceSettings["trackpad"]?.momentum?.scroll.enabled == false)
        // A mouse that turns scrolling off while the shared default has it on keeps that choice (it is not an all-default record to drop).
        try set("device.momentum.scroll.enabled", false, device: "istPro", in: &config)
        #expect(config.momentum(for: DeviceKind("istPro")).scroll.enabled == false)
        #expect(ConfigSettings.read(desc, in: config, device: "istPro").value == false)
    }

    // MARK: Cursor coast driver rules

    @Test func contactReportsTouchDownAndLiftOnlyOnTransitions() {
        var c = CoastContact()
        #expect(!c.fingersDown && c.lastFrame == nil)
        #expect(c.frame(fingers: 1, at: 1.0) == .touchDown)
        #expect(c.frame(fingers: 2, at: 1.01) == .none)
        #expect(c.frame(fingers: 1, at: 1.02) == .none)
        #expect(c.fingersDown)
        #expect(c.frame(fingers: 0, at: 1.03) == .lift)
        #expect(c.frame(fingers: 0, at: 1.04) == .none)
        #expect(c.frame(fingers: -3, at: 1.05) == .none)      // nonsense reads as no fingers
        #expect(c.frame(fingers: 1, at: 1.06) == .touchDown)
        c.reset()
        #expect(!c.fingersDown && c.lastFrame == nil)
    }

    @Test func contactIsLiveOnlyWhileFramesAreFresh() {
        var c = CoastContact()
        #expect(!c.isLive(now: 5))                             // never a frame: a pad that is not being read
        _ = c.frame(fingers: 0, at: 5)
        #expect(c.isLive(now: 5))
        #expect(c.isLive(now: 5 + CoastContact.staleAfter - 0.01))
        #expect(!c.isLive(now: 5 + CoastContact.staleAfter))   // gone quiet, as after a sleep
        #expect(!c.isLive(now: 4))                             // a frame from the future is not trusted
        #expect(!c.isLive(now: .nan))
        _ = c.frame(fingers: 1, at: .nan)                      // a broken stamp keeps the last good one
        #expect(c.lastFrame == 5 && c.fingersDown)
    }

    @Test func appListMatchesWholeIdsIgnoringCase() {
        let list = ["com.valvesoftware.steam", " com.apple.Terminal "]
        #expect(MomentumAppList.contains("com.valvesoftware.steam", in: list))
        #expect(MomentumAppList.contains("COM.VALVESOFTWARE.STEAM", in: list))
        #expect(MomentumAppList.contains("com.apple.terminal", in: list))
        #expect(!MomentumAppList.contains("com.valvesoftware", in: list))
        #expect(!MomentumAppList.contains("com.valvesoftware.steam.helper", in: list))
        #expect(!MomentumAppList.contains(nil, in: list))
        #expect(!MomentumAppList.contains("", in: list + [""]))
        #expect(!MomentumAppList.contains("com.apple.Safari", in: []))
    }

    @Test func watchdogRebuildsOnlyAQuietPadUnderUnexplainedMotion() {
        // The pointer is moving, no frames have come for a while, and no mouse has reported: the reader is dead.
        #expect(CoastWatchdog.shouldRebuild(now: 100, lastFrame: 90, lastPointerMove: 99.5, lastMouseActivity: nil, lastRebuild: nil))
        #expect(CoastWatchdog.shouldRebuild(now: 100, lastFrame: nil, lastPointerMove: 99.5, lastMouseActivity: 50, lastRebuild: 60))
        // A mouse moving the pointer explains the silence: the pad is just untouched.
        #expect(!CoastWatchdog.shouldRebuild(now: 100, lastFrame: 90, lastPointerMove: 99.5, lastMouseActivity: 99.4, lastRebuild: nil))
        // Fresh frames: alive.
        #expect(!CoastWatchdog.shouldRebuild(now: 100, lastFrame: 99.5, lastPointerMove: 99.5, lastMouseActivity: nil, lastRebuild: nil))
        // The pointer is not in use: nothing to judge by.
        #expect(!CoastWatchdog.shouldRebuild(now: 100, lastFrame: 90, lastPointerMove: 97, lastMouseActivity: nil, lastRebuild: nil))
        #expect(!CoastWatchdog.shouldRebuild(now: 100, lastFrame: 90, lastPointerMove: nil, lastMouseActivity: nil, lastRebuild: nil))
        // Rebuilt recently: wait before trying again.
        #expect(!CoastWatchdog.shouldRebuild(now: 100, lastFrame: 90, lastPointerMove: 99.5, lastMouseActivity: nil, lastRebuild: 80))
        #expect(!CoastWatchdog.shouldRebuild(now: .nan, lastFrame: 90, lastPointerMove: 99.5, lastMouseActivity: nil, lastRebuild: nil))
    }

    @Test func eventClockTellsNanosecondsFromMachTicks() {
        let tick = 1.0 / 24_000_000                            // Apple silicon: 24 MHz mach ticks
        let machNow: UInt64 = 24_000_000 * 1000                // 1000 s of uptime
        #expect(CoastEventClock.secondsPerUnit(timestamp: 1_000_000_000_000, machNow: machNow, machToSeconds: tick) == 1e-9)
        #expect(CoastEventClock.secondsPerUnit(timestamp: machNow - 10, machNow: machNow, machToSeconds: tick) == tick)
        // Intel: a mach tick is a nanosecond, and either reading gives the same answer.
        #expect(CoastEventClock.secondsPerUnit(timestamp: 5_000, machNow: 5_001, machToSeconds: 1e-9) == 1e-9)
        #expect(CoastEventClock.secondsPerUnit(timestamp: 0, machNow: machNow, machToSeconds: tick) == nil)
        #expect(CoastEventClock.secondsPerUnit(timestamp: 1, machNow: 0, machToSeconds: tick) == nil)
        #expect(CoastEventClock.secondsPerUnit(timestamp: 1, machNow: 1, machToSeconds: .nan) == nil)
    }

    @Test func aMissedButtonReleaseCannotBlockLaunchesForever() {
        // The tap saw the left button go down but missed its release: the system says nothing is down, so the bit is dropped.
        let stuck = CoastButtons.reconcile(tracked: 0b1, systemSaysAnyDown: false)
        #expect(stuck.tracked == 0 && !stuck.held)
        // A real hold: held, and the tap's record is kept.
        let real = CoastButtons.reconcile(tracked: 0b1, systemSaysAnyDown: true)
        #expect(real.tracked == 0b1 && real.held)
        // A press the tap never saw (a drag Perch or the system posts, drag-lock, three-finger drag) still counts as held.
        let posted = CoastButtons.reconcile(tracked: 0, systemSaysAnyDown: true)
        #expect(posted.tracked == 0 && posted.held)
        #expect(CoastButtons.reconcile(tracked: 0, systemSaysAnyDown: false) == (tracked: 0, held: false))
    }

    // MARK: Wheel flywheel rules

    private static func wheelConfig(device: DeviceKind = .mxMaster3S, enabled: Bool = true, smooth: SmoothScrollSettings? = nil,
                                    disabledApps: [String] = []) -> AppConfig {
        var settings = MomentumSettings()
        settings.scroll.enabled = enabled
        settings.disabledApps = disabledApps
        var config = AppConfig.default
        config.setDeviceSettings(DeviceSettings(smoothScroll: smooth, momentum: settings), for: device)
        return config
    }
    private static let plainClick = WheelEventTraits(isOurs: false, isContinuous: false, scrollPhase: 0, momentumPhase: 0, hasModifiers: false)
    private static func plan(_ config: AppConfig, device: DeviceKind? = .mxMaster3S, age: TimeInterval = 0.2,
                             event: WheelEventTraits = plainClick, app: String? = nil) -> WheelFlywheelPlan? {
        WheelFlywheelRules.plan(config: config, device: device, deviceAge: age, attributionWindow: 1.5, event: event, frontmostApp: app)
    }

    @Test func flywheelOnlyTakesAPlainWheelClick() {
        let config = Self.wheelConfig()
        #expect(Self.plan(config) != nil)
        // Everything smooth scrolling leaves alone, the flywheel leaves alone too.
        var e = Self.plainClick
        e.isOurs = true; #expect(Self.plan(config, event: e) == nil)
        e = Self.plainClick; e.isContinuous = true;  #expect(Self.plan(config, event: e) == nil)
        e = Self.plainClick; e.scrollPhase = 4;      #expect(Self.plan(config, event: e) == nil)
        e = Self.plainClick; e.momentumPhase = 2;    #expect(Self.plan(config, event: e) == nil)
        e = Self.plainClick; e.hasModifiers = true;  #expect(Self.plan(config, event: e) == nil)
        #expect(Self.plainClick.isPlainWheel)
    }

    @Test func flywheelAttributionFollowsTheActiveDeviceAndWindow() {
        let config = Self.wheelConfig()
        #expect(Self.plan(config, device: nil) == nil)                          // no mouse seen
        #expect(Self.plan(config, age: 1.4) != nil)
        #expect(Self.plan(config, age: 1.5) == nil)                             // the window is exclusive, as for smooth scrolling
        #expect(Self.plan(config, age: 30) == nil)
        #expect(Self.plan(config, device: .istPro) == nil)                      // another mouse that has not got it on
    }

    @Test func flywheelNeverTakesTheTrackpad() {
        var settings = MomentumSettings()
        settings.scroll.enabled = true                                          // trackpad inertia scrolling, another driver
        var config = AppConfig.default
        config.setDeviceSettings(DeviceSettings(momentum: settings), for: .trackpad)
        #expect(Self.plan(config, device: .trackpad) == nil)
        #expect(!WheelFlywheelRules.anyEnabled(in: config))
    }

    @Test func flywheelOffMeansNothingRuns() {
        #expect(!WheelFlywheelRules.anyEnabled(in: AppConfig.default))
        #expect(!WheelFlywheelRules.anyEnabled(in: Self.wheelConfig(enabled: false)))
        #expect(Self.plan(Self.wheelConfig(enabled: false)) == nil)
        #expect(WheelFlywheelRules.anyEnabled(in: Self.wheelConfig()))
        // Switched on for the shared wheel default, so every mouse inherits it.
        var shared = AppConfig.default
        var m = MomentumSettings(); m.scroll.enabled = true
        shared.sharedWheel.momentum = m
        #expect(WheelFlywheelRules.anyEnabled(in: shared))
        #expect(Self.plan(shared, device: .proX2Superstrike) != nil)
        #expect(Self.plan(shared, device: .trackpad) == nil)
    }

    @Test func flywheelReplacesSmoothScrollingAndWorksWithoutIt() {
        // No smooth scroll settings at all: the defaults stand in, and the flywheel still runs.
        let bare = Self.plan(Self.wheelConfig())
        #expect(bare?.smooth == SmoothScrollSettings())
        // A mouse that has smooth scrolling set up: the flywheel uses those settings, phases included.
        let own = SmoothScrollSettings(enabled: true, smoothness: 0.8, distance: 2, acceleration: 0.6, usePhases: true)
        let withOwn = Self.plan(Self.wheelConfig(smooth: own))
        #expect(withOwn?.smooth == own)
        #expect(withOwn?.momentum.enabled == true)
        // The shared wheel's smooth scroll applies to a mouse with none of its own.
        var shared = Self.wheelConfig(device: .proX2Superstrike)
        shared.sharedWheel.smoothScroll = own
        #expect(Self.plan(shared, device: .proX2Superstrike)?.smooth == own)
    }

    @Test func flywheelHonoursTheOffList() {
        let config = Self.wheelConfig(disabledApps: ["com.valvesoftware.steam"])
        #expect(Self.plan(config, app: "com.valvesoftware.steam") == nil)
        #expect(Self.plan(config, app: "COM.VALVESOFTWARE.STEAM") == nil)
        #expect(Self.plan(config, app: "com.apple.Safari") != nil)
        #expect(Self.plan(config, app: nil) != nil)
    }

    @Test func flywheelPlanCarriesClampedMomentum() {
        var settings = MomentumSettings()
        settings.scroll.enabled = true
        settings.scroll.tuning = MomentumTuning(preset: .custom, glide: 9, firmness: -2, sensitivity: .nan)
        var config = AppConfig.default
        config.setDeviceSettings(DeviceSettings(momentum: settings), for: .mxMaster3S)
        let m = Self.plan(config)?.momentum
        #expect(m?.tuning.glide == 1 && m?.tuning.firmness == 0 && m?.tuning.sensitivity == MomentumTuning().sensitivity)
    }

    @Test func wheelClickPrefersTheFixedPointAmount() {
        #expect(WheelFlywheelRules.lines(fixed: 1.5, whole: 1) == 1.5)          // macOS acceleration keeps its fraction
        #expect(WheelFlywheelRules.lines(fixed: -0.25, whole: 0) == -0.25)
        #expect(WheelFlywheelRules.lines(fixed: 0, whole: -3) == -3)
        #expect(WheelFlywheelRules.lines(fixed: .nan, whole: 2) == 2)
        #expect(WheelFlywheelRules.lines(fixed: 0, whole: 0) == 0)
    }

    @Test func aRealButtonPressBrakesAnActiveGlideWhenAsked() {
        var m = ScrollMomentum(enabled: true)
        #expect(m.stopOnClick)
        #expect(WheelFlywheelRules.shouldBrakeOnButton(isOurs: false, isActive: true, momentum: m))
        #expect(!WheelFlywheelRules.shouldBrakeOnButton(isOurs: true, isActive: true, momentum: m))      // Perch's own press never does
        #expect(!WheelFlywheelRules.shouldBrakeOnButton(isOurs: false, isActive: false, momentum: m))    // nothing to stop
        m.stopOnClick = false
        #expect(!WheelFlywheelRules.shouldBrakeOnButton(isOurs: false, isActive: true, momentum: m))
    }

    // MARK: Final review fixes

    @Test func smoothScrollEditsReachARunningFlywheel() {
        // With the flywheel on, a change to Smooth scrolling (per mouse or shared) changes what the service sees, so it re-applies.
        var config = Self.wheelConfig(smooth: SmoothScrollSettings(enabled: true, distance: 1))
        let before = MomentumInputs(config)
        var own = config.deviceSettings(for: .mxMaster3S)
        own.smoothScroll?.distance = 2
        config.setDeviceSettings(own, for: .mxMaster3S)
        #expect(MomentumInputs(config) != before)

        var shared = Self.wheelConfig()
        shared.sharedWheel.momentum = MomentumSettings(scroll: ScrollMomentum(enabled: true))
        let sharedBefore = MomentumInputs(shared)
        shared.sharedWheel.smoothScroll = SmoothScrollSettings(enabled: true, acceleration: 0.9, usePhases: true)
        #expect(MomentumInputs(shared) != sharedBefore)
    }

    @Test func smoothScrollEditsDoNothingWhileTheFlywheelIsOff() {
        var config = AppConfig.default
        config.sharedWheel.smoothScroll = SmoothScrollSettings(enabled: true)
        let before = MomentumInputs(config)
        config.sharedWheel.smoothScroll = SmoothScrollSettings(enabled: true, distance: 2.5, acceleration: 0.8)
        config.setDeviceSettings(DeviceSettings(smoothScroll: SmoothScrollSettings(enabled: true)), for: .istPro)
        #expect(MomentumInputs(config) == before)
        // Switching the flywheel on is itself a momentum change, so it is seen.
        config.sharedWheel.momentum = MomentumSettings(scroll: ScrollMomentum(enabled: true))
        #expect(MomentumInputs(config) != before)
    }

    @Test func momentumInputsIgnoreUnrelatedEdits() {
        var config = Self.wheelConfig()
        let before = MomentumInputs(config)
        config.setDeviceSettings(DeviceSettings(dpi: 1600, momentum: config.deviceSettings(for: .mxMaster3S).momentum), for: .mxMaster3S)
        #expect(MomentumInputs(config) == before)
    }

    @Test func thePadIsWantedForMomentumAloneAsWellAsGestures() {
        #expect(!MomentumPadRules.padWanted(AppConfig.default))
        var coast = AppConfig.default
        var m = MomentumSettings(); m.cursor.enabled = true
        coast.setDeviceSettings(DeviceSettings(momentum: m), for: .trackpad)
        #expect(MomentumPadRules.momentumWantsPad(coast))
        #expect(MomentumPadRules.padWanted(coast))                 // Coast alone, no gesture bound
        var inertia = AppConfig.default
        var n = MomentumSettings(); n.scroll.enabled = true
        inertia.setDeviceSettings(DeviceSettings(momentum: n), for: .trackpad)
        #expect(MomentumPadRules.padWanted(inertia))               // Inertia scrolling alone
        // A mouse's flywheel, or the shared wheel default, never makes Perch read the pad.
        #expect(!MomentumPadRules.padWanted(Self.wheelConfig()))
        var shared = AppConfig.default
        shared.sharedWheel.momentum = n
        #expect(!MomentumPadRules.padWanted(shared))
    }

    @Test func aRealPhasedScrollBrakesAnActiveFlywheel() {
        #expect(WheelFlywheelRules.shouldBrakeOnScroll(isOurs: false, isActive: true, scrollPhase: 4))
        #expect(WheelFlywheelRules.shouldBrakeOnScroll(isOurs: false, isActive: true, scrollPhase: 128))       // a finger landing (mayBegin)
        #expect(!WheelFlywheelRules.shouldBrakeOnScroll(isOurs: false, isActive: true, scrollPhase: 0))        // a wheel click or a momentum tail
        #expect(!WheelFlywheelRules.shouldBrakeOnScroll(isOurs: true, isActive: true, scrollPhase: 4))         // the flywheel's own phases
        #expect(!WheelFlywheelRules.shouldBrakeOnScroll(isOurs: false, isActive: false, scrollPhase: 4))       // nothing to stop
    }

    // MARK: Trackball scroll glide

    /// A ball rolled at a steady `speed` px/s along one axis, as `scrollTick` would report it: a whole-pixel output every
    /// `step` seconds. Speeds are multiples of 100 so the pixels per sample are whole numbers.
    private static func roll(_ speed: Double, horizontal: Bool = false, for duration: Double = 0.3, step: Double = 0.01,
                             from t0: Double = 10) -> (tracker: ScrollReleaseTracker, last: Double) {
        var tracker = ScrollReleaseTracker()
        let perSample = Int((speed * step).rounded())
        var t = t0
        while t <= t0 + duration + 1e-9 {
            tracker.add(horizontal: horizontal ? perSample : 0, vertical: horizontal ? 0 : perSample, at: t, wall: 1_000 + t)
            t += step
        }
        return (tracker, t - step)
    }
    private static let scrollOn = ScrollMomentum(enabled: true)

    @Test func aCleanFlickLaunchesAtTheSpeedItWasRolled() throws {
        let (tracker, last) = Self.roll(3_000)
        let v = try #require(tracker.release(now: last + 0.01))
        #expect(v.touched && !v.captured)                           // a ball is always "touched", and its position is not pinned
        let launch = try #require(ScrollGlideRules.launch(v, momentum: Self.scrollOn, appDisabled: false))
        #expect(abs(launch.vy - 3_000) < 150 && launch.vx == 0)
        // The other way, and sideways: the sign and the axis follow the output, in the convention postScroll takes.
        let (up, upLast) = Self.roll(-2_000)
        let upLaunch = try #require(ScrollGlideRules.launch(up.release(now: upLast + 0.01), momentum: Self.scrollOn, appDisabled: false))
        #expect(abs(upLaunch.vy + 2_000) < 100 && upLaunch.vx == 0)
        let (side, sideLast) = Self.roll(1_500, horizontal: true)
        let sideLaunch = try #require(ScrollGlideRules.launch(side.release(now: sideLast + 0.01), momentum: Self.scrollOn, appDisabled: false))
        #expect(abs(sideLaunch.vx - 1_500) < 100 && sideLaunch.vy == 0)
    }

    @Test func aSlowDriftDoesNotLaunch() {
        let (tracker, last) = Self.roll(100, for: 0.5)
        let v = tracker.release(now: last + 0.01)
        #expect(v != nil)
        #expect(ScrollGlideRules.launch(v, momentum: Self.scrollOn, appDisabled: false) == nil)
    }

    @Test func aBallThatPausedBeforeTheReleaseDoesNotLaunch() {
        let (tracker, last) = Self.roll(3_000)
        #expect(ScrollGlideRules.launch(tracker.release(now: last + 0.05), momentum: Self.scrollOn, appDisabled: false) != nil)
        // Still inside the window: the gesture closes at 0.06 s, so the rule allows a little more than that.
        #expect(ScrollGlideRules.launch(tracker.release(now: last + ScrollGlideRules.maximumAge - 0.005), momentum: Self.scrollOn, appDisabled: false) != nil)
        #expect(ScrollGlideRules.launch(tracker.release(now: last + ScrollGlideRules.maximumAge + 0.01), momentum: Self.scrollOn, appDisabled: false) == nil)
        #expect(ScrollGlideRules.launch(tracker.release(now: last + 0.5), momentum: Self.scrollOn, appDisabled: false) == nil)
    }

    @Test func theLaunchSpeedScalesWithTheSampledOutput() throws {
        let (slow, slowLast) = Self.roll(2_000)
        let (fast, fastLast) = Self.roll(4_000)
        let a = try #require(ScrollGlideRules.launch(slow.release(now: slowLast), momentum: Self.scrollOn, appDisabled: false))
        let b = try #require(ScrollGlideRules.launch(fast.release(now: fastLast), momentum: Self.scrollOn, appDisabled: false))
        #expect(abs(b.vy / a.vy - 2) < 0.1)
        // Only the last ~80 ms count: a roll that sped up reads at its final speed, not the average.
        var tracker = ScrollReleaseTracker()
        var t = 10.0
        for _ in 0..<30 { tracker.add(horizontal: 0, vertical: 10, at: t, wall: t); t += 0.01 }      // 1000 px/s
        for _ in 0..<12 { tracker.add(horizontal: 0, vertical: 40, at: t, wall: t); t += 0.01 }      // 4000 px/s
        let v = tracker.release(now: t)
        #expect(abs((v?.vy ?? 0) - 4_000) < 100)
    }

    @Test func switchedOffMeansNoLaunch() {
        let (tracker, last) = Self.roll(3_000)
        let v = tracker.release(now: last)
        #expect(ScrollGlideRules.launch(v, momentum: ScrollMomentum(enabled: false), appDisabled: false) == nil)
        #expect(ScrollGlideRules.launch(v, momentum: ScrollMomentum(enabled: true, keepGlidingAfterBallRelease: false), appDisabled: false) == nil)
        #expect(ScrollGlideRules.launch(v, momentum: Self.scrollOn, appDisabled: true) == nil)
        #expect(ScrollGlideRules.launch(v, momentum: Self.scrollOn, appDisabled: false) != nil)
        #expect(ScrollGlideRules.launch(nil, momentum: Self.scrollOn, appDisabled: false) == nil)
    }

    @Test func sensitivityMovesTheMinimumLaunchSpeed() {
        #expect(ScrollGlideRules.minimumSpeed(sensitivity: 0) == ScrollGlideRules.slowestMinimumSpeed)
        #expect(abs(ScrollGlideRules.minimumSpeed(sensitivity: 1) - ScrollGlideRules.fastestMinimumSpeed) < 1e-9)
        #expect(ScrollGlideRules.minimumSpeed(sensitivity: 0.2) > ScrollGlideRules.minimumSpeed(sensitivity: 0.8))
        #expect(ScrollGlideRules.minimumSpeed(sensitivity: -4) == ScrollGlideRules.minimumSpeed(sensitivity: 0))       // held to the slider
        #expect(ScrollGlideRules.minimumSpeed(sensitivity: 9) == ScrollGlideRules.minimumSpeed(sensitivity: 1))
        #expect(ScrollGlideRules.minimumSpeed(sensitivity: .nan) == ScrollGlideRules.minimumSpeed(sensitivity: MomentumTuning().sensitivity))
        // The same 600 px/s roll launches for an eager setting and not for a demanding one.
        let (tracker, last) = Self.roll(600)
        let v = tracker.release(now: last)
        var eager = ScrollMomentum(enabled: true); eager.tuning.sensitivity = 0.9
        var hard = ScrollMomentum(enabled: true); hard.tuning.sensitivity = 0.1
        #expect(ScrollGlideRules.launch(v, momentum: eager, appDisabled: false) != nil)
        #expect(ScrollGlideRules.launch(v, momentum: hard, appDisabled: false) == nil)
    }

    @Test func aGlitchOrNonsenseNeverLaunches() {
        let big = ReleaseVelocity(vx: 0, vy: ScrollGlideRules.maximumSpeed * 2, captured: false, touched: true, age: 0)
        let nan = ReleaseVelocity(vx: .nan, vy: 5_000, captured: false, touched: true, age: 0)
        let untouched = ReleaseVelocity(vx: 0, vy: 5_000, captured: false, touched: false, age: 0)
        let fine = ReleaseVelocity(vx: 0, vy: 5_000, captured: false, touched: true, age: 0)
        for v in [big, nan, untouched] { #expect(ScrollGlideRules.launch(v, momentum: Self.scrollOn, appDisabled: false) == nil) }
        #expect(ScrollGlideRules.launch(fine, momentum: Self.scrollOn, appDisabled: false)?.vy == 5_000)
    }

    // MARK: Trackball scroll glide when the ball goes quiet

    /// Scroll mode with the glide on at sensitivity 0.7.
    private static var quietOn: ScrollMomentum { var m = ScrollMomentum(enabled: true); m.tuning.sensitivity = 0.7; return m }

    @Test func quietLaunchesAFastRollAtItsRecentSpeed() throws {
        // The engine asks at the first tick after 0.06 s without output, so the newest output is about 65 ms old.
        let v = ReleaseVelocity(vx: 0, vy: 2_000, captured: false, touched: true, age: 0.065)
        let launch = try #require(ScrollGlideRules.quietLaunch(v, momentum: Self.quietOn, appDisabled: false))
        #expect(launch.vx == 0 && launch.vy == 2_000)
        let diagonal = ReleaseVelocity(vx: -1_200, vy: 1_600, captured: false, touched: true, age: 0.065)
        let d = try #require(ScrollGlideRules.quietLaunch(diagonal, momentum: Self.quietOn, appDisabled: false))
        #expect(d.vx == -1_200 && d.vy == 1_600)
        // A silence that is too old for a release launch still launches here, which is why the quiet launch has its own age limit.
        let older = ReleaseVelocity(vx: 0, vy: 2_000, captured: false, touched: true, age: 0.1)
        #expect(ScrollGlideRules.launch(older, momentum: Self.quietOn, appDisabled: false) == nil)
        #expect(ScrollGlideRules.quietLaunch(older, momentum: Self.quietOn, appDisabled: false) != nil)
    }

    @Test func quietLaunchRefusesASlowRoll() {
        let minimum = ScrollGlideRules.minimumSpeed(sensitivity: 0.7)
        let under = ReleaseVelocity(vx: 0, vy: minimum - 1, captured: false, touched: true, age: 0.065)
        let over = ReleaseVelocity(vx: 0, vy: minimum + 1, captured: false, touched: true, age: 0.065)
        #expect(ScrollGlideRules.quietLaunch(under, momentum: Self.quietOn, appDisabled: false) == nil)
        #expect(ScrollGlideRules.quietLaunch(over, momentum: Self.quietOn, appDisabled: false)?.vy == minimum + 1)
    }

    @Test func quietLaunchRefusesAStaleRoll() {
        let stale = ReleaseVelocity(vx: 0, vy: 2_000, captured: false, touched: true, age: 0.2)
        #expect(ScrollGlideRules.quietLaunch(stale, momentum: Self.quietOn, appDisabled: false) == nil)
        let limit = ReleaseVelocity(vx: 0, vy: 2_000, captured: false, touched: true, age: ScrollGlideRules.quietMaximumAge)
        #expect(ScrollGlideRules.quietLaunch(limit, momentum: Self.quietOn, appDisabled: false) != nil)
        #expect(ScrollGlideRules.quietLaunch(nil, momentum: Self.quietOn, appDisabled: false) == nil)
    }

    @Test func quietLaunchRespectsDisabledAndTheKeepGlidingSetting() {
        let v = ReleaseVelocity(vx: 0, vy: 2_000, captured: false, touched: true, age: 0.065)
        var off = Self.quietOn; off.enabled = false
        var noKeep = Self.quietOn; noKeep.keepGlidingAfterBallRelease = false
        #expect(ScrollGlideRules.quietLaunch(v, momentum: off, appDisabled: false) == nil)
        #expect(ScrollGlideRules.quietLaunch(v, momentum: noKeep, appDisabled: false) == nil)
        #expect(ScrollGlideRules.quietLaunch(v, momentum: Self.quietOn, appDisabled: true) == nil)
        #expect(ScrollGlideRules.quietLaunch(v, momentum: Self.quietOn, appDisabled: false) != nil)
    }

    @Test func quietLaunchRefusesAbsurdSpeed() {
        let absurd = ReleaseVelocity(vx: 0, vy: ScrollGlideRules.maximumSpeed + 1, captured: false, touched: true, age: 0.065)
        let top = ReleaseVelocity(vx: 0, vy: ScrollGlideRules.maximumSpeed, captured: false, touched: true, age: 0.065)
        let nan = ReleaseVelocity(vx: .nan, vy: 2_000, captured: false, touched: true, age: 0.065)
        #expect(ScrollGlideRules.quietLaunch(absurd, momentum: Self.quietOn, appDisabled: false) == nil)
        #expect(ScrollGlideRules.quietLaunch(nan, momentum: Self.quietOn, appDisabled: false) == nil)
        #expect(ScrollGlideRules.quietLaunch(top, momentum: Self.quietOn, appDisabled: false)?.vy == ScrollGlideRules.maximumSpeed)
    }

    @Test func aSleepGapDropsTheHistory() {
        var (tracker, last) = Self.roll(3_000)
        // The wall clock moved on by a minute while the monotonic clock barely did: the Mac slept.
        tracker.add(horizontal: 0, vertical: 30, at: last + 0.01, wall: 1_000 + last + 60)
        #expect(tracker.release(now: last + 0.01) == nil)            // one sample is not a velocity
        tracker.reset()
        #expect(tracker.release(now: last) == nil)
    }

    @Test func fewerThanTwoSamplesIsNoVelocity() {
        var tracker = ScrollReleaseTracker()
        #expect(tracker.release(now: 1) == nil)
        tracker.add(horizontal: 0, vertical: 50, at: 1, wall: 1)
        #expect(tracker.release(now: 1.01) == nil)
    }

    @Test func ballGlideRunsOnlyWhereItIsSwitchedOn() {
        #expect(!ScrollGlideRules.anyBallEnabled(in: AppConfig.default))
        func config(_ device: DeviceKind, _ edit: (inout MomentumSettings) -> Void) -> AppConfig {
            var m = MomentumSettings(); edit(&m)
            var c = AppConfig.default
            c.setDeviceSettings(DeviceSettings(momentum: m), for: device)
            return c
        }
        #expect(ScrollGlideRules.anyBallEnabled(in: config(.istPro) { $0.scroll.enabled = true }))
        #expect(!ScrollGlideRules.anyBallEnabled(in: config(.istPro) { $0.scroll.enabled = false }))
        #expect(!ScrollGlideRules.anyBallEnabled(in: config(.istPro) { $0.scroll.enabled = true; $0.scroll.keepGlidingAfterBallRelease = false }))
        #expect(!ScrollGlideRules.anyBallEnabled(in: config(.trackpad) { $0.scroll.enabled = true }))       // the pad's own driver
        var shared = AppConfig.default
        var m = MomentumSettings(); m.scroll.enabled = true
        shared.sharedWheel.momentum = m
        #expect(ScrollGlideRules.anyBallEnabled(in: shared))
    }

    @Test func aGlideBrakesOnARealClickButNotRightAfterLaunch() {
        let grace = ScrollGlideRules.buttonGrace
        #expect(ScrollGlideRules.shouldBrakeOnButton(isOurs: false, isActive: true, stopOnClick: true, sinceLaunch: grace + 0.01))
        #expect(!ScrollGlideRules.shouldBrakeOnButton(isOurs: true, isActive: true, stopOnClick: true, sinceLaunch: 5))
        #expect(!ScrollGlideRules.shouldBrakeOnButton(isOurs: false, isActive: false, stopOnClick: true, sinceLaunch: 5))
        #expect(!ScrollGlideRules.shouldBrakeOnButton(isOurs: false, isActive: true, stopOnClick: false, sinceLaunch: 5))
        // The click that let go of toggled scroll mode arrives a moment after the launch: it is not a new click.
        #expect(!ScrollGlideRules.shouldBrakeOnButton(isOurs: false, isActive: true, stopOnClick: true, sinceLaunch: 0.02))
        // A wheel click always brakes, a click setting notwithstanding; Perch's own scroll never does.
        #expect(ScrollGlideRules.shouldBrakeOnWheel(isOurs: false, isActive: true))
        #expect(!ScrollGlideRules.shouldBrakeOnWheel(isOurs: true, isActive: true))
        #expect(!ScrollGlideRules.shouldBrakeOnWheel(isOurs: false, isActive: false))
    }

    // MARK: Fresh touch of the ball while a glide runs

    @Test func aBallStillTurningFromTheReleaseDoesNotStopTheGlide() {
        var watch = BallTouchWatch()
        watch.launched(at: 100)
        // Counts every 8 ms, straight from the launch: the ball is still spinning.
        var t = 100.004
        var stopped = false
        for _ in 0..<100 { if watch.count(at: t) { stopped = true }; t += 0.008 }
        #expect(!stopped)
    }

    @Test func countsAfterAQuietGapStopTheGlide() {
        var watch = BallTouchWatch()
        watch.launched(at: 100)
        let tail1 = watch.count(at: 100.03)                         // the tail of the spin
        let tail2 = watch.count(at: 100.05)
        let touch = watch.count(at: 100.5)                          // the ball had been still: a hand is back on it
        // Each count is the new last count, so the next one within the gap is the same touch (the glide has stopped by then).
        let same = watch.count(at: 100.51)
        #expect(!tail1 && !tail2 && touch && !same)
    }

    @Test func theLaunchCountsAsTheLastCount() {
        var late = BallTouchWatch()
        late.launched(at: 50)
        let afterGap = late.count(at: 50 + BallTouchWatch.quietGap + 0.01)       // nothing since the launch, then motion
        var soon = BallTouchWatch()
        soon.launched(at: 50)
        let beforeGap = soon.count(at: 50 + BallTouchWatch.quietGap - 0.01)
        #expect(afterGap && !beforeGap)
    }

    @Test func theQuietGapBoundaryIsInclusive() {
        var under = BallTouchWatch()
        under.launched(at: 0)
        let justUnder = under.count(at: 0 + BallTouchWatch.quietGap - 0.001)
        var exact = BallTouchWatch()
        exact.launched(at: 0)
        let atGap = exact.count(at: 0 + BallTouchWatch.quietGap)
        #expect(!justUnder && atGap)
    }

    @Test func aWatchThatWasNotStartedOrWasResetNeverStops() {
        var watch = BallTouchWatch()
        let idle = watch.count(at: 1_000)
        watch.launched(at: 0)
        watch.reset()
        let reset = watch.count(at: 1_000)
        #expect(!idle && !reset)
    }

    // MARK: Scroll glide stepper (phases and gesture handover)

    /// Runs a stepper to the end at 120 Hz and returns every step it produced.
    private static func run(_ stepper: inout ScrollGlideStepper) -> [ScrollGlideStepper.Step] {
        var all: [ScrollGlideStepper.Step] = []
        var n = 0
        while stepper.isActive && n < 5_000 { all += stepper.tick(dt: 1.0 / 120); n += 1 }
        return all
    }

    @Test func aPhasedGlideBeginsOnceChangesAndEndsExactlyOnce() {
        var s = ScrollGlideStepper(tuning: MomentumTuning(), phases: true, gestureOpen: false)
        let launched = s.launch(vx: 0, vy: 2_000)
        #expect(launched)
        let steps = Self.run(&s)
        #expect(steps.first?.phase == .began)
        #expect(steps.filter { $0.phase == .began }.count == 1)
        #expect(steps.filter { $0.phase == .ended }.count == 1)
        #expect(steps.last?.phase == .ended && steps.last?.vertical == 0 && steps.last?.horizontal == 0)
        #expect(steps.dropFirst().dropLast().allSatisfy { $0.phase == .changed })
        #expect(steps.dropLast().allSatisfy { $0.vertical > 0 && $0.horizontal == 0 })
        #expect(steps.dropLast().map(\.vertical).reduce(0, +) > 500)
        #expect(!s.isActive)
        let after = s.tick(dt: 0.01)
        let again = s.cancel()
        #expect(after.isEmpty)
        #expect(again == nil)                                       // already ended: nothing more to say
    }

    @Test func anOpenGestureIsContinuedNotBegunAgain() {
        var s = ScrollGlideStepper(tuning: MomentumTuning(), phases: true, gestureOpen: true)
        let launched = s.launch(vx: 0, vy: -2_000)
        #expect(launched)
        let steps = Self.run(&s)
        #expect(!steps.contains { $0.phase == .began })
        #expect(steps.first?.phase == .changed)
        #expect(steps.filter { $0.phase == .ended }.count == 1 && steps.last?.phase == .ended)
        #expect(steps.dropLast().allSatisfy { $0.vertical < 0 })
    }

    @Test func aGlideWithoutPhasesNeverSendsAny() {
        var s = ScrollGlideStepper(tuning: MomentumTuning(), phases: false, gestureOpen: true)     // nothing to hand over without phases
        let launched = s.launch(vx: 1_500, vy: 0)
        #expect(launched)
        let steps = Self.run(&s)
        #expect(!steps.isEmpty && steps.allSatisfy { $0.phase == .none && $0.horizontal > 0 && $0.vertical == 0 })
        var braked = ScrollGlideStepper(tuning: MomentumTuning(), phases: false, gestureOpen: false)
        _ = braked.launch(vx: 0, vy: 1_000)
        _ = braked.tick(dt: 0.01)
        let end = braked.cancel()
        #expect(end == nil)
    }

    @Test func brakingAnOpenGestureEndsItOnce() {
        var s = ScrollGlideStepper(tuning: MomentumTuning(), phases: true, gestureOpen: true)
        _ = s.launch(vx: 0, vy: 3_000)
        _ = s.tick(dt: 1.0 / 120)
        let end = s.cancel()
        let second = s.cancel()
        let after = s.tick(dt: 0.01)
        #expect(end == ScrollGlideStepper.Step(horizontal: 0, vertical: 0, phase: .ended))
        #expect(!s.isActive)
        #expect(second == nil)
        #expect(after.isEmpty)
        // A glide braked before it ever moved, and was not handed a gesture, has nothing to close.
        var fresh = ScrollGlideStepper(tuning: MomentumTuning(), phases: true, gestureOpen: false)
        _ = fresh.launch(vx: 0, vy: 3_000)
        let none = fresh.cancel()
        #expect(none == nil)
    }

    @Test func aLaunchTooSlowToMatterStartsNothing() {
        var s = ScrollGlideStepper(tuning: MomentumTuning(), phases: true, gestureOpen: true)
        let slow = s.launch(vx: 0, vy: 1)
        let nan = s.launch(vx: .nan, vy: 5_000)
        #expect(!slow && !nan)
        #expect(!s.isActive)
    }

    @Test func theGlideTravelsFurtherWithMoreGlide() {
        func distance(_ glide: Double) -> Int {
            var s = ScrollGlideStepper(tuning: MomentumTuning(glide: glide), phases: false, gestureOpen: false)
            _ = s.launch(vx: 0, vy: 2_000)
            return Self.run(&s).map(\.vertical).reduce(0, +)
        }
        #expect(distance(0.9) > distance(0.2) * 2)
    }

    // MARK: Trackpad inertia scrolling

    private typealias Tracker = TrackpadScrollTracker
    private static let padOn = TrackpadScrollConditions(momentum: ScrollMomentum(enabled: true), appDisabled: false, padAttributed: true)

    private static func phased(_ phase: Int64, _ vertical: Int = 0, horizontal: Int = 0, continuous: Bool = true,
                               ours: Bool = false) -> TrackpadScrollSample {
        TrackpadScrollSample(isOurs: ours, isContinuous: continuous, scrollPhase: phase, momentumPhase: 0, horizontal: horizontal, vertical: vertical)
    }
    private static func momentum(_ phase: Int64, _ vertical: Int = 10) -> TrackpadScrollSample {
        TrackpadScrollSample(isOurs: false, isContinuous: true, scrollPhase: 0, momentumPhase: phase, horizontal: 0, vertical: vertical)
    }

    /// A two-finger scroll: `began`, then `changed` every 8 ms moving `perEvent` pixels, then `ended` 8 ms after the last. Returns
    /// the decision on `ended` and the time it was made.
    private static func gesture(_ t: inout Tracker, perEvent: Int, events: Int = 20, from t0: Double = 10,
                                _ c: TrackpadScrollConditions = padOn, horizontal: Bool = false) -> (Tracker.Decision, Double) {
        var now = t0
        func h(_ n: Int) -> Int { horizontal ? n : 0 }
        func v(_ n: Int) -> Int { horizontal ? 0 : n }
        _ = t.handle(phased(TrackpadScrollPhase.began, v(perEvent), horizontal: h(perEvent)), c, now: now, wall: 1_000 + now)
        for _ in 0..<events {
            now += 0.008
            _ = t.handle(phased(TrackpadScrollPhase.changed, v(perEvent), horizontal: h(perEvent)), c, now: now, wall: 1_000 + now)
        }
        now += 0.008
        return (t.handle(phased(TrackpadScrollPhase.ended), c, now: now, wall: 1_000 + now), now)
    }

    private static func launched(_ d: Tracker.Decision) -> TrackpadScrollVelocity? {
        if case .launch(let v) = d { return v } else { return nil }
    }

    @Test func aFastTrackpadScrollLaunchesAndItsNativeMomentumIsDropped() {
        var t = Tracker()
        let (end, at) = Self.gesture(&t, perEvent: 40)                          // 5000 px/s
        let v = Self.launched(end)
        #expect(v != nil)
        #expect(abs((v?.vy ?? 0) - 5_000) < 300 && v?.vx == 0)
        t.launchResult(started: true, at: at)
        #expect(t.isSwallowingMomentum)
        var now = at
        var decisions: [Tracker.Decision] = []
        for phase in [TrackpadMomentumPhase.begin, TrackpadMomentumPhase.continue, TrackpadMomentumPhase.continue, TrackpadMomentumPhase.end] {
            now += 0.016
            decisions.append(t.handle(Self.momentum(phase), Self.padOn, now: now, wall: 1_000 + now))
        }
        #expect(decisions.allSatisfy { $0 == .swallow })
        #expect(t.swallowed == 4)
        #expect(!t.isSwallowingMomentum)                                       // its `end` closes it
        now += 0.016
        let stray = t.handle(Self.momentum(TrackpadMomentumPhase.continue), Self.padOn, now: now, wall: 1_000 + now)
        #expect(stray == .pass(declined: nil))                    // nothing launched for it
    }

    @Test func theVelocityFollowsThePostScrollConvention() {
        // The second axis is negated once, from the raw event, so a glide scrolls the way the fingers did.
        let s = TrackpadScrollSample.fromEvent(isOurs: false, isContinuous: true, scrollPhase: 2, momentumPhase: 0, axis1: -7, axis2: 12)
        #expect(s.vertical == -7 && s.horizontal == -12)
        var t = Tracker()
        let (end, _) = Self.gesture(&t, perEvent: -40, horizontal: true)
        let v = Self.launched(end)
        #expect((v?.vx ?? 0) < -4_000 && v?.vy == 0)
    }

    @Test func aGestureTooSlowToGlideKeepsMacOSMomentum() {
        var t = Tracker()
        let (end, at) = Self.gesture(&t, perEvent: 1)                           // 125 px/s: under every minimum
        #expect(end == .pass(declined: .tooSlow))
        let first = t.handle(Self.momentum(TrackpadMomentumPhase.begin), Self.padOn, now: at + 0.01, wall: 1_000 + at + 0.01)
        let next = t.handle(Self.momentum(TrackpadMomentumPhase.continue), Self.padOn, now: at + 0.02, wall: 1_000 + at + 0.02)
        #expect(first == .pass(declined: nil) && next == .pass(declined: nil))
        #expect(t.swallowed == 0 && !t.isSwallowingMomentum)
    }

    @Test func fingersThatStoppedBeforeLiftingDoNotGlide() {
        var t = Tracker()
        var now = 10.0
        _ = t.handle(Self.phased(TrackpadScrollPhase.began, 40), Self.padOn, now: now, wall: 1_000 + now)
        for _ in 0..<20 { now += 0.008; _ = t.handle(Self.phased(TrackpadScrollPhase.changed, 40), Self.padOn, now: now, wall: 1_000 + now) }
        now += 0.2                                                               // held still, then lifted
        let end = t.handle(Self.phased(TrackpadScrollPhase.ended), Self.padOn, now: now, wall: 1_000 + now)
        #expect(end == .pass(declined: .stale))
    }

    @Test func aMagicMouseAWheelAnUnattributedScrollOrPerchsOwnIsNeverDropped() {
        let notPad = TrackpadScrollConditions(momentum: ScrollMomentum(enabled: true), appDisabled: false, padAttributed: false)
        var t = Tracker()
        let (end, at) = Self.gesture(&t, perEvent: 40, notPad)                  // a Magic Mouse: phased, but the pad saw nothing
        #expect(end == .pass(declined: .notPad))
        let m = t.handle(Self.momentum(TrackpadMomentumPhase.begin), notPad, now: at + 0.01, wall: 1_000 + at + 0.01)
        #expect(m == .pass(declined: nil))

        // One event of the gesture not attributed to the pad (a mouse reported mid-gesture) is enough.
        var mixed = Tracker()
        _ = mixed.handle(Self.phased(TrackpadScrollPhase.began, 40), Self.padOn, now: 10, wall: 1_010)
        _ = mixed.handle(Self.phased(TrackpadScrollPhase.changed, 40), notPad, now: 10.008, wall: 1_010.008)
        for i in 2..<20 { _ = mixed.handle(Self.phased(TrackpadScrollPhase.changed, 40), Self.padOn, now: 10 + Double(i) * 0.008, wall: 1_010 + Double(i) * 0.008) }
        let mixedEnd = mixed.handle(Self.phased(TrackpadScrollPhase.ended), Self.padOn, now: 10.17, wall: 1_010.17)
        #expect(mixedEnd == .pass(declined: .notPad))

        // A line scroll (not continuous) with phases is not a trackpad's.
        var lines = Tracker()
        _ = lines.handle(Self.phased(TrackpadScrollPhase.began, 40, continuous: false), Self.padOn, now: 10, wall: 1_010)
        let linesEnd = lines.handle(Self.phased(TrackpadScrollPhase.ended), Self.padOn, now: 10.01, wall: 1_010.01)
        #expect(linesEnd == .pass(declined: .notContinuous))

        // Perch's own events are never measured, never brake and never dropped, even mid-swallow.
        var ours = Tracker()
        let (oursEnd, oursAt) = Self.gesture(&ours, perEvent: 40)
        #expect(Self.launched(oursEnd) != nil)
        ours.launchResult(started: true, at: oursAt)
        var own = Self.momentum(TrackpadMomentumPhase.continue); own.isOurs = true
        #expect(ours.handle(own, Self.padOn, now: oursAt + 0.01, wall: 1_000 + oursAt + 0.01) == .pass(declined: nil))
        #expect(ours.handle(Self.phased(TrackpadScrollPhase.began, 40, ours: true), Self.padOn, now: oursAt + 0.02, wall: 1_000 + oursAt + 0.02)
                == .pass(declined: nil))
        #expect(ours.isSwallowingMomentum)

        // A plain wheel click passes and brakes.
        let wheel = TrackpadScrollSample(isOurs: false, isContinuous: false, scrollPhase: 0, momentumPhase: 0, horizontal: 0, vertical: 1)
        var w = Tracker()
        #expect(w.handle(wheel, Self.padOn, now: 1, wall: 1) == .pass(declined: nil))
    }

    @Test func nativeMomentumIsOnlyDroppedAfterAGlideReallyStarted() {
        var t = Tracker()
        let (end, at) = Self.gesture(&t, perEvent: 40)
        #expect(Self.launched(end) != nil)
        // Before the driver answers nothing is dropped; the emitter declining keeps macOS's momentum.
        t.launchResult(started: false, at: at)
        #expect(!t.isSwallowingMomentum)
        let m = t.handle(Self.momentum(TrackpadMomentumPhase.begin), Self.padOn, now: at + 0.01, wall: 1_000 + at + 0.01)
        #expect(m == .pass(declined: nil))
        // An unanswered launch counts as a decline too.
        var u = Tracker()
        let (uEnd, uAt) = Self.gesture(&u, perEvent: 40)
        #expect(Self.launched(uEnd) != nil)
        let um = u.handle(Self.momentum(TrackpadMomentumPhase.begin), Self.padOn, now: uAt + 0.01, wall: 1_000 + uAt + 0.01)
        #expect(um == .pass(declined: nil) && u.swallowed == 0)
    }

    @Test func momentumThatBeginsBeforeTheEndedLeavesTheGestureToMacOS() {
        var t = Tracker()
        var now = 10.0
        _ = t.handle(Self.phased(TrackpadScrollPhase.began, 40), Self.padOn, now: now, wall: 1_000 + now)
        for _ in 0..<20 { now += 0.008; _ = t.handle(Self.phased(TrackpadScrollPhase.changed, 40), Self.padOn, now: now, wall: 1_000 + now) }
        now += 0.008
        let first = t.handle(Self.momentum(TrackpadMomentumPhase.begin), Self.padOn, now: now, wall: 1_000 + now)
        #expect(first == .pass(declined: .momentumFirst))
        now += 0.008
        // The late `ended` launches nothing, and the momentum keeps going through.
        let late = t.handle(Self.phased(TrackpadScrollPhase.ended), Self.padOn, now: now, wall: 1_000 + now)
        #expect(late == .pass(declined: nil))
        now += 0.008
        #expect(t.handle(Self.momentum(TrackpadMomentumPhase.continue), Self.padOn, now: now, wall: 1_000 + now) == .pass(declined: nil))
        #expect(t.swallowed == 0 && !t.isSwallowingMomentum)
    }

    @Test func aStrayMomentumContinueMidGestureNeitherLaunchesNorSpoilsTheGesture() {
        var t = Tracker()
        var now = 10.0
        _ = t.handle(Self.phased(TrackpadScrollPhase.began, 40), Self.padOn, now: now, wall: 1_000 + now)
        for i in 0..<20 {
            now += 0.008
            if i == 10 {
                // The tail of a previous gesture's momentum, arriving mid-gesture.
                #expect(t.handle(Self.momentum(TrackpadMomentumPhase.continue), Self.padOn, now: now, wall: 1_000 + now) == .pass(declined: nil))
                #expect(t.handle(Self.momentum(TrackpadMomentumPhase.end), Self.padOn, now: now, wall: 1_000 + now) == .pass(declined: nil))
            }
            _ = t.handle(Self.phased(TrackpadScrollPhase.changed, 40), Self.padOn, now: now, wall: 1_000 + now)
        }
        now += 0.008
        let end = t.handle(Self.phased(TrackpadScrollPhase.ended), Self.padOn, now: now, wall: 1_000 + now)
        #expect(Self.launched(end) != nil)                                        // only `ended` launches, and it still does
    }

    /// The tracker and the emitter's brake rule together, as the tap runs them: the emitter's watch sees each event first (and may
    /// brake the glide), then the tracker decides. Nothing may ever be dropped without a live glide to replace it.
    private static func runTogether(_ events: [TrackpadScrollSample], glideStarts: Bool = true) -> (swallowedWithoutGlide: Int, swallowed: Int, glideAliveAtEnd: Bool) {
        var t = Tracker()
        var glide = false
        var orphans = 0, dropped = 0
        var now = 10.0
        for e in events {
            now += 0.008
            if ScrollGlideRules.shouldBrakeOnWheel(isOurs: e.isOurs, isActive: glide,
                                                   isNativeMomentum: e.scrollPhase == 0 && e.momentumPhase != 0, padGlide: true) { glide = false }
            switch t.handle(e, Self.padOn, now: now, wall: 1_000 + now) {
            case .launch: glide = glideStarts; t.launchResult(started: glideStarts, at: now)
            case .swallow: dropped += 1; if !glide { orphans += 1 }
            case .pass: break
            }
        }
        return (orphans, dropped, glide)
    }

    @Test func nothingIsEverDroppedWithoutAGlideRunning() {
        let changed = Array(repeating: Self.phased(TrackpadScrollPhase.changed, 40), count: 20)
        let tail = [Self.momentum(TrackpadMomentumPhase.continue), Self.momentum(TrackpadMomentumPhase.continue), Self.momentum(TrackpadMomentumPhase.end)]
        // The review's sequence: momentum begins before the `ended`.
        let early = [Self.phased(TrackpadScrollPhase.began, 40)] + changed
            + [Self.momentum(TrackpadMomentumPhase.begin), Self.phased(TrackpadScrollPhase.ended)] + tail
        let a = Self.runTogether(early)
        #expect(a.swallowedWithoutGlide == 0 && a.swallowed == 0)
        // The usual order: the glide launches on `ended`, survives its own momentum, and every dropped event has a glide behind it.
        let usual = [Self.phased(TrackpadScrollPhase.began, 40)] + changed
            + [Self.phased(TrackpadScrollPhase.ended), Self.momentum(TrackpadMomentumPhase.begin)] + tail
        let b = Self.runTogether(usual)
        #expect(b.swallowedWithoutGlide == 0 && b.swallowed == 4 && b.glideAliveAtEnd)
        // The emitter declining: nothing dropped.
        let c = Self.runTogether(usual, glideStarts: false)
        #expect(c.swallowed == 0)
        // A finger landing (or a wheel tick) brakes the glide, and whatever momentum trickles in after it goes through.
        for brake in [Self.phased(TrackpadScrollPhase.mayBegin),
                      TrackpadScrollSample(isOurs: false, isContinuous: false, scrollPhase: 0, momentumPhase: 0, horizontal: 0, vertical: 1)] {
            let braked = [Self.phased(TrackpadScrollPhase.began, 40)] + changed
                + [Self.phased(TrackpadScrollPhase.ended), Self.momentum(TrackpadMomentumPhase.begin), brake] + tail
            let d = Self.runTogether(braked)
            #expect(!d.glideAliveAtEnd && d.swallowedWithoutGlide == 0 && d.swallowed == 1)
        }
    }

    @Test func everyRealPhaseEventBrakesAndANewGestureStopsTheDropping() {
        var t = Tracker()
        let (end, at) = Self.gesture(&t, perEvent: 40)
        #expect(Self.launched(end) != nil)
        t.launchResult(started: true, at: at)
        // A finger landing (mayBegin) brakes the glide, so nothing more is dropped.
        let land = t.handle(Self.phased(TrackpadScrollPhase.mayBegin), Self.padOn, now: at + 0.05, wall: 1_000 + at + 0.05)
        #expect(land == .pass(declined: nil) && !t.isSwallowingMomentum)
        #expect(t.handle(Self.momentum(TrackpadMomentumPhase.continue), Self.padOn, now: at + 0.06, wall: 1_000 + at + 0.06) == .pass(declined: nil))
        let began = t.handle(Self.phased(TrackpadScrollPhase.began, 5), Self.padOn, now: at + 0.07, wall: 1_000 + at + 0.07)
        #expect(began == .pass(declined: nil))
        #expect(!t.isSwallowingMomentum)
        #expect(t.handle(Self.phased(TrackpadScrollPhase.changed, 5), Self.padOn, now: at + 0.08, wall: 1_000 + at + 0.08) == .pass(declined: nil))
        // A cancelled gesture glides nothing.
        let cancelled = t.handle(Self.phased(TrackpadScrollPhase.cancelled), Self.padOn, now: at + 0.09, wall: 1_000 + at + 0.09)
        #expect(cancelled == .pass(declined: nil))
        #expect(t.handle(Self.phased(TrackpadScrollPhase.ended), Self.padOn, now: at + 0.1, wall: 1_000 + at + 0.1) == .pass(declined: nil))
    }

    @Test func momentumThatGoesQuietWithoutItsEndIsNoLongerDropped() {
        var t = Tracker()
        let (end, at) = Self.gesture(&t, perEvent: 40)
        #expect(Self.launched(end) != nil)
        t.launchResult(started: true, at: at)
        let inGap = at + TrackpadScrollRules.momentumGap - 0.01
        #expect(t.handle(Self.momentum(TrackpadMomentumPhase.continue), Self.padOn, now: inGap, wall: 1_000 + inGap) == .swallow)
        let late = inGap + TrackpadScrollRules.momentumGap + 0.01
        #expect(t.handle(Self.momentum(TrackpadMomentumPhase.continue), Self.padOn, now: late, wall: 1_000 + late) == .pass(declined: nil))
        #expect(!t.isSwallowingMomentum)
    }

    @Test func trackpadMomentumOffOrAnExcludedAppDoesNothing() {
        let off = TrackpadScrollConditions(momentum: ScrollMomentum(enabled: false), appDisabled: false, padAttributed: true)
        var t = Tracker()
        let (end, at) = Self.gesture(&t, perEvent: 40, off)
        #expect(end == .pass(declined: .off))
        #expect(t.handle(Self.momentum(TrackpadMomentumPhase.begin), off, now: at + 0.01, wall: 1_000 + at + 0.01) == .pass(declined: nil))
        let excluded = TrackpadScrollConditions(momentum: ScrollMomentum(enabled: true), appDisabled: true, padAttributed: true)
        var e = Tracker()
        #expect(Self.gesture(&e, perEvent: 40, excluded).0 == .pass(declined: .appDisabled))
    }

    @Test func aSleepInTheMiddleOfAGestureMeasuresNothing() {
        var t = Tracker()
        _ = t.handle(Self.phased(TrackpadScrollPhase.began, 40), Self.padOn, now: 10, wall: 1_010)
        _ = t.handle(Self.phased(TrackpadScrollPhase.changed, 40), Self.padOn, now: 10.008, wall: 1_010.008)
        // The wall clock jumped a minute while the monotonic clock barely moved: the Mac slept.
        _ = t.handle(Self.phased(TrackpadScrollPhase.changed, 40), Self.padOn, now: 10.016, wall: 1_070.016)
        let end = t.handle(Self.phased(TrackpadScrollPhase.ended), Self.padOn, now: 10.024, wall: 1_070.024)
        #expect(end == .pass(declined: .noVelocity))
    }

    @Test func trackpadLaunchSpeedBoundaries() {
        let on = ScrollMomentum(enabled: true, tuning: MomentumTuning(sensitivity: 0.5))
        let minimum = TrackpadScrollRules.minimumSpeed(sensitivity: 0.5)
        func v(_ speed: Double, age: Double = 0.01, touched: Bool = true) -> ReleaseVelocity {
            ReleaseVelocity(vx: 0, vy: speed, captured: false, touched: touched, age: age)
        }
        #expect((try? TrackpadScrollRules.launch(v(minimum), momentum: on).get()) == TrackpadScrollVelocity(vx: 0, vy: minimum))
        #expect(TrackpadScrollRules.launch(v(minimum - 1), momentum: on) == .failure(.tooSlow))
        #expect((try? TrackpadScrollRules.launch(v(TrackpadScrollRules.maximumSpeed), momentum: on).get()) != nil)
        #expect(TrackpadScrollRules.launch(v(TrackpadScrollRules.maximumSpeed + 1), momentum: on) == .failure(.tooFast))
        #expect((try? TrackpadScrollRules.launch(v(5_000, age: TrackpadScrollRules.maximumAge), momentum: on).get()) != nil)
        #expect(TrackpadScrollRules.launch(v(5_000, age: TrackpadScrollRules.maximumAge + 0.001), momentum: on) == .failure(.stale))
        #expect(TrackpadScrollRules.launch(v(5_000, touched: false), momentum: on) == .failure(.noVelocity))
        #expect(TrackpadScrollRules.launch(nil, momentum: on) == .failure(.noVelocity))
        #expect(TrackpadScrollRules.launch(ReleaseVelocity(vx: .nan, vy: 5_000, captured: false, touched: true, age: 0), momentum: on) == .failure(.noVelocity))
        #expect(TrackpadScrollRules.launch(v(5_000), momentum: ScrollMomentum(enabled: false)) == .failure(.off))
        // Higher sensitivity launches from a gentler flick; the slider is held to 0 through 1.
        #expect(TrackpadScrollRules.minimumSpeed(sensitivity: 1) < TrackpadScrollRules.minimumSpeed(sensitivity: 0))
        #expect(TrackpadScrollRules.minimumSpeed(sensitivity: 0) == TrackpadScrollRules.slowestMinimumSpeed)
        #expect(TrackpadScrollRules.minimumSpeed(sensitivity: 9) == TrackpadScrollRules.minimumSpeed(sensitivity: 1))
        #expect(TrackpadScrollRules.minimumSpeed(sensitivity: .nan) == TrackpadScrollRules.minimumSpeed(sensitivity: MomentumTuning().sensitivity))
    }

    @Test func aScrollIsThePadsOnlyWithFreshTwoFingerContactAndNoMouse() {
        let window = TrackpadScrollRules.contactWindow, quiet = TrackpadScrollRules.mouseQuietPeriod
        #expect(TrackpadScrollRules.isPadScroll(now: 10, lastTwoFingerContact: 10 - 0.01, lastMouseActivity: nil))
        #expect(TrackpadScrollRules.isPadScroll(now: 10, lastTwoFingerContact: 10 - window, lastMouseActivity: nil))
        #expect(!TrackpadScrollRules.isPadScroll(now: 10, lastTwoFingerContact: 10 - window - 0.001, lastMouseActivity: nil))
        #expect(!TrackpadScrollRules.isPadScroll(now: 10, lastTwoFingerContact: nil, lastMouseActivity: nil))       // no pad seen
        #expect(!TrackpadScrollRules.isPadScroll(now: 10, lastTwoFingerContact: 10.5, lastMouseActivity: nil))      // clocks disagree
        #expect(!TrackpadScrollRules.isPadScroll(now: .nan, lastTwoFingerContact: 10, lastMouseActivity: nil))
        // A mouse or ball reporting just now: the scroll may be its own.
        #expect(!TrackpadScrollRules.isPadScroll(now: 10, lastTwoFingerContact: 9.99, lastMouseActivity: 10 - quiet + 0.01))
        #expect(TrackpadScrollRules.isPadScroll(now: 10, lastTwoFingerContact: 9.99, lastMouseActivity: 10 - quiet))
    }

    @Test func theGlideEmitterRunsForTheTrackpadToo() {
        func config(_ device: DeviceKind, _ edit: (inout MomentumSettings) -> Void) -> AppConfig {
            var m = MomentumSettings(); edit(&m)
            var c = AppConfig.default
            c.setDeviceSettings(DeviceSettings(momentum: m), for: device)
            return c
        }
        #expect(!ScrollGlideRules.trackpadEnabled(in: AppConfig.default) && !ScrollGlideRules.anyGlideEnabled(in: AppConfig.default))
        let pad = config(.trackpad) { $0.scroll.enabled = true }
        #expect(ScrollGlideRules.trackpadEnabled(in: pad) && ScrollGlideRules.anyGlideEnabled(in: pad))
        #expect(!ScrollGlideRules.anyBallEnabled(in: pad))                       // the ball rule is unchanged
        // The trackball's own setting does not apply to the pad, and the pad does not inherit the shared wheel's.
        #expect(ScrollGlideRules.trackpadEnabled(in: config(.trackpad) { $0.scroll.enabled = true; $0.scroll.keepGlidingAfterBallRelease = false }))
        var shared = AppConfig.default
        var m = MomentumSettings(); m.scroll.enabled = true
        shared.sharedWheel.momentum = m
        #expect(!ScrollGlideRules.trackpadEnabled(in: shared) && ScrollGlideRules.anyGlideEnabled(in: shared))
        let ball = config(.istPro) { $0.scroll.enabled = true }
        #expect(ScrollGlideRules.anyGlideEnabled(in: ball) && !ScrollGlideRules.trackpadEnabled(in: ball))
    }

    @Test func aClickBrakesAPadGlideAtOnceWithNoBallGrace() {
        #expect(ScrollGlideRules.shouldBrakeOnButton(isOurs: false, isActive: true, stopOnClick: true, sinceLaunch: 0.01, padGlide: true))
        #expect(!ScrollGlideRules.shouldBrakeOnButton(isOurs: false, isActive: true, stopOnClick: true, sinceLaunch: 0.01, padGlide: false))
        #expect(!ScrollGlideRules.shouldBrakeOnButton(isOurs: false, isActive: true, stopOnClick: false, sinceLaunch: 0.01, padGlide: true))
        #expect(!ScrollGlideRules.shouldBrakeOnButton(isOurs: true, isActive: true, stopOnClick: true, sinceLaunch: 0.01, padGlide: true))
    }

    @Test func aPadGlideIsNotBrakedByTheMomentumItReplaced() {
        #expect(!ScrollGlideRules.shouldBrakeOnWheel(isOurs: false, isActive: true, isNativeMomentum: true, padGlide: true))
        #expect(ScrollGlideRules.shouldBrakeOnWheel(isOurs: false, isActive: true, isNativeMomentum: false, padGlide: true))  // a hand
        #expect(ScrollGlideRules.shouldBrakeOnWheel(isOurs: false, isActive: true, isNativeMomentum: true, padGlide: false))  // a ball's glide
        #expect(!ScrollGlideRules.shouldBrakeOnWheel(isOurs: true, isActive: true, isNativeMomentum: false, padGlide: true))
    }
}

/// What the Momentum settings screens do when someone edits a preset, a slider or a switch.
@Suite struct MomentumEditingTests {
    @Test func aNamedPresetWritesItsOwnValues() {
        for p in [MomentumPreset.off, .lightBall, .heavyBall, .silky] {
            var t = MomentumTuning(preset: .custom, glide: 0.11, firmness: 0.22, sensitivity: 0.33)
            t.choose(p)
            #expect(t == MomentumTuning.preset(p))
        }
    }

    @Test func choosingCustomKeepsTheSlidersWhereTheyAre() {
        var t = MomentumTuning.preset(.silky)
        t.choose(.custom)
        #expect(t.preset == .custom)
        #expect(t.glide == MomentumTuning.preset(.silky).glide)
        #expect(t.firmness == MomentumTuning.preset(.silky).firmness)
        #expect(t.sensitivity == MomentumTuning.preset(.silky).sensitivity)
    }

    @Test func movingAnySliderSwitchesToCustom() {
        for slider in [\MomentumTuning.glide, \MomentumTuning.firmness, \MomentumTuning.sensitivity] {
            var t = MomentumTuning.preset(.heavyBall)
            t.move(slider, to: 0.9)
            #expect(t.preset == .custom)
            #expect(t[keyPath: slider] == 0.9)
            // The other two stay as the preset had them.
            let heavy = MomentumTuning.preset(.heavyBall)
            for other in [\MomentumTuning.glide, \MomentumTuning.firmness, \MomentumTuning.sensitivity] where other != slider {
                #expect(t[keyPath: other] == heavy[keyPath: other])
            }
        }
    }

    @Test func aSliderSetToItsCurrentValueKeepsTheNamedPreset() {
        var t = MomentumTuning.preset(.lightBall)
        t.move(\.glide, to: MomentumTuning.preset(.lightBall).glide)
        #expect(t.preset == .lightBall)
        t.move(\.glide, to: .nan)
        #expect(t == MomentumTuning.preset(.lightBall))
    }

    @Test func slidersAreHeldToZeroThroughOne() {
        var t = MomentumTuning()
        t.move(\.firmness, to: 3)
        #expect(t.firmness == 1)
        t.move(\.firmness, to: -2)
        #expect(t.firmness == 0)
    }

    @Test func offIsNotOfferedAndAStoredOffShowsAsCustomWithoutBeingRewritten() {
        #expect(MomentumPreset.choices == [.lightBall, .heavyBall, .silky, .custom])
        #expect(!MomentumPreset.choices.contains(.off))
        let off = MomentumTuning.preset(.off)
        #expect(off.preset == .off)
        #expect(off.displayedPreset == .custom)
        #expect(off == MomentumTuning.preset(.off))                   // showing it changes nothing
        for p in MomentumPreset.choices { #expect(MomentumTuning.preset(p).displayedPreset == p) }
    }

    @Test func sliderNoiseNeitherBreaksTheDefaultNorFlipsAPreset() {
        // What Slider(step: 0.05) and the typed value produce: whole numbers times 0.05, with floating point noise.
        let noisy: [(Int, Double)] = [(12, 0.6), (14, 0.7), (19, 0.95), (7, 0.35)]
        for (n, clean) in noisy {
            let value = Double(n) * 0.05
            #expect(MomentumTuning.quantised(value) == clean)
        }
        // Dragging Glide away from 0.6 and back, with the noisy 0.6, leaves the default, so nothing is stored.
        var s = MomentumSettings()
        s.cursor.enabled = true
        s.cursor.tuning.move(\.glide, to: 0.3)
        s.cursor.tuning.move(\.glide, to: Double(12) * 0.05)
        s.cursor.enabled = false
        #expect(s.stored == nil)
        var config = AppConfig.default
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = true }
        config.editMomentum(for: .trackpad) { $0.cursor.tuning.move(\.glide, to: 0.3) }
        config.editMomentum(for: .trackpad) { $0.cursor.tuning.move(\.glide, to: Double(12) * 0.05) }
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = false }
        #expect(config.deviceSettings(for: .trackpad).momentum == nil)
        // The default's other sliders reached the same way.
        var d = MomentumTuning()
        d.move(\.sensitivity, to: 0.2); d.move(\.sensitivity, to: Double(14) * 0.05)
        d.move(\.firmness, to: 0.2); d.move(\.firmness, to: Double(10) * 0.05)
        #expect(d == MomentumTuning())
        // Landing on a preset's own number does not flip it to Custom.
        var light = MomentumTuning.preset(.lightBall)                  // firmness 0.6, sensitivity 0.7
        light.move(\.firmness, to: Double(12) * 0.05)
        light.move(\.sensitivity, to: Double(14) * 0.05)
        #expect(light == MomentumTuning.preset(.lightBall))
        var silky = MomentumTuning.preset(.silky)                      // glide 0.95
        silky.move(\.glide, to: Double(19) * 0.05)
        #expect(silky.preset == .silky)
        var heavy = MomentumTuning.preset(.heavyBall)                  // firmness 0.35
        heavy.move(\.firmness, to: Double(7) * 0.05)
        #expect(heavy.preset == .heavyBall)
    }

    @Test func allDefaultsStoreNothing() {
        #expect(MomentumSettings().stored == nil)
        var s = MomentumSettings(); s.cursor.enabled = true
        #expect(s.stored == s)
        // Picking Custom with the default sliders is still the default.
        var d = MomentumSettings(); d.cursor.tuning.choose(.custom)
        #expect(d.stored == nil)
    }

    @Test func coastAndInertiaOnThenOffLeaveNothingStoredForTheTrackpad() {
        var config = AppConfig.default
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = true }
        #expect(config.momentum(for: .trackpad).cursor.enabled)
        #expect(config.deviceSettings(for: .trackpad).momentum != nil)
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = false }
        #expect(config.deviceSettings(for: .trackpad).momentum == nil)
        #expect(config.deviceSettings[DeviceKind.trackpad.rawValue] == nil)

        config.editMomentum(for: .trackpad) { $0.scroll.enabled = true }
        #expect(config.momentum(for: .trackpad).scroll.enabled)
        config.editMomentum(for: .trackpad) { $0.scroll.enabled = false }
        #expect(config.deviceSettings(for: .trackpad).momentum == nil)
        #expect(config.deviceSettings[DeviceKind.trackpad.rawValue] == nil)
    }

    @Test func switchingOneFeatureOffKeepsTheOther() {
        var config = AppConfig.default
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = true; $0.scroll.enabled = true }
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = false }
        let m = config.momentum(for: .trackpad)
        #expect(!m.cursor.enabled && m.scroll.enabled)
        #expect(config.deviceSettings(for: .trackpad).momentum != nil)
    }

    @Test func tuningAndPresetEditsRoundTripThroughTheConfig() {
        var config = AppConfig.default
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = true; $0.cursor.tuning.choose(.silky) }
        #expect(config.momentum(for: .trackpad).cursor.tuning == MomentumTuning.preset(.silky))
        config.editMomentum(for: .trackpad) { $0.cursor.tuning.move(\.glide, to: 0.5) }
        let t = config.momentum(for: .trackpad).cursor.tuning
        #expect(t.preset == .custom && t.glide == 0.5)
        // Everything back to its start, and nothing is kept.
        config.editMomentum(for: .trackpad) { $0.cursor = CursorMomentum() }
        #expect(config.deviceSettings(for: .trackpad).momentum == nil)
    }

    @Test func otherTrackpadSettingsSurviveMomentumComingAndGoing() {
        var config = AppConfig.default
        var s = config.deviceSettings(for: .trackpad)
        s.trackpad = TrackpadGestureSettings(); s.trackpad?.tapTime = 0.3
        config.setDeviceSettings(s, for: .trackpad)
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = true }
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = false }
        #expect(config.deviceSettings(for: .trackpad).momentum == nil)
        #expect(config.deviceSettings(for: .trackpad).trackpad?.tapTime == 0.3)
    }

    @Test func aMouseOptingOutOfASharedChoiceKeepsItsOwnDefault() {
        var config = AppConfig.default
        // No shared choice: switching a mouse on and off leaves nothing.
        config.editMomentum(for: .istPro) { $0.scroll.enabled = true }
        config.editMomentum(for: .istPro) { $0.scroll.enabled = false }
        #expect(config.deviceSettings(for: .istPro).momentum == nil)

        // A shared choice is on: a mouse switched off must say so, or it would follow the shared one again.
        config.editMomentum(for: nil) { $0.scroll.enabled = true }
        #expect(config.momentum(for: .istPro).scroll.enabled)
        config.editMomentum(for: .istPro) { $0.scroll.enabled = false }
        #expect(config.deviceSettings(for: .istPro).momentum == MomentumSettings())
        #expect(!config.momentum(for: .istPro).scroll.enabled)
        // The trackpad never follows the shared choice, so it keeps nothing.
        config.editMomentum(for: .trackpad) { $0.scroll.enabled = true }
        config.editMomentum(for: .trackpad) { $0.scroll.enabled = false }
        #expect(config.deviceSettings(for: .trackpad).momentum == nil)
    }

    @Test func theSharedChoiceStoresNothingWhenItIsTheDefault() {
        var config = AppConfig.default
        config.editMomentum(for: nil) { $0.scroll.enabled = true }
        #expect(config.sharedWheel.momentum != nil)
        config.editMomentum(for: nil) { $0.scroll.enabled = false }
        #expect(config.sharedWheel.momentum == nil && config.sharedWheel.isEmpty)
    }
}

@Suite struct MomentumSearchTests {
    @Test func searchFindsCoastAndInertiaAndCoastLandsOnItsOwnRow() {
        let index = SearchCatalog.all
        let coast = SearchEngine.search("coast", in: index, recents: [], limit: 8).map(\.entry)
        #expect(coast.contains { $0.id == "setting:momentum.cursor" })
        #expect(coast.first { $0.id == "setting:momentum.cursor" }?.anchor == "momentum.cursor")
        let inertia = SearchEngine.search("inertia", in: index, recents: [], limit: 8).map(\.entry)
        #expect(inertia.contains { $0.id == "setting:momentum.scroll" })
        // Inertia scrolling lands on its own section, not on Smooth scrolling.
        #expect(inertia.first { $0.id == "setting:momentum.scroll" }?.anchor == "momentum.scroll")
    }
}

@Suite struct InertiaScrollEditingTests {
    @Test func aMouseSwitchedOnThenOffWithNoSharedChoiceStoresNothing() {
        var config = AppConfig.default
        config.editMomentum(for: .istPro) { $0.scroll.enabled = true }
        #expect(config.momentumShown(for: .istPro).scroll.enabled)
        config.editMomentum(for: .istPro) { $0.scroll.tuning.choose(.heavyBall) }
        config.editMomentum(for: .istPro) { $0.scroll.tuning = MomentumTuning() }
        config.editMomentum(for: .istPro) { $0.scroll.enabled = false }
        #expect(config.deviceSettings(for: .istPro).momentum == nil)
        #expect(config.deviceSettings[DeviceKind.istPro.rawValue] == nil)
        #expect(config.sharedWheel.momentum == nil)
    }

    @Test func theSharedDefaultSwitchedOnThenOffStoresNothing() {
        var config = AppConfig.default
        config.editMomentum(for: nil) { $0.scroll.enabled = true }
        #expect(config.momentumShown(for: nil).scroll.enabled)
        #expect(config.momentumShown(for: .istPro).scroll.enabled)          // a mouse with no choice of its own follows it
        config.editMomentum(for: nil) { $0.scroll.enabled = false }
        #expect(config.sharedWheel.momentum == nil)
        #expect(!config.momentumShown(for: .istPro).scroll.enabled)
    }

    @Test func aMouseOptingOutOfANonDefaultSharedChoiceKeepsAnExplicitDefault() {
        var config = AppConfig.default
        config.editMomentum(for: nil) { $0.scroll.enabled = true; $0.scroll.tuning.choose(.silky) }
        #expect(config.momentumShown(for: .istPro).scroll.tuning == MomentumTuning.preset(.silky))
        // The mouse switches it off: it must stay off even though everything else is the shared choice's.
        config.editMomentum(for: .istPro) { $0.scroll.enabled = false }
        #expect(!config.momentumShown(for: .istPro).scroll.enabled)
        // Switching the mouse back to its own default values is an explicit default, not "follow the shared choice".
        config.editMomentum(for: .istPro) { $0 = MomentumSettings() }
        #expect(config.deviceSettings(for: .istPro).momentum == MomentumSettings())
        #expect(!config.momentumShown(for: .istPro).scroll.enabled)
        // Other mice still follow the shared choice.
        #expect(config.momentumShown(for: .huge).scroll.enabled)
    }

    @Test func aMouseTuningStartsFromTheSharedChoiceAndThenDiverges() {
        var config = AppConfig.default
        config.editMomentum(for: nil) { $0.scroll.enabled = true; $0.scroll.tuning.choose(.lightBall) }
        config.editMomentum(for: .istPro) { $0.scroll.tuning.move(\.glide, to: 0.9) }
        let mine = config.momentumShown(for: .istPro).scroll
        #expect(mine.enabled && mine.tuning.glide == 0.9 && mine.tuning.preset == .custom)
        #expect(mine.tuning.firmness == MomentumTuning.preset(.lightBall).firmness)   // the rest came from the shared choice
        #expect(config.momentumShown(for: nil).scroll.tuning == MomentumTuning.preset(.lightBall))   // the shared one is untouched
    }

    @Test func theScrollModeAndClickTogglesRoundTripAndTheirDefaultsStoreNothing() {
        var config = AppConfig.default
        config.editMomentum(for: .istPro) { $0.scroll.enabled = true; $0.scroll.keepGlidingAfterBallRelease = false; $0.scroll.stopOnClick = false }
        let s = config.momentumShown(for: .istPro).scroll
        #expect(!s.keepGlidingAfterBallRelease && !s.stopOnClick)
        config.editMomentum(for: .istPro) { $0.scroll = ScrollMomentum() }
        #expect(config.deviceSettings(for: .istPro).momentum == nil)
    }

    @Test func theAppListIsPartOfWhatIsStored() {
        var config = AppConfig.default
        config.editMomentum(for: .trackpad) { $0.disabledApps = MomentumAppList.adding("com.apple.Safari", to: $0.disabledApps) }
        #expect(config.momentumShown(for: .trackpad).disabledApps == ["com.apple.Safari"])
        #expect(config.deviceSettings(for: .trackpad).momentum != nil)        // an app on the list is a choice, even with everything off
        config.editMomentum(for: .trackpad) { $0.disabledApps = MomentumAppList.removing("COM.APPLE.SAFARI", from: $0.disabledApps) }
        #expect(config.deviceSettings(for: .trackpad).momentum == nil)
        // Coast and Inertia on the pad share the one list.
        config.editMomentum(for: .trackpad) { $0.cursor.enabled = true; $0.scroll.enabled = true; $0.disabledApps = ["com.figma.Desktop"] }
        let m = config.momentumShown(for: .trackpad)
        #expect(m.disabledApps == ["com.figma.Desktop"] && m.cursor.enabled && m.scroll.enabled)
    }
}

@Suite struct MomentumAppListEditingTests {
    @Test func addingAppendsAndTrims() {
        #expect(MomentumAppList.adding("  com.apple.Safari ", to: ["com.figma.Desktop"]) == ["com.figma.Desktop", "com.apple.Safari"])
        #expect(MomentumAppList.adding("com.apple.Safari", to: []) == ["com.apple.Safari"])
    }

    @Test func addingIgnoresDuplicatesAndBlanksWhateverTheCase() {
        let list = ["com.apple.Safari"]
        #expect(MomentumAppList.adding("com.apple.safari", to: list) == list)
        #expect(MomentumAppList.adding(" COM.APPLE.SAFARI ", to: list) == list)
        #expect(MomentumAppList.adding("", to: list) == list)
        #expect(MomentumAppList.adding("   ", to: list) == list)
    }

    @Test func removingTakesEveryCopyIgnoringCaseAndKeepsTheOrderOfTheRest() {
        let list = ["a.one", "B.Two", "a.ONE", "c.three"]
        #expect(MomentumAppList.removing("A.One", from: list) == ["B.Two", "c.three"])
        #expect(MomentumAppList.removing(" b.two ", from: list) == ["a.one", "a.ONE", "c.three"])
        #expect(MomentumAppList.removing("not.there", from: list) == list)
        #expect(MomentumAppList.removing("", from: list) == list)
    }

    @Test func addedAndRemovedAppsMatchTheWayTheDriversLookThemUp() {
        let list = MomentumAppList.adding("com.apple.Safari", to: [])
        #expect(MomentumAppList.contains("com.apple.safari", in: list))
        #expect(!MomentumAppList.contains("com.apple.safari", in: MomentumAppList.removing("com.apple.Safari", from: list)))
    }

    @Test func theAddMenuOffersRunningAppsNotAlreadyListedOnceEachInNameOrder() {
        let running = [
            RunningAppChoice(bundleID: "com.apple.Safari", name: "Safari"),
            RunningAppChoice(bundleID: "com.figma.Desktop", name: "figma"),
            RunningAppChoice(bundleID: "com.apple.safari", name: "Safari (second copy)"),   // same id, different case: once
            RunningAppChoice(bundleID: "", name: "No id"),                                  // no id: left out
            RunningAppChoice(bundleID: "com.example.Quiet", name: "  "),                    // blank name: the id stands in
            RunningAppChoice(bundleID: "com.apple.Notes", name: "Notes"),
        ]
        let offered = MomentumAppList.choices(running: running, excluding: ["COM.APPLE.NOTES"])
        #expect(offered.map(\.name) == ["com.example.Quiet", "figma", "Safari"])
        #expect(offered.map(\.bundleID) == ["com.example.Quiet", "com.figma.Desktop", "com.apple.Safari"])
        #expect(MomentumAppList.choices(running: [], excluding: []).isEmpty)
    }
}

// Shared Inertia on the trackpad: one switch in the shared section makes the trackpad's Inertia scrolling follow the shared
// settings. `AppConfig.momentum(for: .trackpad)` is the only place that applies it, and the stored trackpad record is never rewritten.
@Suite struct SharedInertiaOnTrackpadTests {
    /// Shared scroll on, with tuning that no default produces.
    private static var sharedScroll: ScrollMomentum {
        var s = ScrollMomentum(enabled: true, tuning: .preset(.heavyBall), keepGlidingAfterBallRelease: false, stopOnClick: false)
        s.tuning.sensitivity = 0.35
        return s
    }

    private static func following(own: MomentumSettings? = nil, shared: MomentumSettings? = MomentumSettings(scroll: sharedScroll)) -> AppConfig {
        var c = AppConfig.default
        c.sharedWheel.momentum = shared
        c.sharedWheel.momentumOnTrackpad = true
        if let own { c.setDeviceSettings(DeviceSettings(momentum: own), for: .trackpad) }
        return c
    }

    @Test func followingMakesTheTrackpadUseTheSharedScroll() {
        // Even when the trackpad's own scroll is off, or on with other tuning.
        for own in [MomentumSettings(), MomentumSettings(scroll: ScrollMomentum(enabled: true, tuning: .preset(.silky)))] {
            let c = Self.following(own: own)
            #expect(c.momentum(for: .trackpad).scroll == Self.sharedScroll)
        }
        #expect(Self.following().momentum(for: .trackpad).scroll == Self.sharedScroll)
    }

    @Test func followingKeepsCoastTheTrackpadsOwn() {
        var own = MomentumSettings()
        own.cursor.enabled = true; own.cursor.edge = .bounce; own.cursor.tuning = .preset(.silky)
        var shared = MomentumSettings(scroll: Self.sharedScroll)
        shared.cursor.enabled = true; shared.cursor.tuning = .preset(.heavyBall)   // never read for the trackpad
        let c = Self.following(own: own, shared: shared)
        #expect(c.momentum(for: .trackpad).cursor == own.cursor)
        // And with no record of its own, Coast is off, not the shared value.
        #expect(Self.following(own: nil, shared: shared).momentum(for: .trackpad).cursor == CursorMomentum())
    }

    @Test func notFollowingNeverInheritsShared() {
        for flag in [nil, false] as [Bool?] {
            var c = Self.following()
            c.sharedWheel.momentumOnTrackpad = flag
            #expect(c.momentum(for: .trackpad) == MomentumSettings())
            let own = MomentumSettings(scroll: ScrollMomentum(enabled: true, tuning: .preset(.silky)), disabledApps: ["com.own.App"])
            c.setDeviceSettings(DeviceSettings(momentum: own), for: .trackpad)
            #expect(c.momentum(for: .trackpad) == own)
        }
    }

    @Test func followingWithNoSharedRecordTurnsTheTrackpadScrollOff() {
        let own = MomentumSettings(scroll: ScrollMomentum(enabled: true, tuning: .preset(.silky)))
        let c = Self.following(own: own, shared: nil)
        #expect(c.momentum(for: .trackpad).scroll == ScrollMomentum())
        #expect(!c.momentum(for: .trackpad).scroll.enabled)
    }

    @Test func switchingFollowOffRestoresTheTrackpadsOwnValues() {
        var own = MomentumSettings(scroll: ScrollMomentum(enabled: true, tuning: .preset(.silky)), disabledApps: ["com.own.App"])
        own.cursor.enabled = true
        var c = Self.following(own: own)
        #expect(c.momentum(for: .trackpad).scroll != own.scroll)
        #expect(c.deviceSettings(for: .trackpad).momentum == own, "following does not rewrite the record")
        c.sharedWheel.momentumOnTrackpad = nil
        #expect(c.momentum(for: .trackpad) == own)
        #expect(c.deviceSettings(for: .trackpad).momentum == own)
    }

    @Test func followingUnionsTheOffListsWithoutCaseDuplicates() {
        let own = MomentumSettings(disabledApps: ["com.apple.Terminal", "com.own.App"])
        let shared = MomentumSettings(scroll: Self.sharedScroll, disabledApps: ["COM.APPLE.TERMINAL", "com.shared.App"])
        let list = Self.following(own: own, shared: shared).momentum(for: .trackpad).disabledApps
        #expect(list == ["com.apple.Terminal", "com.own.App", "com.shared.App"])
        for id in ["com.apple.terminal", "com.own.app", "com.shared.APP"] { #expect(MomentumAppList.contains(id, in: list)) }
        // Not following: the shared list is not added.
        var c = Self.following(own: own, shared: shared)
        c.sharedWheel.momentumOnTrackpad = nil
        #expect(c.momentum(for: .trackpad).disabledApps == own.disabledApps)
    }

    @Test func editingTheTrackpadWhileFollowingKeepsItsOwnRecordClean() {
        // Coast and the off list are edited while following; the shared scroll and the shared apps must not be written into the record.
        var c = Self.following(own: nil, shared: MomentumSettings(scroll: Self.sharedScroll, disabledApps: ["com.shared.App"]))
        c.editMomentum(for: .trackpad) { $0.cursor.enabled = true }
        #expect(c.deviceSettings(for: .trackpad).momentum == MomentumSettings(cursor: CursorMomentum(enabled: true)))
        c.editMomentum(for: .trackpad) { $0.disabledApps = MomentumAppList.adding("com.own.App", to: $0.disabledApps) }
        #expect(c.deviceSettings(for: .trackpad).momentum?.disabledApps == ["com.own.App"])
        #expect(c.deviceSettings(for: .trackpad).momentum?.scroll == ScrollMomentum())
        #expect(c.trackpadOwnMomentum.disabledApps == ["com.own.App"])
        #expect(c.momentum(for: .trackpad).disabledApps == ["com.own.App", "com.shared.App"])
    }

    @Test func theMouseResolverIsUnchanged() {
        var c = Self.following()
        #expect(c.momentum(for: .istPro) == MomentumSettings(scroll: Self.sharedScroll))
        let own = MomentumSettings(scroll: ScrollMomentum(enabled: true, tuning: .preset(.silky)))
        c.setDeviceSettings(DeviceSettings(momentum: own), for: .istPro)
        #expect(c.momentum(for: .istPro) == own)
    }

    @Test func momentumInputsChangeWhenTheFlagChanges() {
        var c = AppConfig.default
        c.sharedWheel.momentum = MomentumSettings(scroll: Self.sharedScroll)
        let off = MomentumInputs(c)
        c.sharedWheel.momentumOnTrackpad = true
        #expect(MomentumInputs(c) != off)
        c.sharedWheel.momentumOnTrackpad = nil
        #expect(MomentumInputs(c) == off)
        c.sharedWheel.momentumOnTrackpad = false
        #expect(MomentumInputs(c) == off, "false and nil are the same switch position")
    }

    @Test func momentumWantsThePadWhenFollowingAnEnabledSharedScroll() {
        var c = AppConfig.default
        c.sharedWheel.momentum = MomentumSettings(scroll: Self.sharedScroll)
        #expect(!MomentumPadRules.momentumWantsPad(c), "the shared scroll alone does not need the pad")
        c.sharedWheel.momentumOnTrackpad = true
        #expect(MomentumPadRules.momentumWantsPad(c))
        #expect(MomentumPadRules.padWanted(c))
        // Following a shared scroll that is off, with the trackpad's own scroll on: not wanted.
        var off = Self.following(own: MomentumSettings(scroll: ScrollMomentum(enabled: true)), shared: nil)
        #expect(!MomentumPadRules.momentumWantsPad(off))
        off.setDeviceSettings(DeviceSettings(momentum: MomentumSettings(cursor: CursorMomentum(enabled: true))), for: .trackpad)
        #expect(MomentumPadRules.momentumWantsPad(off), "Coast still wants it")
    }

    @Test func sharedWheelSettingsRoundTripWithTheFlag() throws {
        var c = AppConfig(bindings: [])
        c.sharedWheel.momentumOnTrackpad = true
        let back = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(back == c)
        #expect(back.sharedWheel.momentumOnTrackpad == true)
        #expect(!SharedWheelSettings(momentumOnTrackpad: true).isEmpty)
        #expect(SharedWheelSettings().isEmpty)
        #expect(SharedWheelSettings().momentumOnTrackpad == nil)
        // An empty record decodes to the default, and so does one from before the switch existed.
        let empty = try JSONDecoder().decode(SharedWheelSettings.self, from: Data("{}".utf8))
        #expect(empty == SharedWheelSettings())
        let old = try JSONDecoder().decode(SharedWheelSettings.self, from: Data(#"{"scrollDirection":"natural"}"#.utf8))
        #expect(old.momentumOnTrackpad == nil)
        // Nil is not written, so a config that never used the switch encodes exactly as before.
        let text = String(decoding: try JSONEncoder().encode(SharedWheelSettings(scrollDirection: .natural)), as: UTF8.self)
        #expect(!text.contains("momentumOnTrackpad"))
        // A value of the wrong type is ignored rather than failing the whole record.
        let bad = try JSONDecoder().decode(SharedWheelSettings.self, from: Data(#"{"momentumOnTrackpad":"yes","scrollDirection":"natural"}"#.utf8))
        #expect(bad.momentumOnTrackpad == nil && bad.scrollDirection == .natural)
    }

    @Test func theSwitchEditStoresNilWhenOff() {
        var c = AppConfig.default
        c.setMomentumOnTrackpad(true)
        #expect(c.sharedWheel.momentumOnTrackpad == true)
        c.setMomentumOnTrackpad(false)
        #expect(c.sharedWheel.momentumOnTrackpad == nil)
        #expect(c == AppConfig.default, "switching it on and off leaves no trace")
        #expect(!c.followsSharedInertia)
        c.setMomentumOnTrackpad(true)
        #expect(c.followsSharedInertia)
    }

    @Test func theSettingIsInTheTableAndRoundTripsThroughTheConfig() throws {
        let desc = try #require(SettingsRegistry.standard.find("sharedWheel.momentumOnTrackpad"))
        #expect(desc.type == .bool)
        #expect(desc.platforms == ["mac", "windows"])
        #expect(desc.tier == .safe)
        #expect(ConfigSettings.same(desc.defaultValue, .bool(false)))
        var config = AppConfig.default
        func apply(_ v: Bool) throws {
            guard case .success(let checked) = SettingValidation.check(desc, .bool(v)) else { Issue.record("not allowed"); return }
            _ = try ConfigSettings.apply([(desc, SettingRef("sharedWheel.momentumOnTrackpad", device: nil), checked)], to: &config)
        }
        try apply(true)
        #expect(config.sharedWheel.momentumOnTrackpad == true)
        #expect(ConfigSettings.read(desc, in: config, device: nil).value == true)
        try apply(false)
        #expect(config.sharedWheel.momentumOnTrackpad == nil, "callers store nil rather than false")
        #expect(config == AppConfig.default)
        #expect(ConfigSettings.read(desc, in: config, device: nil).value == false)
    }

    @Test func searchFindsInertiaScrollingByTrackpad() {
        let ids = SearchEngine.search("trackpad", in: SearchCatalog.all, recents: [], limit: 40).map(\.entry.id)
        #expect(ids.contains("setting:momentum.scroll"))
    }
}
