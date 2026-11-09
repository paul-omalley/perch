import Foundation

/// The `extras` module (docs/cli-api-v2.md section 9.1): Keep Awake schedules and status, backups, sync, history snapshots, health, Home quick actions, Mirror
/// cameras and the break timer. The routes and every rule are pure; the platform host (`ExtrasHost`) does the system calls. With no host the module is a stub that reports
/// `available: false`, which is what the conformance suite's default fixture and a build without these features get.
public enum ExtrasModule {
    public static func descriptor(host: ExtrasHost? = nil) -> ModuleDescriptor {
        guard let host else { return ModuleDescriptor.stub("extras", reason: "The extras area is not built yet.", features: [:]) }
        let impl = ExtrasRoutes(host: host)
        return ModuleDescriptor(
            id: "extras", routes: impl.routes(),
            jobKinds: ["backup.create", "backup.restore", "sync.now", "history.restore"],
            events: ["home.changed", "sync.changed", "backup.created"],
            capabilities: { _ in
                var features: [String: ModuleFeature] = [:]
                for name in ExtrasRoutes.featureNames {
                    if let why = host.unavailable[name] { features["extras.\(name)"] = ModuleFeature(available: false, reason: why) }
                    else { features["extras.\(name)"] = ModuleFeature(available: true) }
                }
                return ModuleCapabilities(area: ModuleFeature(available: true), features: features)
            },
            cliFragments: ["extras.json"])
    }
}

/// What the routes need, kept apart so the tests can drive it with a fake host.
final class ExtrasRoutes {
    let host: ExtrasHost
    init(host: ExtrasHost) { self.host = host }

    static let featureNames = ["keepAwake", "backup", "sync", "history", "health", "home", "mirror", "breakTimer"]

    func routes() -> [Route] {
        let scheduleBody = ["text", "days", "from", "to", "enabled"]
        return [
            // Keep Awake
            Route("GET", "/v2/keep-awake", handler: keepAwakeStatus),
            Route("GET", "/v2/keep-awake/schedules", etag: true, handler: scheduleList),
            Route("POST", "/v2/keep-awake/schedules", tier: .guarded, dryRun: true, ifMatch: true, body: scheduleBody, bodyRequired: true, handler: scheduleAdd),
            Route("PATCH", "/v2/keep-awake/schedules/{id}", tier: .guarded, dryRun: true, ifMatch: true, body: ["days", "from", "to", "enabled"], bodyRequired: true, handler: scheduleSet),
            Route("DELETE", "/v2/keep-awake/schedules/{id}", tier: .guarded, dryRun: true, ifMatch: true, handler: scheduleRemove),
            // Backup
            Route("GET", "/v2/backups", handler: backupList),
            Route("GET", "/v2/backups/{ref}", handler: backupShow),
            Route("POST", "/v2/backups", tier: .guarded, async: true, body: [], handler: backupCreate),
            Route("POST", "/v2/backups/{ref}/restore", tier: .destructive, async: true, dryRun: true, body: [],
                  confirmPlan: { [unowned self] ctx in self.backupRestoreConfirmation(ctx) }, handler: backupRestore),
            // Sync
            Route("GET", "/v2/sync", handler: syncStatus),
            Route("POST", "/v2/sync:now", tier: .guarded, async: true, body: [], handler: syncNow),
            // History
            Route("GET", "/v2/history", handler: historyList),
            Route("GET", "/v2/history/{device}", handler: historyDevice),
            Route("GET", "/v2/history/{device}/{snapshot}", handler: historyShow),
            Route("POST", "/v2/history/{device}", tier: .guarded, body: ["note"], handler: historySave),
            Route("POST", "/v2/history/{device}/{snapshot}/restore", tier: .destructive, async: true, dryRun: true, body: [],
                  confirmPlan: { [unowned self] ctx in self.historyRestoreConfirmation(ctx) }, handler: historyRestore),
            // Health
            Route("GET", "/v2/health", handler: healthList),
            Route("GET", "/v2/health/{device}", handler: healthShow),
            // Home
            Route("GET", "/v2/home/quick-actions", etag: true, handler: homeShow),
            Route("PUT", "/v2/home/quick-actions", tier: .guarded, dryRun: true, ifMatch: true, etag: true, body: ["ids"], bodyRequired: true, handler: homeSet),
            Route("POST", "/v2/home/quick-actions:reset", tier: .guarded, dryRun: true, ifMatch: true, body: [], handler: homeReset),
            // Mirror and the break timer
            Route("GET", "/v2/mirror/cameras", handler: mirrorCameras),
            Route("GET", "/v2/break", handler: breakStatus),
        ]
    }

    // MARK: Helpers shared by the feature files

    func source(_ ctx: RouteContext) -> String { ctx.headers["x-perch-client"] == "cli" ? "cli" : "api" }

    /// The refusal for a feature this build does not have.
    func unavailable(_ feature: String, _ ctx: RouteContext) -> Failure? {
        guard let why = host.unavailable[feature] else { return nil }
        return Failure.unsupported(feature: "extras.\(feature)", platform: ctx.host.platform, reason: why)
    }

    /// `{items, next?}` with `limit` and `cursor` (an offset) from the query.
    func page(_ ctx: RouteContext, _ items: [JSONValue], extra: [String: JSONValue] = [:]) -> HandlerResult {
        var limit = 200
        if let l = ctx.query["limit"] {
            guard let n = Int(l), (1...1000).contains(n) else { return .failure(.invalid("limit is a whole number from 1 to 1000.", reason: "out-of-range", member: "limit")) }
            limit = n
        }
        var start = 0
        if let c = ctx.query["cursor"] {
            guard let n = Int(c), n >= 0 else { return .failure(.invalid("cursor is the value a previous reply gave as next.", reason: "bad-cursor", member: "cursor")) }
            start = n
        }
        let slice = Array(items.dropFirst(start).prefix(limit))
        var o = extra
        o["items"] = .array(slice)
        if start + limit < items.count { o["next"] = .string(String(start + limit)) }
        return .ok(.object(o))
    }

    func iso(_ date: Date?, _ ctx: RouteContext) -> JSONValue { date.map { .string(ctx.clock.iso($0)) } ?? .null }

    func timeBusy() -> Failure { .busy("Perch's main thread did not answer in time.") }

    func plural(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

    /// The calendar a schedule's "now" is read in: the host clock's time zone.
    func calendar(_ ctx: RouteContext) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = ctx.clock.timeZone
        return c
    }

    /// The text of a body member that must be a non-empty string, or the failure for it.
    func text(_ body: JSONValue, _ member: String) -> Result<String?, Failure> {
        guard let v = body[member] else { return .success(nil) }
        guard let s = v.asString else { return .failure(.invalid("\(member) must be text.", reason: "wrong-type", member: member)) }
        return .success(s)
    }
}
