import Foundation

/// How many snapshots to keep. Recent ones are all kept, then one a day, then one a week; snapshots the person saved
/// by hand, and the ones taken before a restore, are never removed, and the newest is always kept.
public enum SnapshotRetention {
    public static func ids(toKeepFrom snapshots: [DeviceSnapshot], now: Date = Date(), calendar: Calendar = .current) -> Set<String> {
        let sorted = snapshots.sorted { $0.date > $1.date }
        var keep = Set<String>()
        if let newest = sorted.first { keep.insert(newest.id) }
        var days = Set<DateComponents>(), weeks = Set<DateComponents>()
        for s in sorted {
            if s.reason.isPinned { keep.insert(s.id); continue }
            let age = now.timeIntervalSince(s.date)
            if age < 3 * 86_400 { keep.insert(s.id) }
            else if age < 60 * 86_400 {
                if days.insert(calendar.dateComponents([.year, .month, .day], from: s.date)).inserted { keep.insert(s.id) }
            } else if age < 400 * 86_400 {
                if weeks.insert(calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: s.date)).inserted { keep.insert(s.id) }
            }
        }
        return keep
    }
}

/// Snapshots on disk: one folder per device, one JSON file per snapshot, named by when it was taken.
public final class SnapshotStore {
    public let directory: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }()

    public init(directory: URL) { self.directory = directory }

    private func folder(_ deviceID: String) -> URL {
        directory.appendingPathComponent(deviceID.replacingOccurrences(of: "/", with: "_"), isDirectory: true)
    }

    public func url(deviceID: String, id: String) -> URL { folder(deviceID).appendingPathComponent(id + ".json") }

    private static func makeID(date: Date, reason: DeviceSnapshot.Reason) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return "\(f.string(from: date))-\(reason.rawValue)-" + String(UInt32.random(in: 0...0xFFFF), radix: 16)
    }

    /// Every snapshot of a device, newest first. A file that cannot be read is skipped.
    public func list(deviceID: String) -> [DeviceSnapshot] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(deviceID), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { url -> DeviceSnapshot? in
                guard var s = (try? Data(contentsOf: url)).flatMap({ try? decoder.decode(DeviceSnapshot.self, from: $0) }) else { return nil }
                s.id = url.deletingPathExtension().lastPathComponent
                return s
            }
            .sorted { $0.date > $1.date }
    }

    public func latest(deviceID: String) -> DeviceSnapshot? { list(deviceID: deviceID).first }

    /// Save a snapshot. With `skipIfUnchanged`, nothing is written when the newest snapshot already holds exactly this
    /// configuration. Returns where it was saved, or nil if it was skipped.
    @discardableResult
    public func record(_ snapshot: DeviceSnapshot, skipIfUnchanged: Bool = true) throws -> URL? {
        if skipIfUnchanged, let last = latest(deviceID: snapshot.deviceID), last.sameContent(as: snapshot) { return nil }
        var s = snapshot
        s.id = Self.makeID(date: s.date, reason: s.reason)
        try FileManager.default.createDirectory(at: folder(s.deviceID), withIntermediateDirectories: true)
        let target = url(deviceID: s.deviceID, id: s.id)
        try encoder.encode(s).write(to: target, options: .atomic)
        return target
    }

    public func delete(deviceID: String, id: String) { try? FileManager.default.removeItem(at: url(deviceID: deviceID, id: id)) }

    /// Remove the snapshots retention does not keep.
    @discardableResult
    public func prune(deviceID: String, now: Date = Date()) -> Int {
        let all = list(deviceID: deviceID)
        let keep = SnapshotRetention.ids(toKeepFrom: all, now: now)
        let drop = all.filter { !keep.contains($0.id) }
        drop.forEach { delete(deviceID: deviceID, id: $0.id) }
        return drop.count
    }

    /// Every device that has snapshots.
    public func devices() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { !$0.hasPrefix(".") }
    }
}
