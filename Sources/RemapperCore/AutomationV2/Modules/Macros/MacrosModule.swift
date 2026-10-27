import Foundation

/// The `macros` module (docs/cli-api-v2.md sections 9, 10 and 13): Perch's own macros (list, show, create, update, rename, duplicate, delete, validate, export, import, run as a job,
/// stop, status) and the keyboard macros of VIA and Vial boards (read-only). It works on the shared file format's JSON through `MacrosHost`, so it never touches the app.
public enum MacrosModule {
    /// A module that is registered but has no host behind it (the pure core on its own): only reports `available: false` in /v2/capabilities.
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor.stub("macros", reason: "The macros area is not built yet.", features: features)
    }

    static let features: [String: ModuleFeature] = [
        "vialMacroWrite": ModuleFeature(available: false, reason: KeyboardMacroApi.writeReason),
        "keyboardMacroWrite": ModuleFeature(available: false, reason: KeyboardMacroApi.writeReason),
        "macroRecord": ModuleFeature(available: false, reason: "Recording needs a person and an OS permission: record in the Macros page."),
    ]

    public static func make(host: MacrosHost) -> ModuleDescriptor {
        let r = MacrosRoutes(host: host)
        return ModuleDescriptor(id: "macros", routes: r.routes(), jobKinds: ["macro.run"], events: ["macro.changed"], schemas: ["macros"],
                                capabilities: { _ in ModuleCapabilities(area: ModuleFeature(available: true), features: features) }, cliFragments: ["macros.json"])
    }
}

/// The throttle of a run's progress: the first step is always reported, then at most four updates a second, so a fast loop cannot flood the event stream.
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Date?
    private let clock: AutomationClock
    private let interval: TimeInterval
    init(clock: AutomationClock, interval: TimeInterval = 0.25) { self.clock = clock; self.interval = interval }
    func allow() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = clock.now()
        if let last, now.timeIntervalSince(last) < interval { return false }
        last = now
        return true
    }
}

final class MacrosRoutes {
    let host: MacrosHost
    init(host: MacrosHost) { self.host = host }

    /// Members a macro body may carry that only exist in what `show` prints: accepted and left out, so a shown macro can be sent back.
    static let readOnlyMembers = ["id", "bindingCount", "problems", "running", "containsSensitive"]
    static let definition = ["name", "mode", "repeatCount", "gapMs", "ifRunning", "steps"]
    static let undoText = "Click Undo in the Perch window within 10 seconds (it is offered while the Perch window is open)."

    func source(_ ctx: RouteContext) -> String { ctx.headers["x-perch-client"] == "cli" ? "cli" : "api" }

    // MARK: Routes

    func routes() -> [Route] {
        var list: [Route] = []
        list.append(Route("GET", "/v2/macros", handler: self.list))
        list.append(Route("POST", "/v2/macros", tier: .guarded, dryRun: true, ifMatch: true, etag: true, body: Self.definition + Self.readOnlyMembers, handler: self.create))
        list.append(Route("GET", "/v2/macros:status", handler: self.status))
        list.append(Route("GET", "/v2/macros:export", tier: .safe, escalate: { $0.queryBool("includeSensitive") ? .guarded : .safe }, handler: self.export))
        list.append(Route("POST", "/v2/macros:validate", body: ["macro"], bodyRequired: true, handler: self.validate))
        list.append(Route("POST", "/v2/macros:stop-all", tier: .guarded, handler: self.stopAll))
        list.append(Route("POST", "/v2/macros:import", tier: .guarded, dryRun: true, ifMatch: true, body: ["file", "onConflict", "allowRedacted", "dryRun"], bodyRequired: true,
                          escalate: { [unowned self] ctx in self.importTier(ctx) }, confirmPlan: { [unowned self] ctx in self.importConfirmation(ctx) }, handler: self.importMacros))
        list.append(Route("GET", "/v2/macros/{ref}", etag: true, handler: self.show))
        list.append(Route("PATCH", "/v2/macros/{ref}", tier: .guarded, dryRun: true, ifMatch: true, etag: true, body: Self.definition + ["ops"] + Self.readOnlyMembers, handler: self.update))
        list.append(Route("DELETE", "/v2/macros/{ref}", tier: .destructive, dryRun: true, ifMatch: true, confirmPlan: { [unowned self] ctx in self.deleteConfirmation(ctx) }, handler: self.delete))
        list.append(Route("POST", "/v2/macros/{ref}/duplicate", tier: .guarded, dryRun: true, ifMatch: true, etag: true, body: ["name"], handler: self.duplicate))
        list.append(Route("POST", "/v2/macros/{ref}/run", tier: .guarded, async: true, dryRun: true, handler: self.run))
        list.append(Route("POST", "/v2/macros/{ref}/stop", tier: .guarded, handler: self.stop))
        list.append(Route("GET", "/v2/keyboards", handler: self.keyboardList))
        list.append(Route("GET", "/v2/keyboards/{board}/macros", handler: self.keyboardSlots))
        list.append(Route("GET", "/v2/keyboards/{board}/macros:export", tier: .safe, escalate: { $0.queryBool("includeSensitive") ? .guarded : .safe }, handler: self.keyboardExport))
        list.append(Route("GET", "/v2/keyboards/{board}/macros/{slot}", handler: self.keyboardSlot))
        list.append(Route("PUT", "/v2/keyboards/{board}/macros/{slot}", tier: .guarded, body: ["*"], handler: self.keyboardWrite))
        list.append(Route("POST", "/v2/keyboards/{board}/macros:import", tier: .guarded, body: ["*"], handler: self.keyboardWrite))
        return list
    }

    // MARK: Looking things up

    func load() -> Result<[JSONValue], Failure> { host.macros() }

    func find(_ ctx: RouteContext, in list: [JSONValue], ref: String? = nil) -> Result<(JSONValue, RefMatch), Failure> {
        switch ctx.resolve(kind: "macro", ref: ref ?? ctx.params["ref"] ?? "", in: MacroApi.candidates(list)) {
        case .failure(let f): return .failure(f)
        case .success(let (c, m)):
            guard let raw = list.first(where: { ($0["id"]?.asString ?? "") == c.id }) else { return .failure(.notFound(kind: "macro", ref: c.id)) }
            return .success((raw, m))
        }
    }

    static func names(_ list: [JSONValue], except id: String? = nil) -> [String] {
        list.filter { id == nil || MacroApi.fold($0["id"]?.asString ?? "") != MacroApi.fold(id!) }.map { $0["name"]?.asString ?? "" }
    }

    static func bindings(_ counts: [String: Int], _ id: String) -> Int { counts[id.lowercased()] ?? 0 }

    static func sorted(_ list: [JSONValue]) -> [JSONValue] {
        list.sorted { Ref.order(RefCandidate(id: $0["id"]?.asString ?? "", name: $0["name"]?.asString ?? ""), RefCandidate(id: $1["id"]?.asString ?? "", name: $1["name"]?.asString ?? "")) }
    }

    /// The reply of a write that changed a macro: the macro as `show` prints it, with what the call did.
    func reply(_ raw: JSONValue, counts: [String: Int], extras: [String: JSONValue] = [:], dry: Bool, running: Set<String>) -> JSONValue {
        let id = raw["id"]?.asString ?? ""
        var o = MacroApi.view(raw, bindings: Self.bindings(counts, id), running: running.contains(id.lowercased())).asObject ?? [:]
        for (k, v) in extras { o[k] = v }
        if dry { o["dryRun"] = true }
        return .object(o)
    }

    func publish(_ ctx: RouteContext, _ edit: MacroEdit, applied: Bool) {
        guard applied else { return }
        for c in edit.changes {
            ctx.events.publish("macro.changed", ["action": c["action"] ?? .null, "id": c["id"] ?? .null, "name": c["name"] ?? .null,
                                                   "revision": .string(ctx.services.revision.current), "source": .string(source(ctx))])
        }
    }

    func invalid(_ message: String, _ problems: [JSONValue]) -> Failure { .validation(message, problems: problems) }

    func finish(_ ctx: RouteContext, _ result: Result<MacroEdit, Failure>, matched: RefMatch? = nil) -> HandlerResult {
        switch result {
        case .failure(let f): return .failure(f)
        case .success(let edit):
            publish(ctx, edit, applied: !ctx.dryRun && edit.newList != nil)
            return .ok(edit.data, matched: matched)
        }
    }

    // MARK: Reading

    func list(_ ctx: RouteContext) -> HandlerResult {
        switch load() {
        case .failure(let f): return .failure(f)
        case .success(let macros):
            let counts = host.bindingCounts(), running = host.runningIds()
            let limit = min(max(ctx.queryInt("limit") ?? 200, 1), 1000)
            var offset = 0
            if let c = ctx.query["cursor"] { guard let n = Int(c), n >= 0 else { return .failure(.invalid("cursor is from a previous reply.", reason: "wrong-type", member: "cursor")) }; offset = n }
            let sorted = Self.sorted(macros)
            let page = sorted.dropFirst(offset).prefix(limit)
            var data: [String: JSONValue] = ["items": .array(page.map { MacroApi.listEntry($0, bindings: Self.bindings(counts, $0["id"]?.asString ?? ""), running: running.contains(($0["id"]?.asString ?? "").lowercased())) })]
            if offset + limit < sorted.count { data["next"] = .string(String(offset + limit)) }
            return .ok(.object(data))
        }
    }

    func show(_ ctx: RouteContext) -> HandlerResult {
        switch load() {
        case .failure(let f): return .failure(f)
        case .success(let macros):
            switch find(ctx, in: macros) {
            case .failure(let f): return .failure(f)
            case .success(let (raw, m)):
                let id = raw["id"]?.asString ?? ""
                return .ok(MacroApi.view(raw, bindings: Self.bindings(host.bindingCounts(), id), running: host.runningIds().contains(id.lowercased())), matched: m)
            }
        }
    }

    func status(_ ctx: RouteContext) -> HandlerResult {
        var list: [JSONValue] = []
        if case .success(let l) = load() { list = l }
        let jobs = ctx.jobs.list(kind: "macro.run").filter { !$0.state.isFinished }
        let items: [JSONValue] = host.runningIds().sorted().map { id in
            var o: [String: JSONValue] = ["id": .string(id), "name": .string(list.first { ($0["id"]?.asString ?? "").lowercased() == id }?["name"]?.asString ?? "")]
            if let job = jobs.first(where: { ($0.target?.id ?? "").lowercased() == id }) { o["jobId"] = .string(job.jobId) }
            return .object(o)
        }
        return .ok(["count": .num(items.count), "limit": .num(MacroApi.maxConcurrent), "running": .array(items)])
    }

    // MARK: Writing

    func create(_ ctx: RouteContext) -> HandlerResult {
        let body = ctx.body.asObject ?? [:]
        let result = host.edit(source: source(ctx), apply: !ctx.dryRun) { [self] list, counts in
            var problems: [JSONValue] = []
            guard let built = MacroApi.build(body: body, base: nil, taken: Self.names(list), id: host.newMacroId(), defaultName: "New macro", problems: &problems) else {
                return .failure(invalid("That macro is not valid.", problems))
            }
            let raw = JSONValue.object(built)
            return .success(MacroEdit(newList: list + [raw], data: reply(raw, counts: counts, dry: ctx.dryRun, running: []), changes: [["action": "create", "id": built["id"] ?? .null, "name": built["name"] ?? .null]]))
        }
        return finish(ctx, result)
    }

    func update(_ ctx: RouteContext) -> HandlerResult {
        var body = ctx.body.asObject ?? [:]
        for k in Self.readOnlyMembers where k != "id" { body[k] = nil }
        let givenId = body["id"]?.asString
        body["id"] = nil
        if body["steps"] != nil && body["ops"] != nil { return .failure(.invalid("Send steps (replace them all) or ops (edit them), not both.", reason: "conflicting-members", member: "ops")) }
        var matched: RefMatch?
        let result = host.edit(source: source(ctx), apply: !ctx.dryRun) { [self] list, counts in
            switch find(ctx, in: list) {
            case .failure(let f): return .failure(f)
            case .success(let (raw, m)):
                matched = m
                let id = raw["id"]?.asString ?? ""
                if let givenId, MacroApi.fold(givenId) != MacroApi.fold(id) {
                    return .failure(invalid("The id in the body is not this macro's.", [Failure.problem(path: "id", code: "id-mismatch", message: "A macro's id cannot be changed.")]))
                }
                var problems: [JSONValue] = []
                let base = MacroApi.canonicalWithExtras(raw.asObject ?? [:])
                var definition = body
                definition["ops"] = nil
                guard var built = MacroApi.build(body: definition, base: base, taken: Self.names(list, except: id), id: id, defaultName: "", problems: &problems) else {
                    return .failure(invalid("That macro is not valid.", problems))
                }
                if let ops = body["ops"] {
                    guard let opList = ops.asArray else { return .failure(invalid("That macro is not valid.", [Failure.problem(path: "ops", code: "wrong-type", message: "\"ops\" is a list of edits.")])) }
                    guard let steps = MacroApi.applyOps(opList, to: base["steps"]?.asArray ?? [], problems: &problems) else { return .failure(invalid("Those edits are not valid.", problems)) }
                    guard steps.count <= MacroApi.maxSteps else {
                        return .failure(invalid("Those edits are not valid.", [Failure.problem(path: "ops", code: "too-many", message: "A macro can have at most \(MacroApi.maxSteps) steps.", max: Double(MacroApi.maxSteps))]))
                    }
                    built["steps"] = .array(steps)
                }
                let newRaw = JSONValue.object(built)
                let changed = built.keys.filter { built[$0] != base[$0] }.sorted()
                var out = list
                if let at = out.firstIndex(where: { ($0["id"]?.asString ?? "") == id }), !changed.isEmpty { out[at] = newRaw }
                let action = changed == ["name"] ? "rename" : "update"
                var extras: [String: JSONValue] = ["changed": .array(changed.map { .string($0) })]
                if changed.contains("name") { extras["previousName"] = raw["name"] ?? .null }
                return .success(MacroEdit(newList: changed.isEmpty ? nil : out, data: reply(newRaw, counts: counts, extras: extras, dry: ctx.dryRun, running: host.runningIds()),
                                          changes: changed.isEmpty ? [] : [["action": .string(action), "id": .string(id), "name": built["name"] ?? .null]]))
            }
        }
        return finish(ctx, result, matched: matched)
    }

    func duplicate(_ ctx: RouteContext) -> HandlerResult {
        let body = ctx.body.asObject ?? [:]
        var matched: RefMatch?
        let result = host.edit(source: source(ctx), apply: !ctx.dryRun) { [self] list, counts in
            switch find(ctx, in: list) {
            case .failure(let f): return .failure(f)
            case .success(let (raw, m)):
                matched = m
                var problems: [JSONValue] = []
                let base = MacroApi.canonicalWithExtras(raw.asObject ?? [:])
                var definition: [String: JSONValue] = [:]
                if let n = body["name"] { definition["name"] = n }
                guard var built = MacroApi.build(body: definition, base: base, taken: Self.names(list), id: host.newMacroId(), defaultName: "", problems: &problems) else {
                    return .failure(invalid("That name is not valid.", problems))
                }
                if body["name"] == nil {
                    let trimmed = (raw["name"]?.asString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    built["name"] = .string(MacroApi.uniqueName("\(trimmed.isEmpty ? "Macro" : trimmed) copy", taken: Self.names(list)))
                }
                let copy = JSONValue.object(built)
                var out = list
                let at = out.firstIndex(where: { ($0["id"]?.asString ?? "") == (raw["id"]?.asString ?? "") }).map { $0 + 1 } ?? out.count
                out.insert(copy, at: at)
                return .success(MacroEdit(newList: out, data: reply(copy, counts: counts, extras: ["source": ["id": raw["id"] ?? .null, "name": raw["name"] ?? .null]], dry: ctx.dryRun, running: []),
                                          changes: [["action": "create", "id": built["id"] ?? .null, "name": built["name"] ?? .null]]))
            }
        }
        return finish(ctx, result, matched: matched)
    }

    /// What a delete does (and what a dry run, and the confirmation's `plan`, say it would do).
    func deleteData(_ raw: JSONValue, counts: [String: Int], dry: Bool) -> [String: JSONValue] {
        let id = raw["id"]?.asString ?? "", name = raw["name"]?.asString ?? ""
        var data: [String: JSONValue] = ["deleted": ["id": .string(id), "name": .string(name)], "bindingCount": .num(Self.bindings(counts, id)),
                                         "stopsRunning": .bool(host.runningIds().contains(id.lowercased())), "undo": .string(Self.undoText)]
        if dry { data["dryRun"] = true }
        return data
    }

    func deleteConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        guard case .success(let list) = load(), case .success(let (raw, _)) = find(ctx, in: list) else { return ConfirmationPlan(effects: ["Deletes the macro."], plan: [:], undo: Self.undoText) }
        let name = raw["name"]?.asString ?? "", id = raw["id"]?.asString ?? ""
        let counts = host.bindingCounts()
        let n = Self.bindings(counts, id)
        var effects = ["Deletes the macro \"\(name)\" and its \(raw["steps"]?.asArray?.count ?? 0) steps."]
        if n > 0 { effects.append("\(n) binding\(n == 1 ? "" : "s") that run it stay and show \"Macro not found\" until another macro is chosen.") }
        if host.runningIds().contains(id.lowercased()) { effects.append("It is playing now, and is stopped.") }
        return ConfirmationPlan(effects: effects, plan: .object(deleteData(raw, counts: counts, dry: true)), undo: Self.undoText)
    }

    func delete(_ ctx: RouteContext) -> HandlerResult {
        var matched: RefMatch?
        let result = host.edit(source: source(ctx), apply: !ctx.dryRun) { [self] list, counts in
            switch find(ctx, in: list) {
            case .failure(let f): return .failure(f)
            case .success(let (raw, m)):
                matched = m
                let id = raw["id"]?.asString ?? "", name = raw["name"]?.asString ?? ""
                let n = Self.bindings(counts, id)
                let label = name.isEmpty ? "the macro" : "\"\(name)\""
                return .success(MacroEdit(newList: list.filter { ($0["id"]?.asString ?? "") != id }, data: .object(deleteData(raw, counts: counts, dry: ctx.dryRun)),
                                          undoMessage: "Deleted \(label)" + (n == 0 ? "" : ", used by \(n)"), stop: [id], changes: [["action": "delete", "id": .string(id), "name": .string(name)]]))
            }
        }
        return finish(ctx, result, matched: matched)
    }

    func validate(_ ctx: RouteContext) -> HandlerResult {
        guard let macro = ctx.body["macro"], var body = macro.asObject else {
            return .failure(.invalid("Send {\"macro\": {...}}.", reason: "wrong-type", member: "macro"))
        }
        var problems: [JSONValue] = []
        for key in body.keys.sorted() where !Self.definition.contains(key) && !Self.readOnlyMembers.contains(key) {
            problems.append(Failure.problem(path: "macro.\(key)", code: "unknown-member", message: "A macro has no \"\(key)\"."))
        }
        for k in Self.readOnlyMembers { body[k] = nil }
        var inner: [JSONValue] = []
        let built = MacroApi.build(body: body, base: nil, taken: [], id: "", defaultName: "New macro", problems: &inner)
        problems += inner.map { p in
            var o = p.asObject ?? [:]
            o["path"] = .string("macro." + (o["path"]?.asString ?? ""))
            return .object(o)
        }
        var data: [String: JSONValue] = ["valid": .bool(problems.isEmpty), "problems": .array(problems), "warnings": []]
        if problems.isEmpty, var built {
            built["id"] = .string("")
            data["warnings"] = .array(MacroApi.problems(.object(built)).map { .string($0) })
            var shown = MacroApi.canonicalWithExtras(built); shown["id"] = nil
            data["macro"] = .object(shown)
        }
        return .ok(.object(data))
    }

    // MARK: Export and import

    func export(_ ctx: RouteContext) -> HandlerResult {
        switch load() {
        case .failure(let f): return .failure(f)
        case .success(let macros):
            var chosen = Self.sorted(macros)
            if let ids = ctx.query["ids"], !ids.isEmpty {
                var picked: [JSONValue] = []
                for part in ids.split(separator: ",").map({ String($0).trimmingCharacters(in: .whitespaces) }).filter({ !$0.isEmpty }) {
                    switch find(ctx, in: macros, ref: part) {
                    case .failure(let f): return .failure(f)
                    case .success(let (raw, _)): if !picked.contains(where: { $0["id"] == raw["id"] }) { picked.append(raw) }
                    }
                }
                chosen = picked
            }
            return .ok(MacroApi.exportFile(items: chosen, includeSensitive: ctx.queryBool("includeSensitive"), app: "Perch", version: ctx.host.appVersion, platform: ctx.host.platform, exportedAt: ctx.clock.isoNow()))
        }
    }

    struct ImportOptions { var file: JSONValue; var onConflict: String; var allowRedacted: Bool; var dry: Bool }

    func importOptions(_ ctx: RouteContext) -> Result<ImportOptions, Failure> {
        guard let file = ctx.body["file"] else { return .failure(.invalid("Send {\"file\": <export file>}.", reason: "missing-member", member: "file")) }
        let policy = ctx.body["onConflict"]?.asString ?? "skip"
        guard ["skip", "replace", "rename"].contains(policy) else {
            return .failure(.validation("onConflict is skip, replace or rename.", problems: [Failure.problem(path: "onConflict", code: "not-allowed", message: "Not a conflict policy.", allowed: ["skip", "replace", "rename"])]))
        }
        if let a = ctx.body["allowRedacted"], a.asBool == nil { return .failure(.invalid("allowRedacted is true or false.", reason: "wrong-type", member: "allowRedacted")) }
        return .success(ImportOptions(file: file, onConflict: policy, allowRedacted: ctx.body["allowRedacted"]?.asBool ?? false, dry: ctx.dryRun || ctx.body["dryRun"]?.asBool == true))
    }

    func importPlan(_ ctx: RouteContext) -> Result<MacroApi.ImportOutcome, Failure> {
        switch importOptions(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let o):
            switch load() {
            case .failure(let f): return .failure(f)
            case .success(let list): return MacroApi.planImport(file: o.file, onConflict: o.onConflict, allowRedacted: o.allowRedacted, existing: list, newId: { self.host.newMacroId() })
            }
        }
    }

    func importTier(_ ctx: RouteContext) -> Tier {
        guard case .success(let o) = importOptions(ctx), !o.dry, o.onConflict == "replace", case .success(let plan) = importPlan(ctx) else { return .guarded }
        return plan.replaced.isEmpty ? .guarded : .destructive
    }

    func importConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        guard case .success(let plan) = importPlan(ctx) else { return ConfirmationPlan(effects: ["Replaces existing macros."], plan: [:], undo: Self.undoText) }
        let names = plan.replaced.map { "\"\($0.name)\"" }.joined(separator: ", ")
        return ConfirmationPlan(effects: ["Replaces \(plan.replaced.count) existing macro\(plan.replaced.count == 1 ? "" : "s"): \(names)."], plan: .object(importData(plan, dry: true)), undo: Self.undoText)
    }

    /// What an import does (and what a dry run, and the confirmation's `plan`, say it would do).
    func importData(_ plan: MacroApi.ImportOutcome, dry: Bool) -> [String: JSONValue] {
        var data: [String: JSONValue] = ["plan": .array(plan.plan), "summary": plan.summary]
        if dry { data["dryRun"] = true }
        if !plan.replaced.isEmpty { data["undo"] = .string(Self.undoText) }
        return data
    }

    func importMacros(_ ctx: RouteContext) -> HandlerResult {
        switch importOptions(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let o):
            let result = host.edit(source: source(ctx), apply: !o.dry) { [self] list, _ in
                switch MacroApi.planImport(file: o.file, onConflict: o.onConflict, allowRedacted: o.allowRedacted, existing: list, newId: { self.host.newMacroId() }) {
                case .failure(let f): return .failure(f)
                case .success(let plan):
                    let data = importData(plan, dry: o.dry)
                    let label = "Replaced \(plan.replaced.count) macro\(plan.replaced.count == 1 ? "" : "s") from an import"
                    return .success(MacroEdit(newList: plan.wouldChange ? plan.newList : nil, data: .object(data), undoMessage: plan.replaced.isEmpty ? nil : label,
                                              stop: plan.replaced.map(\.id), changes: plan.changes))
                }
            }
            switch result {
            case .failure(let f): return .failure(f)
            case .success(let edit):
                publish(ctx, edit, applied: !o.dry && edit.newList != nil)
                return .ok(edit.data)
            }
        }
    }

    // MARK: Running

    /// The active API job that is playing this macro, if there is one.
    func activeJob(_ ctx: RouteContext, _ id: String) -> Job? {
        let lower = id.lowercased()
        return ctx.jobs.list(kind: "macro.run").first { !$0.state.isFinished && ($0.target?.id ?? "").lowercased() == lower }
    }

    func run(_ ctx: RouteContext) -> HandlerResult {
        switch load() {
        case .failure(let f): return .failure(f)
        case .success(let macros):
            switch find(ctx, in: macros) {
            case .failure(let f): return .failure(f)
            case .success(let (raw, matched)):
                let id = raw["id"]?.asString ?? "", name = raw["name"]?.asString ?? ""
                let steps = raw["steps"]?.asArray ?? []
                let playing = host.runningIds()
                var reasons: [String] = []
                if !steps.prefix(MacroApi.maxSteps).contains(where: MacroApi.plays) { reasons.append("none-of-the-steps-can-play") }
                if playing.contains(id.lowercased()) { reasons.append("already-playing") } else if playing.count >= MacroApi.maxConcurrent { reasons.append("too-many-running") }
                if ctx.dryRun {
                    return .ok(["macro": ["id": .string(id), "name": .string(name)], "canRun": .bool(reasons.isEmpty), "reasons": .array(reasons.map { .string($0) }),
                                "stepCount": .num(min(steps.count, MacroApi.maxSteps)), "mode": .string(MacroApi.canonical(raw)["mode"]?.asString ?? "once"),
                                "running": .num(playing.count), "limit": .num(MacroApi.maxConcurrent), "dryRun": true], matched: matched)
                }
                if reasons.contains("none-of-the-steps-can-play") {
                    return .failure(.validation("None of this macro's steps can play.", problems: [Failure.problem(path: "steps", code: "nothing-to-play", message: "Add a step that does something.")]))
                }
                if reasons.contains("already-playing") {
                    var d: [String: JSONValue] = ["macro": ["id": .string(id), "name": .string(name)]]
                    if let j = activeJob(ctx, id) { d["jobId"] = .string(j.jobId) }
                    return .failure(Failure(.busy, "The macro \"\(name)\" is already playing.", details: .object(d), hint: "Stop it first: perch macro stop."))
                }
                if reasons.contains("too-many-running") {
                    return .failure(Failure(.busy, "Too many macros are running.", details: ["limit": .num(MacroApi.maxConcurrent)], hint: "Wait for one to finish, or stop them: perch macro stop-all."))
                }
                let handle: JobHandle
                switch ctx.jobs.begin(kind: "macro.run", target: JobTarget(kind: "macro", id: id, name: name)) {
                case .failure(let f): return .failure(f)
                case .success(let h): handle = h
                }
                handle.start()
                handle.onCancel { [host] in _ = host.stopRun(id: id) }
                let throttle = ProgressThrottle(clock: ctx.clock)
                let stepCount = min(steps.count, MacroApi.maxSteps)
                let outcome = host.startRun(macro: raw, onStep: { step, of, type in
                    if throttle.allow() { handle.progress(step: step, of: of, label: "step \(step): \(type)") }
                }, onEnd: { ending, passes, ms in
                    let state = ending == "completed" ? "finished" : (ending == "time-limit" ? "time-limit" : "stopped")
                    let result: JSONValue = ["status": "ok", "macro": ["id": .string(id), "name": .string(name)], "state": .string(state), "runs": .num(passes), "steps": .num(stepCount), "durationMs": .num(ms)]
                    if ending == "stopped" { handle.cancelled(result: result) } else { handle.finish(result) }
                })
                switch outcome {
                case .started:
                    if handle.cancelRequested { _ = host.stopRun(id: id) }
                    return ctx.jobReply(handle, matched: matched)
                case .busy:
                    let f = Failure(.busy, "Too many macros are running.", details: ["limit": .num(MacroApi.maxConcurrent)], hint: "Wait for one to finish, or stop them: perch macro stop-all.")
                    handle.fail(f); return .failure(f)
                case .empty:
                    let f = Failure.validation("None of this macro's steps can play.", problems: [Failure.problem(path: "steps", code: "nothing-to-play", message: "Add a step that does something.")])
                    handle.fail(f); return .failure(f)
                case .paused:
                    let f = Failure(.busy, "Perch is paused.", hint: "Resume Perch first: perch perch resume.")
                    handle.fail(f); return .failure(f)
                case .needsPermission(let permission):
                    let f = Failure.permission(permission, message: "Perch needs the \(permission) permission to press keys and click for a macro.", pane: permission == "accessibility" ? "macos:Privacy_Accessibility" : nil,
                                               hint: "Allow Perch in Privacy and Security, then run the macro again.")
                    handle.fail(f); return .failure(f)
                }
            }
        }
    }

    func stop(_ ctx: RouteContext) -> HandlerResult {
        switch load() {
        case .failure(let f): return .failure(f)
        case .success(let macros):
            switch find(ctx, in: macros) {
            case .failure(let f): return .failure(f)
            case .success(let (raw, matched)):
                let id = raw["id"]?.asString ?? ""
                var data: [String: JSONValue] = ["id": .string(id), "name": raw["name"] ?? .null]
                let wasPlaying = host.runningIds().contains(id.lowercased())
                if let job = activeJob(ctx, id) { _ = ctx.jobs.cancel(job.jobId); data["jobId"] = .string(job.jobId) }
                _ = host.stopRun(id: id)
                data["stopped"] = .bool(wasPlaying)
                return .ok(.object(data), matched: matched)
            }
        }
    }

    func stopAll(_ ctx: RouteContext) -> HandlerResult {
        // Counted first: cancelling the API's jobs stops their macros, and the rest are stopped after.
        let playing = host.runningIds().count
        for job in ctx.jobs.list(kind: "macro.run") where !job.state.isFinished { _ = ctx.jobs.cancel(job.jobId) }
        _ = host.stopAllRuns()
        return .ok(["stopped": .num(playing)])
    }

    // MARK: Keyboard macros

    func board(_ ctx: RouteContext) -> Result<(KeyboardBoardInfo, RefMatch), Failure> {
        let boards = host.keyboards()
        switch ctx.resolve(kind: "keyboard", ref: ctx.params["board"] ?? "", in: boards.map { RefCandidate(id: $0.id, name: $0.name) }) {
        case .failure(let f): return .failure(f)
        case .success(let (c, m)): return boards.first { $0.id == c.id }.map { .success(($0, m)) } ?? .failure(.notFound(kind: "keyboard", ref: c.id))
        }
    }

    func keyboardList(_ ctx: RouteContext) -> HandlerResult {
        let sorted = host.keyboards().sorted { Ref.order(RefCandidate(id: $0.id, name: $0.name), RefCandidate(id: $1.id, name: $1.name)) }
        return .ok(["items": .array(sorted.map(KeyboardMacroApi.boardEntry))])
    }

    func keyboardSlots(_ ctx: RouteContext) -> HandlerResult {
        switch board(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let (b, m)): return .ok(KeyboardMacroApi.slotList(b), matched: m)
        }
    }

    func slotNumber(_ text: String, in b: KeyboardBoardInfo) -> Result<Int, Failure> {
        guard let n = Int(text), n >= 0, n < b.slots.count else {
            return .failure(.notFound(kind: "keyboard macro slot", ref: text, hint: b.slots.isEmpty ? "This keyboard's macros have not been read yet." : "Slots are numbered from 0 to \(b.slots.count - 1)."))
        }
        return .success(n)
    }

    func keyboardSlot(_ ctx: RouteContext) -> HandlerResult {
        switch board(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let (b, m)):
            switch slotNumber(ctx.params["slot"] ?? "", in: b) {
            case .failure(let f): return .failure(f)
            case .success(let n): return .ok(KeyboardMacroApi.slotShow(b, slot: n), matched: m)
            }
        }
    }

    func keyboardExport(_ ctx: RouteContext) -> HandlerResult {
        switch board(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let (b, m)):
            var slots: [Int]?
            if let s = ctx.query["slots"], !s.isEmpty {
                var picked: [Int] = []
                for part in s.split(separator: ",").map({ String($0).trimmingCharacters(in: .whitespaces) }) {
                    switch slotNumber(part, in: b) { case .failure(let f): return .failure(f); case .success(let n): if !picked.contains(n) { picked.append(n) } }
                }
                slots = picked
            }
            return .ok(KeyboardMacroApi.exportFile(b, slots: slots, includeSensitive: ctx.queryBool("includeSensitive"), version: ctx.host.appVersion, platform: ctx.host.platform, exportedAt: ctx.clock.isoNow()), matched: m)
        }
    }

    func keyboardWrite(_ ctx: RouteContext) -> HandlerResult {
        switch board(ctx) {
        case .failure(let f): return .failure(f)
        case .success:
            return .failure(Failure(.unsupportedOnPlatform, KeyboardMacroApi.writeReason,
                                    details: ["feature": "keyboardMacroWrite", "platform": .string(ctx.host.platform), "reason": .string(KeyboardMacroApi.writeReason)], hint: "Open Perch, then Keyboards, Macros."))
        }
    }
}
