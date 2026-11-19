import Foundation
import Testing
@testable import RemapperCore

@Suite struct HIDPPRepliesTests {
    @Test func hapticConfigFromTheDump() throws {
        let c = try #require(HIDPPHapticConfig(payload: try MX4Dump.payload(0x19B0, fn: 1)))
        #expect(c.enabled && !c.powerSave && c.level == 40)          // 01 28
    }

    @Test func powerSaveAloneIsNotEnabled() {
        let c = HIDPPHapticConfig(payload: [0x02, 0x3C])
        #expect(c?.enabled == false && c?.powerSave == true && c?.level == 60)
    }

    @Test func writeKeepsPowerSave() {
        #expect(HIDPPHapticConfig.writeParams(enabled: true, powerSave: true, level: 60) == [0x03, 0x3C])
        #expect(HIDPPHapticConfig.writeParams(enabled: false, powerSave: true, level: 60) == [0x02, 0x3C])
        #expect(HIDPPHapticConfig.writeParams(enabled: true, powerSave: false, level: 25) == [0x01, 0x19])
        #expect(HIDPPHapticConfig.writeParams(enabled: true, powerSave: false, level: 140) == [0x01, 0x64])
    }

    @Test func shortReplyIsNil() { #expect(HIDPPHapticConfig(payload: [0x01]) == nil) }

    @Test func payloadDropsTheFourHeaderBytes() {
        #expect(HIDPP.payload([0x11, 0x01, 0x0B, 0x1A, 0x01, 0x28]) == [0x01, 0x28])
        #expect(HIDPP.payload([0x11, 0x01]) == [])
    }

    @Test func thumbWheelFromTheDump() throws {
        let t = try #require(HIDPPThumbWheelStatus(payload: try MX4Dump.payload(0x2150, fn: 1)))
        #expect(!t.diverted && !t.inverted)                           // 00 00
    }

    @Test func touchAloneIsNotInverted() {
        let t = HIDPPThumbWheelStatus(payload: [0x00, 0x02])
        #expect(t?.inverted == false && t?.touch == true && t?.proximity == false)
    }

    @Test func invertWithProximity() {
        let t = HIDPPThumbWheelStatus(payload: [0x01, 0x05])
        #expect(t?.diverted == true && t?.inverted == true && t?.touch == false && t?.proximity == true)
    }

    @Test func shortThumbWheelReplyIsNil() { #expect(HIDPPThumbWheelStatus(payload: [0x01]) == nil) }

    @Test func theDumpHelperHandlesParamsAndErrors() throws {
        #expect(throws: (any Error).self) { try MX4Dump.payload(0x19B0, fn: 6) }      // ERROR 0x07
        #expect(try MX4Dump.payload(0x0000, fn: 0, params: [0x19, 0xB0]).first == 0x0B)
    }
}
