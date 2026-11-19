import Foundation
import Testing
@testable import RemapperCore

// Panel press sensitivity: the four named levels worked out from the force range the mouse reports (0x19C0 fn1), the
// bytes the one setter takes (fn3), and the rules that keep Perch from writing unless the mouse says the force can change.
// The force range and the current force come from the live dump; the write bytes are the RE report's.

@Suite struct PanelPressTests {
    private func dumpCaps() throws -> HIDPPForceButtonCapabilities {
        try #require(HIDPPForceButtonCapabilities(payload: try MX4Dump.payload(0x19C0, fn: 1, params: [0])))
    }

    @Test func levelsFromTheUnit() throws {
        let caps = try dumpCaps()
        #expect(PanelPressLevel.allCases == [.light, .medium, .hard, .firm])
        #expect(PanelPressLevel.light.force(caps) == 4461)       // the minimum
        #expect(PanelPressLevel.medium.force(caps) == 5576)      // the default
        #expect(PanelPressLevel.hard.force(caps) == 6691)        // round(default x 1.2)
        #expect(PanelPressLevel.firm.force(caps) == 7416)        // the maximum
    }

    @Test func titles() {
        #expect(PanelPressLevel.allCases.map(\.title) == ["Light", "Medium", "Hard", "Firm"])
    }

    @Test func writeBytesMatchTheREReport() throws {
        let caps = try dumpCaps()
        func bytes(_ level: PanelPressLevel) -> [UInt8] { PanelPress.writeParams(button: caps.button, force: level.force(caps)) }
        #expect(bytes(.light) == [0x00, 0x11, 0x6D, 0x2B, 0x90])
        #expect(bytes(.medium) == [0x00, 0x15, 0xC8, 0x36, 0x74])
        #expect(bytes(.hard) == [0x00, 0x1A, 0x23, 0x41, 0x57])
        #expect(bytes(.firm) == [0x00, 0x1C, 0xF8, 0x48, 0x6C])
    }

    @Test func currentForceIsMedium() throws {
        let caps = try dumpCaps()
        let config = try #require(HIDPPForceButtonConfig(payload: try MX4Dump.payload(0x19C0, fn: 2, params: [0])))
        #expect(config.force == 5576)
        #expect(PanelPressLevel(force: config.force, caps: caps) == .medium)
    }

    @Test func otherForceIsNoLevel() throws {
        let caps = try dumpCaps()
        #expect(PanelPressLevel(force: 5000, caps: caps) == nil)
        #expect(PanelPressLevel(force: 0, caps: caps) == nil)
        #expect(PanelPressLevel(force: 4461, caps: caps) == .light)
        #expect(PanelPressLevel(force: 6691, caps: caps) == .hard)
        #expect(PanelPressLevel(force: 7416, caps: caps) == .firm)
    }

    @Test func noWriteWithoutForceChange() throws {
        #expect(PanelPress.mayWrite(try dumpCaps()))
        // The same range with the "force can be changed" flag clear: the service must not write.
        let fixed = try #require(HIDPPForceButtonCapabilities(payload: [0, 0x00, 0x15, 0xC8, 0x1C, 0xF8, 0x11, 0x6D, 0]))
        #expect(!fixed.canChangeForce)
        #expect(!PanelPress.mayWrite(fixed))
        #expect(!PanelPress.mayWrite(nil))            // nothing read yet, nothing written
    }

    @Test func hardIsNeverAboveTheMaximum() throws {
        // A range where default x 1.2 would overshoot the maximum: the level stays inside the range the mouse reported.
        let tight = try #require(HIDPPForceButtonCapabilities(payload: [0, 0x01, 0x15, 0xC8, 0x16, 0x00, 0x11, 0x6D, 0]))
        #expect(tight.maxForce == 5632)
        #expect(PanelPressLevel.hard.force(tight) == 5632)
        #expect(PanelPressLevel.firm.force(tight) == 5632)
    }

    @Test func l2ForceIsTwoAndAHalfTimes() {
        #expect(PanelPress.writeParams(button: 0, force: 4461) == [0x00, 0x11, 0x6D, 0x2B, 0x90])      // 11152.5 drops its half
        #expect(PanelPress.writeParams(button: 1, force: 100) == [0x01, 0x00, 0x64, 0x00, 0xFA])
    }

    @Test func settingIsStoredAndNamed() throws {
        let settings = DeviceSettings(panelPress: .hard)
        let back = try JSONDecoder().decode(DeviceSettings.self, from: JSONEncoder().encode(settings))
        #expect(back.panelPress == .hard)
        #expect(!settings.isEmpty)
        #expect(DeviceSettings().panelPress == nil)
        // The snapshot history names it in words, not as a key.
        func snapshot(_ settings: DeviceSettings) -> DeviceSnapshot {
            DeviceSnapshot(deviceID: "mx4", deviceName: "MX Master 4", date: Date(), reason: .connected, keyboard: nil, mouse: MouseState(settings: settings))
        }
        let text = SnapshotDiff.between(snapshot(DeviceSettings(panelPress: .medium)), snapshot(DeviceSettings(panelPress: .firm))).map(\.text)
        #expect(text.contains("Panel press: medium → firm"))
    }
}

// The service rules that cannot be run here (the app target is not importable) are held to its source.

@Suite struct PanelPressServiceSourceTests {
    private func service() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/Logitech/LogitechService.swift"), encoding: .utf8)
    }

    private func body(_ text: String, from marker: String) throws -> String {
        let start = try #require(text.range(of: marker), "\(marker) is gone")
        // The nearer of the next `func` and the next `private func`.
        let ends = ["\n    func ", "\n    private func "].compactMap { text.range(of: $0, range: start.upperBound..<text.endIndex)?.lowerBound }
        let end = ends.min() ?? text.endIndex
        return String(text[start.lowerBound..<end])
    }

    @Test func readStatusReadsCountOncePerDeviceAndForceEachTime() throws {
        let read = try body(try service(), from: "private func readStatus(")
        #expect(read.contains("call(dev, 0x19C0, 0)"), "the button count is not read")
        #expect(read.contains("st.forceButton == nil"), "the range is not read once per device")
        #expect(read.contains("call(dev, 0x19C0, 1, [0])"), "the button capabilities are not read for button 0")
        #expect(read.contains("readPanelForce(dev)"), "the current force is not read")
        let helper = try body(try service(), from: "private func readPanelForce(")
        #expect(helper.contains("call(dev, 0x19C0, 2, [0])"), "the force is not read with fn2 for button 0")
        #expect(!read.contains("call(dev, 0x19C0, 3"), "reading must never write")
    }

    @Test func applyWritesOnlyWhenTheMouseAllowsItAndTheLevelDiffers() throws {
        let apply = try body(try service(), from: "private func applySettings(")
        #expect(apply.contains("PanelPress.mayWrite(dev.status.forceButton)"), "the write is not gated on the force flag")
        #expect(apply.contains("call(dev, 0x19C0, 3, PanelPress.writeParams("), "the setter is not fn3 with the built bytes")
        #expect(apply.contains("want != "), "the write does not compare with the level the mouse is at")
        // The read-back after the write.
        let write = try #require(apply.range(of: "call(dev, 0x19C0, 3"))
        #expect(apply[write.upperBound...].contains("readPanelForce(dev)"), "the force is not read back after the write")
    }

    @Test func noForbiddenFunctionIsEverSent() throws {
        let text = try service()
        for fn in 4...6 {
            #expect(!text.contains("0x19C0, \(fn)"), "0x19C0 fn\(fn) is named in the service")
        }
        // The only fn3 call is the one in applySettings.
        #expect(text.components(separatedBy: "0x19C0, 3").count - 1 == 1)
    }
}
