import Foundation

// What the extra doctor checks and the log route need to know (docs/cli-api-v2.md section 9.1, "Diagnostics"). The app's host (`HostBridge`) conforms to this next to
// `AutomationHost`; a host that does not (or cannot tell) makes every one of these checks `skip`. Every method reads and never changes anything.

public struct TokenFileFacts: Equatable, Sendable {
    public var path: String?
    public var exists: Bool
    /// Only the owner can read it. Nil where the platform cannot say.
    public var ownerOnly: Bool?
    /// What the file holds is the token this Perch serves. Nil when the file could not be read.
    public var matchesRunning: Bool?
    public init(path: String? = nil, exists: Bool, ownerOnly: Bool? = nil, matchesRunning: Bool? = nil) { self.path = path; self.exists = exists; self.ownerOnly = ownerOnly; self.matchesRunning = matchesRunning }
}

/// A connected device the app could not open (a refused HID open found in the app's own log).
public struct DeviceAccessProblem: Equatable, Sendable {
    public var name: String
    /// The device id of docs/cli-api-v2.md section 5.1 (the same string `device list` and the device events carry), when the app can match the device.
    public var id: String?
    public var cause: String?
    public var hint: String?
    public init(name: String, id: String? = nil, cause: String? = nil, hint: String? = nil) { self.name = name; self.id = id; self.cause = cause; self.hint = hint }
}

public struct DisplayFact: Equatable, Sendable {
    public var index: Int
    public var name: String
    public var x: Int, y: Int, width: Int, height: Int
    public init(index: Int, name: String, x: Int, y: Int, width: Int, height: Int) { self.index = index; self.name = name; self.x = x; self.y = y; self.width = width; self.height = height }
}

public struct SyncReachabilityFact: Equatable, Sendable {
    /// `off`, `not-configured`, `reachable` or `unreachable`.
    public var state: String
    /// The server's host name only.
    public var host: String?
    public var reason: String?
    public init(state: String, host: String? = nil, reason: String? = nil) { self.state = state; self.host = host; self.reason = reason }
}

public struct BackupFolderFacts: Equatable, Sendable {
    public var automatic: Bool
    public var path: String
    public var exists: Bool
    public var writable: Bool
    public init(automatic: Bool, path: String, exists: Bool, writable: Bool) { self.automatic = automatic; self.path = path; self.exists = exists; self.writable = writable }
}

public struct DiskFacts: Equatable, Sendable {
    public var logPath: String?
    public var logBytes: Int?
    public var freeBytes: Int?
    public init(logPath: String? = nil, logBytes: Int? = nil, freeBytes: Int? = nil) { self.logPath = logPath; self.logBytes = logBytes; self.freeBytes = freeBytes }
}

public protocol DiagnosticsFacts: AnyObject {
    func tokenFileFacts() -> TokenFileFacts?
    /// Whether the input engine (the Mac's event tap, the Windows input hook) is running. Nil when it is paused or the host cannot tell.
    func inputEngineRunning() -> Bool?
    func deviceAccessProblems() -> [DeviceAccessProblem]?
    func displayFacts() -> [DisplayFact]?
    /// A bounded (3 s) connection to the sync server's host, with no credentials sent. Nil when the host cannot tell.
    func syncReachability() -> SyncReachabilityFact?
    func backupFolderFacts() -> BackupFolderFacts?
    func diskFacts() -> DiskFacts?
    func logPath() -> String?
    /// The last `max` lines of the app's own log, oldest first, unfiltered (the module filters). Nil when there is no log.
    func logLines(max: Int) -> [String]?
}
