import Foundation

// Batches, reset, diff, export and import (docs/cli-api-v2.md sections 8.3 and 10).

extension SettingsRoutes {
    // MARK: Evaluating a list of changes

    struct Item {
        var index: Int
        var key: String
        var candidate: Candidate?
        var failure: Failure?
        var previous: JSONValue = .null
        var changed = false
    }

    /// Checks each change of a batch, then reads what they are now in one go. Nothing is written.
    func evaluate(_ changes: [JSONValue], platform: String, coerce: Bool) -> Result<[Item], Failure> {
        var items: [Item] = []
        var seen = Set<SettingRef>()
        for (i, c) in changes.enumerated() {
            var item = Item(index: i, key: c["key"]?.asString ?? "")
            guard let o = c.asObject else { item.failure = .invalid("Each change is an object: {\"key\": ..., \"value\": ...}.", reason: "wrong-type", member: "changes[\(i)]"); items.append(item); continue }
            if let extra = o.keys.sorted().first(where: { !["key", "value", "scope"].contains($0) }) { item.failure = .invalid("Unknown member \"\(extra)\" in a change.", reason: "unknown-member", member: extra); items.append(item); continue }
            guard let key = o["key"]?.asString, !key.isEmpty else { item.failure = .invalid("A change needs a key.", reason: "missing-member", member: "key"); items.append(item); continue }
            guard let value = o["value"] else { item.failure = .invalid("A change needs a value.", reason: "missing-member", member: "value"); items.append(item); continue }
            switch prepare(key: key, value: value, scope: o["scope"], device: nil, coerce: coerce, batch: true, platform: platform) {
            case .failure(let f): item.failure = f
            case .success(let cand):
                if !seen.insert(cand.ref).inserted { item.failure = .invalid("\(cand.d.key) is in the batch more than once.", reason: "duplicate", member: "key") }
                else { item.key = cand.d.key; item.candidate = cand }
            }
            items.append(item)
        }
        let refs = items.compactMap { $0.candidate?.ref }
        switch readings(refs) {
        case .failure(let f): return .failure(f)
        case .success(let rs):
            var n = 0
            for i in items.indices where items[i].candidate != nil {
                let r = rs[n]; n += 1
                let c = items[i].candidate!
                let target = c.value.isNull && !c.d.isNullable ? c.d.defaultValue : c.value
                items[i].previous = r.value
                items[i].changed = !ConfigSettings.same(r.value, target) || (c.ref.device != nil && c.d.inheritsGlobal && !r.isOwn && !c.value.isNull)
                if !c.value.isNull || c.d.isNullable { items[i].candidate?.value = c.value }
            }
            return .success(items)
        }
    }

    func resultJSON(_ item: Item) -> JSONValue {
        var o: [String: JSONValue] = ["key": .string(item.key), "ok": .bool(item.failure == nil)]
        if let f = item.failure { o["error"] = f.json }
        else if let c = item.candidate {
            o["previous"] = item.previous
            o["value"] = c.value.isNull && !c.d.isNullable ? c.d.defaultValue : c.value
            o["changed"] = .bool(item.changed)
            o["scope"] = scopeJSON(c.d, device: c.ref.device)
        }
        return .object(o)
    }

    func wouldChange(_ items: [Item]) -> [JSONValue] {
        items.compactMap { i in
            guard i.failure == nil, i.changed, let c = i.candidate else { return nil }
            return ["key": .string(c.d.key), "scope": scopeJSON(c.d, device: c.ref.device), "from": i.previous, "to": c.value.isNull && !c.d.isNullable ? c.d.defaultValue : c.value]
        }
    }

    func highestTier(_ items: [Item]) -> String { items.compactMap { $0.candidate?.d.tier }.max()?.rawValue ?? "safe" }

    func changesArray(_ ctx: RouteContext) -> Result<[JSONValue], Failure> {
        guard let changes = ctx.body["changes"]?.asArray else { return .failure(.invalid("Send {\"changes\": [{\"key\": ..., \"value\": ...}]}.", reason: "missing-member", member: "changes")) }
        if changes.isEmpty { return .failure(.invalid("changes is empty.", reason: "empty", member: "changes")) }
        if changes.count > 500 { return .failure(.invalid("A batch is at most 500 changes.", reason: "too-many", member: "changes")) }
        return .success(changes)
    }

    // MARK: POST /v2/settings:validate

    func validate(_ ctx: RouteContext) -> HandlerResult {
        let changes: [JSONValue]
        switch changesArray(ctx) { case .failure(let f): return .failure(f); case .success(let c): changes = c }
        switch evaluate(changes, platform: ctx.host.platform, coerce: ctx.queryBool("coerce")) {
        case .failure(let f): return .failure(f)
        case .success(let items):
            return .ok(["valid": .bool(items.allSatisfy { $0.failure == nil }), "results": .array(items.map(resultJSON)), "wouldChange": .array(wouldChange(items)), "tier": .string(highestTier(items))])
        }
    }

    // MARK: POST /v2/settings:apply

    func apply(_ ctx: RouteContext) -> HandlerResult {
        if let m = ctx.body["ifMatch"]?.asString, let f = ctx.services.revision.check(ifMatch: m) { return .failure(f) }
        let changes: [JSONValue]
        switch changesArray(ctx) { case .failure(let f): return .failure(f); case .success(let c): changes = c }
        let items: [Item]
        switch evaluate(changes, platform: ctx.host.platform, coerce: ctx.queryBool("coerce")) { case .failure(let f): return .failure(f); case .success(let x): items = x }
        let failed = items.filter { $0.failure != nil }
        if !failed.isEmpty {
            // One message for what to fix first: a batch that writes a device is a mistake of the request, a refused key is a refusal, the rest are values.
            if let f = failed.compactMap(\.failure).first(where: { $0.code == .invalidArgument }) { return .failure(f) }
            if let f = failed.compactMap(\.failure).first(where: { $0.code == .tierDenied }) { return .failure(f) }
            var problems: [JSONValue] = []
            for i in failed {
                guard let f = i.failure else { continue }
                if f.code == .validationFailed { for p in f.details?["problems"]?.asArray ?? [] { var o = p.asObject ?? [:]; o["path"] = .string("changes[\(i.index)].value"); problems.append(.object(o)) } }
                else { problems.append(Failure.problem(path: "changes[\(i.index)]", code: f.code.rawValue, message: f.message)) }
            }
            return .failure(Failure(.validationFailed, "\(failed.count) of \(items.count) changes cannot be applied, so none were.",
                                    details: ["problems": .array(problems), "results": .array(items.map(resultJSON))], hint: "Nothing was changed."))
        }
        if ctx.dryRun {
            return .ok(["dryRun": true, "valid": true, "results": .array(items.map(resultJSON)), "wouldChange": .array(wouldChange(items)), "tier": .string(highestTier(items))])
        }
        let cands = items.compactMap(\.candidate)
        switch commit(ctx, cands, before: []) {
        case .failure(let f): return .failure(f)
        case .success(let applied):
            let n = applied.filter(\.changed).count
            let rows: [JSONValue] = zip(cands, applied).map { c, a in
                ["key": .string(c.d.key), "scope": scopeJSON(c.d, device: a.ref.device), "previous": a.previous, "value": a.value, "changed": .bool(a.changed)]
            }
            return .ok(["applied": .array(rows), "changed": .num(n), "message": .string(n == 0 ? "Nothing needed changing." : "Changed \(n) setting\(n == 1 ? "" : "s").")])
        }
    }

    // MARK: POST /v2/settings:reset

    struct ResetRequest { var keys: [String] = []; var section: String?; var all = false; var device: String?; var scope: JSONValue? }

    func parseReset(_ ctx: RouteContext) -> Result<ResetRequest, Failure> {
        var r = ResetRequest()
        let b = ctx.body
        if let a = b["all"] { guard let v = a.asBool else { return .failure(.invalid("all is true or false.", reason: "wrong-type", member: "all")) }; r.all = v }
        if let k = b["keys"] {
            guard let list = k.asArray, list.allSatisfy({ $0.asString != nil }) else { return .failure(.invalid("keys is a list of setting keys.", reason: "wrong-type", member: "keys")) }
            r.keys = list.compactMap(\.asString)
        }
        if let k = b["key"] { guard let s = k.asString else { return .failure(.invalid("key is a setting key.", reason: "wrong-type", member: "key")) }; r.keys.append(s) }
        if let s = b["section"] { guard let name = s.asString else { return .failure(.invalid("section is a section name.", reason: "wrong-type", member: "section")) }; r.section = name }
        if let d = b["device"] { guard let s = d.asString else { return .failure(.invalid("device is a device id.", reason: "wrong-type", member: "device")) }; r.device = s }
        if let q = ctx.query["device"] { r.device = r.device ?? q }
        r.scope = b["scope"]
        let given = [r.all, !r.keys.isEmpty, r.section != nil].filter { $0 }.count
        if given != 1 { return .failure(.invalid("Give exactly one of keys, section or all.", reason: "missing-member", member: "keys", hint: "perch setting reset <key>, reset-section <section>, or reset-all.")) }
        if b["keys"]?.asArray?.isEmpty == true && r.keys.isEmpty { return .failure(.invalid("keys is empty.", reason: "empty", member: "keys")) }
        if r.all && (r.device != nil || r.scope != nil) { return .failure(.invalid("Resetting everything is not per device.", reason: "scope", member: "all")) }
        return .success(r)
    }

    func resettable(_ d: SettingDescriptor, platform: String) -> Bool { d.available(on: platform) && !d.secret && !d.readOnly }

    func tierOfReset(_ ctx: RouteContext) -> Tier {
        guard case .success(let r) = parseReset(ctx) else { return .guarded }
        if r.all { return .destructive }
        if let s = r.section { return registry.keys(inSection: s).filter { resettable($0, platform: ctx.host.platform) }.map(\.tier).max() ?? .safe }
        return r.keys.compactMap { registry.find($0)?.tier }.max() ?? .safe
    }

    func resetAllPlan(_ ctx: RouteContext) -> ConfirmationPlan {
        ConfirmationPlan(effects: ["Replaces every setting, button binding, workspace and macro with the defaults."], plan: ["resets": "everything"],
                         undo: host.supportsResetAll ? "A safety copy of the config is saved first (the path is in data.undo)." : nil)
    }

    func reset(_ ctx: RouteContext) -> HandlerResult {
        if let m = ctx.body["ifMatch"]?.asString, let f = ctx.services.revision.check(ifMatch: m) { return .failure(f) }
        let r: ResetRequest
        switch parseReset(ctx) { case .failure(let f): return .failure(f); case .success(let x): r = x }
        let platform = ctx.host.platform
        if r.all {
            guard host.supportsResetAll else { return .failure(Failure.unsupported(feature: "wholeConfigReset", platform: platform, reason: "Resetting the whole config is not built on this platform yet.")) }
            if ctx.dryRun { return .ok(["all": true, "dryRun": true, "message": "Everything would go back to the defaults."]) }
            let undo = host.saveSafetyCopy(label: "reset")
            switch host.resetAll(source: source(ctx)) {
            case .failure(let f): return .failure(f)
            case .success(let extra):
                if !host.raisesConfigEvents { ctx.services.configChanged(keys: ["*"], source: source(ctx)) }
                var o = extra.asObject ?? [:]
                o["all"] = true
                o["message"] = "Everything is back to the defaults."
                o["undo"] = o["undo"] ?? .opt(undo)
                return .ok(.object(o))
            }
        }
        // The keys to put back.
        var cands: [Candidate] = []
        if let section = r.section {
            let inSection = registry.keys(inSection: section)
            guard !inSection.isEmpty else { return .failure(Failure.notFound(kind: "section", ref: section, hint: "perch setting list shows the sections.")) }
            let rows = inSection.filter { resettable($0, platform: platform) }
            guard let first = rows.first else { return .failure(Failure.unsupported(feature: section, platform: platform, reason: "No setting of \(section) can be reset here.")) }
            if r.device != nil && !(first.takesDevice) { return .failure(.invalid("\(section) is not per device.", reason: "scope", member: "device")) }
            if r.device == nil && first.needsDevice { return .failure(.invalid("\(section) is a setting of one device.", reason: "scope", member: "device", hint: "Add --device <id>.")) }
            for d in rows {
                switch prepareReset(key: d.key, scope: r.scope, device: r.device, platform: platform) { case .failure(let f): return .failure(f); case .success(let c): cands.append(c) }
            }
        } else {
            for k in r.keys {
                switch prepareReset(key: k, scope: r.scope, device: r.device, platform: platform) { case .failure(let f): return .failure(f); case .success(let c): cands.append(c) }
            }
        }
        var seen = Set<SettingRef>()
        cands = cands.filter { seen.insert($0.ref).inserted }
        let before: [SettingReading]
        switch readings(cands.map(\.ref)) { case .failure(let f): return .failure(f); case .success(let rs): before = rs }
        let targets = cands.map { $0.value.isNull && !$0.d.isNullable ? $0.d.defaultValue : $0.value }
        if ctx.dryRun {
            let rows: [JSONValue] = cands.indices.map { i in
                ["key": .string(cands[i].d.key), "scope": scopeJSON(cands[i].d, device: cands[i].ref.device), "previous": before[i].value, "value": targets[i], "changed": .bool(!ConfigSettings.same(before[i].value, targets[i]))]
            }
            return .ok(["dryRun": true, "reset": .array(rows), "changed": .num(rows.filter { $0["changed"]?.asBool == true }.count)])
        }
        switch commit(ctx, cands, before: before) {
        case .failure(let f): return .failure(f)
        case .success(let applied):
            let n = applied.filter(\.changed).count
            let rows: [JSONValue] = zip(cands, applied).map { c, a in
                ["key": .string(c.d.key), "scope": scopeJSON(c.d, device: a.ref.device), "previous": a.previous, "value": a.value, "changed": .bool(a.changed)]
            }
            return .ok(["reset": .array(rows), "changed": .num(n), "message": .string(n == 0 ? "Everything there was already at its default." : "Put \(n) setting\(n == 1 ? "" : "s") back to \(n == 1 ? "its" : "their") default\(n == 1 ? "" : "s").")])
        }
    }

    // MARK: GET /v2/settings:diff and :export

    /// Every value that is held, as (descriptor, ref, reading): shared and per-computer values for the keys of this platform, and each known device's own values.
    func held(platform: String, sections: Set<String>?, includeComputer: Bool, settableOnly: Bool) -> Result<[(SettingDescriptor, SettingRef, SettingReading)], Failure> {
        var refs: [SettingRef] = [], ds: [SettingDescriptor] = []
        let devices = host.deviceIds() ?? []
        for d in registry.descriptors where d.available(on: platform) && !d.secret && !(settableOnly && d.readOnly) {
            if let sections, !sections.contains(d.section) { continue }
            if d.scopeKind == .computer { if includeComputer || sections != nil { refs.append(SettingRef(d.key)); ds.append(d) }; continue }
            if d.scopeKind == .global || d.inheritsGlobal { refs.append(SettingRef(d.key)); ds.append(d) }
            if d.scopeKind == .device { for dev in devices { refs.append(SettingRef(d.key, device: dev)); ds.append(d) } }
        }
        switch readings(refs) {
        case .failure(let f): return .failure(f)
        case .success(let rs): return .success((0..<refs.count).map { (ds[$0], refs[$0], rs[$0]) })
        }
    }

    func diff(_ ctx: RouteContext) -> HandlerResult {
        switch held(platform: ctx.host.platform, sections: nil, includeComputer: true, settableOnly: false) {
        case .failure(let f): return .failure(f)
        case .success(let all):
            var rows: [JSONValue] = []
            for (d, ref, r) in all {
                if ref.device != nil && !r.isOwn { continue }
                if ConfigSettings.same(r.value, d.defaultValue) { continue }
                rows.append(["key": .string(d.key), "scope": scopeJSON(d, device: ref.device), "value": r.value, "default": d.defaultValue])
            }
            return .ok(["items": .array(rows), "count": .num(rows.count)])
        }
    }

    func export(_ ctx: RouteContext) -> HandlerResult {
        var sections: Set<String>?
        if let s = ctx.query["section"] {
            let names = Set(s.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) })
            if let bad = names.sorted().first(where: { registry.keys(inSection: $0).isEmpty }) { return .failure(Failure.notFound(kind: "section", ref: bad)) }
            sections = names
        }
        switch held(platform: ctx.host.platform, sections: sections, includeComputer: false, settableOnly: true) {
        case .failure(let f): return .failure(f)
        case .success(let all):
            var items: [JSONValue] = []
            for (d, ref, r) in all {
                if ref.device != nil && !r.isOwn { continue }
                if r.value.isNull { continue }
                items.append(["key": .string(d.key), "scope": scopeJSON(d, device: ref.device), "value": r.value])
            }
            var file: [String: JSONValue] = ["format": "perch.export", "version": 1, "kind": "settings", "exportedAt": .string(ctx.clock.isoNow()),
                                             "source": ["app": "Perch", "version": .string(ctx.host.appVersion), "platform": .string(ctx.host.platform), "apiVersion": .string(AutomationAPI.version)],
                                             "redacted": true, "containsSensitive": false, "items": .array(items)]
            file["items"] = .array(items)
            return .ok(.object(file))
        }
    }

    // MARK: POST /v2/settings:import

    struct ImportPlan { var rows: [JSONValue]; var cands: [Candidate]; var create = 0, skip = 0, replace = 0, invalid = 0 }

    func importPlan(_ ctx: RouteContext) -> Result<ImportPlan, Failure> {
        guard let file = ctx.body["file"]?.asObject else { return .failure(.invalid("Send {\"file\": <an export file>}.", reason: "missing-member", member: "file")) }
        guard file["format"]?.asString == "perch.export", file["kind"]?.asString == "settings", let items = file["items"]?.asArray else {
            return .failure(Failure.validation("That is not a Perch settings export.", problems: [Failure.problem(path: "file", code: "not-allowed", message: "Expected format perch.export, kind settings and a list of items.")]))
        }
        let policy = ctx.body["onConflict"]?.asString ?? "skip"
        guard ["skip", "replace", "rename"].contains(policy) else { return .failure(.invalid("onConflict is skip or replace.", reason: "wrong-type", member: "onConflict")) }
        if policy == "rename" { return .failure(.invalid("A setting has one name, so it cannot be renamed on import: use skip or replace.", reason: "not-allowed", member: "onConflict")) }
        if items.count > 2000 { return .failure(.invalid("An import is at most 2000 items.", reason: "too-many", member: "file")) }
        let platform = ctx.host.platform
        struct Row { var name: String; var cand: Candidate?; var problems: [String] = []; var noTarget = false }
        var rows: [Row] = []
        var seen = Set<SettingRef>()
        for item in items {
            let key = item["key"]?.asString ?? ""
            var row = Row(name: key.isEmpty ? "(no key)" : key)
            guard item.asObject != nil, !key.isEmpty, let value = item["value"] else { row.problems.append("Each item needs a key and a value."); rows.append(row); continue }
            if let d = registry.find(key), !d.available(on: platform) { row.noTarget = true; row.name = d.key; rows.append(row); continue }
            let scope = item["scope"]
            switch prepare(key: key, value: value, scope: scope, device: nil, coerce: false, batch: true, platform: platform) {
            case .failure(let f): row.problems.append(f.details?["problems"]?.asArray?.first?["message"]?.asString ?? f.message)
            case .success(let c):
                row.name = c.d.key
                if !seen.insert(c.ref).inserted { row.problems.append("\(c.d.key) is in the file more than once.") } else { row.cand = c }
            }
            rows.append(row)
        }
        let live = rows.compactMap(\.cand)
        let current: [SettingReading]
        switch readings(live.map(\.ref)) { case .failure(let f): return .failure(f); case .success(let rs): current = rs }
        var plan = ImportPlan(rows: [], cands: [])
        var n = 0
        for row in rows {
            var o: [String: JSONValue] = ["item": ["id": .string(row.name), "name": .string(row.name)], "repaired": [], "problems": .array(row.problems.map { .string($0) })]
            if row.noTarget { o["action"] = "skip"; o["noTargetHere"] = true; plan.skip += 1 }
            else if !row.problems.isEmpty { o["action"] = "skip"; plan.invalid += 1 }
            else if let c = row.cand {
                let r = current[n]; n += 1
                let target = c.value.isNull && !c.d.isNullable ? c.d.defaultValue : c.value
                let isDefault = ConfigSettings.same(r.value, c.d.defaultValue) && !(c.ref.device != nil && c.d.inheritsGlobal && r.isOwn)
                o["from"] = r.value; o["to"] = target
                if ConfigSettings.same(r.value, target) { o["action"] = "skip"; o["unchanged"] = true; plan.skip += 1 }
                else if isDefault { o["action"] = "create"; plan.create += 1; plan.cands.append(c) }
                else if policy == "replace" { o["action"] = "replace"; plan.replace += 1; plan.cands.append(c) }
                else { o["action"] = "skip"; plan.skip += 1 }
            }
            plan.rows.append(.object(o))
        }
        return .success(plan)
    }

    func summary(_ p: ImportPlan) -> JSONValue { ["create": .num(p.create), "skip": .num(p.skip), "replace": .num(p.replace), "rename": 0, "invalid": .num(p.invalid)] }

    func tierOfImport(_ ctx: RouteContext) -> Tier {
        guard case .success(let p) = importPlan(ctx) else { return .guarded }
        return p.replace > 0 ? .destructive : .guarded
    }

    func importConfirmPlan(_ ctx: RouteContext) -> ConfirmationPlan {
        guard case .success(let p) = importPlan(ctx) else { return ConfirmationPlan(effects: ["Replaces settings."]) }
        return ConfirmationPlan(effects: [p.replace == 1 ? "Replaces 1 setting that is not at its default." : "Replaces \(p.replace) settings that are not at their defaults."], plan: summary(p), undo: "A safety copy of the config is saved first.")
    }

    func importSettings(_ ctx: RouteContext) -> HandlerResult {
        let plan: ImportPlan
        switch importPlan(ctx) { case .failure(let f): return .failure(f); case .success(let p): plan = p }
        var data: [String: JSONValue] = ["plan": .array(plan.rows), "summary": summary(plan)]
        if ctx.dryRun { data["dryRun"] = true; return .ok(.object(data)) }
        if plan.cands.isEmpty { data["changed"] = 0; return .ok(.object(data)) }
        var undo: String?
        if plan.replace > 0 { undo = host.saveSafetyCopy(label: "import") }
        switch commit(ctx, plan.cands, before: []) {
        case .failure(let f): return .failure(f)
        case .success(let applied):
            data["changed"] = .num(applied.filter(\.changed).count)
            data["undo"] = .opt(undo)
            return .ok(.object(data))
        }
    }
}
