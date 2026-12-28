import Foundation
@testable import RemapperCore
import Testing

func failCode<T>(_ r: Result<T, Failure>) -> ApiErrorCode? { if case .failure(let f) = r { return f.code }; return nil }

@Suite("API v2 core: errors, tiers, lookup, revision")
struct AutomationV2PrimitivesTests {
    @Test func errorCodesMapToTheContractTable() {
        let table: [(ApiErrorCode, Int, Int32)] = [
            (.invalidArgument, 400, 2), (.validationFailed, 422, 5), (.unauthorized, 401, 4), (.permissionDenied, 403, 6), (.tierDenied, 403, 6),
            (.needsConfirmation, 428, 13), (.notFound, 404, 8), (.ambiguous, 409, 12), (.conflict, 412, 10), (.busy, 409, 10),
            (.unsupportedOnPlatform, 501, 7), (.timeout, 504, 9), (.cancelled, 200, 11), (.notRunning, 503, 3), (.internal, 500, 1),
        ]
        #expect(table.count == ApiErrorCode.allCases.count)
        for (code, http, exit) in table { #expect(code.httpStatus == http && code.exitCode == exit, "\(code.rawValue)") }
        // 3 and 4 keep today's meaning.
        #expect(ApiErrorCode.notRunning.exitCode == 3 && ApiErrorCode.unauthorized.exitCode == 4)
    }

    @Test func tierPolicyMatrix() {
        let off = AutomationSwitches(enabled: true, links: true, linksAny: false)
        let any = AutomationSwitches(enabled: true, links: true, linksAny: true)
        func d(_ t: Tier, _ c: AutomationChannel, _ s: AutomationSwitches, confirm: Bool = false, dry: Bool = false) -> TierDecision { TierPolicy.decide(tier: t, channel: c, switches: s, confirm: confirm, dryRun: dry) }
        #expect(d(.safe, .token, off) == .allowed && d(.guarded, .token, off) == .allowed)
        #expect(d(.destructive, .token, off) == .needsConfirmation)
        #expect(d(.destructive, .token, off, confirm: true) == .allowed)
        #expect(d(.destructive, .token, off, dry: true) == .allowed)
        #expect(d(.safe, .link, off) == .allowed)
        if case .denied(let f) = d(.guarded, .link, off) { #expect(f.code == .tierDenied) } else { Issue.record("a link ran a guarded command") }
        #expect(d(.guarded, .link, any) == .allowed)
        for c in [AutomationChannel.link, .shortcut] { if case .denied(let f) = d(.destructive, c, any, confirm: true) { #expect(f.code == .tierDenied) } else { Issue.record("destructive allowed from \(c)") } }
        #expect(d(.guarded, .shortcut, off) == .needsConfirmation && d(.guarded, .shortcut, off, confirm: true) == .allowed && d(.guarded, .shortcut, any) == .allowed)
        if case .denied(let f) = d(.safe, .link, AutomationSwitches(enabled: true, links: false)) { #expect(f.code == .permissionDenied) } else { Issue.record("links off") }
        if case .denied(let f) = d(.safe, .shortcut, AutomationSwitches(enabled: false)) { #expect(f.code == .permissionDenied) } else { Issue.record("automation off") }
    }

    @Test func legacyHelpersFollowThePolicy() {
        let action = AutomationInvocation(command: "action.run", args: ["id": "snapLeft"])
        #expect(!Automation.linkMayRun(action, allowAny: false) && Automation.linkMayRun(action, allowAny: true))
        #expect(Automation.shortcutDecision(for: action, automationEnabled: true, linksMayRunAnything: false) == .needsConfirmation)
        #expect(Automation.shortcutDecision(for: action, automationEnabled: true, linksMayRunAnything: false, confirmed: true) == .allowed)
        #expect(Automation.shortcutDecision(for: AutomationInvocation(command: "mirror.on"), automationEnabled: true, linksMayRunAnything: false) == .allowed)
        if case .refused = Automation.shortcutDecision(for: action, automationEnabled: false, linksMayRunAnything: true) {} else { Issue.record("automation off should refuse") }
        #expect(Tier.safe < .guarded && .guarded < .destructive)
    }

    @Test func lookupFollowsTheOneRule() throws {
        let list = [RefCandidate(id: "A1", name: "Morning setup"), RefCandidate(id: "B2", name: "Mornings, quiet"), RefCandidate(id: "C3", name: "Evening"),
                    RefCandidate(id: "D4", name: "Twin"), RefCandidate(id: "E5", name: "twin"), RefCandidate(id: "F6", name: "Café")]
        func r(_ s: String, _ o: RefOptions = RefOptions()) -> Result<(RefCandidate, RefMatch), Failure> { Ref.resolve(kind: "workspace", ref: s, in: list, options: o) }
        #expect(try r("a1").get().1 == .id)
        #expect(try r("evening").get().1 == .name)
        #expect(try r("  EVENING ").get().0.id == "C3")
        #expect(try r("Even").get().1 == .prefix)
        #expect(failCode(r("Mor")) == .ambiguous)
        #expect(failCode(r("twin")) == .ambiguous)
        #expect(try r("E5").get().0.name == "twin")
        #expect(failCode(r("zzz")) == .notFound)
        #expect(failCode(r("vening")) == .notFound)
        #expect(try r("vening", RefOptions(fuzzy: true)).get().1 == .contains)
        #expect(failCode(r("Even", RefOptions(exact: true))) == .notFound)
        #expect(failCode(r("")) == .invalidArgument)
        // No accent folding: "cafe" is not "Café".
        #expect(failCode(r("cafe")) == .notFound)
        #expect(try r("CAFÉ").get().0.id == "F6")
        if case .failure(let f) = r("Mor") { #expect(f.details?["candidates"]?.asArray?.count == 2 && f.details?["kind"]?.asString == "workspace") }
        // At most ten candidates.
        let many = (0..<30).map { RefCandidate(id: "id\($0)", name: "Item \($0)") }
        if case .failure(let f) = Ref.resolve(kind: "x", ref: "Item", in: many) { #expect(f.details?["candidates"]?.asArray?.count == 10) } else { Issue.record("expected ambiguous") }
    }

    @Test func revisionCounter() {
        let rev = RevisionCounter(epoch: "abcd1234", start: 7)
        #expect(rev.current == "abcd1234-7")
        #expect(rev.check(ifMatch: nil) == nil && rev.check(ifMatch: "*") == nil && rev.check(ifMatch: "\"abcd1234-7\"") == nil && rev.check(ifMatch: "W/\"abcd1234-7\"") == nil)
        #expect(rev.bump() == "abcd1234-8")
        let f = rev.check(ifMatch: "\"abcd1234-7\"")
        #expect(f?.code == .conflict && f?.httpStatus == 412 && f?.details?["current"]?.asString == "abcd1234-8" && f?.details?["expected"]?.asString == "abcd1234-7")
        #expect(RevisionCounter(epoch: "other000", start: 8).check(ifMatch: "\"abcd1234-8\"") != nil)       // a revision from another run never matches
        #expect(RevisionCounter.randomEpoch().count == 8)
    }

    @Test func idempotencyStore() {
        let clock = ApiFakeClock()
        let store = IdempotencyStore(clock: clock.clock)
        let body = Data("{}".utf8)
        #expect(store.check(key: "k", route: "POST /a", body: body) == .fresh)
        store.remember(key: "k", route: "POST /a", body: body, jobId: "j_1")
        #expect(store.check(key: "k", route: "POST /a", body: body) == .replay(jobId: "j_1"))
        #expect(store.check(key: "k", route: "POST /b", body: body) == .conflict)
        #expect(store.check(key: "k", route: "POST /a", body: Data("{\"x\":1}".utf8)) == .conflict)
        clock.advance(ms: 601_000)
        #expect(store.check(key: "k", route: "POST /a", body: body) == .fresh)
        #expect(IdempotencyStore.validKey("abc_DEF-123") && !IdempotencyStore.validKey("a b") && !IdempotencyStore.validKey("") && !IdempotencyStore.validKey(String(repeating: "a", count: 65)))
    }

    @Test func httpWire() {
        let raw = "POST /v2/command HTTP/1.1\r\nHost: 127.0.0.1:1\r\nContent-Length: 12\r\nExpect: 100-continue\r\n\r\n{\"a\":1}"
        guard case .head(let h) = HTTPWire.parseHead(Data(raw.utf8)) else { Issue.record("no head"); return }
        #expect(h.method == "POST" && h.target == "/v2/command" && h.contentLength == 12 && h.expectsContinue && h.headers["host"] == "127.0.0.1:1")
        #expect(raw.utf8.count - h.length == 7)
        #expect(HTTPWire.parseHead(Data("GET / HTTP/1.1\r\nHost: x".utf8)) == .incomplete)
        if case .invalid = HTTPWire.parseHead(Data("nonsense\r\n\r\n".utf8)) {} else { Issue.record("should be invalid") }
        if case .invalid = HTTPWire.parseHead(Data("GET / HTTP/1.1\r\nContent-Length: -4\r\n\r\n".utf8)) {} else { Issue.record("bad length") }
        if case .invalid = HTTPWire.parseHead(Data(repeating: 0x41, count: 20000)) {} else { Issue.record("a huge head with no end") }
        let head = String(decoding: HTTPWire.responseHead(status: 428, headers: ["X-A": "1"], length: 5), as: UTF8.self)
        #expect(head.hasPrefix("HTTP/1.1 428 Precondition Required\r\n") && head.contains("Content-Length: 5\r\n") && head.hasSuffix("\r\n\r\n"))
        let stream = String(decoding: HTTPWire.responseHead(status: 200, headers: [:], length: nil), as: UTF8.self)
        #expect(!stream.contains("Content-Length"))
    }

    @Test func durations() {
        #expect(CliDuration.parse("30") == 30_000 && CliDuration.parse("30s") == 30_000 && CliDuration.parse("2m") == 120_000 && CliDuration.parse("1h") == 3_600_000 && CliDuration.parse("500ms") == 500)
        #expect(CliDuration.parse("soon") == nil && CliDuration.parse("") == nil && CliDuration.parse("-3") == nil)
    }

    @Test func strictCommandArguments() {
        func check(_ c: String, _ a: [String: JSONValue]) -> Result<AutomationInvocation, Failure> { Automation.strictInvocation(command: c, args: a) }
        #expect((try? check("keep-awake.on", ["minutes": 30]).get()) != nil)
        #expect(failCode(check("keep-awake.on", ["minuts": 30])) == .invalidArgument)
        #expect(failCode(check("keep-awake.on", ["minutes": "x"])) == .invalidArgument)
        #expect(failCode(check("keep-awake.on", ["minutes": 0])) == .validationFailed)
        #expect(failCode(check("keep-awake.on", ["minutes": 5, "until": "5pm"])) == .validationFailed)
        #expect(failCode(check("action.run", [:])) == .invalidArgument)
        #expect(failCode(check("setting.set", ["key": "focus-dim.strength", "value": 3])) == .validationFailed)
        #expect((try? check("setting.set", ["key": "scroll.smooth", "value": true]).get()) != nil)
        #expect(failCode(check("focus-dim.on", ["x": 1])) == .invalidArgument)
        #expect(failCode(check("break.start", ["minutes": 500])) == .validationFailed)
        #expect(failCode(check("workspace.run", [:])) == .validationFailed)
    }

    @Test func commandDescriptorsCoverEveryLegacyCommand() {
        let d = Automation.descriptors()
        #expect(d.count == Automation.commands.count && d.count == 86)
        #expect(Set(d.filter { $0.tier == .guarded }.map(\.id)) == ["action.run", "audio.input", "audio.mute", "audio.output", "audio.toggle-mute", "audio.unmute", "cover.curtain", "cover.edit", "cover.toggle", "macro.run", "workspace.run", "teleprompter.load", "scene.on", "scene.toggle", "desk-kvm.input", "desk-kvm.host", "desk-kvm.preset"])
        #expect(d.first { $0.id == "teleprompter.jump" }?.args.map(\.name) == ["sentences", "sections"])
        #expect(d.first { $0.id == "keep-awake.on" }?.args.map(\.name) == ["minutes", "until", "app"])
    }
}

@Suite("API v2 core: event bus")
struct EventBusTests {
    func bus(ring: Int = 500, clients: Int = 8, queue: Int = 256) -> EventBus {
        EventBus(clock: ApiFakeClock().clock, epoch: "e1", ringSize: ring, maxClients: clients, queueLimit: queue, revision: { "e1-1" })
    }

    @Test func idsStartAfterTheHello() {
        let b = bus()
        #expect(b.lastId == 1)
        #expect(b.publish("a", [:]).id == 2 && b.publish("b", [:]).id == 3)
        let s = b.open(EventStreamRequest())!
        let items = s.drain()
        #expect(items.count == 1 && items[0].type == "stream.hello" && items[0].id == 3 && items[0].data["lastId"]?.asInt == 3 && items[0].data["epoch"]?.asString == "e1")
        s.close()
        #expect(b.clientCount == 0)
    }

    @Test func replayFilterAndLost() {
        let b = bus(ring: 3)
        for i in 0..<5 { b.publish(i % 2 == 0 ? "device.connected" : "feature.changed", ["n": .num(i)]) }     // ids 2...6, ring holds 4...6
        func types(_ r: EventStreamRequest) -> [String] { let s = b.open(r)!; defer { s.close() }; return s.drain().map { "\($0.type)#\($0.id)" } }
        #expect(types(EventStreamRequest(since: 3)) == ["stream.hello#6", "device.connected#4", "feature.changed#5", "device.connected#6"])
        #expect(types(EventStreamRequest(since: 3, types: ["device.*"])) == ["stream.hello#6", "device.connected#4", "device.connected#6"])
        #expect(types(EventStreamRequest(since: 1)) == ["stream.hello#6", "stream.lost#6"])
        #expect(types(EventStreamRequest(since: 50)) == ["stream.hello#6", "stream.lost#6"])
        #expect(types(EventStreamRequest(since: 6)) == ["stream.hello#6"])
        #expect(types(EventStreamRequest()) == ["stream.hello#6"])
        let s = b.open(EventStreamRequest(since: 1))!
        let lost = s.drain()[1]
        #expect(lost.data["reason"]?.asString == "since-too-old" && lost.data["oldestId"]?.asInt == 4 && lost.data["missed"]?.asInt == 2)
        s.close()
    }

    @Test func liveEventsAndHeartbeat() {
        let b = bus()
        let s = b.open(EventStreamRequest(types: ["job.*"]))!
        _ = s.next(timeout: 0)                                         // the hello
        #expect(s.next(timeout: 0) == .heartbeat)
        b.publish("feature.changed", [:])
        b.publish("job.updated", ["job": [:]])
        if case .event(let e) = s.next(timeout: 1) { #expect(e.type == "job.updated") } else { Issue.record("expected the job event") }
        #expect(s.next(timeout: 0) == .heartbeat)
        s.close()
        #expect(s.next(timeout: 0) == .end)
        #expect(AutomationEvent(id: 4, type: "x.y", time: "t", data: ["a": 1]).frame == "id: 4\nevent: x.y\ndata: {\"data\":{\"a\":1},\"id\":4,\"time\":\"t\",\"type\":\"x.y\"}\n\n")
    }

    @Test func aSlowClientIsToldAndDropped() {
        let b = bus(queue: 3)
        let s = b.open(EventStreamRequest())!        // hello is in its queue already
        for i in 0..<10 { b.publish("a", ["n": .num(i)]) }
        var seen: [String] = []
        loop: while true { switch s.next(timeout: 0) { case .event(let e): seen.append(e.type); case .heartbeat: break loop; case .end: break loop } }
        #expect(seen.last == "stream.lost" && seen.count <= 4)
        #expect(s.next(timeout: 0) == .end)
    }

    @Test func atMostEightStreams() {
        let b = bus(clients: 2)
        let a = b.open(EventStreamRequest()), c = b.open(EventStreamRequest())
        #expect(a != nil && c != nil && b.open(EventStreamRequest()) == nil)
        a?.close()
        #expect(b.open(EventStreamRequest()) != nil)
        b.closeAll()
        #expect(b.clientCount == 0)
        #expect(AutomationAPI.maxEventStreams == 8)
    }

    @Test func globbing() {
        let r = EventStreamRequest(types: ["device.*", "job.updated"])
        #expect(r.accepts("device.connected") && r.accepts("job.updated") && !r.accepts("job.other") && !r.accepts("feature.changed") && r.accepts("stream.lost"))
        #expect(EventStreamRequest().accepts("anything") && EventStreamRequest(types: ["*"]).accepts("x"))
    }
}

@Suite("API v2 core: jobs")
struct JobRegistryTests {
    func make(retained: Int = 100) -> (JobRegistry, EventBus, ApiFakeClock) {
        let clock = ApiFakeClock()
        let bus = EventBus(clock: clock.clock, epoch: "e1")
        var n = 0
        return (JobRegistry(clock: clock.clock, events: bus, retained: retained, idSource: { n += 1; return "j_" + String(format: "%032x", n) }), bus, clock)
    }

    @Test func stateMachine() throws {
        let (jobs, bus, clock) = make()
        let h = try jobs.begin(kind: "workspace.run", target: JobTarget(kind: "workspace", id: "w", name: "Morning")).get()
        #expect(h.id == "j_" + String(format: "%032x", 1))
        var j = jobs.job(h.id)!
        #expect(j.state == .accepted && j.startedAt == nil && j.updateSeq == 1)
        clock.advance(ms: 1000)
        h.progress(step: 1, of: 2, label: "A")
        j = jobs.job(h.id)!
        #expect(j.state == .running && j.startedAt != nil && j.updateSeq == 2)
        h.item(["item": ["id": "i"], "outcome": "moved"])
        h.finish(["status": "partial"])
        j = jobs.job(h.id)!
        #expect(j.state == .succeeded && j.finishedAt != nil)
        let json = j.json(clock.clock)
        #expect(json["result"]?["status"]?.asString == "partial" && json["result"]?["items"]?.asArray?.count == 1)
        let seq = j.updateSeq
        h.fail(Failure(.internal, "late")); h.cancelled(); h.progress(step: 9, of: 9)
        #expect(jobs.job(h.id)!.updateSeq == seq && jobs.job(h.id)!.state == .succeeded)
        #expect(bus.allEvents.filter { $0.type == "job.updated" }.count == seq)
    }

    @Test func failAndCancel() throws {
        let (jobs, _, clock) = make()
        let a = try jobs.begin(kind: "k").get()
        a.fail(Failure(.timeout, "slow"))
        #expect(jobs.job(a.id)!.state == .failed && jobs.job(a.id)!.json(clock.clock)["error"]?["code"]?.asString == "timeout")
        let b = try jobs.begin(kind: "k").get()
        nonisolated(unsafe) var woken = false
        b.onCancel { woken = true }
        b.start()
        _ = jobs.cancel(b.id)
        #expect(woken && jobs.job(b.id)!.cancelRequested && jobs.job(b.id)!.state == .running && b.cancelRequested)
        b.cancelled()
        #expect(jobs.job(b.id)!.state == .cancelled)
        // A job nobody has picked up is cancelled at once.
        let c = try jobs.begin(kind: "k").get()
        _ = jobs.cancel(c.id)
        #expect(jobs.job(c.id)!.state == .cancelled)
        #expect(jobs.cancel("j_nope") == nil)
    }

    @Test func singletonAndRetention() throws {
        let (jobs, _, clock) = make(retained: 3)
        let a = try jobs.begin(kind: "workspace.run", singleton: true).get()
        if case .failure(let f) = jobs.begin(kind: "workspace.run", singleton: true) { #expect(f.code == .busy && f.details?["jobId"]?.asString == a.id) } else { Issue.record("expected busy") }
        #expect((try? jobs.begin(kind: "macro.run", singleton: true).get()) != nil)
        a.finish()
        #expect((try? jobs.begin(kind: "workspace.run", singleton: true).get()) != nil)
        for _ in 0..<6 { let h = try jobs.begin(kind: "x").get(); h.finish() }
        #expect(jobs.list(state: .succeeded).count == 3)                         // only the 3 most recent finished jobs are kept
        #expect(jobs.activeCount == 2)
        clock.advance(ms: 3_601_000)
        #expect(jobs.list(state: .succeeded).isEmpty)                            // and nothing finished lives past an hour
        #expect(jobs.activeCount == 2)
    }

    @Test func waitReturnsOnChange() throws {
        let (jobs, _, _) = make()
        let h = try jobs.begin(kind: "k").get()
        #expect(jobs.wait(h.id, timeout: 0)?.timedOut == true)
        h.progress(step: 1, of: 1)
        #expect(jobs.wait(h.id, timeout: 0, since: 1)?.timedOut == false)
        #expect(jobs.wait(h.id, timeout: 0, since: 2)?.timedOut == true)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { h.finish() }
        let r = jobs.wait(h.id, timeout: 5, since: 2)
        #expect(r?.timedOut == false && r?.job.state == .succeeded)
        #expect(jobs.wait("j_nope", timeout: 0) == nil)
    }

    @Test func randomIdsAreUnguessable() {
        let a = JobRegistry.randomId(), b = JobRegistry.randomId()
        #expect(a != b && a.range(of: "^j_[0-9a-f]{32}$", options: .regularExpression) != nil)
    }
}

@Suite("API v2 router")
struct RouterTests {
    @Test func moduleRegistrationNeedsNoCoreEdit() {
        // A new area is one descriptor in the module list: this one adds a route and a doctor check and nothing in the core knows its name.
        let host = FakeHost()
        let services = AutomationServices(host: host)
        let module = ModuleDescriptor(id: "demo", routes: [Route("GET", "/v2/demo/{name}", handler: { ctx in .ok(["hello": .string(ctx.params["name"] ?? "")]) })],
                                      capabilities: { _ in ModuleCapabilities(area: ModuleFeature(available: true), features: ["demo.feature": ModuleFeature(available: true, mode: "x")]) },
                                      doctorChecks: [DoctorCheck("demo.check") { _ in DoctorResult("demo.check", .warn, "Demo", message: "careful") }])
        let router = V2Router(services: services, modules: [CoreModule.descriptor(), module])
        func get(_ p: String) -> V2Response { router.handle(V2Request(method: "GET", target: p, headers: ["host": "127.0.0.1:47615", "authorization": "Bearer \(host.token)"])) }
        #expect(get("/v2/demo/world%20x").json?["data"]?["hello"]?.asString == "world x")
        #expect(get("/v2/capabilities").json?["data"]?["features"]?["demo.feature"]?["mode"]?.asString == "x")
        #expect(get("/v2/doctor").json?["data"]?["summary"]?["warn"]?.asInt == 1)
    }

    @Test func aFailedTokenWaitsBeforeTheReply() {
        let rig = TestRig()
        #expect(rig.request("GET", "/v2/state", auth: false).delayMs == 250)
        #expect(rig.request("GET", "/v2/state").delayMs == 0)
    }

    @Test func tokenComparisonNeedsTheFullToken() {
        let t = String(repeating: "a", count: 64)
        #expect(V2Router.tokenMatches("Bearer \(t)", t))
        #expect(!V2Router.tokenMatches("Bearer \(t.dropLast())", t) && !V2Router.tokenMatches("Bearer \(t)a", t) && !V2Router.tokenMatches(nil, t) && !V2Router.tokenMatches("bearer \(t)", t))
        #expect(!V2Router.tokenMatches("Bearer ", ""))
    }

    @Test func eventStreamsComeFromTheBusAndAreCapped() {
        let rig = TestRig()
        var held: [V2Response] = []
        for _ in 0..<AutomationAPI.maxEventStreams { let r = rig.request("GET", "/v2/events"); #expect(r.status == 200 && r.stream != nil); held.append(r) }
        let ninth = rig.request("GET", "/v2/events")
        #expect(ninth.status == 503 && ninth.headers["Retry-After"] == "1" && ninth.failure?.code == .busy)
        held.forEach { $0.stream?.close() }
    }

    @Test func timeoutAndBusyReplies() {
        let rig = TestRig()
        let t = rig.router.timeoutResponse(requestId: "r_x", template: "/v2/x")
        #expect(t.status == 504 && t.failure?.code == .timeout && t.failure?.details?["limitMs"]?.asInt == 30000)
        let b = rig.router.busyResponse()
        #expect(b.status == 503 && b.headers["Retry-After"] == "1")
    }

    @Test func noCorsHeadersEver() {
        let rig = TestRig()
        for r in [rig.request("GET", "/v2/state"), rig.request("GET", "/v2/state", auth: false), rig.request("GET", "/v2/nothing")] {
            #expect(!r.headers.keys.contains { $0.lowercased().hasPrefix("access-control") })
        }
    }

    @Test func schemaServedFromTheContract() {
        let rig = TestRig()
        let r = rig.request("GET", "/v2/schema/job")
        #expect(r.status == 200 && r.json?["data"]?["$id"]?.asString == "job.schema.json")
        #expect(rig.request("GET", "/v2/schema").json?["data"]?["items"]?.asArray?.contains("envelope") == true)
    }

    @Test func v1AndPingFixes() {
        let rig = TestRig()
        func v1(_ m: String, _ p: String, body: JSONValue? = nil, auth: Bool = true) -> V2Response {
            var h = ["host": "127.0.0.1:47615"]; if auth { h["authorization"] = "Bearer \(rig.host.token)" }
            return rig.v1.handle(V2Request(method: m, target: p, headers: h, body: body?.serialized() ?? Data()))
        }
        #expect(v1("GET", "/ping", auth: false).json?["apiVersion"]?.asString == "2.0")
        #expect(v1("GET", "/v1/commands").json?.asArray?.count == 86)
        #expect(v1("POST", "/v1/state").status == 405 && v1("POST", "/v1/state").headers["Allow"] == "GET")
        rig.host.runResults["action.run"] = .failure(AutomationError("Perch is paused.", kind: .busy))
        #expect(v1("POST", "/v1/command", body: ["command": "action.run", "args": ["id": "snapLeft"]]).status == 409)
        rig.host.runResults["action.run"] = .failure(AutomationError("Unknown action \"x\".", kind: .notFound))
        #expect(v1("POST", "/v1/command", body: ["command": "action.run", "args": ["id": "x"]]).status == 400)
        rig.host.runResults["action.run"] = .failure(AutomationError("Broke."))
        #expect(v1("POST", "/v1/command", body: ["command": "action.run", "args": ["id": "x"]]).status == 500)
    }
}
