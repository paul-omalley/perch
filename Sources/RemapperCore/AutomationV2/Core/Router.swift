import Foundation

/// One request, as the transport (or a test) hands it over. Header names are lower-case.
public struct V2Request {
    public var method: String
    /// The path and query as sent: `/v2/workspaces/Morning%20setup/run?wait=20`.
    public var target: String
    public var headers: [String: String]
    public var body: Data
    public var channel: AutomationChannel
    public init(method: String, target: String, headers: [String: String] = [:], body: Data = Data(), channel: AutomationChannel = .token) {
        self.method = method.uppercased(); self.target = target
        var h: [String: String] = [:]
        for (k, v) in headers { h[k.lowercased()] = v }
        self.headers = h; self.body = body; self.channel = channel
    }
}

public struct V2Response {
    public var status: Int
    public var headers: [String: String]
    public var body: Data
    /// Set for `GET /v2/events`: the transport writes the head, then loops on `stream.next`.
    public var stream: EventStream?
    /// Wait this long before writing (a failed token check waits 250 ms so guessing is slow).
    public var delayMs = 0
    public var requestId: String
    /// The route template, for the one-line log (never the path itself).
    public var template: String

    public init(status: Int, headers: [String: String] = [:], body: Data = Data(), stream: EventStream? = nil, delayMs: Int = 0, requestId: String, template: String) {
        self.status = status; self.headers = headers; self.body = body; self.stream = stream; self.delayMs = delayMs; self.requestId = requestId; self.template = template
    }

    public var json: JSONValue? { JSONValue.parse(body) }
    public var failure: Failure? { Failure.from(json: json?["error"]) }
}

/// The pure /v2 router: auth, Host and Origin checks, limits, strict members, tiers, confirm, `If-Match`, idempotency and the envelope. No sockets,
/// so every rule is tested (docs/conformance/ runs against this).
public final class V2Router {
    public let services: AutomationServices
    public let modules: [ModuleDescriptor]
    private struct Compiled { var route: Route; var segments: [String]; var literals: Int }
    private let compiled: [Compiled]
    public var bodyLimit = AutomationAPI.bodyLimit
    public var log: ((String) -> Void)?

    public init(services: AutomationServices, modules: [ModuleDescriptor]) {
        self.services = services; self.modules = modules
        var list: [Compiled] = []
        for m in modules { for r in m.routes { let seg = V2Router.segments(r.pattern); list.append(Compiled(route: r, segments: seg, literals: seg.filter { !$0.hasPrefix("{") }.count)) } }
        compiled = list
        services.modules = modules
    }

    static func segments(_ path: String) -> [String] { path.split(separator: "/", omittingEmptySubsequences: true).map(String.init) }

    // MARK: Entry

    public func handle(_ request: V2Request) -> V2Response {
        let host = services.host
        var rid = services.requestId()
        if let given = request.headers["x-request-id"], given.count <= 64, !given.isEmpty, given.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }) { rid = given }
        func meta(_ extra: (inout EnvelopeMeta) -> Void = { _ in }, revision: Bool = true) -> EnvelopeMeta {
            var m = EnvelopeMeta(platform: host.platform, requestId: rid, revision: revision ? services.revision.current : nil)
            extra(&m); return m
        }
        func fail(_ f: Failure, template: String = "-", delayMs: Int = 0, revision: Bool = false) -> V2Response {
            var h = baseHeaders(rid); for (k, v) in f.headers { h[k] = v }
            return V2Response(status: f.httpStatus, headers: h, body: Envelope.failure(f, meta: meta(revision: revision)).serialized(), stream: nil, delayMs: delayMs, requestId: rid, template: template)
        }

        // 1. Who is calling. A browser always sends Origin (and Sec-Fetch-Site); its Host would not be ours.
        if request.channel == .token {
            if request.headers["origin"] != nil { return fail(Failure(.permissionDenied, "Refused.", details: ["reason": "origin"])) }
            if let site = request.headers["sec-fetch-site"], site != "none" { return fail(Failure(.permissionDenied, "Refused.", details: ["reason": "origin"])) }
            let hostHeader = request.headers["host"] ?? ""
            guard hostHeader == "127.0.0.1:\(host.port)" || hostHeader == "localhost:\(host.port)" else { return fail(Failure(.permissionDenied, "Refused.", details: ["reason": "host"])) }
            guard V2Router.tokenMatches(request.headers["authorization"], host.token) else {
                return fail(Failure(.unauthorized, "Missing or wrong token.", hint: "Read the token from automation.json (the perch tool does this for you).", headers: ["WWW-Authenticate": "Bearer"]), delayMs: 250)
            }
        }

        // 2. Which route.
        let (path, rawQuery) = V2Router.split(request.target)
        let pathSegments = V2Router.segments(path).map { $0.removingPercentEncoding ?? $0 }
        var best: (Compiled, [String: String])?
        var allowed: Set<String> = []
        for c in compiled {
            guard c.segments.count == pathSegments.count, let params = V2Router.match(c.segments, pathSegments) else { continue }
            allowed.insert(c.route.method)
            if c.route.method == request.method, best == nil || c.literals > best!.0.literals { best = (c, params) }
        }
        guard let (found, params) = best else {
            if !allowed.isEmpty {
                let list = allowed.sorted().joined(separator: ", ")
                return fail(Failure(.invalidArgument, "That route does not take \(request.method).", details: ["reason": "method", "allow": .array(allowed.sorted().map { .string($0) })], status: 405, headers: ["Allow": list]), revision: true)
            }
            return fail(Failure(.notFound, "There is no such route.", details: ["kind": "route", "ref": .string(path)]), revision: true)
        }
        let route = found.route
        let template = route.pattern

        // 3. The body.
        if request.body.count > bodyLimit {
            return fail(Failure.invalid("The request body is too large (the limit is 5 MiB).", reason: "body-too-large", status: 413), template: template, revision: true)
        }
        var body: JSONValue = .null
        if !request.body.isEmpty {
            let type = (request.headers["content-type"] ?? "").lowercased().replacingOccurrences(of: " ", with: "")
            let okType = type == "application/json" || type == "application/json;charset=utf-8" || type == "application/json;charset=\"utf-8\""
            guard okType else { return fail(Failure.invalid("Send the body as application/json; charset=utf-8.", reason: "content-type", status: 415), template: template, revision: true) }
            guard let parsed = JSONValue.parse(request.body) else { return fail(Failure.invalid("The body is not valid JSON.", reason: "bad-json"), template: template, revision: true) }
            body = parsed
        }
        var query: [String: String] = [:]
        for item in rawQuery.split(separator: "&") {
            let kv = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let k = kv.first else { continue }
            let key = String(k).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(k)
            let value = kv.count > 1 ? (String(kv[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(kv[1])) : ""
            query[key] = value
        }
        var dryRun = false, confirm = false
        if !body.isNull {
            guard let members = body.asObject else { return fail(Failure.invalid("The body must be a JSON object.", reason: "body-not-object"), template: template, revision: true) }
            if route.body != ["*"] {
                var okMembers = Set(route.body); okMembers.insert("confirm"); if route.dryRun { okMembers.insert("dryRun") }
                if let extra = members.keys.sorted().first(where: { !okMembers.contains($0) }) {
                    return fail(Failure.invalid("Unknown member \"\(extra)\" in the request body.", reason: "unknown-member", member: extra, suggestion: V2Router.suggest(extra, from: okMembers.sorted())), template: template, revision: true)
                }
            }
            if let c = members["confirm"] { guard let b = c.asBool else { return fail(Failure.invalid("confirm must be true or false.", reason: "wrong-type", member: "confirm"), template: template, revision: true) }; confirm = b }
            if let d = members["dryRun"] { guard let b = d.asBool else { return fail(Failure.invalid("dryRun must be true or false.", reason: "wrong-type", member: "dryRun"), template: template, revision: true) }; dryRun = b }
        } else if route.bodyRequired {
            return fail(Failure.invalid("This route needs a JSON body.", reason: "body-required"), template: template, revision: true)
        }
        if route.bodyRequired && body.isNull { return fail(Failure.invalid("This route needs a JSON body.", reason: "body-required"), template: template, revision: true) }
        if let q = query["confirm"] { confirm = confirm || Automation.parseBool(q) == true }
        if let q = query["dryRun"] {
            if route.dryRun { dryRun = dryRun || Automation.parseBool(q) == true }
            else if Automation.parseBool(q) == true { return fail(Failure.invalid("This route has no dry run.", reason: "no-dry-run", member: "dryRun", hint: "Nothing was changed."), template: template, revision: true) }
        }
        if dryRun && !route.dryRun { return fail(Failure.invalid("This route has no dry run.", reason: "no-dry-run", member: "dryRun", hint: "Nothing was changed."), template: template, revision: true) }

        var idempotencyKey: String?
        if route.async, let k = request.headers["idempotency-key"] {
            guard IdempotencyStore.validKey(k) else { return fail(Failure.invalid("Idempotency-Key is up to 64 letters, digits, _ and -.", reason: "idempotency-key"), template: template, revision: true) }
            idempotencyKey = k
        }

        let ctx = RouteContext(channel: request.channel, method: request.method, path: path, params: params, query: query, headers: request.headers, body: body, dryRun: dryRun,
                               confirm: confirm, ifMatch: request.headers["if-match"], idempotencyKey: idempotencyKey, requestId: rid, services: services)

        // 4. The tier.
        var tier = route.tier
        if let escalate = route.escalate { tier = max(tier, escalate(ctx)) }
        switch TierPolicy.decide(tier: tier, channel: request.channel, switches: host.switches, confirm: confirm, dryRun: dryRun) {
        case .allowed: break
        case .denied(let f): return fail(f, template: template, revision: true)
        case .needsConfirmation:
            let plan = route.confirmPlan?(ctx) ?? ConfirmationPlan(effects: [tier == .destructive ? "This cannot be undone from the command line." : "This runs a guarded command."])
            let f = Failure(.needsConfirmation, "This needs confirmation.",
                            details: ["effects": .array(plan.effects.map { .string($0) }), "plan": plan.plan, "undo": .opt(plan.undo)],
                            hint: request.channel == .token ? "Send confirm: true (the perch tool: --yes)." : "Confirm it in the app that asked.")
            return fail(f, template: template, revision: true)
        }

        // 5. Idempotency and If-Match.
        if let key = idempotencyKey {
            switch services.idempotency.check(key: key, route: "\(route.method) \(route.pattern)", body: request.body) {
            case .conflict: return fail(Failure(.conflict, "That Idempotency-Key was used with a different request.", details: ["reason": "idempotency-key"]), template: template, revision: true)
            case .replay(let jobId):
                if let job = services.jobs.job(jobId) {
                    var reply = Reply(job.json(services.clock)); reply.idempotentReplay = true
                    return respond(reply, route: route, rid: rid, template: template)
                }
            case .fresh: break
            }
        }
        if route.ifMatch, let f = services.revision.check(ifMatch: ctx.ifMatch) { return fail(f, template: template, revision: true) }

        // 6. Do it.
        switch route.handler(ctx) {
        case .failure(let f): return fail(f, template: template, revision: true)
        case .stream(let request):
            guard let stream = services.events.open(request) else {
                return fail(Failure(.busy, "Too many event streams are open.", status: 503, headers: ["Retry-After": "1"]), template: template, revision: true)
            }
            var h = baseHeaders(rid); h["Content-Type"] = "text/event-stream; charset=utf-8"
            return V2Response(status: 200, headers: h, body: Data(), stream: stream, requestId: rid, template: template)
        case .reply(let reply):
            if let key = idempotencyKey, let id = reply.jobId, reply.status == 202 || reply.status == 200 {
                services.idempotency.remember(key: key, route: "\(route.method) \(route.pattern)", body: request.body, jobId: id)
            }
            return respond(reply, route: route, rid: rid, template: template)
        }
    }

    private func respond(_ reply: Reply, route: Route, rid: String, template: String) -> V2Response {
        var h = baseHeaders(rid)
        for (k, v) in reply.headers { h[k] = v }
        let rev = services.revision.current
        if route.etag { h["ETag"] = "\"\(rev)\"" }
        var m = EnvelopeMeta(platform: services.host.platform, requestId: rid, revision: rev, matched: reply.matched, warnings: reply.warnings, idempotentReplay: reply.idempotentReplay, timedOut: reply.timedOut)
        if reply.timedOut { m.timedOut = true }
        return V2Response(status: reply.status, headers: h, body: Envelope.success(reply.data, meta: m).serialized(), stream: nil, requestId: rid, template: template)
    }

    /// The reply for a handler that ran past 30 seconds (the transport calls it; the handler is left to finish).
    public func timeoutResponse(requestId: String, template: String) -> V2Response {
        let f = Failure(.timeout, "That took too long.", details: ["limitMs": .num(Int(AutomationAPI.handlerTimeout * 1000))], hint: "Operations that take more than 5 seconds are jobs: use --wait.")
        return V2Response(status: f.httpStatus, headers: baseHeaders(requestId), body: Envelope.failure(f, meta: EnvelopeMeta(platform: services.host.platform, requestId: requestId, revision: services.revision.current)).serialized(), requestId: requestId, template: template)
    }

    /// The reply when the server has too many connections open.
    public func busyResponse() -> V2Response {
        let rid = services.requestId()
        let f = Failure(.busy, "Perch has too many open connections.", status: 503, headers: ["Retry-After": "1"])
        var h = baseHeaders(rid); h["Retry-After"] = "1"
        return V2Response(status: 503, headers: h, body: Envelope.failure(f, meta: EnvelopeMeta(platform: services.host.platform, requestId: rid)).serialized(), requestId: rid, template: "-")
    }

    /// A failure outside the router (a malformed request, a body over the limit) in the envelope.
    public func plainFailure(_ f: Failure) -> V2Response {
        let rid = services.requestId()
        var h = baseHeaders(rid); for (k, v) in f.headers { h[k] = v }
        return V2Response(status: f.httpStatus, headers: h, body: Envelope.failure(f, meta: EnvelopeMeta(platform: services.host.platform, requestId: rid)).serialized(), requestId: rid, template: "-")
    }

    private func baseHeaders(_ rid: String) -> [String: String] {
        ["Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "Connection": "close", "X-Request-Id": rid]
    }

    // MARK: Pure helpers

    public static func split(_ target: String) -> (path: String, query: String) {
        guard let q = target.firstIndex(of: "?") else { return (target, "") }
        return (String(target[..<q]), String(target[target.index(after: q)...]))
    }

    static func match(_ pattern: [String], _ actual: [String]) -> [String: String]? {
        var params: [String: String] = [:]
        for (p, a) in zip(pattern, actual) {
            if p.hasPrefix("{") && p.hasSuffix("}") { params[String(p.dropFirst().dropLast())] = a }
            else if p != a { return nil }
        }
        return params
    }

    /// A constant-time check of "Bearer <token>".
    public static func tokenMatches(_ header: String?, _ token: String) -> Bool {
        guard let header, header.hasPrefix("Bearer ") else { return false }
        let a = Array(header.dropFirst(7).utf8), b = Array(token.utf8)
        guard a.count == b.count, !b.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    /// The closest known name to a mistyped one (edit distance 2 or less), for "did you mean".
    public static func suggest(_ word: String, from known: [String]) -> String? {
        var best: (String, Int)?
        for k in known {
            let d = editDistance(word.lowercased(), k.lowercased())
            if d <= max(1, min(2, k.count / 3)), best == nil || d < best!.1 { best = (k, d) }
        }
        return best?.0
    }

    /// Edit distance where swapping two neighbouring letters costs one (so "nmae" is one step from "name").
    public static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }; if y.isEmpty { return x.count }
        var d = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[x.count][y.count]
    }
}
