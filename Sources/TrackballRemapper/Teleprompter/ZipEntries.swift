import Foundation
import RemapperCore

/// Reads parts out of a zip (a .docx or .pptx) with `/usr/bin/unzip`, which Perch runs with an argument array (never a shell) and never
/// lets read without a limit: every output is read in chunks and the process is killed when it passes its cap or its time. The archive
/// is reached through a symbolic link with a fixed name in a private folder, so a file name with wildcard characters or a leading dash
/// cannot change what `unzip` does. Entry names are checked (`ZipPathGuard`) both when listing and when asked for, and XML parts that
/// declare a document type or an entity are refused before any parser sees them (`XMLGuard`).
///
/// Starting `unzip` costs tens of milliseconds, and a deck has hundreds of parts, so `read` makes one listing (`unzip -Z`, which gives each
/// entry's size) and then one `unzip -p` for all the parts wanted: `unzip -p` writes them back to back in archive order, and the listed
/// sizes split the stream. A part that is longer than its listed size makes the stream longer than expected, which is refused, so a
/// header that lies about a size cannot get past the cap.
///
/// Blocking: call off the main thread for big files.
enum ZipEntries {
    /// The most one part may unpack to.
    static let maximumPartBytes = 50 * 1024 * 1024
    /// The most one `read` call may unpack to in all.
    static let maximumTotalBytes = 200 * 1024 * 1024
    /// The most entries an archive may hold (a real deck has a few thousand parts at most).
    static let maximumEntries = 20_000
    /// The longest one `unzip` run may take.
    static let timeout: TimeInterval = 20
    /// Names given to one `unzip -p` run at a time, to stay well inside the argument size limit.
    private static let namesPerRun = 200

    private static let unzip = URL(fileURLWithPath: "/usr/bin/unzip")

    struct Entry: Equatable {
        var name: String
        var size: Int
        var encrypted: Bool
    }

    /// The names of the entries whose path starts with `prefix`, in archive order. Unsafe names are left out.
    static func list(_ zip: URL, prefix: String) throws -> [String] {
        try withLink(to: zip) { link in
            try entries(link).map(\.name).filter { ZipPathGuard.isSafe($0) && $0.hasPrefix(prefix) }
        }
    }

    /// The contents of the named entries. An entry the archive does not have is absent from the result. A name that is not safe, an
    /// archive `unzip` cannot read, an encrypted part, an XML part with a document type or entity, a part over `maximumPartBytes` or
    /// a read over `maximumTotalBytes` all throw.
    static func read(_ zip: URL, paths: [String]) throws -> [String: Data] {
        for path in paths where !ZipPathGuard.isSafe(path) { throw ImportError.protectedOrDamaged }
        var wanted: [String] = []
        for path in paths where !wanted.contains(path) { wanted.append(path) }
        return try withLink(to: zip) { link in
            let all = try entries(link)
            let wantedSet = Set(wanted)
            // Every archive entry that one of the names matches, in archive order (a name can appear twice in a zip).
            let matches = all.filter { wantedSet.contains($0.name) }
            if matches.contains(where: \.encrypted) { throw ImportError.protectedOrDamaged }
            if matches.contains(where: { $0.size > maximumPartBytes }) { throw ImportError.tooLarge }
            if matches.reduce(0, { $0 + $1.size }) > maximumTotalBytes { throw ImportError.tooLarge }

            // The names in archive order, each once, in runs of at most `namesPerRun`.
            var names: [String] = []
            for entry in matches where !names.contains(entry.name) { names.append(entry.name) }

            var result: [String: Data] = [:]
            for start in stride(from: 0, to: names.count, by: namesPerRun) {
                let chunk = Set(names[start..<min(start + namesPerRun, names.count)])
                let batch = matches.filter { chunk.contains($0.name) }
                let expected = batch.reduce(0) { $0 + $1.size }
                let arguments = ["-p", link.path] + chunk.sorted().map(ZipPathGuard.escapedForUnzip)
                let output = try run(arguments, cap: expected, timeout: timeout)
                guard output.status == 0 || output.status == 1, output.data.count == expected else { throw ImportError.protectedOrDamaged }
                var offset = output.data.startIndex
                for entry in batch {
                    let part = output.data[offset..<(offset + entry.size)]
                    offset += entry.size
                    guard result[entry.name] == nil else { continue }       // the first of two same-named entries wins
                    if entry.name.hasSuffix(".xml") || entry.name.hasSuffix(".rels"), !XMLGuard.isSafe(part) {
                        throw ImportError.protectedOrDamaged
                    }
                    result[entry.name] = Data(part)
                }
            }
            return result
        }
    }

    // MARK: The listing

    /// Entries of the archive from `unzip -Z`. The entry count the archive reports must equal the lines read, so an entry name with a
    /// newline in it cannot add a line that looks like another entry.
    private static func entries(_ link: URL) throws -> [Entry] {
        let result = try run(["-Z", link.path], cap: 8 * 1024 * 1024, timeout: timeout)
        guard result.status == 0 || result.status == 1 else { throw ImportError.protectedOrDamaged }
        return try parseListing(String(decoding: result.data, as: UTF8.self))
    }

    static func parseListing(_ text: String) throws -> [Entry] {
        var declared: Int?
        var entries: [Entry] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if declared == nil, let range = line.range(of: "number of entries: ") {
                declared = Int(line[range.upperBound...].trimmingCharacters(in: .whitespaces))
                continue
            }
            // permissions, version, creator, size, flags, method, date, time, then the name (which can hold spaces)
            let fields = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
            guard fields.count == 9, let size = Int(fields[3]), isPermissions(fields[0]), fields[4].count == 2 else { continue }
            let flag = fields[4].first!
            entries.append(Entry(name: String(fields[8]), size: size, encrypted: flag.isUppercase))
        }
        guard let declared else { throw ImportError.protectedOrDamaged }
        if declared > maximumEntries { throw ImportError.tooLarge }
        guard declared == entries.count else { throw ImportError.protectedOrDamaged }
        return entries
    }

    private static func isPermissions(_ field: Substring) -> Bool {
        guard (7...10).contains(field.count) else { return false }
        return field.allSatisfy { "-?drwxsStTlaAcbp".contains($0) }
    }

    // MARK: Running unzip

    private final class Flags: @unchecked Sendable {
        private let lock = NSLock()
        private var timedOutValue = false
        var timedOut: Bool { lock.lock(); defer { lock.unlock() }; return timedOutValue }
        func markTimedOut() { lock.lock(); timedOutValue = true; lock.unlock() }
    }

    /// Runs `unzip` and returns what it wrote, reading no more than `cap` bytes (one extra byte is read to notice an overrun, and then
    /// the process is killed and `tooLarge` is thrown).
    private static func run(_ arguments: [String], cap: Int, timeout: TimeInterval) throws -> (data: Data, status: Int32) {
        let process = Process()
        process.executableURL = unzip
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        // `waitUntilExit` polls on a run loop and adds tens of milliseconds to every run; a semaphore returns as the process ends.
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { throw ImportError.protectedOrDamaged }

        let flags = Flags()
        // `terminate()` (not `kill` on a saved process id) cannot hit a different process that reused the id.
        let watchdog = DispatchWorkItem {
            flags.markTimedOut()
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout, execute: watchdog)

        var data = Data()
        var exceeded = false
        let reader = pipe.fileHandleForReading
        while true {
            let chunk = (try? reader.read(upToCount: 64 * 1024)) ?? nil
            guard let chunk, !chunk.isEmpty else { break }
            data.append(chunk)
            if data.count > cap {
                exceeded = true
                if process.isRunning { process.terminate() }
                break
            }
        }
        if finished.wait(timeout: .now() + 5) == .timedOut {
            if process.isRunning { process.terminate() }
            _ = finished.wait(timeout: .now() + 5)
        }
        watchdog.cancel()
        try? reader.close()
        if exceeded { throw ImportError.tooLarge }
        if flags.timedOut { throw ImportError.protectedOrDamaged }
        return (data, process.terminationStatus)
    }

    /// Runs `body` with a symbolic link named `archive.zip` to `zip` in a new private folder, removed afterwards.
    private static func withLink<T>(to zip: URL, _ body: (URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("perch-zip-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { throw ImportError.protectedOrDamaged }
        defer { try? FileManager.default.removeItem(at: folder) }
        let link = folder.appendingPathComponent("archive.zip")
        do {
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: zip.resolvingSymlinksInPath())
        } catch { throw ImportError.protectedOrDamaged }
        return try body(link)
    }
}
