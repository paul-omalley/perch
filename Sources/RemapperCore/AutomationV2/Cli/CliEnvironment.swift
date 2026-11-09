import Foundation

/// One HTTP request the tool sends to Perch.
public struct CliCall: Equatable {
    public var method: String
    /// Path and query.
    public var path: String
    public var headers: [String: String]
    public var body: Data?
    /// Send the Authorization header (everything but /ping).
    public var authenticated: Bool
    public var timeout: TimeInterval
    public init(method: String, path: String, headers: [String: String] = [:], body: Data? = nil, authenticated: Bool = true, timeout: TimeInterval = 15) {
        self.method = method; self.path = path; self.headers = headers; self.body = body; self.authenticated = authenticated; self.timeout = timeout
    }
}

public struct CliReply: Equatable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data
    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) { self.status = status; self.headers = headers; self.body = body }
    public var json: JSONValue? { JSONValue.parse(body) }
}

public enum CliTransportError: Error, Equatable { case unreachable, timedOut }

/// The contents of automation.json.
public struct CliDiscovery: Equatable {
    public var port: Int
    public var token: String
    public var pid: Int
    public var path: String
    public init(port: Int, token: String, pid: Int, path: String) { self.port = port; self.token = token; self.pid = pid; self.path = path }
}

public enum CliDiscoveryResult: Equatable {
    case found(CliDiscovery)
    case missing(path: String)
    /// The file is there but its Perch is gone (a stale file).
    case stale(CliDiscovery)
    case unreadable(path: String)
}

/// Everything the runner needs from the outside world, so tests can script it.
public protocol CliEnvironment: AnyObject {
    var variables: [String: String] { get }
    var toolVersion: String { get }
    func discover(hostFile: String?) -> CliDiscoveryResult
    func launchPerch()
    func send(_ call: CliCall, to discovery: CliDiscovery) throws -> CliReply
    /// Read a Server-Sent Events response: call `onLine` with each line until it returns false, the server closes, or `until` passes.
    func stream(_ call: CliCall, to discovery: CliDiscovery, until: Date?, onLine: (String) -> Bool) throws
    func sleep(_ seconds: Double)
    func now() -> Date
    var stdinIsTTY: Bool { get }
    var stderrIsTTY: Bool { get }
    var stdoutIsTTY: Bool { get }
    func readLine() -> String?
    func readFile(_ path: String) -> Data?
    func readStdin() -> Data
    func writeFile(_ path: String, _ data: Data) -> Bool
    /// Remove a file (`doctor --fix`). True when it is gone afterwards.
    func removeFile(_ path: String) -> Bool
}

extension CliEnvironment {
    public func removeFile(_ path: String) -> Bool { false }
}
