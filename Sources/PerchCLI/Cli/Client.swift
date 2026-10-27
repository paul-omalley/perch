import Foundation
import RemapperCore

/// The real connection: automation.json, URLSession, the terminal.
final class RealCliEnvironment: CliEnvironment {
    var variables: [String: String] { ProcessInfo.processInfo.environment }

    var toolVersion: String {
        // Contents/Resources/bin/perch inside Perch.app: the app's Info.plist is three levels up.
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let plist = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        if let data = try? Data(contentsOf: plist), let object = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let v = object["CFBundleShortVersionString"] as? String { return v }
        return "dev"
    }

    private func discoveryURL(_ hostFile: String?) -> URL {
        if let hostFile, !hostFile.isEmpty { return URL(fileURLWithPath: hostFile) }
        if let dir = variables["PERCH_AUTOMATION_DIR"], !dir.isEmpty { return URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("automation.json") }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TrackballRemapper/automation.json")
    }

    func discover(hostFile: String?) -> CliDiscoveryResult {
        let url = discoveryURL(hostFile)
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing(path: url.path) }
        guard let data = try? Data(contentsOf: url), let json = JSONValue.parse(data), let port = json["port"]?.asInt, let pid = json["pid"]?.asInt else { return .unreadable(path: url.path) }
        var token = json["token"]?.asString ?? ""
        if token.isEmpty, let t = try? String(contentsOf: url.deletingLastPathComponent().appendingPathComponent("automation.token"), encoding: .utf8) { token = t.trimmingCharacters(in: .whitespacesAndNewlines) }
        let d = CliDiscovery(port: port, token: token, pid: pid, path: url.path)
        // A file left by a Perch that is no longer running does not count.
        return kill(pid_t(pid), 0) == 0 || errno == EPERM ? .found(d) : .stale(d)
    }

    func launchPerch() {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-b", "com.paulomalley.TrackballRemapper"]
        try? p.run(); p.waitUntilExit()
    }

    private func request(_ call: CliCall, _ d: CliDiscovery) -> URLRequest {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(d.port)\(call.path)")!, timeoutInterval: call.timeout)
        r.httpMethod = call.method
        for (k, v) in call.headers { r.setValue(v, forHTTPHeaderField: k) }
        if call.authenticated, r.value(forHTTPHeaderField: "Authorization") == nil { r.setValue("Bearer \(d.token)", forHTTPHeaderField: "Authorization") }
        if !call.authenticated { r.setValue(nil, forHTTPHeaderField: "Authorization") }
        r.httpBody = call.body
        return r
    }

    func send(_ call: CliCall, to d: CliDiscovery) throws -> CliReply {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: CliReply?
        nonisolated(unsafe) var failure: Error?
        session.dataTask(with: request(call, d)) { data, response, error in
            if let http = response as? HTTPURLResponse {
                var headers: [String: String] = [:]
                for (k, v) in http.allHeaderFields { headers[String(describing: k)] = String(describing: v) }
                result = CliReply(status: http.statusCode, headers: headers, body: data ?? Data())
            } else { failure = error }
            sem.signal()
        }.resume()
        sem.wait()
        if let result { return result }
        if (failure as? URLError)?.code == .timedOut { throw CliTransportError.timedOut }
        throw CliTransportError.unreachable
    }

    func stream(_ call: CliCall, to d: CliDiscovery, until: Date?, onLine: (String) -> Bool) throws {
        try withoutActuallyEscaping(onLine) { escaping in
        let reader = StreamReader(onLine: escaping)
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: config, delegate: reader, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var r = request(call, d)
        r.timeoutInterval = 60
        let task = session.dataTask(with: r)
        reader.task = task
        task.resume()
        if let until {
            DispatchQueue.global().asyncAfter(deadline: .now() + max(0, until.timeIntervalSinceNow)) { reader.stop() }
        }
        reader.done.wait()
        session.invalidateAndCancel()
        reader.release()          // nothing may call the closure after this block
        if reader.connectFailed { throw CliTransportError.unreachable }
            }
    }

    func sleep(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
    func now() -> Date { Date() }
    var stdinIsTTY: Bool { isatty(0) == 1 }
    var stderrIsTTY: Bool { isatty(2) == 1 }
    var stdoutIsTTY: Bool { isatty(1) == 1 }
    func readLine() -> String? { Swift.readLine() }
    func readFile(_ path: String) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: path)) }
    func readStdin() -> Data { FileHandle.standardInput.readDataToEndOfFile() }
    func writeFile(_ path: String, _ data: Data) -> Bool { (try? data.write(to: URL(fileURLWithPath: path))) != nil }
    func removeFile(_ path: String) -> Bool { (try? FileManager.default.removeItem(atPath: path)) != nil || !FileManager.default.fileExists(atPath: path) }
}

/// Splits a streamed response into lines and hands them over until the caller says stop.
private final class StreamReader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var onLine: ((String) -> Bool)?
    let done = DispatchSemaphore(value: 0)
    var task: URLSessionDataTask?
    var buffer = Data()
    var stopped = false
    var connectFailed = false
    var gotResponse = false
    private let lock = NSLock()

    init(onLine: @escaping (String) -> Bool) { self.onLine = onLine }

    func release() { lock.lock(); onLine = nil; stopped = true; lock.unlock() }

    func stop() { lock.lock(); let s = stopped; stopped = true; lock.unlock(); if !s { task?.cancel() } }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        gotResponse = true
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            var line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
            buffer = Data(buffer[(nl + 1)...])
            if line.hasSuffix("\r") { line.removeLast() }
            lock.lock(); let handler = onLine; lock.unlock()
            if handler?(line) != true { stop(); return }
        }
        // An error envelope (not a stream) arrives as one JSON line with no newline: hand it over when the response ends.
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let handler = onLine; let wasStopped = stopped; lock.unlock()
        if !buffer.isEmpty, !wasStopped { _ = handler?(String(decoding: buffer, as: UTF8.self)); _ = handler?("") }
        if !gotResponse && !wasStopped { connectFailed = true }
        done.signal()
    }
}
