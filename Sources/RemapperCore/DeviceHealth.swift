import Foundation

// MARK: - Battery

public struct BatterySample: Codable, Equatable, Sendable {
    public var date: Date
    public var percent: Int
    public var charging: Bool
    public init(date: Date, percent: Int, charging: Bool = false) { self.date = date; self.percent = percent; self.charging = charging }
}

public enum BatteryTrend {
    public struct Estimate: Equatable, Sendable {
        /// How fast the charge is falling, in percentage points an hour.
        public var percentPerHour: Double
        /// Hours until empty at that rate.
        public var hoursLeft: Double
        /// How long the run of readings behind this spans.
        public var hoursObserved: Double
        public var daysLeft: Double { hoursLeft / 24 }
    }

    /// The most recent stretch where the device was running down: after the last charge, and ignoring a reading that
    /// wobbles up a point or two.
    public static func dischargeRun(_ samples: [BatterySample]) -> [BatterySample] {
        let sorted = samples.sorted { $0.date < $1.date }
        var run: [BatterySample] = []
        for s in sorted.reversed() {
            if s.charging { break }
            if let later = run.last, s.percent < later.percent - 3 { break }          // it was lower before: a charge happened in between
            run.append(s)
        }
        return run.reversed()
    }

    /// A least-squares estimate over the latest discharge run. Nil with too little to go on (under two hours, or a drop
    /// of under two points), because a guess from a few readings is worse than none.
    public static func estimate(from samples: [BatterySample]) -> Estimate? {
        let run = dischargeRun(samples)
        guard run.count >= 3, let first = run.first, let last = run.last else { return nil }
        let hours = last.date.timeIntervalSince(first.date) / 3600
        guard hours >= 2, first.percent - last.percent >= 2 else { return nil }
        let xs = run.map { $0.date.timeIntervalSince(first.date) / 3600 }, ys = run.map { Double($0.percent) }
        let n = Double(run.count), sx = xs.reduce(0, +), sy = ys.reduce(0, +)
        let sxx = xs.map { $0 * $0 }.reduce(0, +), sxy = zip(xs, ys).map { $0 * $1 }.reduce(0, +)
        let denominator = n * sxx - sx * sx
        guard denominator != 0 else { return nil }
        let slope = (n * sxy - sx * sy) / denominator
        guard slope < -0.001 else { return nil }
        return Estimate(percentPerHour: -slope, hoursLeft: Double(last.percent) / -slope, hoursObserved: hours)
    }

    /// Whether a new reading is worth keeping: it differs from the last, or enough time has passed.
    public static func shouldKeep(_ new: BatterySample, after last: BatterySample?, minimumGap: TimeInterval = 30 * 60) -> Bool {
        guard let last else { return true }
        return new.percent != last.percent || new.charging != last.charging || new.date.timeIntervalSince(last.date) >= minimumGap
    }
}

/// A device's battery readings, one JSON line each, in a file of its own.
public final class BatteryStore {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    private func file(_ deviceID: String) -> URL { directory.appendingPathComponent("battery-\(deviceID).jsonl") }

    public func samples(deviceID: String) -> [BatterySample] {
        guard let text = try? String(contentsOf: file(deviceID), encoding: .utf8) else { return [] }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        return text.split(separator: "\n").compactMap { try? decoder.decode(BatterySample.self, from: Data($0.utf8)) }
    }

    @discardableResult
    public func record(_ sample: BatterySample, deviceID: String) -> Bool {
        guard BatteryTrend.shouldKeep(sample, after: samples(deviceID: deviceID).last) else { return false }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970; encoder.outputFormatting = [.sortedKeys]
        guard var line = try? encoder.encode(sample) else { return false }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: file(deviceID)) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: file(deviceID), options: .atomic)
        }
        return true
    }
}

// MARK: - Polling rate

public struct PollingResult: Equatable, Sendable {
    public var hertz: Double
    public var medianMilliseconds: Double
    public var p99Milliseconds: Double
    /// The share of reports that arrived more than half as late again as the median: a rough measure of missed reports and jitter.
    public var lateShare: Double
    public var reports: Int
    public init(hertz: Double, medianMilliseconds: Double, p99Milliseconds: Double, lateShare: Double, reports: Int) {
        self.hertz = hertz; self.medianMilliseconds = medianMilliseconds; self.p99Milliseconds = p99Milliseconds; self.lateShare = lateShare; self.reports = reports
    }
}

public enum PollingStats {
    /// From the arrival times of a device's reports (in nanoseconds) while it was being moved. A pause in the movement
    /// (a gap over `pauseNanoseconds`) is left out. Nil when there are too few reports to say.
    public static func analyse(arrivals: [UInt64], pauseNanoseconds: UInt64 = 50_000_000, minimumGaps: Int = 50) -> PollingResult? {
        guard arrivals.count > 1 else { return nil }
        let sorted = arrivals.sorted()
        let gaps = zip(sorted, sorted.dropFirst()).map { $1 - $0 }.filter { $0 > 0 && $0 <= pauseNanoseconds }.map { Double($0) }.sorted()
        guard gaps.count >= minimumGaps else { return nil }
        let median = gaps[gaps.count / 2]
        let p99 = gaps[min(gaps.count - 1, Int(Double(gaps.count) * 0.99))]
        let late = Double(gaps.filter { $0 > median * 1.5 }.count) / Double(gaps.count)
        return PollingResult(hertz: 1_000_000_000 / median, medianMilliseconds: median / 1_000_000, p99Milliseconds: p99 / 1_000_000, lateShare: late, reports: arrivals.count)
    }
}

// MARK: - Key activity

/// Counts of key presses for one day, by HID keyboard usage, and how many looked like a switch bouncing.
public struct KeyActivityDay: Codable, Equatable, Sendable {
    public var presses: [Int: Int] = [:]
    public var chatter: [Int: Int] = [:]
    public init(presses: [Int: Int] = [:], chatter: [Int: Int] = [:]) { self.presses = presses; self.chatter = chatter }

    // Counts are saved with the usage as a text key, so the file reads as {"presses": {"4": 120}}.
    private enum CodingKeys: String, CodingKey { case presses, chatter }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read(_ key: CodingKeys) throws -> [Int: Int] {
            Dictionary(uniqueKeysWithValues: try (c.decodeIfPresent([String: Int].self, forKey: key) ?? [:]).compactMap { k, v in Int(k).map { ($0, v) } })
        }
        presses = try read(.presses); chatter = try read(.chatter)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Dictionary(uniqueKeysWithValues: presses.map { (String($0.key), $0.value) }), forKey: .presses)
        try c.encode(Dictionary(uniqueKeysWithValues: chatter.map { (String($0.key), $0.value) }), forKey: .chatter)
    }
}

/// Everything counted for one keyboard. Only how many times each key was pressed, never which came after which.
public struct KeyActivityLog: Codable, Equatable, Sendable {
    public var days: [String: KeyActivityDay] = [:]
    public init(days: [String: KeyActivityDay] = [:]) { self.days = days }

    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public mutating func record(usage: Int, chatter: Bool, on date: Date = Date()) {
        let key = Self.dayKey(date)
        var day = days[key] ?? KeyActivityDay()
        day.presses[usage, default: 0] += 1
        if chatter { day.chatter[usage, default: 0] += 1 }
        days[key] = day
    }

    public func totals(lastDays: Int? = nil, now: Date = Date()) -> KeyActivityDay {
        var cutoff: String?
        if let lastDays { cutoff = Self.dayKey(now.addingTimeInterval(-Double(lastDays - 1) * 86_400)) }
        var total = KeyActivityDay()
        for (key, day) in days where cutoff.map({ key >= $0 }) ?? true {
            day.presses.forEach { total.presses[$0.key, default: 0] += $0.value }
            day.chatter.forEach { total.chatter[$0.key, default: 0] += $0.value }
        }
        return total
    }

    /// Drop days older than `keepDays`.
    public mutating func prune(keepDays: Int = 120, now: Date = Date()) {
        let cutoff = Self.dayKey(now.addingTimeInterval(-Double(keepDays) * 86_400))
        days = days.filter { $0.key >= cutoff }
    }
}

/// Spots a switch that registers twice for one press: the key goes down again a few milliseconds after it came up.
/// A held key's auto-repeat never lets go in between, so it is not counted.
public struct ChatterDetector: Sendable {
    public var windowNanoseconds: UInt64
    private var lastUp: [Int: UInt64] = [:]
    private var isDown: Set<Int> = []

    public init(windowMilliseconds: Double = 30) { windowNanoseconds = UInt64(windowMilliseconds * 1_000_000) }

    /// Feed each key event in order. Returns true for a key-down that follows its own release too closely to be a real press.
    public mutating func process(usage: Int, down: Bool, at time: UInt64) -> Bool {
        if down {
            guard !isDown.contains(usage) else { return false }                      // already down: a repeat, not a new press
            isDown.insert(usage)
            if let up = lastUp[usage], time >= up, time - up < windowNanoseconds { return true }
            return false
        }
        isDown.remove(usage)
        lastUp[usage] = time
        return false
    }
}

/// Which keys on the base layer produce which keyboard usage, so counts can be drawn on the board.
public enum KeyHeat {
    /// The keyboard usage a keycode types when tapped (basic keys, and the tap side of a mod-tap, layer-tap or modified key).
    public static func tapUsage(of code: UInt16) -> Int? {
        let basic: UInt16
        switch code {
        case 0x0004...0x00E7: basic = code
        case 0x0100...0x1FFF, 0x2000...0x3FFF, 0x4000...0x4FFF: basic = code & 0xFF
        default: return nil
        }
        return (0x04...0xE7).contains(Int(basic)) ? Int(basic) : nil
    }

    /// For each matrix position on `layer`, how hot it is from 0 to 1, given counts by usage. A usage on several keys is split between them.
    public static func heat(presses: [Int: Int], codes: [UInt16], layer: Int, rows: Int, cols: Int) -> [Int: Double] {
        let per = rows * cols
        guard per > 0, (layer + 1) * per <= codes.count else { return [:] }
        var positionsByUsage: [Int: [Int]] = [:]
        for i in 0..<per { if let u = tapUsage(of: codes[layer * per + i]) { positionsByUsage[u, default: []].append(i) } }
        var raw: [Int: Double] = [:]
        for (usage, count) in presses { for p in positionsByUsage[usage] ?? [] { raw[p, default: 0] += Double(count) / Double(positionsByUsage[usage]!.count) } }
        guard let top = raw.values.max(), top > 0 else { return [:] }
        return raw.mapValues { $0 / top }
    }

    /// Positions on `layer` that type a key, and were not pressed at all.
    public static func unused(presses: [Int: Int], codes: [UInt16], layer: Int, rows: Int, cols: Int) -> [Int] {
        let per = rows * cols
        guard per > 0, (layer + 1) * per <= codes.count else { return [] }
        return (0..<per).filter { i in tapUsage(of: codes[layer * per + i]).map { (presses[$0] ?? 0) == 0 } ?? false }
    }
}

/// Turns what a keyboard's HID elements report into key presses and releases. A keyboard sends its keys either as one
/// on/off element per key (a bitmap, as with NKRO), or as a small array of slots that each hold the usage of the key in
/// them (the usual 6-key report), where a slot going back to zero means whatever it held was let go.
public struct KeyEventDecoder: Sendable {
    private var slots: [String: Int] = [:]
    public init() {}

    /// `slot` names the element (device and cookie). Returns nil for anything that is not a key (rollover markers, an empty slot).
    public mutating func decode(slot: String, isArray: Bool, usage: Int, reading: Int) -> (usage: Int, down: Bool)? {
        var key = usage, down = reading != 0
        if isArray {
            if reading != 0 { key = reading; slots[slot] = reading }
            else if let held = slots.removeValue(forKey: slot) { key = held; down = false }
            else { return nil }
        }
        return (0x04...0xE7).contains(key) ? (key, down) : nil
    }
}
