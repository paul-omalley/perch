import AppKit
import Foundation
import RemapperCore
import Security

/// The Anthropic API key, kept in the login Keychain and nowhere else.
enum APIKeyStore {
    private static let service = "com.paulomalley.TrackballRemapper.anthropic"
    private static let account = "api-key"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        let key = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = Data(trimmed.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}

/// Asks Claude (with web search) which product a mouse is, and fetches the photos it points to. Nothing
/// it returns is trusted: the parser filters it, and the person approves what is kept.
enum MouseLookupClient {
    static let model = "claude-sonnet-5-5"

    /// How a lookup is made. Claude Code (already signed in on this Mac) is preferred; an API key is the fallback.
    enum Method: Equatable {
        case claudeCode(path: String)
        case apiKey
        case none
    }

    /// The best way available right now.
    static func availableMethod() -> Method {
        if let path = claudeCodePath() { return .claudeCode(path: path) }
        return APIKeyStore.read() != nil ? .apiKey : .none
    }

    private static let lookupQueue = DispatchQueue(label: "perch.lookup", qos: .userInitiated)

    /// Where the `claude` command is, if Claude Code is installed.
    static func claudeCodePath() -> String? {
        let home = NSHomeDirectory()
        let candidates = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.local/bin/claude",
                          "\(home)/.claude/local/claude", "\(home)/.npm-global/bin/claude"]
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return found }
        // A login shell knows where the person's own PATH points.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v claude"]
        let out = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let path = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return !path.isEmpty && FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    /// Asks the Claude Code the person is signed in to, with only web search and fetch allowed, from an
    /// empty folder, so nothing on this Mac is reachable and web pages cannot make it run anything.
    static func lookupWithClaudeCode(_ request: MouseLookupRequest, path: String) async throws -> MouseLookupResult {
        Log.info("online lookup via Claude Code for \(request.name) (\(String(format: "%04X:%04X", request.vendorID, request.productID)))")
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            lookupQueue.async {
                let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("perch-lookup-\(UUID().uuidString)")
                try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: workDir) }

                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = ["-p", request.prompt(),
                               "--tools", "WebSearch,WebFetch", "--allowedTools", "WebSearch,WebFetch",
                               "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence",
                               "--output-format", "json", "--model", model]
                p.currentDirectoryURL = workDir
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
                p.environment = env
                let out = Pipe(), err = Pipe()
                p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch {
                    continuation.resume(throwing: ClientError.cannotRun(error.localizedDescription)); return
                }
                // A hung run is cut off.
                let timeout = DispatchWorkItem { if p.isRunning { p.terminate() } }
                lookupQueue.asyncAfter(deadline: .now() + 150, execute: timeout)
                // Drain stderr on the side so a full pipe can't stall the run.
                var errData = Data()
                let errDone = DispatchSemaphore(value: 0)
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); errDone.signal() }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                timeout.cancel()
                errDone.wait()
                if p.terminationStatus != 0 && outData.isEmpty {
                    let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(throwing: ClientError.claudeCodeFailed(String(message.prefix(200)), p.terminationReason == .uncaughtSignal))
                } else {
                    continuation.resume(returning: outData)
                }
            }
        }
        return try MouseLookupParser.parse(response: data, maxButtons: request.buttonCount)
    }

    /// Looks the mouse up the best way available.
    static func lookup(_ request: MouseLookupRequest) async throws -> MouseLookupResult {
        switch availableMethod() {
        case .claudeCode(let path):
            do { return try await lookupWithClaudeCode(request, path: path) }
            catch let error as ClientError {
                // Claude Code failed to run or is not signed in: fall back to an API key if there is one.
                guard APIKeyStore.read() != nil else { throw error }
                Log.info("Claude Code lookup failed (\(error.localizedDescription)), trying the API key")
                return try await lookupWithAPIKey(request)
            }
        case .apiKey: return try await lookupWithAPIKey(request)
        case .none: throw ClientError.noKey
        }
    }
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    enum ClientError: LocalizedError {
        case noKey, http(Int), notAnImage, tooLarge, cannotRun(String), claudeCodeFailed(String, Bool)
        var errorDescription: String? {
            switch self {
            case .noKey: return "Claude Code isn't installed and no API key is saved."
            case .cannotRun(let why): return "Claude Code couldn't be started: \(why)"
            case .claudeCodeFailed(let message, let cutOff):
                if cutOff { return "The lookup took too long and was stopped. Try again." }
                return message.isEmpty ? "Claude Code didn't answer. Open Terminal, run `claude` once to check you're signed in."
                                       : "Claude Code said: \(message). If you're not signed in, run `claude` in Terminal first."
            case .http(let code): return "The lookup service answered with an error (\(code))."
            case .notAnImage: return "That link is not an image."
            case .tooLarge: return "That image is too large."
            }
        }
    }

    static func lookupWithAPIKey(_ request: MouseLookupRequest) async throws -> MouseLookupResult {
        guard let key = APIKeyStore.read() else { throw ClientError.noKey }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 2500,
            "tools": [["type": "web_search_20250305", "name": "web_search", "max_uses": 5]],
            "messages": [["role": "user", "content": request.prompt()]],
        ]
        var req = URLRequest(url: endpoint, timeoutInterval: 120)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        Log.info("online lookup for \(request.name) (\(String(format: "%04X:%04X", request.vendorID, request.productID)))")
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            // The body usually says why (a bad key, a rate limit): let the parser report it.
            _ = try MouseLookupParser.parse(response: data)
            throw ClientError.http(http.statusCode)
        }
        return try MouseLookupParser.parse(response: data, maxButtons: request.buttonCount)
    }

    /// A photo, held in memory only: https, an image type, a size cap, and it must actually decode.
    static func fetchImage(_ url: URL) async throws -> Data {
        guard url.scheme?.lowercased() == "https" else { throw ClientError.notAnImage }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("image/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw ClientError.http(http.statusCode) }
        guard (response.mimeType ?? "").hasPrefix("image/") else { throw ClientError.notAnImage }
        guard data.count <= 8_000_000 else { throw ClientError.tooLarge }
        guard NSBitmapImageRep(data: data) != nil else { throw ClientError.notAnImage }
        return data
    }
}
