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
}

