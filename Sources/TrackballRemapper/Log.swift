import Foundation

/// Tiny file logger. Writes ~/Library/Logs/TrackballRemapper/app.log and, when
/// launched from a terminal, echoes to stdout.
enum Log {
    static var echoToStdout = false
    /// Off for test runs that must not touch the real log (`--material-snapshot`): nothing is written to the file, and only the
    /// echo to the terminal, when on, still happens. Set once at launch, before anything logs.
    nonisolated(unsafe) static var writesToFile = true

    private static let queue = DispatchQueue(label: "au.trackballremapper.log")
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let directory: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/TrackballRemapper", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static let fileURL = directory.appendingPathComponent("app.log")

    /// The log never grows without limit: when Perch starts and the log is over 10 MB, it becomes app.log.1 (replacing the previous
    /// one) and a fresh one begins. Two days of normal use had reached 42 MB before this.
    static let maximumBytes = 10 * 1024 * 1024
    private static let rotated: Void = {
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
        guard size > maximumBytes else { return }
        let old = directory.appendingPathComponent("app.log.1")
        try? fm.removeItem(at: old)
        try? fm.moveItem(at: fileURL, to: old)
    }()

    static func info(_ message: @autoclosure () -> String) {
        let text = message()
        let line = "\(formatter.string(from: Date())) \(text)\n"
        if echoToStdout { FileHandle.standardOutput.write(Data(line.utf8)) }
        guard writesToFile else { return }
        queue.async {
            _ = rotated
            if !FileManager.default.fileExists(atPath: fileURL.path) {
                FileManager.default.createFile(atPath: fileURL.path, contents: nil)
            }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            }
        }
    }
}
