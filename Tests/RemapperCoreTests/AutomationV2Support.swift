import Foundation
@testable import RemapperCore

// Test doubles for the API v2 core: a fake host, a reference test module (the routes the conformance cases exercise) and the matcher the
// conformance suite uses. See docs/conformance/README.md.

enum RepoRoot {
    static let url: URL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}

/// A mutable clock the tests drive.
final class ApiFakeClock: @unchecked Sendable {
    var current: Date
    let zone: TimeZone
    init(_ iso: String = "2026-10-27T09:00:00+11:00") {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        current = f.date(from: iso) ?? Date(timeIntervalSince1970: 1_793_000_000)
        let offset = iso.suffix(6)
        let sign = offset.first == "-" ? -1 : 1
        let parts = offset.dropFirst().split(separator: ":").compactMap { Int($0) }
        zone = TimeZone(secondsFromGMT: sign * ((parts.first ?? 0) * 3600 + (parts.last ?? 0) * 60)) ?? .gmt
    }
    var clock: AutomationClock { AutomationClock(now: { self.current }, timeZone: zone) }
    func advance(ms: Int) { current = current.addingTimeInterval(Double(ms) / 1000) }
}

final class FakeHost: AutomationHost {
    var platform = "mac"
    var appVersion = "2.8.8"
    var token = String(repeating: "a", count: 64)
    var port = 47615
    var switches = AutomationSwitches()
    let fakeClock: ApiFakeClock
    var clock: AutomationClock { fakeClock.clock }
    var permissionMap: [String: PermissionState] = ["accessibility": .granted, "inputMonitoring": .granted, "screenRecording": .denied]
    var state: AutomationState
    var ran: [AutomationInvocation] = []
    var runResults: [String: Result<AutomationReply, AutomationError>] = [:]
    var configProblemList: [String]? = []
    var schemaFiles: URL = RepoRoot.url.appendingPathComponent("docs/schemas")
    var extras: [String: JSONValue] = [:]
    var configPathValue: String? = "/test/config.json"
    /// The `diagnostics` member of an extras fixture: the facts the extra doctor checks read (see ExtrasTestSupport.swift).
    var diagnosticsFixture: JSONValue?

    init(clock: ApiFakeClock = ApiFakeClock()) {
        fakeClock = clock
        let off = AutomationState.Feature(on: false)
        state = AutomationState(version: "2.8.8", platform: "mac", paused: false,
                                features: .init(keepAwake: off, focusDim: off, hideDesktop: off, mirror: off, keystrokes: off, cursorRing: off),
                                settings: ["scroll.direction": "natural", "scroll.smooth": true])
    }

    func onMain<T>(_ work: @escaping () -> T) -> T? { work() }
    func permissions() -> [String: PermissionState] { permissionMap }
    func stateSnapshot() -> AutomationState? { state }
    func stateExtras() -> [String: JSONValue] { extras }
    func configProblems() -> [String]? { configProblemList }
    func configPath() -> String? { configPathValue }
    var displayCountValue: Int? = 2
    var deviceCountValue: Int? = 1
    func displayCount() -> Int? { displayCountValue }
    func connectedDeviceCount() -> Int? { deviceCountValue }
    func schema(named name: String) -> Data? { try? Data(contentsOf: schemaFiles.appendingPathComponent("\(name).schema.json")) }

    func run(_ invocation: AutomationInvocation, channel: AutomationChannel, source: String) -> Result<AutomationReply, AutomationError> {
        ran.append(invocation)
        if let r = runResults[invocation.command] { return r }
        let parts = invocation.command.split(separator: ".").map(String.init)
        if parts.count == 2, ["on", "off", "toggle"].contains(parts[1]) {
            return .success(AutomationReply("\(parts[0]) \(parts[1])"))
        }
        if invocation.command == "setting.get" { return .success(AutomationReply("\(invocation.string("key") ?? "") is natural", value: "natural")) }
        if invocation.command == "action.run", invocation.string("id") == "nope" { return .failure(AutomationError("Unknown action \"nope\".", kind: .notFound)) }
        return .success(AutomationReply("Ran \(invocation.command)"))
    }
}

/// Builds a router around a fake host with deterministic ids: requests are `r_` + 12 hex of a counter, jobs `j_` + a counter padded to 32.
struct TestRig {
    let host: FakeHost
    let services: AutomationServices
    let router: V2Router
    let v1: V1Handler
    let testModule: ConformanceTestModule
    var workspacesHost: FakeWorkspacesHost? = nil
    var devicesHost: FakeDevicesHost? = nil
    var extrasHost: FakeExtrasHost? = nil

    init(host: FakeHost = FakeHost(), withTestModule: Bool = true, refs: [String: [RefCandidate]] = [:], revisionStart: Int = 41, epoch: String = "c41e9a02", ringSize: Int = AutomationAPI.eventsRetained, windowsHost: WindowsAreaHost? = nil, macros: FakeMacrosHost? = nil, settings: JSONValue? = nil, workspaces: JSONValue? = nil, devices: FakeDevicesHost? = nil, extras: FakeExtrasHost? = nil) {
        self.host = host
        var requestCounter = 0, jobCounter = 0
        let revision = RevisionCounter(epoch: epoch, start: revisionStart)
        let bus = EventBus(clock: host.clock, epoch: epoch, ringSize: ringSize, revision: { revision.current })
        let jobs = JobRegistry(clock: host.clock, events: bus, idSource: { jobCounter += 1; return "j_" + String(format: "%032x", jobCounter) })
        let services = AutomationServices(host: host, events: bus, jobs: jobs, revision: revision, requestId: { requestCounter += 1; return "r_" + String(format: "%012x", requestCounter) })
        self.services = services
        testModule = ConformanceTestModule(services: services, refs: refs)
        let macros = macros ?? FakeMacrosHost(fixture: [:])        // the area is always built: with no fixture it simply has no macros
        macros.onChange = { revision.bump() }
        extras?.onChange = { revision.bump() }
        extras?.publish = { type, data in bus.publish(type, data) }
        extrasHost = extras
        var modules: [ModuleDescriptor] = [CoreModule.descriptor(), SettingsModule.descriptor(host: settings.map { FakeSettingsHost(fixture: $0) }), WorkspacesModule.descriptor(), MacrosModule.make(host: macros), devices.map { DevicesModule.make(host: $0) } ?? DevicesModule.descriptor(),
                                           WindowsModule.descriptor(host: windowsHost), DiagnosticsModule.descriptor(), ExtrasModule.descriptor(host: extras)]
        // The workspaces area: with a `workspaces` section in the fixture it is built over a fake host (docs/conformance/hosts/workspaces.json).
        if let fixture = workspaces, let at = modules.firstIndex(where: { $0.id == "workspaces" }) {
            let fake = FakeWorkspacesHost(fixture: fixture, permissions: host.permissionMap)
            fake.changed = { _ = revision.bump() }
            workspacesHost = fake
            modules[at] = WorkspacesModule.descriptor(host: fake)
        }
        devices?.onChange = { _ = revision.bump() }
        devicesHost = devices
        if withTestModule { modules.append(testModule.descriptor()) }
        router = V2Router(services: services, modules: modules)
        v1 = V1Handler(services: services)
    }

    func request(_ method: String, _ target: String, body: JSONValue? = nil, headers: [String: String] = [:], channel: AutomationChannel = .token, auth: Bool = true) -> V2Response {
        var h: [String: String] = ["host": "127.0.0.1:\(host.port)"]
        if auth && channel == .token { h["authorization"] = "Bearer \(host.token)" }
        if body != nil { h["content-type"] = "application/json; charset=utf-8" }
        for (k, v) in headers { h[k.lowercased()] = v }
        return router.handle(V2Request(method: method, target: target, headers: h, body: body?.serialized() ?? Data(), channel: channel))
    }
}

/// The reference routes the conformance cases use (docs/conformance/README.md). Both platforms implement the same ones in their test code.
final class ConformanceTestModule {
    let services: AutomationServices
    var refs: [String: [RefCandidate]]
    var handles: [String: JobHandle] = [:]
    var config = "initial"

    init(services: AutomationServices, refs: [String: [RefCandidate]]) { self.services = services; self.refs = refs }

    func descriptor() -> ModuleDescriptor {
        var routes: [Route] = []
        routes.append(Route("GET", "/v2/_test/ref/{kind}/{ref}") { [unowned self] ctx in
            let kind = ctx.params["kind"] ?? "", ref = ctx.params["ref"] ?? ""
            switch ctx.resolve(kind: kind, ref: ref, in: self.refs[kind] ?? []) {
            case .failure(let f): return .failure(f)
            case .success(let (c, m)): return .ok(["id": .string(c.id), "name": .string(c.name)], matched: m)
            }
        })
        routes.append(Route("GET", "/v2/_test/fail/{code}") { ctx in
            guard let code = ApiErrorCode(rawValue: ctx.params["code"] ?? "") else { return .failure(.notFound(kind: "error code", ref: ctx.params["code"] ?? "")) }
            return .failure(Failure(code, "Test failure.", hint: "This is a test."))
        })
        routes.append(Route("POST", "/v2/_test/safe") { _ in .ok(["ran": "safe"]) })
        routes.append(Route("POST", "/v2/_test/guarded", tier: .guarded) { _ in .ok(["ran": "guarded"]) })
        routes.append(Route("POST", "/v2/_test/destructive", tier: .destructive, dryRun: true,
                            confirmPlan: { _ in ConfirmationPlan(effects: ["Deletes the test thing."], plan: ["removes": ["things": 1]], undo: "Settings, Undo") }) { ctx in
            .ok(["ran": "destructive", "dryRun": .bool(ctx.dryRun)])
        })
        routes.append(Route("POST", "/v2/_test/import", tier: .guarded, dryRun: true, body: ["onConflict"], bodyRequired: true,
                            escalate: { ctx in ctx.body["onConflict"]?.asString == "replace" ? .destructive : .guarded },
                            confirmPlan: { _ in ConfirmationPlan(effects: ["Replaces 1 existing item."], plan: ["replace": 1], undo: nil) }) { ctx in
            .ok(["onConflict": ctx.body["onConflict"] ?? .null, "dryRun": .bool(ctx.dryRun)])
        })
        routes.append(Route("POST", "/v2/_test/strict", body: ["name"], bodyRequired: true) { ctx in .ok(["name": ctx.body["name"] ?? .null]) })
        routes.append(Route("POST", "/v2/_test/open", body: ["*"]) { ctx in .ok(["body": ctx.body]) })
        routes.append(Route("PUT", "/v2/_test/config", ifMatch: true, etag: true, body: ["value"], bodyRequired: true) { [unowned self] ctx in
            self.config = ctx.body["value"]?.asString ?? ""
            let rev = ctx.services.configChanged(keys: ["test.value"], source: "api")
            return .ok(["value": .string(self.config), "revision": .string(rev)])
        })
        routes.append(Route("GET", "/v2/_test/config", etag: true) { [unowned self] _ in .ok(["value": .string(self.config)]) })
        routes.append(Route("POST", "/v2/_test/publish", body: ["type", "data"], bodyRequired: true) { ctx in
            ctx.events.publish(ctx.body["type"]?.asString ?? "test.event", ctx.body["data"] ?? [:])
            return .ok(["published": true])
        })
        routes.append(Route("POST", "/v2/_test/jobs", async: true, body: ["kind", "singleton", "target"], bodyRequired: true) { [unowned self] ctx in
            let target = ctx.body["target"].flatMap { t in t["id"]?.asString.map { JobTarget(kind: t["kind"]?.asString ?? "test", id: $0, name: t["name"]?.asString) } }
            switch ctx.jobs.begin(kind: ctx.body["kind"]?.asString ?? "test.job", target: target, singleton: ctx.body["singleton"]?.asBool ?? false) {
            case .failure(let f): return .failure(f)
            case .success(let handle):
                self.handles[handle.id] = handle
                handle.onCancel { }
                return ctx.jobReply(handle)
            }
        })
        routes.append(Route("POST", "/v2/_test/jobs/{id}/drive", body: ["op", "step", "of", "label", "item", "outcome", "note", "result", "code", "message"], bodyRequired: true) { [unowned self] ctx in
            guard let h = self.handles[ctx.params["id"] ?? ""] else { return .failure(.notFound(kind: "job", ref: ctx.params["id"] ?? "")) }
            let b = ctx.body
            switch b["op"]?.asString ?? "" {
            case "start": h.start()
            case "progress": h.progress(step: b["step"]?.asInt ?? 0, of: b["of"]?.asInt ?? 0, label: b["label"]?.asString)
            case "item": h.item(["item": b["item"] ?? [:], "outcome": b["outcome"] ?? "moved", "note": b["note"] ?? .null])
            case "finish": h.finish(b["result"] ?? ["status": "ok"])
            case "fail": h.fail(Failure(ApiErrorCode(rawValue: b["code"]?.asString ?? "internal") ?? .internal, b["message"]?.asString ?? "It failed."))
            case "acknowledge-cancel": h.cancelled()
            case "check-cancel": return .ok(["cancelRequested": .bool(h.cancelRequested)])
            default: return .failure(.invalid("Unknown op.", reason: "op", member: "op"))
            }
            return .ok(ctx.jobs.job(h.id)!.json(ctx.clock))
        })
        return ModuleDescriptor(id: "test", routes: routes, jobKinds: ["test.job"], events: ["test.event"])
    }
}

// MARK: Matchers (docs/schemas/conformance-case.schema.json)

enum Matcher {
    /// Differences between `expected` and `actual`, empty when they match. Objects match as supersets unless they hold `"$exact": true`.
    static func diff(_ expected: JSONValue, _ actual: JSONValue?, _ path: String = "$") -> [String] {
        if case .string(let s) = expected, s.hasPrefix("$") { return scalar(s, actual, path) }
        switch expected {
        case .object(let e):
            guard let a = actual?.asObject else { return ["\(path): expected an object, got \(actual?.jsonText ?? "nothing")"] }
            var out: [String] = []
            let exact = e["$exact"]?.asBool == true
            for (k, v) in e where k != "$exact" {
                if case .string("$absent") = v { if a[k] != nil { out.append("\(path).\(k): expected to be absent") }; continue }
                if a[k] == nil, !isMatcher(v) || !allowsAbsent(v) { out.append("\(path).\(k): missing"); continue }
                out += diff(v, a[k], "\(path).\(k)")
            }
            if exact { for k in a.keys where e[k] == nil { out.append("\(path).\(k): unexpected") } }
            return out
        case .array(let e):
            guard let a = actual?.asArray else { return ["\(path): expected an array, got \(actual?.jsonText ?? "nothing")"] }
            if e.first == "$prefix" {          // an extension: the rest must match the leading items, whatever follows
                let want = Array(e.dropFirst())
                if a.count < want.count { return ["\(path): expected at least \(want.count) items, got \(a.count)"] }
                return zip(want, a).enumerated().flatMap { diff($1.0, $1.1, "\(path)[\($0)]") }
            }
            if e.count != a.count { return ["\(path): expected \(e.count) items, got \(a.count)"] }
            return zip(e, a).enumerated().flatMap { diff($1.0, $1.1, "\(path)[\($0)]") }
        default:
            return expected == actual ? [] : ["\(path): expected \(expected.jsonText), got \(actual?.jsonText ?? "nothing")"]
        }
    }

    static func isMatcher(_ v: JSONValue) -> Bool { if case .string(let s) = v { return s.hasPrefix("$") }; return false }
    static func allowsAbsent(_ v: JSONValue) -> Bool { false }

    static func scalar(_ m: String, _ actual: JSONValue?, _ path: String) -> [String] {
        func fail(_ what: String) -> [String] { ["\(path): expected \(what), got \(actual?.jsonText ?? "nothing")"] }
        switch m {
        case "$any": return actual == nil ? ["\(path): missing"] : []
        case "$absent": return actual == nil ? [] : fail("nothing")
        case "$string": return actual?.asString != nil ? [] : fail("a string")
        case "$number": return actual?.asDouble != nil ? [] : fail("a number")
        case "$bool": return actual?.asBool != nil ? [] : fail("a boolean")
        case "$uuid": return actual?.asString.flatMap { UUID(uuidString: $0) } != nil ? [] : fail("a uuid")
        case "$iso8601":
            guard let s = actual?.asString else { return fail("an ISO 8601 time") }
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
            return f.date(from: s) != nil ? [] : fail("an ISO 8601 time")
        case "$jobid": return actual?.asString?.range(of: "^j_[0-9a-f]{32}$", options: .regularExpression) != nil ? [] : fail("a job id")
        case "$requestid": return actual?.asString?.range(of: "^[A-Za-z0-9._-]{1,64}$", options: .regularExpression) != nil ? [] : fail("a request id")
        default:
            if m.hasPrefix("$regex:") { return actual?.asString?.range(of: String(m.dropFirst(7)), options: .regularExpression) != nil ? [] : fail("a match for \(m.dropFirst(7))") }
            if m.hasPrefix("$contains:") { return actual?.asString?.contains(String(m.dropFirst(10))) == true ? [] : fail("text containing \(m.dropFirst(10))") }
            return ["\(path): unknown matcher \(m)"]
        }
    }
}

// MARK: A scripted environment for the CLI

struct ScriptedReply { var status: Int; var body: JSONValue?; var headers: [String: String] = [:]; var error: CliTransportError? }

final class ScriptedCliEnvironment: CliEnvironment {
    struct Step { var method: String; var path: JSONValue; var reply: ScriptedReply?; var stream: [String]? }
    var variables: [String: String] = [:]
    var toolVersion = "2.8.8"
    var discovery: CliDiscoveryResult = .found(CliDiscovery(port: 47615, token: String(repeating: "a", count: 64), pid: 4242, path: "/home/test/automation.json"))
    var steps: [Step] = []
    var received: [CliCall] = []
    var problems: [String] = []
    var launched = false
    var sleeps: [Double] = []
    var answers: [String] = []
    var files: [String: Data] = [:]
    var stdinData = Data()
    var stdinIsTTY = false, stderrIsTTY = false, stdoutIsTTY = false
    let fake = ApiFakeClock()
    var written: [String: Data] = [:]

    func discover(hostFile: String?) -> CliDiscoveryResult { discovery }
    func launchPerch() { launched = true }
    func sleep(_ seconds: Double) { sleeps.append(seconds); fake.advance(ms: Int(seconds * 1000)) }
    func now() -> Date { fake.current }
    func readLine() -> String? { answers.isEmpty ? nil : answers.removeFirst() }
    func readFile(_ path: String) -> Data? { files[path] }
    func readStdin() -> Data { stdinData }
    func writeFile(_ path: String, _ data: Data) -> Bool { written[path] = data; return true }
    var removed: [String] = []
    func removeFile(_ path: String) -> Bool { removed.append(path); return true }

    private func next(_ call: CliCall) -> Step? {
        received.append(call)
        guard !steps.isEmpty else { problems.append("unexpected call \(call.method) \(call.path)"); return nil }
        let s = steps.removeFirst()
        if s.method != call.method { problems.append("expected \(s.method) but sent \(call.method) \(call.path)") }
        let diffs = Matcher.diff(s.path, .string(call.path), "path")
        if !diffs.isEmpty { problems.append("call \(call.method) \(call.path): \(diffs.joined(separator: "; "))") }
        return s
    }

    func send(_ call: CliCall, to discovery: CliDiscovery) throws -> CliReply {
        guard let step = next(call), let reply = step.reply else { throw CliTransportError.unreachable }
        if let e = reply.error { throw e }
        // A long-poll takes as long as it was told to wait.
        if let r = call.path.range(of: "/wait?timeout="), let n = Int(call.path[r.upperBound...].prefix { $0.isNumber }) { fake.advance(ms: n * 1000) }
        return CliReply(status: reply.status, headers: reply.headers, body: reply.body?.serialized() ?? Data())
    }

    func stream(_ call: CliCall, to discovery: CliDiscovery, until: Date?, onLine: (String) -> Bool) throws {
        guard let step = next(call) else { throw CliTransportError.unreachable }
        if let e = step.reply?.error { throw e }
        for line in step.stream ?? [] { if !onLine(line) { return } }
    }
}
