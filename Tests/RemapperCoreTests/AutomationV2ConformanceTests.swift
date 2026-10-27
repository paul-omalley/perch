import Foundation
@testable import RemapperCore
import Testing

// Runs every case in docs/conformance/ against the pure router (kind "router") and the CLI with a scripted transport (kind "cli").
// The same files are run by the Windows tests. Conventions are in docs/conformance/README.md.

struct ConformanceFile: Sendable, CustomTestStringConvertible {
    var path: String
    var json: JSONValue
    var testDescription: String { json["id"]?.asString ?? path }
}

enum Conformance {
    static let root = RepoRoot.url.appendingPathComponent("docs/conformance")

    static func files(under sub: String) -> [ConformanceFile] {
        let dir = root.appendingPathComponent(sub)
        guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var out: [ConformanceFile] = []
        for case let url as URL in walker where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url), let json = JSONValue.parse(data) { out.append(ConformanceFile(path: url.path.replacingOccurrences(of: root.path + "/", with: ""), json: json)) }
        }
        return out.sorted { $0.path < $1.path }
    }

    static func fixture(_ name: String, patch: JSONValue?) -> JSONValue {
        let data = (try? Data(contentsOf: root.appendingPathComponent("hosts/\(name).json"))) ?? Data("{}".utf8)
        let base = JSONValue.parse(data) ?? [:]
        return merge(base, patch)
    }

    /// JSON merge patch (RFC 7386).
    static func merge(_ target: JSONValue, _ patch: JSONValue?) -> JSONValue {
        guard let patch else { return target }
        guard let p = patch.asObject else { return patch }
        var t = target.asObject ?? [:]
        for (k, v) in p { if v.isNull { t[k] = nil } else { t[k] = merge(t[k] ?? [:], v) } }
        return .object(t)
    }

    // MARK: Router cases

    static func runRouter(_ file: ConformanceFile) -> [String] {
        let c = file.json
        if let platforms = c["platforms"]?.asArray?.compactMap(\.asString), !platforms.contains("mac") { return [] }
        let fx = fixture(c["host"]?.asString ?? "default", patch: c["hostPatch"])
        let host = FakeHost(clock: ApiFakeClock(fx["clock"]?.asString ?? "2026-10-27T09:00:00+11:00"))
        host.platform = fx["platform"]?.asString ?? "mac"
        host.appVersion = fx["version"]?.asString ?? "2.8.8"
        host.token = fx["token"]?.asString ?? host.token
        host.port = fx["port"]?.asInt ?? 47615
        if let s = fx["switches"] { host.switches = AutomationSwitches(enabled: s["enabled"]?.asBool ?? true, links: s["links"]?.asBool ?? true, linksAny: s["linksAny"]?.asBool ?? false) }
        if let p = fx["permissions"]?.asObject { host.permissionMap = p.compactMapValues { $0.asString.flatMap { PermissionState(rawValue: $0) } } }
        host.configProblemList = fx["configProblems"]?.asArray?.compactMap(\.asString)
        host.configPathValue = fx["configPath"]?.asString
        host.diagnosticsFixture = fx["diagnostics"]
        if let n = fx["displayCount"]?.asInt { host.displayCountValue = n }
        if let n = fx["deviceCount"]?.asInt { host.deviceCountValue = n }
        for (cmd, r) in fx["commandResults"]?.asObject ?? [:] {
            if let e = r["error"] {
                let kind = AutomationError.Kind(rawValue: e["kind"]?.asString ?? "failed") ?? .failed
                host.runResults[cmd] = .failure(AutomationError(e["message"]?.asString ?? "", kind: kind))
            }
        }
        var refs: [String: [RefCandidate]] = [:]
        for (kind, list) in fx["refs"]?.asObject ?? [:] { refs[kind] = (list.asArray ?? []).map { RefCandidate(id: $0["id"]?.asString ?? "", name: $0["name"]?.asString ?? "") } }
        let rig = TestRig(host: host, withTestModule: fx["testModule"]?.asBool ?? true, refs: refs, revisionStart: fx["revisionStart"]?.asInt ?? 41,
                          epoch: fx["revisionEpoch"]?.asString ?? "c41e9a02", ringSize: fx["eventsRetained"]?.asInt ?? 500,
                          windowsHost: fx["windows"].map { FakeWindowsHost(fixture: $0) }, macros: fx["macros"].map { FakeMacrosHost(fixture: $0) }, settings: fx["settings"], workspaces: fx["workspaces"], devices: fx["devices"].map { FakeDevicesHost(fixture: $0) }, extras: fx["extras"].map { FakeExtrasHost(fixture: $0) })
        if let limit = fx["bodyLimit"]?.asInt { rig.router.bodyLimit = limit }
        if let limit = fx["v1BodyLimit"]?.asInt { rig.v1.bodyLimit = limit }

        var failures: [String] = []
        for (i, step) in (c["steps"]?.asArray ?? []).enumerated() {
            let label = "\(file.json["id"]?.asString ?? file.path) step \(i + 1) (\(step["name"]?.asString ?? ""))"
            if let ms = step["advanceMs"]?.asInt { host.fakeClock.advance(ms: ms) }
            guard let r = step["request"] else { continue }
            let channelName = r["channel"]?.asString ?? "token"
            let channel: AutomationChannel = channelName == "link" ? .link : (channelName == "shortcut" ? .shortcut : .token)
            var headers: [String: String] = [:]
            if channel == .token { headers["host"] = "127.0.0.1:\(host.port)"; if channelName != "none" { headers["authorization"] = "Bearer \(host.token)" } }
            var body = Data()
            if let b = r["body"] {
                if let text = b.asString, r["method"]?.asString != nil, step["request"]?["bodyIsString"] == nil, !(text.hasPrefix("$")) { body = Data(text.utf8) } else { body = b.serialized() }
                headers["content-type"] = "application/json; charset=utf-8"
            }
            for (k, v) in r["headers"]?.asObject ?? [:] { if v.asString == "$absent" { headers[k.lowercased()] = nil } else { headers[k.lowercased()] = v.asString } }
            let path = r["path"]?.asString ?? "/"
            let request = V2Request(method: r["method"]?.asString ?? "GET", target: path, headers: headers, body: body, channel: channel)
            let before = rig.services.events.lastId
            let response: V2Response = (path == "/ping" || path.hasPrefix("/v1/")) ? rig.v1.handle(request) : rig.router.handle(request)
            let published = rig.services.events.allEvents.filter { $0.id > before }

            guard let expect = step["expect"] else { continue }
            if let status = expect["status"]?.asInt, status != response.status { failures.append("\(label): status \(response.status), expected \(status)") }
            for (k, v) in expect["headers"]?.asObject ?? [:] {
                let actual = response.headers.first { $0.key.lowercased() == k.lowercased() }?.value
                let d = Matcher.diff(v, actual.map { .string($0) }, "header \(k)")
                if !d.isEmpty { failures.append("\(label): " + d.joined(separator: "; ")) }
            }
            if let expected = expect["body"] {
                var actual: JSONValue? = response.json
                if let stream = response.stream {
                    let events = stream.drain().map(\.json)
                    stream.close()
                    actual = ["stream": .array(events)]
                }
                let d = Matcher.diff(expected, actual)
                if !d.isEmpty { failures.append("\(label): " + d.joined(separator: "; ") + "\n    got: \(String((response.json?.jsonText ?? String(decoding: response.body, as: UTF8.self)).prefix(700)))") }
            }
            if let wanted = expect["events"]?.asArray {
                var cursor = 0
                for w in wanted {
                    var matched = false
                    while cursor < published.count {
                        let e = published[cursor]; cursor += 1
                        if Matcher.diff(w, e.json).isEmpty { matched = true; break }
                    }
                    if !matched { failures.append("\(label): event \(w.jsonText) was not published (got \(published.map { "\($0.type)#\($0.id)" }))") }
                }
            }
        }
        return failures
    }

    // MARK: CLI cases

    static func runCli(_ file: ConformanceFile) -> [String] {
        let c = file.json
        if let platforms = c["platforms"]?.asArray?.compactMap(\.asString), !platforms.contains("mac") { return [] }
        let fx = fixture(c["host"]?.asString ?? "cli", patch: c["hostPatch"])
        var failures: [String] = []
        for (i, step) in (c["steps"]?.asArray ?? []).enumerated() {
            let label = "\(c["id"]?.asString ?? file.path) step \(i + 1) (\(step["name"]?.asString ?? ""))"
            let env = ScriptedCliEnvironment()
            env.toolVersion = fx["toolVersion"]?.asString ?? "2.8.8"
            env.variables = fx["env"]?.asObject?.compactMapValues { $0.asString } ?? [:]
            let d = fx["discovery"] ?? [:]
            let found = CliDiscovery(port: d["port"]?.asInt ?? 47615, token: d["token"]?.asString ?? "", pid: d["pid"]?.asInt ?? 1, path: d["path"]?.asString ?? "automation.json")
            switch d["state"]?.asString ?? "found" {
            case "missing": env.discovery = .missing(path: found.path)
            case "stale": env.discovery = .stale(found)
            case "unreadable": env.discovery = .unreadable(path: found.path)
            default: env.discovery = .found(found)
            }
            env.stdinIsTTY = fx["tty"]?["stdin"]?.asBool ?? false; env.stderrIsTTY = fx["tty"]?["stderr"]?.asBool ?? false; env.stdoutIsTTY = fx["tty"]?["stdout"]?.asBool ?? false
            if let stdin = step["stdin"]?.asString { env.stdinData = Data(stdin.utf8) }
            let expect = step["expect"] ?? [:]
            for call in expect["calls"]?.asArray ?? [] {
                var reply: ScriptedReply?
                if let r = call["reply"] {
                    if let e = r["error"]?.asString { reply = ScriptedReply(status: 0, body: nil, error: e == "timed-out" ? .timedOut : .unreachable) }
                    else { reply = ScriptedReply(status: r["status"]?.asInt ?? 200, body: r["body"]) }
                }
                env.steps.append(.init(method: call["method"]?.asString ?? "GET", path: call["path"] ?? "/", reply: reply, stream: call["stream"]?.asArray?.compactMap(\.asString)))
            }
            let runner = CliRunner(env: env)
            var out = "", err = ""
            runner.stdout = { out += $0 }; runner.stderr = { err += $0 }
            let code = runner.run(step["argv"]?.asArray?.compactMap(\.asString) ?? [])
            if let e = expect["exit"]?.asInt, Int32(e) != code { failures.append("\(label): exit \(code), expected \(e)\n    stdout: \(out)\n    stderr: \(err)") }
            for (name, text, expected) in [("stdout", out, expect["stdout"]), ("stderr", err, expect["stderr"])] {
                guard let expected else { continue }
                let d = Matcher.diff(expected, .string(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: found.path, with: "<automation.json>")), name)
                if !d.isEmpty { failures.append("\(label): " + d.joined(separator: "; ") + "\n    got: \(text.debugDescription)") }
            }
            failures += env.problems.map { "\(label): \($0)" }
            if !env.steps.isEmpty { failures.append("\(label): \(env.steps.count) expected call(s) were never made") }
            // The bodies the tool sent must match what the case says (a superset match).
            for (n, call) in (expect["calls"]?.asArray ?? []).enumerated() where n < env.received.count {
                if let wantBody = call["body"] {
                    let actual = env.received[n].body.flatMap { JSONValue.parse($0) }
                    let d = Matcher.diff(wantBody, actual, "call \(n + 1) body")
                    if !d.isEmpty { failures.append("\(label): " + d.joined(separator: "; ") + "\n    got: \(actual?.jsonText ?? "no body")") }
                } else if call["noBody"]?.asBool == true, env.received[n].body != nil { failures.append("\(label): call \(n + 1) should have no body") }
            }
        }
        return failures
    }
}

@Suite("Conformance cases")
struct ConformanceTests {
    static let routerCases = Conformance.files(under: "cases")
    static let cliCases = Conformance.files(under: "cli")

    @Test func thereAreCases() {
        #expect(Self.routerCases.count >= 20 && Self.cliCases.count >= 10)
        for f in Self.routerCases + Self.cliCases {
            #expect(f.json["id"]?.asString != nil && f.json["steps"]?.asArray?.isEmpty == false && ["router", "cli"].contains(f.json["kind"]?.asString ?? ""), "\(f.path) is malformed")
        }
        // Case ids are unique.
        let ids = (Self.routerCases + Self.cliCases).compactMap { $0.json["id"]?.asString }
        #expect(Set(ids).count == ids.count, Comment(rawValue: "duplicate ids: \(Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted())"))
    }

    @Test(arguments: ConformanceTests.routerCases) func routerCase(_ file: ConformanceFile) {
        let failures = Conformance.runRouter(file)
        #expect(failures.isEmpty, Comment(rawValue: failures.joined(separator: "\n")))
    }

    @Test(arguments: ConformanceTests.cliCases) func cliCase(_ file: ConformanceFile) {
        let failures = Conformance.runCli(file)
        #expect(failures.isEmpty, Comment(rawValue: failures.joined(separator: "\n")))
    }
}
