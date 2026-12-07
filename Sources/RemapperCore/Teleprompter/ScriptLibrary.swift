import Foundation

// Teleprompter script library: one JSON file per script, source tracking and "recents" pruning, and the position
// carry used when a sourced script is re-read after its file changed. Pure logic (Foundation and FileManager only),
// tested against temporary folders. Script text is never logged here.
//
// Safety rules (they are what the tests pin down):
// - A file that cannot be parsed (corrupt, empty, half written, wrong shape) is skipped and never deleted or rewritten.
// - Writes are atomic: `Data.write(options: .atomic)` writes a temporary file and replaces the target.
// - An id becomes a file name only after `isValidID` accepts it (a canonical UUID string), so an id read from disk or
//   from a caller can never contain a path separator or `..` and cannot reach outside the library folder.

public enum ScriptLibraryError: Error, Equatable, Sendable {
    /// The id is not a canonical UUID string, so it cannot be used as a file name.
    case invalidID
}

/// One script in the library. `raw` is the text as imported or pasted; the cleaned blocks are rebuilt from it by the
/// cleaner, so only the raw text is stored. `position` is a fractional index into the script's spoken words.
public struct StoredScript: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var raw: String
    public var sourcePath: String?
    public var sourceModified: Date?
    public var useRaw: Bool
    public var position: Double
    public var pinned: Bool
    public var lastOpened: Date

    public init(id: String = UUID().uuidString, title: String, raw: String, sourcePath: String? = nil,
                sourceModified: Date? = nil, useRaw: Bool = false, position: Double = 0, pinned: Bool = false,
                lastOpened: Date = Date()) {
        self.id = id; self.title = title; self.raw = raw; self.sourcePath = sourcePath
        self.sourceModified = sourceModified; self.useRaw = useRaw; self.position = position
        self.pinned = pinned; self.lastOpened = lastOpened
    }

    // Tolerant decoding so a file written by a newer (or older) build still opens: unknown keys are ignored, a missing
    // key takes its default, and a wrongly typed optional value is treated as missing. Only the id is required (without
    // it the file cannot be told apart), and a title or raw text of the wrong type fails rather than silently becoming
    // empty text that a later save would write back over the real script.
    private enum CodingKeys: String, CodingKey {
        case id, title, raw, sourcePath, sourceModified, useRaw, position, pinned, lastOpened
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        raw = try c.decodeIfPresent(String.self, forKey: .raw) ?? ""
        sourcePath = (try? c.decodeIfPresent(String.self, forKey: .sourcePath)) ?? nil
        var protectedByDoubt = Self.isUnreadable(c, .sourcePath, as: String.self)
        sourceModified = Self.date(c, .sourceModified)
        useRaw = (try? c.decodeIfPresent(Bool.self, forKey: .useRaw)) ?? false
        let decodedPosition = (try? c.decodeIfPresent(Double.self, forKey: .position)) ?? 0
        position = decodedPosition.isFinite && decodedPosition > 0 ? decodedPosition : 0
        protectedByDoubt = protectedByDoubt || Self.isUnreadable(c, .pinned, as: Bool.self)
        // A `pinned` or `sourcePath` key that is present but unreadable (a type a newer build changed, say) means we
        // cannot tell whether the script is protected from pruning. Doubt resolves to pinned, so `pruneRecents` keeps it
        // and a later save writes `pinned: true` instead of silently dropping the protection. A missing or null key is
        // still unpinned and unsourced.
        pinned = ((try? c.decodeIfPresent(Bool.self, forKey: .pinned)) ?? false) || protectedByDoubt
        // No usable date means "just now", so a script is never pruned as ancient because a key was missing.
        lastOpened = Self.date(c, .lastOpened) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(raw, forKey: .raw)
        try c.encodeIfPresent(sourcePath, forKey: .sourcePath)
        try c.encodeIfPresent(sourceModified.map(Self.iso), forKey: .sourceModified)
        try c.encode(useRaw, forKey: .useRaw)
        try c.encode(position, forKey: .position)
        try c.encode(pinned, forKey: .pinned)
        try c.encode(Self.iso(lastOpened), forKey: .lastOpened)
    }

    private static func isUnreadable<T: Decodable>(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys, as type: T.Type) -> Bool {
        guard c.contains(key), (try? c.decodeNil(forKey: key)) == false else { return false }
        return (try? c.decode(type, forKey: key)) == nil
    }

    // Dates are ISO 8601 strings (fractional seconds on write, so a round trip is exact to the millisecond; either form
    // is accepted on read).
    private static func iso(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    private static func date(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Date? {
        guard let text = (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil else { return nil }
        if let d = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) { return d }
        return try? Date.ISO8601FormatStyle().parse(text)
    }
}

/// The folder of stored scripts: `<id>.json`, one file each.
public final class ScriptLibrary: Sendable {
    public let directory: URL

    /// Unpinned scripts with no source file that were last opened longer ago than this are pruned.
    public static let recentsLifetime: TimeInterval = 30 * 86_400

    public init(directory: URL) { self.directory = directory }

    /// True for a canonical UUID string (36 characters, hex and dashes) and nothing else.
    public static func isValidID(_ id: String) -> Bool {
        id.utf8.count == 36 && UUID(uuidString: id) != nil
    }

    /// All readable scripts, most recently opened first (ties broken by id so the order is stable). Files that cannot
    /// be read or parsed, or whose id does not match their file name, are skipped and left exactly as they are.
    public func list() -> [StoredScript] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        var scripts: [StoredScript] = []
        for url in urls where url.pathExtension == "json" {
            guard (try? url.resourceValues(forKeys: Set(keys)))?.isRegularFile == true else { continue }
            if let script = read(url) { scripts.append(script) }
        }
        return scripts.sorted { a, b in
            a.lastOpened != b.lastOpened ? a.lastOpened > b.lastOpened : a.id < b.id
        }
    }

    /// Writes the script atomically, creating the folder if needed. Throws `invalidID` for an id that is not a UUID.
    public func save(_ s: StoredScript) throws {
        guard Self.isValidID(s.id) else { throw ScriptLibraryError.invalidID }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(s).write(to: file(for: s.id), options: .atomic)
    }

    /// The stored script, or nil when the id is not valid, the file is missing or it cannot be parsed.
    public func load(id: String) -> StoredScript? {
        guard Self.isValidID(id) else { return nil }
        guard let script = read(file(for: id)), script.id.lowercased() == id.lowercased() else { return nil }
        return script
    }

    /// Removes the script's file. Safe for an unknown or invalid id.
    public func delete(id: String) {
        guard Self.isValidID(id) else { return }
        try? FileManager.default.removeItem(at: file(for: id))
    }

    /// Removes unpinned scripts that have no source file and were last opened more than 30 days before `now`.
    /// Only scripts that parse are considered, so an unreadable file is never deleted.
    public func pruneRecents(now: Date) {
        for script in list() where !script.pinned && script.sourcePath == nil
            && now.timeIntervalSince(script.lastOpened) > Self.recentsLifetime {
            delete(id: script.id)
        }
    }

    /// True when the script came from a file, that file still exists (`fileModified` is not nil) and its modification
    /// time differs from the stored one by more than the millisecond precision kept on disk, in either direction (a file
    /// restored from backup, `git checkout` or `cp -p` can have an older time). With no recorded modification time the
    /// file counts as changed.
    public static func needsReload(_ s: StoredScript, fileModified: Date?) -> Bool {
        guard s.sourcePath != nil, let fileModified else { return false }
        guard let sourceModified = s.sourceModified else { return true }
        // Stored dates keep milliseconds, a file's modification time keeps more, so a difference under a millisecond is
        // just the rounding on the way to disk and must not cause a reload every time the script is opened.
        return abs(fileModified.timeIntervalSince(sourceModified)) > 0.001
    }

    // MARK: Files

    private func file(for id: String) -> URL { directory.appendingPathComponent("\(id).json", isDirectory: false) }

    private func read(_ url: URL) -> StoredScript? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let script = try? JSONDecoder().decode(StoredScript.self, from: data),
              Self.isValidID(script.id),
              script.id.lowercased() == url.deletingPathExtension().lastPathComponent.lowercased() else { return nil }
        return script
    }
}

/// Where to put the reading position after a script is reloaded from its file and its words changed.
public enum PositionCarry {
    /// Words per matching run, and how far from the expected place (in words) a run is looked for.
    static let runLength = 5
    static let searchRadius = 2_500

    /// Finds the run of five words at `oldPosition` in `old` (or just before or after it, if that run was edited) in
    /// `new`, nearest to the same relative place, and puts the position at the same word and fraction there. Words are
    /// compared case, punctuation and number-format insensitively. With no match, or fewer than five words on either
    /// side, it returns the same fraction of the new script.
    ///
    /// Only a bounded neighbourhood of `new` is normalised and searched (5,000 words at most), and each candidate is
    /// rejected after one comparison unless its first word matches, so a 10,000 word script is fast.
    public static func position(afterReloading old: [String], new: [String], oldPosition: Double) -> Double {
        guard !old.isEmpty, !new.isEmpty, oldPosition.isFinite else { return 0 }
        let p = min(max(oldPosition, 0), Double(old.count))
        let fraction = p / Double(old.count) * Double(new.count)
        guard old.count >= runLength, new.count >= runLength else { return fraction }

        let lastNewStart = new.count - runLength
        let expected = min(max(Int(fraction), 0), lastNewStart)
        let lo = max(0, expected - searchRadius)
        let hi = min(lastNewStart, expected + searchRadius)
        let window = new[lo..<(hi + runLength)].map { ScriptAligner.normalise($0) }

        let lastOldStart = old.count - runLength
        let here = min(max(Int(p), 0), lastOldStart)
        for start in [here, here - runLength, here + runLength] where start >= 0 && start <= lastOldStart {
            let run = old[start..<(start + runLength)].map { ScriptAligner.normalise($0) }
            guard !run.contains("") else { continue }
            if let found = nearest(of: run, in: window, windowStart: lo, expected: expected, lo: lo, hi: hi) {
                let carried = Double(found) + (p - Double(start))
                return min(max(carried, 0), Double(new.count))
            }
        }
        return fraction
    }

    /// The start index in `new` of the run matching `run`, closest to `expected` (the later one on a tie).
    private static func nearest(of run: [String], in window: [String], windowStart: Int, expected: Int, lo: Int, hi: Int) -> Int? {
        func matches(_ j: Int) -> Bool {
            let k = j - windowStart
            for i in 0..<run.count where window[k + i] != run[i] { return false }
            return true
        }
        let reach = max(expected - lo, hi - expected)
        for d in 0...reach {
            if expected + d <= hi, matches(expected + d) { return expected + d }
            if d > 0, expected - d >= lo, matches(expected - d) { return expected - d }
        }
        return nil
    }
}
