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
    /// What Perch is doing now (on the main thread).
    var snapshot: (@MainActor () -> AutomationState)?
    /// The names of the workspaces (on the main thread), for the Shortcuts action that runs one.
    var workspaceNames: (@MainActor () -> [String])?

    private(set) var port: UInt16 = 0
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "perch.automation")

    private var dataDirectory: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TrackballRemapper") }
    private var discoveryURL: URL { dataDirectory.appendingPathComponent("automation.json") }
    private var tokenURL: URL { dataDirectory.appendingPathComponent("automation.token") }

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

    private struct Request { var method: String; var path: String; var headers: [String: String]; var body: Data }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.count > 65536 { self.reply(connection, 413, ["ok": false, "error": "Request too large."]); return }
            switch Self.parse(buffer) {
            case .complete(let request): self.route(request, on: connection)
            case .incomplete:
                if error != nil || isComplete { connection.cancel() } else { self.receive(connection, buffer: buffer) }
            case .invalid: self.reply(connection, 400, ["ok": false, "error": "Bad request."])
            }
        }
    }

    private enum Parsed { case complete(Request), incomplete, invalid }

    private static func parse(_ data: Data) -> Parsed {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > 16384 ? .invalid : .incomplete }
        guard let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ").map(String.init)
        guard first.count >= 2 else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines { if let colon = line.firstIndex(of: ":") { headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) } }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[end.upperBound...]
        if body.count < length { return .incomplete }
        return .complete(Request(method: first[0].uppercased(), path: first[1], headers: headers, body: Data(body.prefix(length))))
    }

    private func route(_ request: Request, on connection: NWConnection) {
        // Only this computer, and never a web page: a browser always sends an Origin, and its Host would not be ours.
        if request.headers["origin"] != nil { reply(connection, 403, ["ok": false, "error": "Refused."]); return }
        let host = request.headers["host"] ?? ""
        guard host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else { reply(connection, 403, ["ok": false, "error": "Refused."]); return }
        let path = request.path.split(separator: "?").first.map(String.init) ?? request.path
        if path == "/ping", request.method == "GET" {
            reply(connection, 200, ["app": "Perch", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "", "platform": "mac"])
            return
        }
        guard ["/v1/state", "/v1/commands", "/v1/command"].contains(path) else { reply(connection, 404, ["ok": false, "error": "Not found."]); return }
        guard Self.matches(request.headers["authorization"], token) else { reply(connection, 401, ["ok": false, "error": "Not authorised."]); return }
        switch (request.method, path) {
        case ("GET", "/v1/commands"):
            let list = Automation.commands.map { ["id": $0.id, "title": $0.title, "safety": $0.safety.rawValue, "args": $0.args, "summary": $0.summary] as [String: Any] }
            reply(connection, 200, list)
        case ("GET", "/v1/state"):
            DispatchQueue.main.async {
                let state = MainActor.assumeIsolated { self.snapshot?() }
                guard let state, let data = try? JSONEncoder().encode(state) else { self.reply(connection, 500, ["ok": false, "error": "No state."]); return }
                self.send(connection, 200, data)
            }
        case ("POST", "/v1/command"):
            guard let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any], let command = object["command"] as? String else {
                reply(connection, 400, ["ok": false, "error": "Send {\"command\": \"...\", \"args\": {...}}."]); return
            }
            var args: [String: JSONValue] = [:]
            for (k, v) in (object["args"] as? [String: Any]) ?? [:] {
                if let b = v as? Bool, CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID() { args[k] = .bool(b) }
                else if let n = v as? NSNumber { args[k] = .number(n.doubleValue) }
                else if let s = v as? String { args[k] = .string(s) }
            }
            let invocation = AutomationInvocation(command: command, args: args)
            if let problem = Automation.problem(with: invocation) { reply(connection, 400, ["ok": false, "error": problem]); return }
            DispatchQueue.main.async {
                let result = MainActor.assumeIsolated { self.execute?(invocation) }
                switch result {
                case .success(let r)?:
                    var body: [String: Any] = ["ok": true, "message": r.message]
                    if let v = r.value { body["value"] = Self.plain(v) }
                    if let state = MainActor.assumeIsolated({ self.snapshot?() }), let data = try? JSONEncoder().encode(state), let object = try? JSONSerialization.jsonObject(with: data) { body["state"] = object }
                    self.reply(connection, 200, body)
                case .failure(let e)?: self.reply(connection, 500, ["ok": false, "error": e.message])
                case nil: self.reply(connection, 500, ["ok": false, "error": "Perch is not ready."])
                }
            }
        default:
            reply(connection, 404, ["ok": false, "error": "Not found."])
        }
    }

    private static func plain(_ v: JSONValue) -> Any {
        switch v { case .string(let s): return s; case .number(let n): return n; case .bool(let b): return b; default: return NSNull() }
    }

    /// A constant-time check of "Bearer <token>".
    private static func matches(_ header: String?, _ token: String) -> Bool {
        guard let header, header.hasPrefix("Bearer ") else { return false }
        let a = Array(header.dropFirst(7).utf8), b = Array(token.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    private func reply(_ connection: NWConnection, _ status: Int, _ json: Any) {
        guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else { connection.cancel(); return }
        send(connection, status, data)
    }

    private func send(_ connection: NWConnection, _ status: Int, _ body: Data) {
        let names = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 413: "Payload Too Large", 500: "Internal Server Error"]
        let head = "HTTP/1.1 \(status) \(names[status] ?? "Status")\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// What a command did, in words, and the value it read (for `setting.get`).
struct AutomationReply {
    var message: String
    var value: JSONValue?
    init(_ message: String, value: JSONValue? = nil) { self.message = message; self.value = value }
}
