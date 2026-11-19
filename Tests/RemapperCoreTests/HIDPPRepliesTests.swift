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

    // MARK: Feature table, controls, model

    @Test func featureTableFromTheDump() throws {
        let smart = try #require(HIDPPFeatureEntry(payload: try MX4Dump.payload(0x0001, fn: 1, params: [0x11])))
        #expect(smart.id == 0x2111 && smart.version == 0 && smart.typeByte == 0 && !smart.isHiddenOrEngineering)
        let eng = try #require(HIDPPFeatureEntry(payload: try MX4Dump.payload(0x0001, fn: 1, params: [0x17])))
        #expect(eng.id == 0x1802 && eng.typeByte == 0x70 && eng.isHiddenOrEngineering)
        let hidden = try #require(HIDPPFeatureEntry(payload: try MX4Dump.payload(0x0001, fn: 1, params: [0x1F])))
        #expect(hidden.id == 0x1E00 && hidden.typeByte == 0x40 && hidden.isHiddenOrEngineering)   // hidden only
        let changeHost = try #require(HIDPPFeatureEntry(payload: try MX4Dump.payload(0x0001, fn: 1, params: [0x0E])))
        #expect(changeHost.id == 0x1814 && changeHost.version == 2)
    }

    @Test func twentyTwoFeaturesAreHiddenOrEngineering() throws {
        var hidden = 0
        for i in 1...0x2D {
            let e = try #require(HIDPPFeatureEntry(payload: try MX4Dump.payload(0x0001, fn: 1, params: [UInt8(i)])))
            if e.isHiddenOrEngineering { hidden += 1 }
        }
        #expect(hidden == 22)
    }

    @Test func nineControlsFromTheDump() throws {
        let keys = try (0..<9).map { i in
            try #require(HIDPPKeyInfo(payload: try MX4Dump.payload(0x1B04, fn: 1, params: [UInt8(i)])))
        }
        #expect(keys.map(\.cid) == [0x50, 0x51, 0x52, 0x53, 0x56, 0xC3, 0xC4, 0x1A0, 0xD7])
        let haptic = keys[7]
        #expect(haptic.cid == 0x1A0 && haptic.task == 0x109 && haptic.divertable && haptic.rawXY && !haptic.isVirtual)
        #expect(haptic.flags == 0x31 && haptic.position == 0 && haptic.group == 2 && haptic.groupMask == 3 && haptic.extraFlags == 5)
        #expect(keys[8].cid == 0xD7 && keys[8].isVirtual)
        #expect(!keys[0].divertable && !keys[0].rawXY && !keys[0].isVirtual)
        #expect(keys[2].cid == 0x52 && keys[2].divertable && keys[2].rawXY)
    }

    @Test func modelIDFromTheDump() throws {
        let m = try #require(HIDPPModelInfo(payload: try MX4Dump.payload(0x0003, fn: 0)))
        #expect(m.primaryModelID == 0xB042 && m.entityCount == 4 && m.modelIDs == [0xB042])
    }

    @Test func modelIDsDropZerosAndKeepOrder() {
        let m = HIDPPModelInfo(payload: [3, 0, 0, 0, 0, 0, 2, 0xB0, 0x48, 0x00, 0x00, 0xB0, 0x42])
        #expect(m?.modelIDs == [0xB048, 0xB042] && m?.primaryModelID == 0xB048)
        let none = HIDPPModelInfo(payload: [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        #expect(none?.modelIDs == [] && none?.primaryModelID == nil)
    }

    // MARK: Battery, wheel, DPI

    @Test func batteryFromTheDump() throws {
        let b = try #require(HIDPPBatteryStatus(payload: try MX4Dump.payload(0x1004, fn: 1)))
        #expect(b.percent == 60 && !b.charging)                          // 3C 08 00
    }

    @Test func chargingStatesOneToThree() {
        for status: UInt8 in [1, 2, 3] { #expect(HIDPPBatteryStatus(payload: [80, 0, status])?.charging == true) }
        for status: UInt8 in [0, 4, 7] { #expect(HIDPPBatteryStatus(payload: [80, 0, status])?.charging == false) }
    }

    @Test func wheelModeFromTheDump() throws {
        let w = try #require(HIDPPWheelMode(payload: try MX4Dump.payload(0x2121, fn: 1)))
        #expect(!w.inverted && w.raw == 0)
    }

    @Test func wheelModeInvertIsBitTwo() {
        #expect(HIDPPWheelMode(payload: [0x04])?.inverted == true)
        #expect(HIDPPWheelMode(payload: [0x03])?.inverted == false)      // resolution and target bits are not invert
        #expect(HIDPPWheelMode(payload: [0x07])?.raw == 0x07)
    }

    @Test func dpiFromTheDump() throws {
        let d = try #require(HIDPPCurrentDPI(payload: try MX4Dump.payload(0x2201, fn: 2, params: [0])))
        #expect(d.dpi == 1000)                                           // 00 03 E8
    }

    // MARK: SmartShift

    @Test func smartShiftEnhancedFromTheDump() throws {
        let s = try #require(HIDPPSmartShiftState(enhanced: try MX4Dump.payload(0x2111, fn: 1)))
        #expect(s.mode == .ratchet && s.autoDisengage == 255 && s.torque == 75)
        let c = try #require(HIDPPSmartShiftCapabilities(payload: try MX4Dump.payload(0x2111, fn: 0)))
        #expect(c.tunableTorque && c.defaultAutoDisengage == 10 && c.defaultTorque == 75 && c.maxForce == 14)
    }

    @Test func smartShiftBasic() {
        let s = HIDPPSmartShiftState(basic: [0x01, 0x0A])
        #expect(s?.mode == .freeSpin && s?.autoDisengage == 10 && s?.torque == nil)
        #expect(HIDPPSmartShiftState(basic: [0x02, 0x32])?.mode == .ratchet)
        #expect(HIDPPSmartShiftState(basic: [0x00, 0x32])?.mode == .ratchet)     // anything but 1 is ratchet
        #expect(HIDPPSmartShiftState(enhanced: [0x01, 0x0A, 0x28])?.mode == .freeSpin)
    }

    @Test func smartShiftWithoutTunableTorque() {
        #expect(HIDPPSmartShiftCapabilities(payload: [0x00, 0x0A, 0x4B, 0x0E])?.tunableTorque == false)
    }

    // MARK: Haptics

    @Test func hapticCapsFromTheDump() throws {
        let c = try #require(HIDPPHapticCapabilities(payload: try MX4Dump.payload(0x19B0, fn: 0)))
        #expect(c.powerSaveSupported && c.levelsFormat == .allLevels && c.defaultLevel == 60 && c.waveformMask == 0x08007FFF)
        for w in [0, 14, 27] { #expect(c.supports(w), "waveform \(w)") }
        for w in [15, 17, 26, 28] { #expect(!c.supports(w), "waveform \(w)") }
        #expect(!c.supports(-1) && !c.supports(32))
    }

    @Test func specificLevelsFormatAndNoPowerSave() {
        let c = HIDPPHapticCapabilities(payload: [0x00, 0x00, 0x01, 0x32, 0x00, 0x00, 0x00, 0x03])
        #expect(c?.levelsFormat == .specificLevels && c?.powerSaveSupported == false && c?.defaultLevel == 50)
        #expect(c?.supports(0) == true && c?.supports(2) == false)
    }

    @Test func zeroMaskSupportsEverything() {
        let c = HIDPPHapticCapabilities(payload: [0x00, 0x01, 0x00, 0x3C, 0x00, 0x00, 0x00, 0x00])
        #expect(c?.waveformMask == nil)
        #expect(c?.supports(0) == true && c?.supports(27) == true && c?.supports(99) == true)
    }

    // MARK: Force sensing button

    @Test func forceButtonFromTheDump() throws {
        let caps = try #require(HIDPPForceButtonCapabilities(payload: try MX4Dump.payload(0x19C0, fn: 1, params: [0])))
        #expect(caps.button == 0 && caps.canChangeForce && caps.defaultForce == 5576)
        #expect(caps.maxForce == 7416 && caps.minForce == 4461 && caps.thresholds == 0)
        let config = try #require(HIDPPForceButtonConfig(payload: try MX4Dump.payload(0x19C0, fn: 2, params: [0])))
        #expect(config.force == 5576 && config.l2Force == 0)
    }

    @Test func forceButtonCannotChangeWhenFlagClear() {
        let caps = HIDPPForceButtonCapabilities(payload: [1, 0x00, 0x15, 0xC8, 0x1C, 0xF8, 0x11, 0x6D, 2])
        #expect(caps?.canChangeForce == false && caps?.button == 1 && caps?.thresholds == 2)
    }

    // MARK: Hosts

    @Test func hostsFromTheDump() throws {
        let summary = try #require(HIDPPHostSummary(payload: try MX4Dump.payload(0x1814, fn: 0)))
        #expect(summary.count == 3 && summary.current == 0)
        let h0 = try #require(HIDPPHostEntry(payload: try MX4Dump.payload(0x1815, fn: 1, params: [0])))
        #expect(h0.index == 0 && h0.paired && h0.bus == 5 && h0.nameLength == 15)
        let h1 = try #require(HIDPPHostEntry(payload: try MX4Dump.payload(0x1815, fn: 1, params: [1])))
        #expect(h1.index == 1 && h1.paired && h1.bus == 4 && h1.nameLength == 10)
        let h2 = try #require(HIDPPHostEntry(payload: try MX4Dump.payload(0x1815, fn: 1, params: [2])))
        #expect(h2.bus == 4 && h2.nameLength == 15)
    }

    @Test func unpairedHostIsNotPaired() {
        #expect(HIDPPHostEntry(payload: [2, 0, 0, 0, 0])?.paired == false)
    }

    @Test func hostNameAcrossTwoPages() {
        let name = Array("Paul's MacBook!".utf8)                          // 15 bytes: two pages of 14 and 1
        let pages: [[UInt8]] = [[0, 0] + name[0..<14], [0, 14] + name[14...] + [UInt8](repeating: 0, count: 13)]
        #expect(HIDPPHostName.assemble(pages: pages, length: 15) == "Paul's MacBook!")
    }

    @Test func hostNameCutsAtLengthAndNeedsEveryPage() {
        let name = Array("MacBook".utf8)
        let page: [UInt8] = [0, 0] + name + [UInt8](repeating: 0x41, count: 7)           // padding past the length
        #expect(HIDPPHostName.assemble(pages: [page], length: 7) == "MacBook")
        #expect(HIDPPHostName.assemble(pages: [page], length: 20) == nil)                // second page missing
        #expect(HIDPPHostName.assemble(pages: [], length: 5) == nil)
        #expect(HIDPPHostName.assemble(pages: [page], length: 0) == nil)
    }

    // MARK: Every parser

    @Test func everyParserRejectsAShortReply() {
        #expect(HIDPPFeatureEntry(payload: [0x21, 0x11, 0x00]) == nil)
        #expect(HIDPPKeyInfo(payload: [0x01, 0xA0, 0x01, 0x09, 0x31, 0x00, 0x02, 0x03]) == nil)
        #expect(HIDPPModelInfo(payload: [4, 0, 0, 0, 0, 0, 2, 0xB0, 0x42, 0, 0, 0]) == nil)
        #expect(HIDPPBatteryStatus(payload: [60, 8]) == nil)
        #expect(HIDPPWheelMode(payload: []) == nil)
        #expect(HIDPPCurrentDPI(payload: [0, 3]) == nil)
        #expect(HIDPPSmartShiftState(enhanced: [2, 0xFF]) == nil)
        #expect(HIDPPSmartShiftState(basic: [1]) == nil)
        #expect(HIDPPSmartShiftCapabilities(payload: [1, 10, 75]) == nil)
        #expect(HIDPPHapticCapabilities(payload: [0, 1, 0, 60, 8, 0, 0x7F]) == nil)
        #expect(HIDPPForceButtonCapabilities(payload: [0, 1, 0x15, 0xC8, 0x1C, 0xF8, 0x11, 0x6D]) == nil)
        #expect(HIDPPForceButtonConfig(payload: [0x15, 0xC8, 0]) == nil)
        #expect(HIDPPHostSummary(payload: [3]) == nil)
        #expect(HIDPPHostEntry(payload: [0, 1, 5, 1]) == nil)
    }

    @Test func theDumpHelperHandlesParamsAndErrors() throws {
        #expect(throws: (any Error).self) { try MX4Dump.payload(0x19B0, fn: 6) }      // ERROR 0x07
        #expect(try MX4Dump.payload(0x0000, fn: 0, params: [0x19, 0xB0]).first == 0x0B)
    }
}
