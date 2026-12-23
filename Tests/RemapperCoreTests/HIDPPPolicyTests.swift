import Foundation
import Testing
@testable import RemapperCore

/// The HID++ safety policy: what Perch may ever send to a real mouse. Its lists are checked against the live dump
/// (docs/research/tools/mx4-dump/dump-2026-11-19.txt) so the hidden engineering features cannot drift out of step with it.
@Suite struct HIDPPPolicyTests {
    /// The `index: 0xID type 0xTT vN` summary lines of the dump, as (feature, type byte).
    private func dumpFeatureTypes() throws -> [(feature: UInt16, type: UInt8)] {
        let text = try String(contentsOf: MX4Dump.url, encoding: .utf8)
        var out: [(UInt16, UInt8)] = []
        for raw in text.split(separator: "\n") {
            let parts = raw.split(separator: " ").map(String.init)
            // "  17: 0x1802 type 0x70 v0"
            guard parts.count == 5, parts[0].hasSuffix(":"), parts[2] == "type",
                  parts[1].hasPrefix("0x"), parts[3].hasPrefix("0x"),
                  let feature = UInt16(parts[1].dropFirst(2), radix: 16),
                  let type = UInt8(parts[3].dropFirst(2), radix: 16) else { continue }
            out.append((feature, type))
        }
        return out
    }

    @Test func exactlyTheTwentyTwoEngineeringFeatures() throws {
        // The engineering features are the dump's type 0x70, 0x68, 0x60 and 0x40 lines: indexes 0x17 to 0x2D without 0x1602.
        let fromDump = Set(try dumpFeatureTypes().filter { [0x70, 0x68, 0x60, 0x40].contains($0.type) }.map(\.feature))
        #expect(fromDump.count == 22)
        #expect(!fromDump.contains(0x1602))
        #expect(HIDPPPolicy.engineeringFeatures.count == 22)
        #expect(HIDPPPolicy.engineeringFeatures == fromDump)
    }

    @Test func nothingForbiddenMayBeLookedUp() {
        for feature in HIDPPPolicy.forbiddenFeatures {
            #expect(!HIDPPPolicy.mayLookUp(feature), "0x\(String(feature, radix: 16)) must not be looked up")
        }
        for feature in HIDPPPolicy.engineeringFeatures { #expect(HIDPPPolicy.forbiddenFeatures.contains(feature)) }
        for feature: UInt16 in [0x0000, 0x0001, 0x0003, 0x0005, 0x1004, 0x19B0, 0x19C0, 0x1B04, 0x1814, 0x1815, 0x2111, 0x2121, 0x2150, 0x2201] {
            #expect(HIDPPPolicy.mayLookUp(feature))
        }
    }

    @Test func dfuIsForbidden() {
        #expect(HIDPPPolicy.forbiddenFeatures.contains(0x00D1))
        #expect(!HIDPPPolicy.engineeringFeatures.contains(0x00D1))
        #expect(HIDPPPolicy.forbiddenFeatures.count == 23)
        #expect(!HIDPPPolicy.mayLookUp(0x00D1))
        for fn: UInt8 in 0...15 { #expect(!HIDPPPolicy.mayCall(HIDPPCall(feature: 0x00D1, function: fn))) }
    }

    @Test func typeBitsMarkHiddenAndEngineering() {
        for type: UInt8 in [0x70, 0x60, 0x40, 0x68, 0x20] { #expect(HIDPPPolicy.isHiddenOrEngineering(typeByte: type)) }
        for type: UInt8 in [0x00, 0x10, 0x08, 0x18] { #expect(!HIDPPPolicy.isHiddenOrEngineering(typeByte: type)) }
    }

    @Test func writesAreNotGetters() {
        let writes: [(UInt16, UInt8)] = [
            (0x19B0, 2), (0x19B0, 4), (0x19B0, 5), (0x19C0, 3), (0x19C0, 4), (0x19C0, 6),
            (0x2111, 2), (0x2121, 2), (0x1814, 1), (0x1B04, 3), (0x0003, 2),
        ]
        for (feature, fn) in writes {
            #expect(!HIDPPPolicy.getters.contains(HIDPPCall(feature: feature, function: fn)), "0x\(String(feature, radix: 16)) fn\(fn) is not a getter")
        }
    }

    @Test func gettersAreTheDocumentedReads() {
        let reads: [(UInt16, [UInt8])] = [
            (0x0000, [0, 1]), (0x0001, [0, 1]), (0x0003, [0, 1]), (0x0005, [0, 1, 2]), (0x1B04, [0, 1, 2]),
            (0x19B0, [0, 1, 3]), (0x19C0, [0, 1, 2]), (0x2110, [0]), (0x2111, [0, 1]), (0x2121, [0, 1]),
            (0x2150, [0, 1]), (0x2201, [0, 1, 2]), (0x1004, [0, 1]), (0x1814, [0, 4]), (0x1815, [0, 1, 3]),
            (0x2202, [1, 2, 5]), (0x8061, [1, 2]), (0x1B0C, [0, 2]), (0x8100, [0, 2, 4, 5, 0xB]),
        ]
        var expected = 0
        for (feature, fns) in reads {
            for fn in fns {
                expected += 1
                #expect(HIDPPPolicy.getters.contains(HIDPPCall(feature: feature, function: fn)), "0x\(String(feature, radix: 16)) fn\(fn)")
            }
        }
        #expect(HIDPPPolicy.getters.count == expected)
    }

    @Test func onlyDocumentedSettersOnTheMX4Features() {
        // Never sent to an MX Master 4.
        for (feature, fn) in [(0x1814, 1), (0x19B0, 5), (0x19B0, 6), (0x19C0, 4), (0x19C0, 5), (0x19C0, 6), (0x0003, 2), (0x1815, 4)] as [(UInt16, UInt8)] {
            #expect(!HIDPPPolicy.mayCall(HIDPPCall(feature: feature, function: fn)), "0x\(String(feature, radix: 16)) fn\(fn)")
        }
        // The documented ones.
        for (feature, fn) in [(0x19C0, 3), (0x2111, 2), (0x19B0, 2), (0x19B0, 4), (0x2201, 3), (0x2150, 2), (0x2121, 2), (0x1B04, 3)] as [(UInt16, UInt8)] {
            #expect(HIDPPPolicy.mayCall(HIDPPCall(feature: feature, function: fn)), "0x\(String(feature, radix: 16)) fn\(fn)")
        }
        // The existing ones for other models.
        for (feature, fn) in [(0x2110, 1), (0x2202, 6), (0x8061, 3), (0x1B0C, 1), (0x8100, 1), (0x8100, 3), (0x8100, 6), (0x8100, 7), (0x8100, 8), (0x8100, 0xC)] as [(UInt16, UInt8)] {
            #expect(HIDPPPolicy.setters.contains(HIDPPCall(feature: feature, function: fn)), "0x\(String(feature, radix: 16)) fn\(fn)")
        }
        #expect(HIDPPPolicy.setters.count == 18)
    }

    @Test func gettersAndSettersNeverOverlapOrTouchForbiddenFeatures() {
        #expect(HIDPPPolicy.getters.isDisjoint(with: HIDPPPolicy.setters))
        for call in HIDPPPolicy.getters.union(HIDPPPolicy.setters) { #expect(HIDPPPolicy.mayLookUp(call.feature)) }
    }

    @Test func optInHostSwitchRequiresExplicitFlag() {
        #expect(!HIDPPPolicy.mayCall(HIDPPPolicy.optInHostSwitch))
        #expect(!HIDPPPolicy.mayCall(HIDPPPolicy.optInHostSwitch, allowHostSwitch: false))
        #expect(HIDPPPolicy.mayCall(HIDPPPolicy.optInHostSwitch, allowHostSwitch: true))
        for (feature, fn) in [(0x1815, 4), (0x19B0, 5), (0x00D1, 0), (0x0003, 2)] as [(UInt16, UInt8)] {
            #expect(!HIDPPPolicy.mayCall(HIDPPCall(feature: feature, function: fn), allowHostSwitch: true))
        }
    }

    @Test func softwareIDsSkipReserved() {
        // 0x0A is the probe, 0x0B the dump tool, 0x0E the app's own synchronous quit-time release (LogitechService.releaseNow).
        #expect(HIDPPPolicy.reservedSoftwareIDs == [0x0A, 0x0B, 0x0E])
        var id: UInt8 = 0
        var seen: [UInt8] = []
        for _ in 0..<30 {
            id = HIDPPPolicy.nextSoftwareID(after: id)
            seen.append(id)
        }
        #expect(!seen.contains(0))
        #expect(!seen.contains(0x0A) && !seen.contains(0x0B) && !seen.contains(0x0E))
        #expect(seen.allSatisfy { (1...15).contains($0) })
        #expect(Set(seen) == Set((1...15).filter { $0 != 0x0A && $0 != 0x0B && $0 != 0x0E }.map(UInt8.init)))
        #expect(Set(seen).count == 12)
        // A cycle is twelve long: the id after twelve steps is the one we started from.
        #expect(Array(seen[0..<12]) == Array(seen[12..<24]))
        #expect(HIDPPPolicy.nextSoftwareID(after: 0x09) == 0x0C)
        #expect(HIDPPPolicy.nextSoftwareID(after: 0x0D) == 0x0F)
        #expect(HIDPPPolicy.nextSoftwareID(after: 15) == 1)
        #expect(HIDPPPolicy.nextSoftwareID(after: 200) != 0)
    }
}
