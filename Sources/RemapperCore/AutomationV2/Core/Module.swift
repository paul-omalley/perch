import Foundation

/// Everything a handler is told about the request it serves (section 15.1). Parsing, auth, limits, tier, confirm and `If-Match` are done already.
public struct RouteContext {
    public let channel: AutomationChannel
    public let method: String
    public let path: String
    public let params: [String: String]
    public let query: [String: String]
    public let headers: [String: String]
    /// The JSON body (an object), or `.null` when there was none. Top-level members are already checked against the route's `body` list.
    public let body: JSONValue
    public let dryRun: Bool
    public let confirm: Bool
    public let ifMatch: String?
    public let idempotencyKey: String?
    public let requestId: String
    public let services: AutomationServices

    public var host: AutomationHost { services.host }
    public var jobs: JobRegistry { services.jobs }
    public var events: EventBus { services.events }
    public var clock: AutomationClock { services.clock }

    /// The lookup options from `?fuzzy=true` and `?exact=true`.
    public var refOptions: RefOptions { RefOptions(fuzzy: queryBool("fuzzy"), exact: queryBool("exact")) }

    public func queryBool(_ name: String) -> Bool { query[name].flatMap { Automation.parseBool($0) } ?? false }
    public func queryInt(_ name: String) -> Int? { query[name].flatMap { Int($0) } }

    /// Resolve `ref` against a list by the one lookup rule. Returns the candidate and a reply-ready `matched` value.
    public func resolve(kind: String, ref: String, in list: [RefCandidate]) -> Result<(RefCandidate, RefMatch), Failure> {
        Ref.resolve(kind: kind, ref: ref, in: list, options: refOptions)
    }

    /// The reply for a job-starting route: 202 with the job, or (with `?wait=<seconds>`, max 60) 200 with the finished job.
    public func jobReply(_ handle: JobHandle, matched: RefMatch? = nil) -> HandlerResult {
        let wait = min(max(queryInt("wait") ?? 0, 0), AutomationAPI.maxJobWait)
        guard var job = jobs.job(handle.id) else { return .failure(.internalError("The job was lost.")) }
        var status = 202
        if wait > 0, let waited = jobs.wait(handle.id, timeout: TimeInterval(wait)) { job = waited.job; status = job.state.isFinished ? 200 : 202 }
        var reply = Reply(job.json(clock), status: status)
        reply.matched = matched?.rawValue
        if status == 202 { reply.headers["Location"] = "/v2/jobs/\(job.jobId)" }
        return .reply(reply)
    }
}

/// A successful answer.
public struct Reply {
    public var data: JSONValue
    public var status: Int
    public var matched: String?
    public var warnings: [String] = []
    public var headers: [String: String] = [:]
    public var timedOut = false
    public var idempotentReplay = false
    /// The job this reply is about, so the router can record an idempotency key against it.
    public var jobId: String?
    public init(_ data: JSONValue, status: Int = 200) { self.data = data; self.status = status; self.jobId = data["jobId"]?.asString }
}

public enum HandlerResult {
    case reply(Reply)
    case failure(Failure)
    /// Hand the connection to the event stream (only `GET /v2/events` does this).
    case stream(EventStreamRequest)
    public static func ok(_ data: JSONValue, matched: RefMatch? = nil) -> HandlerResult {
        var r = Reply(data); r.matched = matched?.rawValue; return .reply(r)
    }
    public static func fail(_ code: ApiErrorCode, _ message: String, details: JSONValue? = nil, hint: String? = nil) -> HandlerResult {
        .failure(Failure(code, message, details: details, hint: hint))
    }
}

/// What a destructive route says about itself when called without `confirm` (section 4): sentences, the dry-run plan, and how to undo.
public struct ConfirmationPlan {
    public var effects: [String]
    public var plan: JSONValue
    public var undo: String?
    public init(effects: [String], plan: JSONValue = [:], undo: String? = nil) { self.effects = effects; self.plan = plan; self.undo = undo }
}

/// One route of a module.
public struct Route {
    public var method: String
    /// `/v2/workspaces/{ref}/run`. `{name}` captures a (percent-decoded) segment. A segment like `workspaces:export` is a literal.
    public var pattern: String
    public var tier: Tier
    /// Raises the tier for a particular request (an import with `onConflict: replace` that overwrites is destructive).
    public var escalate: ((RouteContext) -> Tier)?
    /// What the user sees when a destructive route is called without `confirm`.
    public var confirmPlan: ((RouteContext) -> ConfirmationPlan)?
    /// Returns a job (202). Gains `Idempotency-Key` handling.
    public var async: Bool
    /// Accepts `?dryRun=true` and then changes nothing.
    public var dryRun: Bool
    /// Honours `If-Match` against the config revision.
    public var ifMatch: Bool
    /// Replies carry the config revision as an `ETag`.
    public var etag: Bool
    /// The top-level request body members this route accepts. Anything else is `invalid-argument`. `["*"]` accepts any member.
    public var body: [String]
    /// A body must be present (an object) for this route.
    public var bodyRequired: Bool
    public var handler: (RouteContext) -> HandlerResult

    public init(_ method: String, _ pattern: String, tier: Tier = .safe, async: Bool = false, dryRun: Bool = false, ifMatch: Bool = false, etag: Bool = false,
                body: [String] = [], bodyRequired: Bool = false, escalate: ((RouteContext) -> Tier)? = nil, confirmPlan: ((RouteContext) -> ConfirmationPlan)? = nil,
                handler: @escaping (RouteContext) -> HandlerResult) {
        self.method = method; self.pattern = pattern; self.tier = tier; self.async = async; self.dryRun = dryRun; self.ifMatch = ifMatch; self.etag = etag
        self.body = body; self.bodyRequired = bodyRequired; self.escalate = escalate; self.confirmPlan = confirmPlan; self.handler = handler
    }

    /// The route template without parameter names, for logs (never the path).
    public var template: String { pattern }
}

/// An argument of a legacy RPC command, typed (`GET /v2/commands`).
public struct CommandArg: Equatable, Sendable {
    public enum ArgType: String, Sendable { case string, number, integer, boolean, any }
    public var name: String, type: ArgType, required: Bool
    public var allowed: [String]?, min: Double?, max: Double?
    public var summary: String
    public init(_ name: String, _ type: ArgType, required: Bool = false, allowed: [String]? = nil, min: Double? = nil, max: Double? = nil, summary: String = "") {
        self.name = name; self.type = type; self.required = required; self.allowed = allowed; self.min = min; self.max = max; self.summary = summary
    }
    public var json: JSONValue {
        var o: [String: JSONValue] = ["name": .string(name), "type": .string(type.rawValue), "required": .bool(required), "description": .string(summary)]
        if let allowed { o["enum"] = .array(allowed.map { .string($0) }) }
        if let min { o["min"] = .number(min) }
        if let max { o["max"] = .number(max) }
        return .object(o)
    }
}

public struct ModuleFeature: Equatable, Sendable {
    public var available: Bool
    public var reason: String?
    public var mode: String?
    public init(available: Bool, reason: String? = nil, mode: String? = nil) { self.available = available; self.reason = reason; self.mode = mode }
    public var json: JSONValue {
        var o: [String: JSONValue] = ["available": .bool(available)]
        if let reason { o["reason"] = .string(reason) }
        if let mode { o["mode"] = .string(mode) }
        return .object(o)
    }
}

/// What a module says about itself in `/v2/capabilities`.
public struct ModuleCapabilities: Sendable {
    public var area: ModuleFeature
    public var features: [String: ModuleFeature]
    public init(area: ModuleFeature, features: [String: ModuleFeature] = [:]) { self.area = area; self.features = features }
}

public enum DoctorStatus: String, Sendable { case pass, warn, fail, skip }

/// One check of `/v2/doctor` (schema `resources.schema.json#/$defs/doctor`).
public struct DoctorResult: Sendable {
    public var id: String
    public var status: DoctorStatus
    public var title: String
    public var message: String?
    public var details: JSONValue?
    public var hint: String?
    public var command: String?
    public var openPane: String?
    public init(_ id: String, _ status: DoctorStatus, _ title: String, message: String? = nil, details: JSONValue? = nil, hint: String? = nil, command: String? = nil, openPane: String? = nil) {
        self.id = id; self.status = status; self.title = title; self.message = message; self.details = details; self.hint = hint; self.command = command; self.openPane = openPane
    }
    public var json: JSONValue {
        var o: [String: JSONValue] = ["id": .string(id), "status": .string(status.rawValue), "title": .string(title), "origin": "server"]
        if let message { o["message"] = .string(message) }
        if let details { o["details"] = details }
        if hint != nil || command != nil || openPane != nil {
            var r: [String: JSONValue] = [:]
            if let hint { r["hint"] = .string(hint) }
            if let command { r["command"] = .string(command) }
            if let openPane { r["openPane"] = .string(openPane) }
            o["remediation"] = .object(r)
        }
        return .object(o)
    }
}

/// A server-side doctor check a module registers. It never asks for a permission and never changes anything.
public struct DoctorCheck {
    public var id: String
    public var run: (AutomationServices) -> DoctorResult
    public init(_ id: String, run: @escaping (AutomationServices) -> DoctorResult) { self.id = id; self.run = run }
}

/// What one feature area hands the core (docs/cli-api-v2.md section 15.1): its routes, commands, job kinds, events, schemas, capabilities and
/// doctor checks. Registering a module is one line in `AutomationModules.swift`; nothing in the core changes.
public struct ModuleDescriptor {
    public var id: String
    public var routes: [Route]
    /// Typed RPC commands for `/v2/commands` that this module adds beyond the legacy 50 (usually none).
    public var commands: [CommandDescriptor]
    public var jobKinds: [String]
    /// Event types this module raises (documentation and `/v2/capabilities`).
    public var events: [String]
    /// Names `GET /v2/schema/{name}` may serve for this module.
    public var schemas: [String]
    public var capabilities: (AutomationServices) -> ModuleCapabilities
    public var doctorChecks: [DoctorCheck]
    /// The CLI and settings fragments this module owns (file names under docs/schemas).
    public var cliFragments: [String]
    public var settingsFragments: [String]

    public init(id: String, routes: [Route] = [], commands: [CommandDescriptor] = [], jobKinds: [String] = [], events: [String] = [], schemas: [String] = [],
                capabilities: @escaping (AutomationServices) -> ModuleCapabilities = { _ in ModuleCapabilities(area: ModuleFeature(available: true)) },
                doctorChecks: [DoctorCheck] = [], cliFragments: [String] = [], settingsFragments: [String] = []) {
        self.id = id; self.routes = routes; self.commands = commands; self.jobKinds = jobKinds; self.events = events; self.schemas = schemas
        self.capabilities = capabilities; self.doctorChecks = doctorChecks; self.cliFragments = cliFragments; self.settingsFragments = settingsFragments
    }

    /// A module that is registered but not built yet: no routes, `available: false`.
    public static func stub(_ id: String, reason: String = "Not available in this build yet.", features: [String: ModuleFeature] = [:]) -> ModuleDescriptor {
        ModuleDescriptor(id: id, capabilities: { _ in ModuleCapabilities(area: ModuleFeature(available: false, reason: reason), features: features) })
    }
}

/// A typed RPC command descriptor for `/v2/commands`.
public struct CommandDescriptor: Equatable, Sendable {
    public var id: String, title: String, tier: Tier, summary: String
    public var args: [CommandArg]
    public init(id: String, title: String, tier: Tier, summary: String, args: [CommandArg] = []) { self.id = id; self.title = title; self.tier = tier; self.summary = summary; self.args = args }
    public var json: JSONValue {
        ["id": .string(id), "title": .string(title), "tier": .string(tier.rawValue), "summary": .string(summary), "args": .array(args.map(\.json))]
    }
}

/// The area (module) ids of docs/cli-api-v2.md section 15.2. The registry checks it lists every one.
public enum AutomationAreas {
    public static let all = ["core", "settings", "workspaces", "macros", "devices", "windows", "diagnostics", "extras"]
}
