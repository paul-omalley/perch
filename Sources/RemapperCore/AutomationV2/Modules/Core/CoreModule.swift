import Foundation

/// The `core` module: state, capabilities, doctor, the legacy RPC, schemas, events and jobs (docs/cli-api-v2.md section 13).
public enum CoreModule {
    /// Names `GET /v2/schema/{name}` serves from the contract itself.
    public static let contractSchemas = ["envelope", "job", "event", "setting-descriptor", "resources", "export-file", "cli-command", "conformance-case"]

    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor(
            id: "core",
            routes: routes(),
            commands: [],
            jobKinds: [],
            events: ["stream.hello", "stream.lost", "job.updated", "feature.changed", "setting.changed"],
            schemas: contractSchemas,
            capabilities: { s in
                ModuleCapabilities(area: ModuleFeature(available: true), features: [
                    "events": ModuleFeature(available: true), "jobs": ModuleFeature(available: true), "idempotency": ModuleFeature(available: true),
                    "ifMatch": ModuleFeature(available: true),
                    "events.displayChanged": ModuleFeature(available: false, reason: "Display change events arrive with the diagnostics area."),
                ])
            },
            cliFragments: ["core.json"])
    }

    // MARK: Routes

    static func routes() -> [Route] {
        var list: [Route] = []
        list.append(Route("GET", "/v2/state", handler: state))
        list.append(Route("GET", "/v2/capabilities", handler: capabilities))
        list.append(Route("GET", "/v2/doctor", handler: doctor))
        list.append(Route("GET", "/v2/commands", handler: commands))
        list.append(Route("POST", "/v2/command", tier: .safe, body: ["command", "args"], bodyRequired: true,
                          escalate: { ctx in ctx.body["command"]?.asString.flatMap { Automation.safety(of: $0) } ?? .safe }, handler: command))
        list.append(Route("GET", "/v2/schema", handler: schemaIndex))
        list.append(Route("GET", "/v2/schema/{name}", handler: schema))
        list.append(Route("GET", "/v2/events", handler: events))
        list.append(Route("GET", "/v2/jobs", handler: jobList))
        list.append(Route("GET", "/v2/jobs/{id}", handler: jobShow))
        list.append(Route("GET", "/v2/jobs/{id}/wait", handler: jobWait))
        list.append(Route("POST", "/v2/jobs/{id}/cancel", handler: jobCancel))
        return list
    }

    static func state(_ ctx: RouteContext) -> HandlerResult {
        guard let snapshot = ctx.host.stateSnapshot(), var base = (try? JSONValue.of(snapshot))?.asObject else {
            return .failure(Failure(.notRunning, "Perch is still starting.", hint: "Try again in a moment."))
        }
        base["apiVersion"] = .string(AutomationAPI.version)
        base["revision"] = .string(ctx.services.revision.current)
        base["jobs"] = ["active": .num(ctx.jobs.activeCount)]
        base["workspace"] = ["running": false]
        base["macros"] = ["running": []]
        base["breakTimer"] = ["on": false]
        for (k, v) in ctx.host.stateExtras() { base[k] = v }
        return .ok(.object(base))
    }

    static func capabilities(_ ctx: RouteContext) -> HandlerResult {
        var areas: [String: JSONValue] = [:], features: [String: JSONValue] = [:]
        for m in ctx.services.modules {
            let c = m.capabilities(ctx.services)
            areas[m.id] = c.area.json
            for (k, v) in c.features { features[k] = v.json }
        }
        var permissions: [String: JSONValue] = [:]
        for (k, v) in ctx.host.permissions() { permissions[k] = .string(v.rawValue) }
        if permissions.isEmpty { permissions["accessibility"] = "not-applicable" }
        return .ok(["apiVersion": .string(AutomationAPI.version), "apis": .array(AutomationAPI.apis.map { .string($0) }),
                    "build": ["app": "Perch", "version": .string(ctx.host.appVersion), "platform": .string(ctx.host.platform)],
                    "areas": .object(areas), "features": .object(features), "permissions": .object(permissions),
                    "limits": ["bodyBytes": .num(AutomationAPI.bodyLimit), "jobsRetained": .num(AutomationAPI.jobsRetained), "eventsRetained": .num(AutomationAPI.eventsRetained),
                               "maxSseClients": .num(AutomationAPI.maxEventStreams), "maxConnections": .num(AutomationAPI.maxConnections),
                               "requestTimeoutMs": .num(Int(AutomationAPI.handlerTimeout * 1000)), "maxWaitSeconds": .num(AutomationAPI.maxWait)]])
    }

    static func doctor(_ ctx: RouteContext) -> HandlerResult {
        var results: [DoctorResult] = []
        // `?check=a,b` runs only those checks: an id, or a prefix before the dot (`perm` is every `perm.*`). Unknown ids are `not-found`.
        let wanted = (ctx.query["check"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !wanted.isEmpty {
            let ids = ctx.services.modules.flatMap { $0.doctorChecks.map(\.id) }
            let unknown = wanted.filter { w in !ids.contains { $0 == w || $0.hasPrefix(w + ".") } }
            if let first = unknown.first { return .failure(Failure.notFound(kind: "check", ref: first, hint: "perch doctor lists the check ids.")) }
        }
        for m in ctx.services.modules {
            for check in m.doctorChecks where wanted.isEmpty || wanted.contains(where: { check.id == $0 || check.id.hasPrefix($0 + ".") }) { results.append(check.run(ctx.services)) }
        }
        let count = { (s: DoctorStatus) in results.filter { $0.status == s }.count }
        return .ok(["healthy": .bool(count(.fail) == 0),
                    "summary": ["pass": .num(count(.pass)), "warn": .num(count(.warn)), "fail": .num(count(.fail)), "skip": .num(count(.skip))],
                    "checks": .array(results.map(\.json))])
    }

    static func commands(_ ctx: RouteContext) -> HandlerResult {
        var list = Automation.descriptors()
        for m in ctx.services.modules { list += m.commands }
        return .ok(["items": .array(list.map(\.json))])
    }

    static func command(_ ctx: RouteContext) -> HandlerResult {
        guard let id = ctx.body["command"]?.asString, !id.isEmpty else { return .failure(.invalid("Send {\"command\": \"...\", \"args\": {...}}.", reason: "missing-member", member: "command")) }
        guard Automation.info(id) != nil else {
            return .failure(Failure(.notFound, "Unknown command \"\(id)\".", details: ["kind": "command", "ref": .string(id)], hint: "GET /v2/commands lists them."))
        }
        var args: [String: JSONValue] = [:]
        if let a = ctx.body["args"] {
            guard let o = a.asObject else { return .failure(.invalid("args must be an object.", reason: "wrong-type", member: "args")) }
            args = o
        }
        switch Automation.strictInvocation(command: id, args: args) {
        case .failure(let f): return .failure(f)
        case .success(let invocation):
            switch ctx.host.run(invocation, channel: ctx.channel, source: ctx.headers["x-perch-client"] == "cli" ? "cli" : (ctx.channel == .token ? "api" : ctx.channel.rawValue)) {
            case .failure(let e): return .failure(e.failure)
            case .success(let reply):
                var data: [String: JSONValue] = ["message": .string(reply.message)]
                if let v = reply.value { data["value"] = v }
                if let state = ctx.host.stateSnapshot(), let json = try? JSONValue.of(state) { data["state"] = json }
                return .ok(.object(data))
            }
        }
    }

    static func schemaIndex(_ ctx: RouteContext) -> HandlerResult {
        let names = Set(ctx.services.modules.flatMap(\.schemas)).sorted()
        return .ok(["items": .array(names.map { .string($0) })])
    }

    static func schema(_ ctx: RouteContext) -> HandlerResult {
        let name = ctx.params["name"] ?? ""
        let valid = !name.isEmpty && name.first!.isLetter && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") } && !name.contains("..")
        guard valid, ctx.services.modules.contains(where: { $0.schemas.contains(name) }), let data = ctx.host.schema(named: name), let json = JSONValue.parse(data) else {
            return .failure(.notFound(kind: "schema", ref: name))
        }
        return .ok(json)
    }

    static func events(_ ctx: RouteContext) -> HandlerResult {
        var since: Int?
        if let s = ctx.query["since"] ?? ctx.headers["last-event-id"] {
            guard let n = Int(s), n >= 0 else { return .failure(.invalid("since must be a whole number.", reason: "wrong-type", member: "since")) }
            since = n
        }
        var heartbeat = AutomationAPI.defaultHeartbeat
        if let h = ctx.query["heartbeat"] {
            guard let n = Int(h), (5...60).contains(n) else { return .failure(.invalid("heartbeat is from 5 to 60 seconds.", reason: "out-of-range", member: "heartbeat")) }
            heartbeat = n
        }
        let types = (ctx.query["types"] ?? "").split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return .stream(EventStreamRequest(since: since, types: types, heartbeat: heartbeat))
    }

    // MARK: Jobs

    static func jobList(_ ctx: RouteContext) -> HandlerResult {
        var state: JobState?
        if let s = ctx.query["state"] {
            guard let st = JobState(rawValue: s) else { return .failure(.validation("state is one of accepted, running, succeeded, failed, cancelled.", problems: [Failure.problem(path: "state", code: "not-allowed", message: "Not a job state.", allowed: ["accepted", "running", "succeeded", "failed", "cancelled"])])) }
            state = st
        }
        let limit = min(max(ctx.queryInt("limit") ?? 200, 1), 1000)
        let all = ctx.jobs.list(state: state, kind: ctx.query["kind"])
        return .ok(["items": .array(all.prefix(limit).map { $0.json(ctx.clock) })])
    }

    static func jobShow(_ ctx: RouteContext) -> HandlerResult {
        guard let job = ctx.jobs.job(ctx.params["id"] ?? "") else { return .failure(.notFound(kind: "job", ref: ctx.params["id"] ?? "")) }
        return .ok(job.json(ctx.clock))
    }

    static func jobWait(_ ctx: RouteContext) -> HandlerResult {
        let id = ctx.params["id"] ?? ""
        var timeout = 30
        if let t = ctx.query["timeout"] { guard let n = Int(t), n >= 0 else { return .failure(.invalid("timeout is a whole number of seconds.", reason: "wrong-type", member: "timeout")) }; timeout = min(n, AutomationAPI.maxWait) }
        var since: Int?
        if let s = ctx.query["since"] { guard let n = Int(s), n >= 0 else { return .failure(.invalid("since is a whole number.", reason: "wrong-type", member: "since")) }; since = n }
        guard let (job, timedOut) = ctx.jobs.wait(id, timeout: TimeInterval(timeout), since: since) else { return .failure(.notFound(kind: "job", ref: id)) }
        var reply = Reply(job.json(ctx.clock)); reply.timedOut = timedOut && !job.state.isFinished
        return .reply(reply)
    }

    static func jobCancel(_ ctx: RouteContext) -> HandlerResult {
        guard let job = ctx.jobs.cancel(ctx.params["id"] ?? "") else { return .failure(.notFound(kind: "job", ref: ctx.params["id"] ?? "")) }
        return .ok(job.json(ctx.clock))
    }
}
