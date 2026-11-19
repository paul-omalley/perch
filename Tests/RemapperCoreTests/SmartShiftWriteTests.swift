import Foundation
import Testing
@testable import RemapperCore

// The SmartShift write plan: which `[mode, autoDisengage, torque]` writes (0x2111 fn2) or `[mode, threshold, 0]` writes
// (0x2110 fn1) bring the wheel to what the user chose. Current state and capabilities come from the live MX Master 4 dump.

@Suite struct SmartShiftWriteTests {
    /// The wheel as the dump found it: ratchet, SmartShift off (255), torque 75.
    private func dumpState() throws -> HIDPPSmartShiftState {
        try #require(HIDPPSmartShiftState(enhanced: try MX4Dump.payload(0x2111, fn: 1)))
    }

    private func dumpCapabilities() throws -> HIDPPSmartShiftCapabilities {
        try #require(HIDPPSmartShiftCapabilities(payload: try MX4Dump.payload(0x2111, fn: 0)))
    }

    @Test func unchangedWritesNothing() throws {
        let plan = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(), capabilities: try dumpCapabilities())
        #expect(plan.isEmpty)
    }

    @Test func choosingTheSameValuesWritesNothing() throws {
        let settings = DeviceSettings(wheelMode: .ratchet, smartShift: false, scrollForce: 75)
        #expect(SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: settings, capabilities: try dumpCapabilities()).isEmpty)
    }

    @Test func ratchetSmartShiftOnDefaultThreshold() throws {
        let plan = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(smartShift: true), capabilities: try dumpCapabilities())
        #expect(plan == [[2, 10, 75]])
    }

    @Test func smartShiftOnKeepsTheCurrentThreshold() throws {
        let current = try #require(HIDPPSmartShiftState(enhanced: [2, 24, 75]))
        let plan = SmartShiftWrite.plan(.enhanced, current: current, settings: DeviceSettings(smartShift: true, scrollForce: 40), capabilities: try dumpCapabilities())
        #expect(plan == [[2, 24, 40]])
    }

    @Test func chosenThresholdIsClampedToFifty() throws {
        let plan = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(smartShift: true, smartShiftThreshold: 90), capabilities: try dumpCapabilities())
        #expect(plan == [[2, 50, 75]])
    }

    @Test func smartShiftOffWritesTheOffThreshold() throws {
        let current = try #require(HIDPPSmartShiftState(enhanced: [2, 24, 75]))
        let plan = SmartShiftWrite.plan(.enhanced, current: current, settings: DeviceSettings(smartShift: false), capabilities: try dumpCapabilities())
        #expect(plan == [[2, 255, 75]])
    }

    @Test func torqueOnlyWhileSmartShiftOffWritesTwice() throws {
        let plan = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(scrollForce: 50), capabilities: try dumpCapabilities())
        #expect(plan == [[2, 10, 50], [2, 255, 50]])
    }

    @Test func torqueOnlyWithSmartShiftOnWritesOnce() throws {
        let current = try #require(HIDPPSmartShiftState(enhanced: [2, 24, 75]))
        let plan = SmartShiftWrite.plan(.enhanced, current: current, settings: DeviceSettings(scrollForce: 50), capabilities: try dumpCapabilities())
        #expect(plan == [[2, 24, 50]])
    }

    @Test func freeSpinKeepsThreshold() throws {
        let current = try #require(HIDPPSmartShiftState(enhanced: [2, 24, 75]))
        let plan = SmartShiftWrite.plan(.enhanced, current: current, settings: DeviceSettings(wheelMode: .freeSpin), capabilities: try dumpCapabilities())
        #expect(plan == [[1, 24, 75]])
        // Free spin may keep SmartShift's off value: 255 is allowed there.
        let off = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(wheelMode: .freeSpin), capabilities: try dumpCapabilities())
        #expect(off == [[1, 255, 75]])
    }

    @Test func freeSpinChosenThresholdRunsToTwoFiftyFive() throws {
        let plan = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(wheelMode: .freeSpin, smartShiftThreshold: 200), capabilities: try dumpCapabilities())
        #expect(plan == [[1, 200, 75]])
    }

    @Test func torqueClamped() throws {
        let caps = try dumpCapabilities()
        let current = try #require(HIDPPSmartShiftState(enhanced: [2, 24, 75]))
        #expect(SmartShiftWrite.plan(.enhanced, current: current, settings: DeviceSettings(scrollForce: 0), capabilities: caps) == [[2, 24, 1]])
        #expect(SmartShiftWrite.plan(.enhanced, current: current, settings: DeviceSettings(scrollForce: 140), capabilities: caps) == [[2, 24, 100]])
    }

    @Test func torqueIgnoredWithoutCapability() throws {
        let fixed = try #require(HIDPPSmartShiftCapabilities(payload: [0x00, 0x0A, 0x4B, 0x0E]))
        #expect(SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(scrollForce: 50), capabilities: fixed).isEmpty)
        // With the mode changed, the write still carries the torque the wheel has, not the chosen one.
        let plan = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(smartShift: true, scrollForce: 50), capabilities: fixed)
        #expect(plan == [[2, 10, 75]])
        // Capabilities that were never read count as not tunable.
        #expect(SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(scrollForce: 50), capabilities: nil).isEmpty)
    }

    @Test func torqueFallsBackToTheDefaultThenSeventyFive() throws {
        let noTorque = try #require(HIDPPSmartShiftState(basic: [2, 24]))     // a reply that carried no torque
        let caps = try dumpCapabilities()
        #expect(SmartShiftWrite.plan(.enhanced, current: noTorque, settings: DeviceSettings(), capabilities: caps) == [[2, 24, 75]])
        let custom = try #require(HIDPPSmartShiftCapabilities(payload: [0x01, 0x0C, 0x28, 0x0E]))
        #expect(SmartShiftWrite.plan(.enhanced, current: noTorque, settings: DeviceSettings(), capabilities: custom) == [[2, 24, 40]])
        #expect(SmartShiftWrite.plan(.enhanced, current: noTorque, settings: DeviceSettings(), capabilities: nil) == [[2, 24, 75]])
    }

    @Test func defaultThresholdComesFromTheCapabilities() throws {
        let custom = try #require(HIDPPSmartShiftCapabilities(payload: [0x01, 0x0C, 0x4B, 0x0E]))
        let plan = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(smartShift: true), capabilities: custom)
        #expect(plan == [[2, 12, 75]])
        let none = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(smartShift: true), capabilities: nil)
        #expect(none == [[2, 10, 75]])
    }

    @Test func modeByteIsInEveryWrite() throws {
        let free = try #require(HIDPPSmartShiftState(enhanced: [1, 24, 75]))
        let plan = SmartShiftWrite.plan(.enhanced, current: free, settings: DeviceSettings(scrollForce: 30), capabilities: try dumpCapabilities())
        #expect(plan == [[1, 24, 30]])
    }

    // MARK: The 3S (0x2110)

    @Test func basicKeepsTodaysBytes() throws {
        let current = try #require(HIDPPSmartShiftState(basic: [2, 10]))
        let plan = SmartShiftWrite.plan(.basic, current: current, settings: DeviceSettings(wheelMode: .freeSpin), capabilities: nil)
        #expect(plan == [[1, 10, 0]])
    }

    @Test func basicNeverCarriesATorque() throws {
        let current = try #require(HIDPPSmartShiftState(basic: [2, 10]))
        let settings = DeviceSettings(smartShift: true, smartShiftThreshold: 20, scrollForce: 90)
        #expect(SmartShiftWrite.plan(.basic, current: current, settings: settings, capabilities: try dumpCapabilities()) == [[2, 20, 0]])
    }

    @Test func basicSmartShiftOffAndOn() throws {
        let current = try #require(HIDPPSmartShiftState(basic: [2, 10]))
        #expect(SmartShiftWrite.plan(.basic, current: current, settings: DeviceSettings(smartShift: false), capabilities: nil) == [[2, 255, 0]])
        let off = try #require(HIDPPSmartShiftState(basic: [2, 255]))
        #expect(SmartShiftWrite.plan(.basic, current: off, settings: DeviceSettings(smartShift: true), capabilities: nil) == [[2, 10, 0]])
    }

    @Test func basicWheelModeAloneTurnsSmartShiftOnAsToday() throws {
        // Today's rule: ratchet chosen with no SmartShift choice reads 255 as the default threshold.
        let off = try #require(HIDPPSmartShiftState(basic: [1, 255]))
        #expect(SmartShiftWrite.plan(.basic, current: off, settings: DeviceSettings(wheelMode: .ratchet), capabilities: nil) == [[2, 10, 0]])
    }

    @Test func basicIgnoresAScrollForceOnItsOwn() throws {
        // A lone scroll force means nothing to a wheel without a tunable ratchet: it must not switch SmartShift on.
        let off = try #require(HIDPPSmartShiftState(basic: [2, 255]))
        #expect(SmartShiftWrite.plan(.basic, current: off, settings: DeviceSettings(scrollForce: 50), capabilities: nil).isEmpty)
    }

    @Test func enhancedHonoursALoneScrollForce() throws {
        let plan = SmartShiftWrite.plan(.enhanced, current: try dumpState(), settings: DeviceSettings(scrollForce: 30), capabilities: try dumpCapabilities())
        #expect(plan == [[2, 10, 30], [2, 255, 30]])
        let on = try #require(HIDPPSmartShiftState(enhanced: [2, 24, 75]))
        #expect(SmartShiftWrite.plan(.enhanced, current: on, settings: DeviceSettings(scrollForce: 30), capabilities: try dumpCapabilities()) == [[2, 24, 30]])
    }
}
