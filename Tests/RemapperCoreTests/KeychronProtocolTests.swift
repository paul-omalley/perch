import Foundation
import Testing
@testable import RemapperCore

/// The packets follow Keychron's open firmware (`keychron_raw_hid.c` and the files it hands each command to).
@Suite("Keychron settings")
struct KeychronProtocolTests {
    private func packet(_ bytes: [UInt8]) -> [UInt8] { VIA.pad(bytes) }

    @Test func requestsAreAddressedToTheMiscCommand() {
        #expect(Keychron.requestFeatures().prefix(2) == [0xA2, 0])
        #expect(Keychron.requestMiscVersion().prefix(3) == [0xA7, 0x01, 0])
        #expect(Keychron.requestDebounce().prefix(2) == [0xA7, 0x05])
        #expect(Keychron.setDebounce(type: 4, milliseconds: 7).prefix(4) == [0xA7, 0x06, 4, 7])
        #expect(Keychron.requestSnapClick(start: 1, count: 2).prefix(4) == [0xA7, 0x08, 1, 2])
        #expect(Keychron.saveSnapClick().prefix(2) == [0xA7, 0x0A])
        #expect(Keychron.requestLowPower().prefix(2) == [0xA7, 0x0B])
        #expect(Keychron.requestFeatures().count == 32)
    }

    @Test func featureBitsAreReadFromTheThirdByte() {
        // get_support_feature writes a zero then the bits after the command.
        let reply = packet([0xA2, 0, 0b1110_0110])
        let f = Keychron.features(from: reply)
        #expect(f == [.bluetooth, .receiver24G, .dynamicDebounce, .snapClick, .keychronRGB])
        #expect(f?.contains(.analogMatrix) == false)
        #expect(Keychron.features(from: packet([0xFF, 0, 1])) == nil)
    }

    @Test func miscVersionAndFeaturesAreRead() {
        let reply = packet([0xA7, 0x01, 0, 0x02, 0x00, 0b0001_1111])
        let misc = Keychron.miscFeatures(from: reply)
        #expect(misc?.version == 2)
        #expect(misc?.features == [.dfuInfo, .language, .debounce, .snapClick, .wirelessLowPower])
        #expect(Keychron.miscFeatures(from: packet([0xA7, 0x01, 1, 2, 0, 0])) == nil)         // status 1 is a refusal
        #expect(Keychron.miscFeatures(from: packet([0xFF, 0x01])) == nil)                      // an unsupported command comes back as 0xFF
    }

    @Test func theFirmwareVersionIsText() {
        let text = Array("v1.0.5 2025-01-02".utf8)
        #expect(Keychron.firmwareVersion(from: packet([0xA1] + text)) == "v1.0.5 2025-01-02")
        #expect(Keychron.firmwareVersion(from: packet([0xA1])) == nil)
    }

    @Test func debounceIsTypeThenMilliseconds() {
        // debounce_rx: status, a zero, the type, the time.
        let reply = packet([0xA7, 0x05, 0, 0, 4, 5])
        #expect(Keychron.debounce(from: reply) == Keychron.Debounce(type: .symmetricEagerPerKey, milliseconds: 5))
        #expect(Keychron.debounce(from: packet([0xA7, 0x05, 0, 0, 99, 5])) == nil)
        #expect(Keychron.DebounceType.allCases.count == 7)
    }

    @Test func snapClickPairsAreThreeBytesEach() {
        #expect(Keychron.snapClickCount(from: packet([0xA7, 0x07, 0, 4])) == 4)
        let reply = packet([0xA7, 0x08, 0, 1, 0x1A, 0x16, 0, 0, 0])
        #expect(Keychron.snapClicks(from: reply, count: 2) == [
            Keychron.SnapClick(type: .regular, first: 0x1A, second: 0x16), Keychron.SnapClick(type: .off, first: 0, second: 0)])
        let set = Keychron.setSnapClick(start: 2, pairs: [Keychron.SnapClick(type: .firstKey, first: 4, second: 7)])
        #expect(set.prefix(7) == [0xA7, 0x09, 2, 1, 3, 4, 7])
    }

    @Test func powerSavingTimesAreLittleEndianSeconds() {
        let reply = packet([0xA7, 0x0B, 0, 0x2C, 0x01, 0x20, 0x1C])          // 300 s and 7200 s
        #expect(Keychron.lowPower(from: reply) == Keychron.LowPower(backlightSeconds: 300, sleepSeconds: 7200))
        let set = Keychron.setLowPower(Keychron.LowPower(backlightSeconds: 300, sleepSeconds: 7200))
        #expect(set.prefix(6) == [0xA7, 0x0C, 0x2C, 0x01, 0x20, 0x1C])
    }

    @Test func theFirmwaresMinimumsAreEnforcedBeforeSending() {
        #expect(Keychron.LowPower(backlightSeconds: 5, sleepSeconds: 60).isAcceptable)
        #expect(!Keychron.LowPower(backlightSeconds: 4, sleepSeconds: 7200).isAcceptable)
        #expect(!Keychron.LowPower(backlightSeconds: 30, sleepSeconds: 59).isAcceptable)
    }

    @Test func aStatusOfZeroMeansAccepted() {
        #expect(Keychron.accepted(packet([0xA7, 0x06, 0]), sub: Keychron.setDebounceSub))
        #expect(!Keychron.accepted(packet([0xA7, 0x06, 1]), sub: Keychron.setDebounceSub))
    }
}
