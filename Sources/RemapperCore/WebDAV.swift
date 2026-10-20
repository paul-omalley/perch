import Foundation

public struct HTTPResult: Sendable {
    public var status: Int
    public var headers: [String: String]      // names in lower case
    public var body: Data
    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) { self.status = status; self.headers = headers; self.body = body }
    public func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// Sends one HTTP request. A protocol so the sync logic can be tested against a stand-in server.
public protocol HTTPTransport: Sendable {
    func perform(_ request: URLRequest) async throws -> HTTPResult
}

/// The real thing: URLSession with nothing cached, and redirects reported rather than followed (a redirected PUT can quietly
/// become a GET, and a redirect from https to http would send the password in the clear).
public final class URLSessionTransport: NSObject, HTTPTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private var session: URLSession!

    public override init() {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }

    public func perform(_ request: URLRequest) async throws -> HTTPResult {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw WebDAVError.network("The server did not answer in HTTP.") }
        var headers: [String: String] = [:]
        for (k, v) in http.allHeaderFields { if let k = k as? String, let v = v as? String { headers[k.lowercased()] = v } }
        return HTTPResult(status: http.statusCode, headers: headers, body: data)
    }
}

public struct WebDAVConfig: Equatable, Sendable {
    public var folder: URL
    public var username: String
    public var password: String
    /// Extra headers some set-ups need (a proxy's access token, say), one per entry.
    public var headers: [String: String]
    public init(folder: URL, username: String, password: String, headers: [String: String] = [:]) {
        self.folder = folder; self.username = username; self.password = password; self.headers = headers
    }

    /// "Name: value" lines, one header per line.
    public static func parseHeaders(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces), value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { out[name] = value }
        }
        return out
    }
}

public enum WebDAVError: Error, LocalizedError, Equatable, Sendable {
    /// The file changed between reading and writing, so a write was refused or held back.
    public var isStale: Bool { if case .preconditionFailed = self { return true }; if case .staleWrite = self { return true }; return false }

    case insecure
    case badAddress
    case unauthorized
    case forbidden
    case notFound
    case parentMissing
    case preconditionFailed
    /// Perch read the file with one ETag and, just before writing, the server named another.
    case staleWrite(read: String?, now: String?)
    case redirected(String)
    case tooLarge
    case server(Int, String)
    case network(String)
    case newerFormat(Int)
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .insecure: return "Perch only syncs over https, so your password is never sent in the clear. Use an https:// address."
        case .badAddress: return "That does not look like a web address for a folder."
        case .unauthorized: return "The server did not accept the username and password."
        case .forbidden: return "The server accepted the login but will not let this account do that (no permission to write to the folder?)."
        case .notFound: return "The folder was not found on the server."
        case .parentMissing: return "The server says the folder does not exist yet."
        case .preconditionFailed: return "The synced copy changed while Perch was working."
        case .staleWrite(let read, let now): return "The synced copy changed while Perch was working (Perch read the file as \(read ?? "none"), then the server named it \(now ?? "none"))."
        case .redirected(let to): return "The server redirected to \(to). Use that address instead (a redirect from http to https is the usual cause)."
        case .tooLarge: return "The synced copy is too big for the server or for Perch's limit."
        case .server(let code, let snippet): return "The server answered \(code)\(snippet.isEmpty ? "" : ": \(snippet)")."
        case .network(let why): return "Could not reach the server: \(why)"
        case .newerFormat(let v): return "The synced copy was made by a newer Perch (format \(v)). Update Perch on this Mac first."
        case .unreadable(let why): return "The synced copy could not be read: \(why)"
        }
    }
}

/// A small WebDAV client: just what sync needs (read and write one file safely, make the folder, check the server).
public final class WebDAVClient: Sendable {
    public let config: WebDAVConfig
    private let transport: HTTPTransport
    public static let maximumBytes = 4 * 1024 * 1024

    /// https only (so the password never travels in the clear), except to this Mac itself, for testing.
    public init(config: WebDAVConfig, transport: HTTPTransport = URLSessionTransport()) throws {
        guard let scheme = config.folder.scheme?.lowercased(), let host = config.folder.host, !host.isEmpty else { throw WebDAVError.badAddress }
        let loopback = ["localhost", "127.0.0.1", "::1"].contains(host.lowercased())
        guard scheme == "https" || (scheme == "http" && loopback) else { throw scheme == "http" ? WebDAVError.insecure : WebDAVError.badAddress }
        self.config = config; self.transport = transport
    }

    // MARK: Requests

    private func url(_ name: String?) -> URL {
        guard let name else { return config.folder }
        return config.folder.appendingPathComponent(name)
    }

    private func request(_ method: String, _ name: String?, headers: [String: String] = [:], body: Data? = nil) -> URLRequest {
        var r = URLRequest(url: url(name))
        r.httpMethod = method
        // Extra headers first, so the login always wins over a stray Authorization header.
        for (k, v) in config.headers { r.setValue(v, forHTTPHeaderField: k) }
        let login = Data("\(config.username):\(config.password)".utf8).base64EncodedString()
        r.setValue("Basic \(login)", forHTTPHeaderField: "Authorization")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = body
        return r
    }

    private func send(_ r: URLRequest) async throws -> HTTPResult {
        do { return try await transport.perform(r) }
        catch let e as WebDAVError { throw e }
        catch { throw WebDAVError.network((error as NSError).localizedDescription) }
    }

    private func check(_ result: HTTPResult, accepting ok: Set<Int>) throws {
        if ok.contains(result.status) { return }
        switch result.status {
        case 401: throw WebDAVError.unauthorized
        case 403: throw WebDAVError.forbidden
        case 404: throw WebDAVError.notFound
        case 409: throw WebDAVError.parentMissing
        case 412: throw WebDAVError.preconditionFailed
        case 413: throw WebDAVError.tooLarge
        case 301, 302, 303, 307, 308: throw WebDAVError.redirected(result.header("location") ?? "another address")
        default: throw WebDAVError.server(result.status, String(decoding: result.body.prefix(160), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    // MARK: Operations

    public enum Fetched: Equatable, Sendable { case notModified, missing, found(Data, etag: String?) }

    /// Read a file. With `ifNoneMatch`, an unchanged file costs one tiny answer instead of a download.
    public func get(_ name: String, ifNoneMatch: String? = nil) async throws -> Fetched {
        var headers: [String: String] = [:]
        if let ifNoneMatch { headers["If-None-Match"] = ifNoneMatch }
        let r = try await send(request("GET", name, headers: headers))
        if r.status == 304 { return .notModified }
        if r.status == 404 { return .missing }
        try check(r, accepting: [200])
        guard r.body.count <= Self.maximumBytes else { throw WebDAVError.tooLarge }
        return .found(r.body, etag: r.header("etag"))
    }

    /// Write a file, but only if nobody changed it since it was read: `ifMatch` is the ETag that was read, or nil to create a file
    /// that must not exist yet. Returns the new ETag if the server says it.
    @discardableResult
    public func put(_ name: String, _ data: Data, ifMatch: String?, conditional: Bool = true) async throws -> String? {
        guard data.count <= Self.maximumBytes else { throw WebDAVError.tooLarge }
        var headers = ["Content-Type": "application/json"]
        if conditional { headers[ifMatch == nil ? "If-None-Match" : "If-Match"] = ifMatch ?? "*" }
        let r = try await send(request("PUT", name, headers: headers, body: data))
        try check(r, accepting: [200, 201, 204])
        return r.header("etag")
    }

    /// The file's current ETag, without downloading it. Nil if there is no file.
    public func etag(_ name: String) async throws -> String? {
        let body = Data(#"<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:getetag/></d:prop></d:propfind>"#.utf8)
        let r = try await send(request("PROPFIND", name, headers: ["Depth": "0", "Content-Type": "application/xml"], body: body))
        if r.status == 404 { return nil }
        try check(r, accepting: [200, 207])
        let text = String(decoding: r.body, as: UTF8.self)
        guard let match = try? NSRegularExpression(pattern: #"<[^>]*getetag[^>]*>\s*([^<]*?)\s*<"#, options: [.caseInsensitive]).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        let value = String(text[range]).replacingOccurrences(of: "&quot;", with: "\"")
        return value.isEmpty ? nil : value
    }

    /// Do two ETags name the same version? A server can write one version two ways (a weak `W/"abc"` on a download and `"abc"` in a listing, with or
    /// without quotes, or with quotes escaped in XML), and that must not look like a change.
    public static func sameETag(_ a: String?, _ b: String?) -> Bool {
        func plain(_ s: String?) -> String? {
            guard var t = s?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "&quot;", with: "\""), !t.isEmpty else { return nil }
            if t.hasPrefix("W/") { t.removeFirst(2) }
            return t.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return plain(a) == plain(b)
    }

    public func delete(_ name: String) async throws {
        let r = try await send(request("DELETE", name))
        if r.status == 404 { return }
        try check(r, accepting: [200, 202, 204])
    }

    /// Whether the folder exists (a PROPFIND answers 207 for a folder that does).
    public func folderExists() async throws -> Bool {
        let r = try await send(request("PROPFIND", nil, headers: ["Depth": "0", "Content-Type": "application/xml"]))
        if r.status == 404 { return false }
        try check(r, accepting: [200, 207])
        return true
    }

    public func makeFolder() async throws {
        let r = try await send(request("MKCOL", nil))
        try check(r, accepting: [200, 201, 405])         // 405: it already exists
    }

    // MARK: Checking the server

    public struct Step: Equatable, Sendable {
        public let title: String; public let ok: Bool; public let detail: String
        public init(title: String, ok: Bool, detail: String) { self.title = title; self.ok = ok; self.detail = detail }
    }
    public struct TestReport: Equatable, Sendable {
        public var steps: [Step]
        public var ok: Bool
        /// The server refuses a write when the file changed (If-Match). Without it, sync falls back to checking just before writing.
        public var supportsConditionalWrites: Bool
        public var folderWasMissing: Bool
        public var summary: String
        /// Plain text for support: what was asked and what came back. The password is never in it.
        public var diagnostics: String

        public init(steps: [Step], ok: Bool, supportsConditionalWrites: Bool, folderWasMissing: Bool, summary: String, diagnostics: String) {
            self.steps = steps; self.ok = ok; self.supportsConditionalWrites = supportsConditionalWrites
            self.folderWasMissing = folderWasMissing; self.summary = summary; self.diagnostics = diagnostics
        }
    }

    /// Prove the address, the login, reading and writing, and whether the server honours conditional writes. Leaves nothing behind.
    public func test(createFolder: Bool) async -> TestReport {
        var steps: [Step] = [], log: [String] = []
        var conditional = false, missing = false
        func note(_ title: String, _ ok: Bool, _ detail: String) { steps.append(Step(title: title, ok: ok, detail: detail)); log.append("\(ok ? "ok  " : "FAIL") \(title): \(detail)") }
        func fail(_ error: Error, _ title: String) -> TestReport {
            note(title, false, error.localizedDescription)
            return TestReport(steps: steps, ok: false, supportsConditionalWrites: false, folderWasMissing: missing,
                              summary: error.localizedDescription, diagnostics: "Folder: \(config.folder.absoluteString)\nUser: \(config.username)\n" + log.joined(separator: "\n"))
        }
        do {
            if try await folderExists() { note("Reach the folder", true, "found it") }
            else {
                missing = true
                guard createFolder else { return fail(WebDAVError.notFound, "Reach the folder") }
                try await makeFolder(); note("Reach the folder", true, "it did not exist, so Perch made it")
            }
        } catch { return fail(error, "Reach the folder") }
        let probe = ".perch-probe-\(UUID().uuidString.prefix(8)).json"
        let payload = Data(#"{"probe":true}"#.utf8)
        do {
            let first = try await put(probe, payload, ifMatch: nil)
            note("Write a file", true, "created a small test file")
            // A second "create only if it does not exist" must be refused by a server that understands preconditions.
            do { try await put(probe, payload, ifMatch: nil); conditional = false; note("Safe overwrite check", false, "the server overwrote a file it should have protected, so Perch will check before every write instead") }
            catch WebDAVError.preconditionFailed { conditional = true; note("Safe overwrite check", true, "the server refuses a write when the file has changed") }
            _ = first
            switch try await get(probe) {
            case .found(let data, _): note("Read it back", data == payload, data == payload ? "same bytes" : "different bytes came back")
            default: note("Read it back", false, "the file was not there")
            }
            try await delete(probe); note("Clean up", true, "removed the test file")
        } catch {
            try? await delete(probe)
            return fail(error, "Write a file")
        }
        let ok = steps.allSatisfy { $0.ok || $0.title == "Safe overwrite check" }
        return TestReport(steps: steps, ok: ok, supportsConditionalWrites: conditional, folderWasMissing: missing,
                          summary: ok ? (conditional ? "Connected. Reading and writing work, and the server protects against overwrites." : "Connected. Reading and writing work, but the server does not protect against overwrites, so Perch will double-check before each write.") : "Something failed.",
                          diagnostics: "Folder: \(config.folder.absoluteString)\nUser: \(config.username)\n" + log.joined(separator: "\n"))
    }
}
