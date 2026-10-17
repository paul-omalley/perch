import Foundation
import Testing
@testable import RemapperCore

@Suite("Device health")
struct DeviceHealthTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func sample(_ hours: Double, _ percent: Int, charging: Bool = false) -> BatterySample {
        BatterySample(date: start + hours * 3600, percent: percent, charging: charging)
    }

    @Test func batteryLifeIsEstimatedFromTheLatestRunDown() {
        // Charged to 100, then 2 points an hour for 10 hours.
        let samples = (0...10).map { sample(Double($0), 100 - $0 * 2) }
        let e = BatteryTrend.estimate(from: samples)
        #expect(e != nil)
        #expect(abs((e?.percentPerHour ?? 0) - 2) < 0.01)
        #expect(abs((e?.hoursLeft ?? 0) - 40) < 0.1)
        #expect(abs((e?.daysLeft ?? 0) - 40.0 / 24) < 0.01)
    }

    @Test func aChargeStartsANewRun() {
        let before = (0...5).map { sample(Double($0), 50 - $0 * 5) }
        let charge = [sample(6, 30, charging: true), sample(7, 80, charging: true)]
        let after = (8...16).map { sample(Double($0), 100 - ($0 - 8) * 3) }
        let run = BatteryTrend.dischargeRun(before + charge + after)
        #expect(run.first?.date == start + 8 * 3600)
        #expect(abs((BatteryTrend.estimate(from: before + charge + after)?.percentPerHour ?? 0) - 3) < 0.01)
    }

    @Test func tooLittleDataGivesNoEstimate() {
        #expect(BatteryTrend.estimate(from: []) == nil)
        #expect(BatteryTrend.estimate(from: [sample(0, 90), sample(1, 89), sample(1.5, 89)]) == nil)         // under two hours
        #expect(BatteryTrend.estimate(from: (0...6).map { sample(Double($0), 80) }) == nil)                  // not falling
    }

    @Test func aReadingIsKeptOnlyWhenItAddsSomething() {
        let last = sample(0, 80)
        #expect(BatteryTrend.shouldKeep(sample(0.1, 80), after: last) == false)
        #expect(BatteryTrend.shouldKeep(sample(0.1, 79), after: last))
        #expect(BatteryTrend.shouldKeep(sample(0.6, 80), after: last))
        #expect(BatteryTrend.shouldKeep(sample(0.1, 80, charging: true), after: last))
    }

    @Test func theBatteryFileKeepsReadingsInOrder() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("perch-battery-\(UUID().uuidString)")
        let store = BatteryStore(directory: dir)
        #expect(store.record(sample(0, 90), deviceID: "mxMaster3S"))
        #expect(!store.record(sample(0.05, 90), deviceID: "mxMaster3S"))
        #expect(store.record(sample(1, 88), deviceID: "mxMaster3S"))
        #expect(store.samples(deviceID: "mxMaster3S").map(\.percent) == [90, 88])
        #expect(store.samples(deviceID: "other").isEmpty)
    }

    @Test func aPollingRateIsReadFromReportGaps() {
        // A 1000 Hz mouse moved for a while, then paused, then moved again.
        var t: UInt64 = 0
        var arrivals: [UInt64] = []
        for i in 0..<400 { t += 1_000_000 + (i % 7 == 0 ? 20_000 : 0); arrivals.append(t) }
        t += 400_000_000                                                         // a long pause
        for _ in 0..<200 { t += 1_000_000; arrivals.append(t) }
        let r = PollingStats.analyse(arrivals: arrivals)
        #expect(r != nil)
        #expect(abs((r?.hertz ?? 0) - 1000) < 15)
        #expect((r?.lateShare ?? 1) < 0.01)
        #expect(PollingStats.analyse(arrivals: Array(arrivals.prefix(20))) == nil)       // too few to say
    }

    @Test func missedReportsShowAsLateOnes() {
        var t: UInt64 = 0
        var arrivals: [UInt64] = []
        for i in 0..<500 { t += (i % 10 == 0) ? 3_000_000 : 1_000_000; arrivals.append(t) }
        let r = PollingStats.analyse(arrivals: arrivals)
        #expect(abs((r?.lateShare ?? 0) - 0.1) < 0.02)
        #expect((r?.p99Milliseconds ?? 0) >= 3)
    }

    @Test func aKeyThatBouncesIsFlaggedAndHeldKeysAreNot() {
        var d = ChatterDetector(windowMilliseconds: 30)
        let ms: (Double) -> UInt64 = { UInt64($0 * 1_000_000) }
        // Each event: key, down?, time in ms, and whether it should be flagged.
        let events: [(Int, Bool, Double, Bool, String)] = [
            (4, true, 0, false, "first press"), (4, false, 80, false, "release"),
            (4, true, 90, true, "down 10 ms after letting go: a bounce"), (4, true, 120, false, "still down: auto-repeat"),
            (4, false, 300, false, "release"), (4, true, 400, false, "a real second press, 100 ms later"),
            (5, true, 401, false, "a different key straight after"),
        ]
        for (usage, down, time, expected, why) in events {
            let flagged = d.process(usage: usage, down: down, at: ms(time))
            #expect(flagged == expected, Comment(rawValue: why))
        }
    }

    @Test func countsAreKeptPerDayAndTotalled() {
        var log = KeyActivityLog()
        let day1 = Date(timeIntervalSince1970: 1_800_000_000), day2 = day1 + 86_400
        log.record(usage: 4, chatter: false, on: day1); log.record(usage: 4, chatter: true, on: day1); log.record(usage: 5, chatter: false, on: day2)
        let all = log.totals()
        #expect(all.presses[4] == 2 && all.presses[5] == 1 && all.chatter[4] == 1)
        #expect(log.totals(lastDays: 1, now: day2).presses[4] == nil)
        log.prune(keepDays: 0, now: day2 + 86_400)
        #expect(log.days.isEmpty)
    }

    @Test func theCountsFileIsReadable() throws {
        var log = KeyActivityLog()
        log.record(usage: 4, chatter: false, on: Date(timeIntervalSince1970: 1_800_000_000))
        let text = String(decoding: try JSONEncoder().encode(log), as: UTF8.self)
        #expect(text.contains("\"4\":1"))
        #expect(try JSONDecoder().decode(KeyActivityLog.self, from: Data(text.utf8)) == log)
    }

    @Test func heatFollowsTheKeysOnTheBaseLayer() {
        // Layer 0: A, B, a mod-tap with A on tap, and a layer key. Layer 1 is something else.
        let codes: [UInt16] = [0x04, 0x05, 0x2104, 0x5221,  0x1F, 0x20, 0x21, 0x22]
        #expect(KeyHeat.tapUsage(of: 0x2104) == 4 && KeyHeat.tapUsage(of: 0x0204) == 4 && KeyHeat.tapUsage(of: 0x5221) == nil)
        let heat = KeyHeat.heat(presses: [4: 100, 5: 25], codes: codes, layer: 0, rows: 1, cols: 4)
        #expect(heat[0] == 1 && heat[2] == 1)                    // A is on two keys: both share it
        #expect(heat[1] == 0.25 / 0.5 * 0.5 || abs((heat[1] ?? 0) - 0.5) < 0.001)
        #expect(heat[3] == nil)
        #expect(KeyHeat.unused(presses: [4: 100], codes: codes, layer: 0, rows: 1, cols: 4) == [1])      // B never pressed; the layer key does not count
    }

    @Test func aBitmapKeyboardReportsEachKeyOnItsOwn() {
        var d = KeyEventDecoder()
        let down = d.decode(slot: "k#1", isArray: false, usage: 0x04, reading: 1), up = d.decode(slot: "k#1", isArray: false, usage: 0x04, reading: 0)
        #expect(down?.usage == 4 && down?.down == true)
        #expect(up?.usage == 4 && up?.down == false)
        #expect(d.decode(slot: "k#9", isArray: false, usage: 0xE0, reading: 1)?.usage == 0xE0)           // a modifier bit
        #expect(d.decode(slot: "k#2", isArray: false, usage: 0x01, reading: 1) == nil)                   // rollover marker, not a key
    }

    @Test func aKeyArrayIsFollowedBySlot() {
        var d = KeyEventDecoder()
        var out: [(Int, Bool)?] = []
        out.append(d.decode(slot: "k#5", isArray: true, usage: 0, reading: 0x04).map { ($0.usage, $0.down) })       // A goes into slot 5
        out.append(d.decode(slot: "k#6", isArray: true, usage: 0, reading: 0x05).map { ($0.usage, $0.down) })       // B into slot 6
        out.append(d.decode(slot: "k#5", isArray: true, usage: 0, reading: 0).map { ($0.usage, $0.down) })          // slot 5 empties: A let go
        out.append(d.decode(slot: "k#5", isArray: true, usage: 0, reading: 0).map { ($0.usage, $0.down) })          // already empty: nothing
        out.append(d.decode(slot: "k#6", isArray: true, usage: 0, reading: 0).map { ($0.usage, $0.down) })          // B let go
        #expect(out[0]?.0 == 4 && out[0]?.1 == true)
        #expect(out[1]?.0 == 5 && out[1]?.1 == true)
        #expect(out[2]?.0 == 4 && out[2]?.1 == false)
        #expect(out[3] == nil)
        #expect(out[4]?.0 == 5 && out[4]?.1 == false)
    }
}
