import Testing
@testable import RemapperCore

@Suite("Gesture stepper")
struct GestureStepperTests {
    /// Threshold 120, settle 0.12 s, dead zone 25, repeat pauses 0.4 s across and 0.3 s up and down.
    private func began() -> GestureStepper {
        var s = GestureStepper(threshold: 120)
        s.begin(at: 0)
        return s
    }

    @Test("Motion inside the settle window (the click shift) is ignored and the press stays a tap")
    func motionInsideSettleIsIgnored() {
        var s = began()
        #expect(s.move(dx: 200, dy: 0, at: 0.05) == nil)
        #expect(s.isTap(at: 0.05))
        #expect(!s.hasFired)
        // It is not remembered: it does not count towards a swipe that starts after settle.
        #expect(s.move(dx: 60, dy: 0, at: 0.3) == nil)
        #expect(s.isTap(at: 0.3))   // 60 is under the tap limit of 90
    }

    @Test("A small wobble after settle is still a tap")
    func smallWobbleIsATap() {
        var s = began()
        #expect(s.move(dx: 20, dy: 0, at: 0.2) == nil)
        #expect(s.move(dx: -10, dy: 12, at: 0.25) == nil)
        #expect(s.isTap(at: 0.3))
    }

    @Test("Drift inside the dead zone is absorbed")
    func deadZoneAbsorbsDrift() {
        var s = began()
        #expect(s.move(dx: 24, dy: 0, at: 0.3) == nil)
        #expect(s.isInDeadZone)
        #expect(s.isTap(at: 0.3))
    }

    @Test("A swipe fires once it reaches the threshold")
    func swipeFiresAtThreshold() {
        var s = began()
        #expect(s.move(dx: 130, dy: 0, at: 0.3) == .right)
        #expect(s.hasFired)
        var up = began()
        #expect(up.move(dx: 0, dy: -130, at: 0.3) == .up)
        var down = began()
        #expect(down.move(dx: 0, dy: 130, at: 0.3) == .down)
        var left = began()
        #expect(left.move(dx: -130, dy: 0, at: 0.3) == .left)
    }

    @Test("A swipe made of several small moves fires on the move that crosses the threshold")
    func smallStepsAccumulate() {
        var s = began()
        var fired: GestureDirection?
        var t = 0.2
        for _ in 0..<20 {
            if let d = s.move(dx: 10, dy: 0, at: t) { fired = d; break }
            t += 0.01
        }
        #expect(fired == .right)
    }

    @Test("A diagonal does not fire")
    func diagonalDoesNotFire() {
        var s = began()
        #expect(s.move(dx: 100, dy: 100, at: 0.3) == nil)
        var big = began()
        #expect(big.move(dx: 140, dy: 140, at: 0.3) == nil)
        #expect(!big.hasFired)
        #expect(!big.isTap(at: 0.3))
    }

    @Test("A little sideways drift in a clear swipe does not stop it, thanks to the dead zone")
    func driftDuringASwipeIsForgiven() {
        var s = began()
        #expect(s.move(dx: 140, dy: 100, at: 0.3) == .right)
    }

    @Test("The same direction repeats at the pace, not once per count")
    func sameDirectionRepeatsAtThePace() {
        var s = began()
        #expect(s.move(dx: 130, dy: 0, at: 0.3) == .right)
        #expect(s.move(dx: 130, dy: 0, at: 0.5) == nil)
        #expect(s.move(dx: 130, dy: 0, at: 0.75) == .right)
        // Single counts straight afterwards do nothing.
        #expect(s.move(dx: 1, dy: 0, at: 0.76) == nil)
        #expect(s.move(dx: 1, dy: 0, at: 0.77) == nil)
    }

    @Test("Movement during the pause is kept only up to one threshold, so a reversal inside it cancels no more than that")
    func pauseMovementIsCappedAtOneThreshold() {
        // The cap is visible through a reversal. After a right fire, 300 counts right inside the pause are kept as 120 (one
        // threshold), not 300. Then 130 counts left inside the same pause leave -10: the next right count after the pause is
        // nowhere near a fire. Uncapped, 300 - 130 = 170 would be waiting and the first count after the pause would fire.
        var s = began()
        #expect(s.move(dx: 130, dy: 0, at: 0.3) == .right)
        #expect(s.move(dx: 300, dy: 0, at: 0.5) == nil)
        #expect(s.netX == 120)
        #expect(s.move(dx: -130, dy: 0, at: 0.6) == nil)
        #expect(s.netX == -10)
        #expect(s.move(dx: 1, dy: 0, at: 0.71) == nil)      // the pause is over, but nothing like a threshold is waiting
        // A threshold of its own is still enough once the pause is over.
        #expect(s.move(dx: 129, dy: 0, at: 0.8) == .right)
    }

    @Test("A full threshold kept during the pause fires on the first count after it")
    func aThresholdKeptDuringThePauseFiresRightAfter() {
        var s = began()
        #expect(s.move(dx: 130, dy: 0, at: 0.3) == .right)
        #expect(s.move(dx: 100, dy: 0, at: 0.5) == nil)
        #expect(s.move(dx: 100, dy: 0, at: 0.6) == nil)
        #expect(s.netX == 120)
        #expect(s.move(dx: 1, dy: 0, at: 0.71) == .right)
    }

    @Test("Less than a threshold made during the pause still needs the rest after it")
    func shortPauseMovementNeedsTheRest() {
        var s = began()
        #expect(s.move(dx: 130, dy: 0, at: 0.3) == .right)
        #expect(s.move(dx: 50, dy: 0, at: 0.5) == nil)
        #expect(s.move(dx: 30, dy: 0, at: 0.8) == nil)     // 80 in all
        #expect(s.move(dx: 40, dy: 0, at: 0.85) == .right) // 120
    }

    @Test("A steady slow roll repeats every 0.4 s across, not every 1.2 s")
    func steadyRollRepeatsAtTheHorizontalPace() {
        var s = began()
        var fires: [Double] = []
        for i in 2...20 {                                   // 40 counts every 0.1 s, to 2 s
            let t = Double(i) / 10
            if s.move(dx: 40, dy: 0, at: t) != nil { fires.append(t) }
        }
        #expect(fires.count >= 5)
        for (a, b) in zip(fires, fires.dropFirst()) { #expect(abs((b - a) - 0.4) < 0.001) }
    }

    @Test("A steady slow roll repeats every 0.3 s up and down")
    func steadyRollRepeatsAtTheVerticalPace() {
        var s = began()
        var fires: [Double] = []
        for i in 2...20 {
            let t = Double(i) / 10
            if s.move(dx: 0, dy: 40, at: t) != nil { fires.append(t) }
        }
        #expect(fires.count >= 6)
        for (a, b) in zip(fires, fires.dropFirst()) { #expect(abs((b - a) - 0.3) < 0.001) }
    }

    @Test("A tiny deadZone clamps to half the threshold, so it never disagrees with the tap limit")
    func deadZoneIsClampedAtALowThreshold() {
        var s = GestureStepper(threshold: 30)
        s.begin(at: 0)
        #expect(s.effectiveDeadZone == 15)
        // A 14 count wobble is inside the dead zone: a tap.
        #expect(s.move(dx: 14, dy: 0, at: 0.3) == nil)
        #expect(s.isInDeadZone)
        #expect(s.isTap(at: 0.3))
        // One more count takes it past the dead zone: it is movement now, though still short of the tap limit (22.5).
        #expect(s.move(dx: 2, dy: 0, at: 0.35) == nil)
        #expect(!s.isInDeadZone)
        #expect(s.isTap(at: 0.35))
        // A normal threshold keeps the dead zone as set.
        #expect(GestureStepper(threshold: 120).effectiveDeadZone == 25)
    }

    @Test("Up and down pause for less time than left and right")
    func verticalPausesShorter() {
        var s = began()
        #expect(s.move(dx: 0, dy: -130, at: 0.3) == .up)
        #expect(s.move(dx: 0, dy: -130, at: 0.5) == nil)
        #expect(s.move(dx: 0, dy: -130, at: 0.6) == .up)
        // Across, 0.3 s after a fire is still too soon.
        var h = began()
        #expect(h.move(dx: 130, dy: 0, at: 0.3) == .right)
        #expect(h.move(dx: 130, dy: 0, at: 0.6) == nil)
    }

    @Test("Reversing needs a full threshold of its own, but no pause")
    func reversalNeedsAFullThreshold() {
        var s = began()
        #expect(s.move(dx: 130, dy: 0, at: 0.3) == .right)
        #expect(s.move(dx: -50, dy: 0, at: 0.35) == nil)
        #expect(s.move(dx: -90, dy: 0, at: 0.4) == .left)
    }

    @Test("A different direction fires at once, without waiting out the pause")
    func otherDirectionFiresAtOnce() {
        var s = began()
        #expect(s.move(dx: 130, dy: 0, at: 0.3) == .right)
        #expect(s.move(dx: 0, dy: 130, at: 0.32) == .down)
    }

    @Test("Once a swipe has fired it is no longer a tap")
    func tapIsFalseOnceFired() {
        var s = began()
        #expect(s.isTap(at: 0.1))
        _ = s.move(dx: 130, dy: 0, at: 0.3)
        #expect(!s.isTap(at: 0.4))
    }

    @Test("A roll that goes well past the tap limit without firing is not a tap")
    func bigRollIsNotATap() {
        var s = began()
        #expect(s.move(dx: 95, dy: 0, at: 0.3) == nil)
        #expect(!s.isTap(at: 0.3))
    }

    @Test("Beginning again clears everything")
    func beginResets() {
        var s = began()
        #expect(s.move(dx: 130, dy: 0, at: 0.3) == .right)
        s.begin(at: 10)
        #expect(!s.hasFired)
        #expect(s.isTap(at: 10.1))
        #expect(s.move(dx: 130, dy: 0, at: 10.3) == .right)
    }
}
