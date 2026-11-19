import Testing
@testable import RemapperCore

@Suite struct EasySwitchTests {
    private func dumpStatus(names: [Int: String] = [:]) throws -> EasySwitchStatus {
        let summary = try #require(HIDPPHostSummary(payload: try MX4Dump.payload(0x1814, fn: 0)))
        let entries = try (0..<summary.count).map { i in
            try #require(HIDPPHostEntry(payload: try MX4Dump.payload(0x1815, fn: 1, params: [UInt8(i)])))
        }
        return EasySwitchStatus.make(summary: summary, entries: entries, names: names)
    }

    @Test func dumpGivesChannelOneOfThreeOnBolt() throws {
        let status = try dumpStatus()
        #expect(status.count == 3 && status.current == 0)
        #expect(status.summary == "Channel 1 of 3 (Bolt)")
        #expect(status.hosts.map(\.index) == [0, 1, 2])
        #expect(status.hosts.map(\.paired) == [true, true, true])
        #expect(status.hosts.map(\.bus) == [5, 4, 4])
        #expect(status.hosts.map(\.busTitle) == ["Bolt", "Bluetooth", "Bluetooth"])
    }

    @Test func hostNamesComeFromTheAssembledPages() throws {
        // The dump redacts the name bytes, so the pages are made up: 15 bytes in two pages, as host 0 has.
        let bytes = Array("Paul's MacBook!".utf8)
        let pages: [[UInt8]] = [[0, 0] + bytes[0..<14], [0, 14] + bytes[14...] + [UInt8](repeating: 0, count: 13)]
        let name = try #require(HIDPPHostName.assemble(pages: pages, length: 15))
        let status = try dumpStatus(names: [0: name])
        #expect(status.hosts[0].name == "Paul's MacBook!")
        #expect(status.hosts[1].name == nil && status.hosts[2].name == nil)
    }

    @Test func namesAreOptional() {
        // No HostsInfo (0x1815): the hosts come from the count alone and nothing is claimed about them.
        let status = EasySwitchStatus.make(summary: HIDPPHostSummary(payload: [3, 1])!, entries: [], names: [:])
        #expect(status.hosts.count == 3)
        #expect(status.hosts.allSatisfy { $0.name == nil && !$0.paired && $0.bus == 0 })
        #expect(status.summary == "Channel 2 of 3")
    }

    @Test func unknownBusIsNamedByNumber() {
        let entry = HIDPPHostEntry(payload: [0, 1, 9, 1, 4])!
        let status = EasySwitchStatus.make(summary: HIDPPHostSummary(payload: [1, 0])!, entries: [entry], names: [:])
        #expect(status.hosts[0].busTitle == "Connection type 9")
        #expect(status.summary == "Channel 1 of 1 (Connection type 9)")
    }

    @Test func currentOutOfRangeIsUnknown() {
        let status = EasySwitchStatus.make(summary: HIDPPHostSummary(payload: [3, 5])!, entries: [], names: [:])
        #expect(status.summary == "3 channels")
        #expect(!status.summary.contains("Channel"))
        let one = EasySwitchStatus.make(summary: HIDPPHostSummary(payload: [1, 7])!, entries: [], names: [:])
        #expect(one.summary == "1 channel")
    }

    @Test func entriesAreMatchedByIndexNotPosition() {
        // A host that did not answer leaves a gap; the others keep their own bus.
        let second = HIDPPHostEntry(payload: [1, 1, 4, 1, 3])!
        let status = EasySwitchStatus.make(summary: HIDPPHostSummary(payload: [3, 1])!, entries: [second], names: [:])
        #expect(status.hosts[1].paired && status.hosts[1].bus == 4)
        #expect(!status.hosts[0].paired && !status.hosts[2].paired)
        #expect(status.summary == "Channel 2 of 3 (Bluetooth)")
    }

    @Test func nameOffsetsStopAtTheLengthAndAreCapped() {
        #expect(EasySwitchStatus.nameOffsets(length: 15) == [0, 14])
        #expect(EasySwitchStatus.nameOffsets(length: 14) == [0])
        #expect(EasySwitchStatus.nameOffsets(length: 10) == [0])
        #expect(EasySwitchStatus.nameOffsets(length: 0).isEmpty)
        #expect(EasySwitchStatus.nameOffsets(length: 255).isEmpty, "a name longer than the cap is not read at all")
    }
}
