import Foundation
import Network
import RemapperCore

/// Perch's local control server (see docs/perch-automation.md): HTTP on 127.0.0.1 only, a token for every call but /ping, and the same
/// commands for the `perch` tool, the Stream Deck plugin and Shortcuts. It decides nothing itself: the executor does the work.
final class AutomationService {
    static let shared = AutomationService()

    // Per-computer switches (not synced).
    private static let enabledKey = "automationEnabled", linksKey = "automationLinks", linksAnyKey = "automationLinksAny"
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
    static var linksAllowed: Bool {
        get { UserDefaults.standard.object(forKey: linksKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: linksKey) }
    }
    static var linksMayRunAnything: Bool {
        get { UserDefaults.standard.object(forKey: linksAnyKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: linksAnyKey) }
    }

    /// Run one command (on the main thread) and say what happened.
    var execute: (@MainActor (AutomationInvocation) -> Result<AutomationReply, AutomationError>)?
    /// Run a command whose work is done in the background (opening a teleprompter script, reading a file) and say what happened when it is done.
    /// Both closures run on the main thread.
    var executeLater: (@MainActor (AutomationInvocation, @escaping (Result<AutomationReply, AutomationError>) -> Void) -> Void)?
    /// What Perch is doing now (on the main thread).
    var snapshot: (@MainActor () -> AutomationState)?
    /// The names of the workspaces (on the main thread), for the Shortcuts action that runs one.
    var workspaceNames: (@MainActor () -> [String])?

    private(set) var port: UInt16 = 0
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "perch.automation")

    /// `PERCH_AUTOMATION_DIR` moves the discovery file and the token (tests, a scratch app next to the real one); the `perch` tool reads the same variable.
    private var dataDirectory: URL {
        if let dir = ProcessInfo.processInfo.environment["PERCH_AUTOMATION_DIR"], !dir.isEmpty { return URL(fileURLWithPath: dir, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TrackballRemapper")
    }
    private var discoveryURL: URL { dataDirectory.appendingPathComponent("automation.json") }
    var tokenURL: URL { dataDirectory.appendingPathComponent("automation.token") }

    /// The secret every call needs. Made once and kept in a file only this user can read.
    private(set) lazy var token: String = {
        if let existing = try? String(contentsOf: tokenURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), existing.count == 64 { return existing }
        return makeToken()
    }()

    @discardableResult
    func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let value = bytes.map { String(format: "%02x", $0) }.joined()
        write(value, to: tokenURL)
        token = value
        if listener != nil { writeDiscovery() }
        return value
    }

    func start() {
        guard listener == nil, Self.enabled else { return }
        _ = token
        if (try? String(contentsOf: tokenURL, encoding: .utf8)) == nil { write(token, to: tokenURL) }
        for candidate in [UInt16(Automation.defaultPort), 0] {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: candidate == 0 ? .any : NWEndpoint.Port(rawValue: candidate)!)
            guard let l = try? NWListener(using: parameters) else { continue }
            let ready = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var good = false
            l.stateUpdateHandler = { state in
                switch state {
                case .ready: good = true; ready.signal()
                case .failed, .cancelled: ready.signal()
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
            l.start(queue: queue)
            _ = ready.wait(timeout: .now() + 2)
            if good, let p = l.port?.rawValue {
                listener = l; port = p
                noteStaleDiscovery()
                writeDiscovery()
                Log.info("automation server on 127.0.0.1:\(p)")
                return
            }
            l.cancel()
        }
        Log.info("automation server could not start")
    }

    func stop() {
        listener?.cancel(); listener = nil
        port = 0
        try? FileManager.default.removeItem(at: discoveryURL)
    }

    /// Apply the "Allow automation" switch.
    func applyEnabled() { Self.enabled ? start() : stop() }

    /// An automation.json left by a Perch that has quit (its process is gone) is replaced below; doctor reports that it was found.
    private func noteStaleDiscovery() {
        guard let data = try? Data(contentsOf: discoveryURL), let old = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let pid = old["pid"] as? Int,
              pid > 0, pid != Int(ProcessInfo.processInfo.processIdentifier) else { AutomationV2.staleDiscoveryFile = nil; return }
        let alive = kill(pid_t(pid), 0) == 0 || errno == EPERM
        AutomationV2.staleDiscoveryFile = alive ? nil : discoveryURL.path
    }

    private func writeDiscovery() {
        let info: [String: Any] = ["port": Int(port), "token": token, "pid": Int(ProcessInfo.processInfo.processIdentifier),
                                   "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "", "platform": "mac"]
        guard let data = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) else { return }
        write(String(decoding: data, as: UTF8.self), to: discoveryURL)
    }

    private func write(_ text: String, to url: URL) {
        try? FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: HTTP

    /// The transport (parsing, limits, timeouts, streaming) lives in `V2/AutomationHTTP.swift`; the routes are in RemapperCore.
    private func handle(_ connection: NWConnection) { AutomationHTTP.shared.accept(connection) }
}
