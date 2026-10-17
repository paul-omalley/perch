import Testing
@testable import RemapperCore

/// These pin down the behaviour observed in Logi Options+ (research guide 6.6):
/// gate opens after more than 20 raw counts or more than 0.5 s; a release at or
/// below 0.5 s is a short press; a second short press inside 1.0 s is a double
/// press.
@Suite("ActivationGate")
struct ActivationGateTests {

    @Test("Nothing happens on button down")
    func downDoesNotActivate() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0)
        #expect(gate.isDown)
        #expect(!gate.isActive)
    }

    @Test("Opens once movement exceeds 20 counts")
    func opensOnDistance() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0)
        #expect(!gate.motion(dx: 10, dy: 10, at: 0.05))   // sqrt(200) = 14.1
        #expect(gate.motion(dx: 15, dy: 15, at: 0.10))    // sqrt(650) = 25.5
        #expect(gate.isActive)
    }

    @Test("Distance must be strictly greater than 20")
    func distanceIsStrict() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0)
        // dx=20, dy=0 gives exactly 20.0, which does not open the gate.
        #expect(!gate.motion(dx: 20, dy: 0, at: 0.01))
        #expect(!gate.isActive)
        // Any further movement tips it over.
        #expect(gate.motion(dx: 1, dy: 0, at: 0.02))
        #expect(gate.isActive)
    }

    @Test("Distance accumulates as the root of summed squares")
    func distanceAccumulates() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0)
        #expect(!gate.motion(dx: 12, dy: 0, at: 0.01))    // 12
        #expect(!gate.motion(dx: 0, dy: 12, at: 0.02))    // sqrt(288) = 16.97
        #expect(gate.motion(dx: 12, dy: 0, at: 0.03))     // sqrt(432) = 20.78
    }

    @Test("A still hold opens the gate after 0.5 s")
    func opensOnHold() {
        let gate = ActivationGate()
        gate.buttonDown(at: 10)
        #expect(!gate.tick(at: 10.40))
        #expect(!gate.tick(at: 10.50))   // exactly 0.5 is not "longer than"
        #expect(gate.tick(at: 10.52))
        #expect(gate.isActive)
    }

    @Test("Opening reports once")
    func opensOnce() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0)
        #expect(gate.tick(at: 0.6))
        #expect(!gate.tick(at: 0.7))
        #expect(!gate.motion(dx: 50, dy: 50, at: 0.8))
    }

    @Test("Release after the gate opened is .active")
    func releaseActive() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0)
        gate.motion(dx: 30, dy: 0, at: 0.1)
        #expect(gate.buttonUp(at: 0.3) == .active)
        #expect(!gate.isDown)
        #expect(!gate.isActive)
    }

    @Test("A quick tap is a click")
    func quickTapIsClick() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0)
        gate.motion(dx: 3, dy: 3, at: 0.05)
        #expect(gate.buttonUp(at: 0.2) == .click)
    }

    @Test("A release at exactly 0.5 s is still a short press")
    func boundaryShortPress() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0)
        #expect(gate.buttonUp(at: 0.5) == .click)
    }

    @Test("A hold that crossed 0.5 s between ticks still counts as active")
    func crossedBetweenTicks() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0)
        #expect(gate.buttonUp(at: 0.55) == .active)
    }

    @Test("Two short presses inside 1 s make a double press")
    func doublePress() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0);    #expect(gate.buttonUp(at: 0.1) == .click)
        gate.buttonDown(at: 0.4);  #expect(gate.buttonUp(at: 0.5) == .doublePress)
    }

    @Test("Two short presses more than 1 s apart do not")
    func doublePressExpires() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0);    #expect(gate.buttonUp(at: 0.1) == .click)
        gate.buttonDown(at: 1.2);  #expect(gate.buttonUp(at: 1.3) == .click)
    }

    @Test("The counter resets after a double press")
    func counterResets() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0);    #expect(gate.buttonUp(at: 0.1) == .click)
        gate.buttonDown(at: 0.3);  #expect(gate.buttonUp(at: 0.4) == .doublePress)
        // A third quick press starts a fresh pair rather than chaining.
        gate.buttonDown(at: 0.6);  #expect(gate.buttonUp(at: 0.7) == .click)
    }

    @Test("A long hold in between does not count as a short press")
    func longHoldBetween() {
        let gate = ActivationGate()
        gate.buttonDown(at: 0);    #expect(gate.buttonUp(at: 0.1) == .click)
        gate.buttonDown(at: 0.3);  gate.motion(dx: 40, dy: 0, at: 0.4)
        #expect(gate.buttonUp(at: 0.6) == .active)
    }

    @Test("Release when not down is .none")
    func releaseWhenUp() {
        let gate = ActivationGate()
        #expect(gate.buttonUp(at: 1) == .none)
    }

    @Test("Custom thresholds are honoured")
    func customConfig() {
        let gate = ActivationGate(config: GateConfig(startDistance: 5, holdThreshold: 0.1, doublePressWindow: 0.3))
        gate.buttonDown(at: 0)
        #expect(gate.motion(dx: 6, dy: 0, at: 0.01))
    }

    @Test("MotionAccumulator sums and drains")
    func accumulator() {
        var acc = MotionAccumulator()
        acc.add(dx: 3, dy: -2)
        acc.add(dx: 4, dy: 5)
        let d = acc.drain()
        #expect(d.dx == 7 && d.dy == 3)
        let again = acc.drain()
        #expect(again.dx == 0 && again.dy == 0)
    }
}
