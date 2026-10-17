import Testing
@testable import RemapperCore

@Suite("ToggleClickDetector")
struct ToggleClickDetectorTests {

    @Test("The first click turns the effect on immediately")
    func firstClickOn() {
        let d = ToggleClickDetector(window: 0.4)
        #expect(d.click(at: 0) == .turnOn)
        #expect(d.isOn)
    }

    @Test("A single click while on turns it off, but only after the window")
    func singleClickOffIsDeferred() {
        let d = ToggleClickDetector(window: 0.4)
        _ = d.click(at: 0)
        #expect(d.click(at: 5) == .none)          // deferred
        #expect(d.isOn)                            // still showing
        #expect(d.hasPendingOff)
        #expect(d.tick(at: 5.2) == .none)          // window not over yet
        #expect(d.tick(at: 5.41) == .turnOff)
        #expect(!d.isOn)
        #expect(!d.hasPendingOff)
    }

    @Test("A double click from off turns on, then cycles, and stays on")
    func doubleClickFromOff() {
        let d = ToggleClickDetector(window: 0.4)
        #expect(d.click(at: 0) == .turnOn)
        #expect(d.click(at: 0.2) == .cycle)
        #expect(d.isOn)
        #expect(d.tick(at: 1) == .none)           // nothing pending
        #expect(d.isOn)
    }

    @Test("A double click while on cycles and does NOT turn off")
    func doubleClickFromOn() {
        let d = ToggleClickDetector(window: 0.4)
        _ = d.click(at: 0)
        #expect(d.click(at: 5) == .none)          // first click of the pair, off is pending
        #expect(d.click(at: 5.2) == .cycle)       // second click cancels the pending off
        #expect(!d.hasPendingOff)
        #expect(d.tick(at: 6) == .none)
        #expect(d.isOn)
    }

    @Test("Two clicks further apart than the window are two single clicks")
    func slowClicksAreSeparate() {
        let d = ToggleClickDetector(window: 0.4)
        #expect(d.click(at: 0) == .turnOn)
        #expect(d.click(at: 1) == .none)           // first click of a new pair, off pending
        #expect(d.tick(at: 1.5) == .turnOff)
        #expect(d.click(at: 3) == .turnOn)
    }

    @Test("A turn-off can fire with no further clicks")
    func offFiresByItself() {
        let d = ToggleClickDetector(window: 0.4)
        _ = d.click(at: 0)
        _ = d.click(at: 10)
        #expect(d.tick(at: 10.5) == .turnOff)
        #expect(d.tick(at: 11) == .none)
    }

    @Test("A third quick click starts a fresh pair rather than chaining")
    func tripleClick() {
        let d = ToggleClickDetector(window: 0.4)
        #expect(d.click(at: 0) == .turnOn)
        #expect(d.click(at: 0.1) == .cycle)
        #expect(d.click(at: 0.2) == .none)         // fresh first click while on: off is pending
        #expect(d.tick(at: 0.7) == .turnOff)
    }

    @Test("Reset clears everything")
    func reset() {
        let d = ToggleClickDetector(window: 0.4)
        _ = d.click(at: 0)
        _ = d.click(at: 5)
        d.reset()
        #expect(!d.isOn)
        #expect(!d.hasPendingOff)
        #expect(d.click(at: 6) == .turnOn)
    }

    @Test("A custom window is honoured")
    func customWindow() {
        let d = ToggleClickDetector(window: 1.0)
        _ = d.click(at: 0)
        #expect(d.click(at: 0.8) == .cycle)
    }
}
