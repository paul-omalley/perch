import Foundation

/// The routes of the settings area (docs/cli-api-v2.md sections 8.3, 10 and 13). Every write goes through `SettingsHost.apply`, which the app implements
/// over the same store the settings window edits, so validation, persistence, undo, sync and the revision and `setting.changed` happen as for a click.
final class SettingsRoutes {
    let host: SettingsHost
    let registry: SettingsRegistry

    init(host: SettingsHost, registry: SettingsRegistry) { self.host = host; self.registry = registry }

    // MARK: Table of routes

    func routes() -> [Route] {
        var list: [Route] = []
        list.append(Route("GET", "/v2/settings", etag: true, handler: list(_:)))
        list.append(Route("GET", "/v2/settings/{key}", etag: true, handler: describe(_:)))
        list.append(Route("PUT", "/v2/settings/{key}", async: true, dryRun: true, ifMatch: true, etag: true, body: ["value", "scope"], bodyRequired: true,
                          escalate: { [unowned self] ctx in self.tier(ofKey: ctx.params["key"]) }, handler: set(_:)))
        list.append(Route("DELETE", "/v2/settings/{key}", dryRun: true, ifMatch: true, etag: true,
                          escalate: { [unowned self] ctx in self.tier(ofKey: ctx.params["key"]) }, handler: resetOne(_:)))
        for prefix in ["/v2/settings:", "/v2/settings/"] {
            list.append(Route("POST", prefix + "validate", body: ["changes"], bodyRequired: true, handler: validate(_:)))
            list.append(Route("POST", prefix + "apply", dryRun: true, ifMatch: true, etag: true, body: ["changes", "ifMatch"], bodyRequired: true,
                              escalate: { [unowned self] ctx in self.tier(ofChanges: ctx.body["changes"]) }, handler: apply(_:)))
            list.append(Route("POST", prefix + "reset", dryRun: true, ifMatch: true, etag: true, body: ["keys", "key", "section", "scope", "device", "all", "ifMatch"], bodyRequired: true,
                              escalate: { [unowned self] ctx in self.tierOfReset(ctx) },
                              confirmPlan: { [unowned self] ctx in self.resetAllPlan(ctx) }, handler: reset(_:)))
            list.append(Route("GET", prefix + "diff", etag: true, handler: diff(_:)))
            list.append(Route("GET", prefix + "export", etag: true, handler: export(_:)))
            list.append(Route("POST", prefix + "import", dryRun: true, etag: true, body: ["file", "onConflict", "allowRedacted"], bodyRequired: true,
                              escalate: { [unowned self] ctx in self.tierOfImport(ctx) },
                              confirmPlan: { [unowned self] ctx in self.importConfirmPlan(ctx) }, handler: importSettings(_:)))
        }
        return list
    }

    // MARK: Small helpers

    var platformFallback: String { "mac" }

    func tier(ofKey name: String?) -> Tier {
        guard let name, let d = registry.find(name) else { return .safe }
        return d.tier
    }

    func tier(ofChanges changes: JSONValue?) -> Tier {
        var t = Tier.safe
        for c in changes?.asArray ?? [] { if let k = c["key"]?.asString, let d = registry.find(k) { t = max(t, d.tier) } }
        return t
    }

    func source(_ ctx: RouteContext) -> String { ctx.headers["x-perch-client"] == "cli" ? "cli" : (ctx.channel == .token ? "api" : ctx.channel.rawValue) }

    func scopeJSON(_ d: SettingDescriptor, device: String?, inherited: Bool? = nil) -> JSONValue {
        if d.scopeKind == .computer { return ["kind": "computer"] }
        if let device, d.takesDevice {
            var s: [String: JSONValue] = ["kind": "device", "device": .string(device)]
            if let inherited, d.inheritsGlobal { s["inherited"] = .bool(inherited) }
            return .object(s)
        }
        return ["kind": "global"]
    }

    /// The text of a value in a sentence.
    func words(_ v: JSONValue) -> String {
        switch v {
        case .null: return "unset"
        case .string(let s): return s.isEmpty ? "empty" : s
        case .bool(let b): return b ? "on" : "off"
        case .number(let n): return n == n.rounded() && abs(n) < 1e9 ? String(Int(n)) : String(n)
        case .array(let a): return a.map(words).joined(separator: ", ")
        case .object: return v.jsonText
        }
    }

    func busy() -> Failure { Failure(.busy, "Perch's main thread did not answer in time.", hint: "Try again in a moment.") }

    // MARK: Key and scope

    func resolveKey(_ name: String, platform: String) -> Result<(SettingDescriptor, alias: Bool), Failure> {
        guard let d = registry.find(name) else {
            return .failure(Failure(.notFound, "There is no setting called \"\(name)\".", details: ["kind": "setting", "ref": .string(name)],
                                    hint: registry.suggestion(for: name).map { "Did you mean \($0)? perch setting list shows them all." } ?? "perch setting list shows them all."))
        }
        guard d.available(on: platform) else {
            let other = d.platforms.first ?? "another platform"
            return .failure(Failure.unsupported(feature: d.key, platform: platform, reason: "\(d.key) is a \(other == "mac" ? "Mac" : "Windows") setting."))
        }
        return .success((d, d.key.lowercased() != name.trimmingCharacters(in: .whitespaces).lowercased()))
    }

    /// The device a request is about, from `?device=` and a body `scope`, checked against what the key allows. Nil is the shared value (or this computer).
    func resolveDevice(_ d: SettingDescriptor, query: String?, scope: JSONValue?) -> Result<String?, Failure> {
        var device = query
        if let scope, !scope.isNull {
            guard let o = scope.asObject, let kind = o["kind"]?.asString, ["global", "computer", "device"].contains(kind) else {
                return .failure(.invalid("scope is {\"kind\": \"global\"}, {\"kind\": \"computer\"} or {\"kind\": \"device\", \"device\": \"<id>\"}.", reason: "scope", member: "scope"))
            }
            if let extra = o.keys.sorted().first(where: { !["kind", "device"].contains($0) }) { return .failure(.invalid("Unknown member \"\(extra)\" in scope.", reason: "unknown-member", member: "scope")) }
            if kind == "device" {
                guard let id = o["device"]?.asString, !id.isEmpty else { return .failure(.invalid("A device scope needs a device id.", reason: "scope", member: "scope")) }
                if let q = query, q != id { return .failure(.invalid("scope and ?device= name different devices.", reason: "scope", member: "scope")) }
                device = id
            } else {
                if query != nil { return .failure(.invalid("scope and ?device= disagree.", reason: "scope", member: "scope")) }
                if d.scopeKind == .computer && kind != "computer" || d.scopeKind != .computer && kind == "computer" {
                    return .failure(.invalid("\(d.key) is not a \(kind) setting.", reason: "scope", member: "scope"))
                }
            }
        }
        if d.scopeKind == .computer || d.scopeKind == .global {
            if device != nil { return .failure(.invalid("\(d.key) applies to \(d.scopeKind == .computer ? "this computer" : "everything"), not to one device.", reason: "scope", member: "device", hint: "Leave the device out.")) }
            return .success(nil)
        }
        if d.scopeKind != .device { return .failure(.invalid("\(d.key) cannot be given a scope.", reason: "scope", member: "scope")) }
        if let device {
            if !(device.count <= 64 && !device.isEmpty && device.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) })) {
                return .failure(.invalid("\"\(device)\" is not a device id.", reason: "scope", member: "device"))
            }
            if let known = host.deviceIds(), !known.contains(device) {
                return .failure(Failure(.notFound, "There is no device called \"\(device)\".", details: ["kind": "device", "ref": .string(device)], hint: "perch device list shows them."))
            }
        } else if d.needsDevice {
            return .failure(.invalid("\(d.key) is a setting of one device.", reason: "scope", member: "device", hint: "Add --device <id> (?device=<id>); perch device list shows the ids."))
        }
        return .success(device)
    }

    /// A key and value with everything about them checked except what it is now.
    struct Candidate { var d: SettingDescriptor; var ref: SettingRef; var value: JSONValue; var alias: Bool }

    /// Checks the key, the platform, whether it may be written at all, the scope, and (for a batch) that it does not write a device.
    func target(key: String, writing: Bool, scope: JSONValue?, device: String?, batch: Bool, platform: String) -> Result<(d: SettingDescriptor, device: String?, alias: Bool), Failure> {
        let d: SettingDescriptor, alias: Bool
        switch resolveKey(key, platform: platform) { case .failure(let f): return .failure(f); case .success(let (x, a)): d = x; alias = a }
        if d.secret {
            return .failure(Failure(.tierDenied, "\(d.key) is a secret: it can never be set through the API.", details: ["tier": "guarded", "channel": "token", "reason": "secret"], hint: "Change this in the Perch app."))
        }
        if d.readOnly {
            return .failure(Failure(.tierDenied, "\(d.key) can be read but not changed through the API.", details: ["tier": "guarded", "channel": "token", "reason": "read-only"], hint: "Change this in the Perch app."))
        }
        if batch && d.isHardwareWrite && writing {
            return .failure(.invalid("\(d.key) writes the device itself, so it cannot be in a batch.", reason: "hardware-write", member: "key", hint: "Set it on its own: perch setting set \(d.key) <value> --device <id>."))
        }
        switch resolveDevice(d, query: device, scope: scope) { case .failure(let f): return .failure(f); case .success(let dev): return .success((d, dev, alias)) }
    }

    /// Checks one change: the target, then the value.
    func prepare(key: String, value: JSONValue, scope: JSONValue?, device: String?, coerce: Bool, batch: Bool, platform: String) -> Result<Candidate, Failure> {
        let d: SettingDescriptor, dev: String?, alias: Bool
        switch target(key: key, writing: !value.isNull, scope: scope, device: device, batch: batch, platform: platform) { case .failure(let f): return .failure(f); case .success(let t): d = t.d; dev = t.device; alias = t.alias }
        var v = value
        if coerce, let text = v.asString, d.type != .string, d.type != .color { v = SettingValidation.coerce(d, text: text) }
        if alias { v = SettingValidation.legacyValue(forAlias: key, key: d.key, v) }
        switch SettingValidation.check(d, v) {
        case .failure(let problems): return .failure(Failure.validation(problems.first?["message"]?.asString ?? "That value is not allowed.", problems: problems.list))
        case .success(let ok): v = ok
        }
        return .success(Candidate(d: d, ref: SettingRef(d.key, device: dev), value: v, alias: alias))
    }

    /// A reset: the same target checks, the value the reset puts in.
    func prepareReset(key: String, scope: JSONValue?, device: String?, platform: String) -> Result<Candidate, Failure> {
        switch target(key: key, writing: false, scope: scope, device: device, batch: false, platform: platform) {
        case .failure(let f): return .failure(f)
        case .success(let t): return .success(Candidate(d: t.d, ref: SettingRef(t.d.key, device: t.device), value: resetValue(t.d, device: t.device), alias: t.alias))
        }
    }

    /// Reads the current values of many candidates in one hop to the main thread.
    func readings(_ refs: [SettingRef]) -> Result<[SettingReading], Failure> {
        if refs.isEmpty { return .success([]) }
        guard let r = host.read(refs), r.count == refs.count else { return .failure(busy()) }
        return .success(r)
    }

    // MARK: GET /v2/settings

    func list(_ ctx: RouteContext) -> HandlerResult {
        let platform = ctx.host.platform
        let wanted = ctx.query["platform"] ?? platform
        guard ["mac", "windows", "all"].contains(wanted) else { return .failure(.invalid("platform is mac, windows or all.", reason: "wrong-type", member: "platform")) }
        if let s = ctx.query["scope"], !["global", "computer", "device"].contains(s) { return .failure(.invalid("scope is global, computer or device.", reason: "wrong-type", member: "scope")) }
        if let t = ctx.query["tier"], !["safe", "guarded", "destructive"].contains(t) { return .failure(.invalid("tier is safe, guarded or destructive.", reason: "wrong-type", member: "tier")) }
        let prefix = ctx.query["prefix"]?.lowercased(), section = ctx.query["section"], q = ctx.query["q"]?.lowercased()
        var items = registry.descriptors.filter { d in
            if wanted != "all" && !d.platforms.contains(wanted) { return false }
            if let prefix, !d.key.lowercased().hasPrefix(prefix) { return false }
            if let section, d.section != section { return false }
            if let s = ctx.query["scope"], d.scopeKind.rawValue != s { return false }
            if let t = ctx.query["tier"], d.tier.rawValue != t { return false }
            if let q, !(d.key.lowercased().contains(q) || d.title.lowercased().contains(q) || d.summary.lowercased().contains(q) || d.aliases.contains { $0.lowercased().contains(q) }) { return false }
            return true
        }
        let limit = min(max(ctx.queryInt("limit") ?? 200, 1), 1000)
        let start = ctx.query["cursor"].flatMap { Int($0) } ?? 0
        guard start >= 0 else { return .failure(.invalid("cursor is a number from a previous reply.", reason: "wrong-type", member: "cursor")) }
        let total = items.count
        items = Array(items.dropFirst(start).prefix(limit))
        let withValues = ctx.queryBool("values") || ctx.query["include"] == "values"
        var device: String?
        if let dq = ctx.query["device"] {
            device = dq
            if let known = host.deviceIds(), !known.contains(dq) { return .failure(Failure(.notFound, "There is no device called \"\(dq)\".", details: ["kind": "device", "ref": .string(dq)])) }
        }
        var rows: [JSONValue] = items.map(\.json)
        if withValues {
            var refs: [SettingRef] = [], at: [Int] = []
            for (i, d) in items.enumerated() where !d.secret && d.available(on: platform) {
                if d.scopeKind == .device { if d.inheritsGlobal || device != nil { refs.append(SettingRef(d.key, device: device)); at.append(i) } }
                else { refs.append(SettingRef(d.key)); at.append(i) }
            }
            if !refs.isEmpty, let _ = Optional(refs) {
                switch readings(refs) {
                case .failure(let f): return .failure(f)
                case .success(let rs):
                    for (n, i) in at.enumerated() {
                        let d = items[i], r = rs[n]
                        var o = rows[i].asObject ?? [:]
                        o["value"] = r.value
                        o["isDefault"] = .bool(ConfigSettings.same(r.value, d.defaultValue))
                        if d.inheritsGlobal, device != nil, d.takesDevice { o["inherited"] = .bool(!r.isOwn) }
                        rows[i] = .object(o)
                    }
                }
            }
            for (i, d) in items.enumerated() where d.secret && d.available(on: platform) {
                var o = rows[i].asObject ?? [:]
                o["isSet"] = host.isSet(d.key).map { .bool($0) } ?? .null
                rows[i] = .object(o)
            }
        }
        var data: [String: JSONValue] = ["items": .array(rows)]
        if start + items.count < total { data["next"] = .string(String(start + items.count)) }
        return .ok(.object(data))
    }

    // MARK: GET /v2/settings/{key}

    func describe(_ ctx: RouteContext) -> HandlerResult {
        let name = ctx.params["key"] ?? ""
        let d: SettingDescriptor, alias: Bool
        switch resolveKey(name, platform: ctx.host.platform) { case .failure(let f): return .failure(f); case .success(let (x, a)): d = x; alias = a }
        var data: [String: JSONValue] = ["key": .string(d.key), "descriptor": d.json]
        if d.secret {
            data["isSet"] = host.isSet(d.key).map { .bool($0) } ?? .null
            return .ok(.object(data), matched: nil).withMatched(alias ? "name" : "id")
        }
        let device: String?
        switch resolveDevice(d, query: ctx.query["device"], scope: nil) {
        case .failure(let f):
            if d.needsDevice, ctx.query["device"] == nil { data["default"] = d.defaultValue; data["scope"] = ["kind": "device"]; return .ok(.object(data)).withMatched(alias ? "name" : "id") }
            return .failure(f)
        case .success(let x): device = x
        }
        if ctx.query["app"] != nil { return .failure(.invalid("No setting is per app in API 2.0: per-app scope carries bindings only.", reason: "scope", member: "app")) }
        switch readings([SettingRef(d.key, device: device)]) {
        case .failure(let f): return .failure(f)
        case .success(let rs):
            let r = rs[0]
            data["value"] = r.value
            data["default"] = d.defaultValue
            data["isDefault"] = .bool(ConfigSettings.same(r.value, d.defaultValue))
            data["scope"] = scopeJSON(d, device: device, inherited: device == nil ? nil : !r.isOwn)
            return .ok(.object(data)).withMatched(alias ? "name" : "id")
        }
    }

    // MARK: PUT and DELETE /v2/settings/{key}

    func set(_ ctx: RouteContext) -> HandlerResult {
        guard let member = ctx.body.asObject, member["value"] != nil else { return .failure(.invalid("Send {\"value\": ...}.", reason: "missing-member", member: "value")) }
        return change(ctx, key: ctx.params["key"] ?? "", value: member["value"] ?? .null, scope: member["scope"], reset: false)
    }

    func resetOne(_ ctx: RouteContext) -> HandlerResult {
        change(ctx, key: ctx.params["key"] ?? "", value: .null, scope: nil, reset: true)
    }

    /// The value a reset puts in: unset for a key that can be unset or a mouse's own copy, else the default.
    func resetValue(_ d: SettingDescriptor, device: String?) -> JSONValue {
        if d.isNullable || (d.inheritsGlobal && device != nil) { return .null }
        return d.defaultValue
    }

    func change(_ ctx: RouteContext, key: String, value rawValue: JSONValue, scope: JSONValue?, reset: Bool) -> HandlerResult {
        let platform = ctx.host.platform
        let coerce = ctx.queryBool("coerce")
        let cand: Candidate
        switch reset ? prepareReset(key: key, scope: scope, device: ctx.query["device"], platform: platform)
                     : prepare(key: key, value: rawValue, scope: scope, device: ctx.query["device"], coerce: coerce, batch: false, platform: platform) {
        case .failure(let f): return .failure(f)
        case .success(let c): cand = c
        }
        let before: SettingReading
        switch readings([cand.ref]) { case .failure(let f): return .failure(f); case .success(let rs): before = rs[0] }
        let d = cand.d
        // A write of a device runs in the background and is a job (docs/cli-api-v2.md section 6.1).
        if d.isHardwareWrite && !cand.value.isNull && !ctx.dryRun {
            switch ctx.jobs.begin(kind: "setting.set", target: JobTarget(kind: "setting", id: d.key, name: d.title)) {
            case .failure(let f): return .failure(f)
            case .success(let handle):
                handle.start()
                let result = commit(ctx, [cand], before: [before])
                switch result {
                case .failure(let f): handle.fail(f)
                case .success(let applied):
                    let a = applied[0]
                    handle.finish(["status": "ok", "key": .string(d.key), "previous": a.previous, "value": a.value, "changed": .bool(a.changed),
                                   "scope": scopeJSON(d, device: cand.ref.device), "note": "Perch passes the change on to the device in the background."])
                }
                return ctx.jobReply(handle)
            }
        }
        if ctx.dryRun {
            let changed = !ConfigSettings.same(before.value, cand.value.isNull ? d.defaultValue : cand.value)
            let target = cand.value.isNull && !d.isNullable ? d.defaultValue : cand.value
            return .ok(reply(d: d, ref: cand.ref, previous: before.value, value: target, changed: changed, reset: reset, dryRun: true))
        }
        switch commit(ctx, [cand], before: [before]) {
        case .failure(let f): return .failure(f)
        case .success(let applied):
            let a = applied[0]
            return .ok(reply(d: d, ref: a.ref, previous: a.previous, value: a.value, changed: a.changed, reset: reset, dryRun: false))
        }
    }

    func reply(d: SettingDescriptor, ref: SettingRef, previous: JSONValue, value: JSONValue, changed: Bool, reset: Bool, dryRun: Bool) -> JSONValue {
        var o: [String: JSONValue] = ["key": .string(d.key), "previous": previous, "value": value, "changed": .bool(changed), "scope": scopeJSON(d, device: ref.device)]
        let verb = dryRun ? "would be" : "is now"
        o["message"] = .string(reset ? "\(d.key) \(changed ? (dryRun ? "would go back to" : "went back to") : "was already") \(words(value))"
                                     : (changed ? "\(d.key) \(verb) \(words(value))" : "\(d.key) is already \(words(value))"))
        if dryRun { o["dryRun"] = true }
        return .object(o)
    }

    /// Writes the changes through the host (all or none) and raises the events the host does not raise itself.
    func commit(_ ctx: RouteContext, _ cands: [Candidate], before: [SettingReading]) -> Result<[SettingApplied], Failure> {
        let changes = cands.map { SettingChange($0.ref, $0.value) }
        switch host.apply(changes, source: source(ctx)) {
        case .failure(let f): return .failure(f)
        case .success(let applied):
            let touched = zip(cands, applied).filter { $0.1.changed }
            let configKeys = touched.filter { $0.0.d.scopeKind != .computer }.map { $0.0.d.key }
            let computerKeys = touched.filter { $0.0.d.scopeKind == .computer }.map { $0.0.d.key }
            let devices = Set(touched.compactMap { $0.0.ref.device })
            if !configKeys.isEmpty && !host.raisesConfigEvents {
                let onlyDevice = touched.filter { $0.0.d.scopeKind != .computer }.allSatisfy { $0.0.ref.device != nil }
                let scope: JSONValue = onlyDevice && devices.count == 1 ? ["kind": "device", "device": .string(devices.first!)] : ["kind": "global"]
                ctx.services.configChanged(keys: Array(Set(configKeys)).sorted(), scope: scope, source: source(ctx))
            }
            if !computerKeys.isEmpty {
                ctx.events.publish("setting.changed", ["keys": .array(Array(Set(computerKeys)).sorted().map { .string($0) }), "scope": ["kind": "computer"],
                                                      "revision": .string(ctx.services.revision.current), "source": .string(source(ctx))])
            }
            return .success(applied)
        }
    }
}

extension HandlerResult {
    /// The same reply with `meta.matched` set (how a key was found: by its own name, or by a legacy alias).
    func withMatched(_ how: String) -> HandlerResult {
        if case .reply(var r) = self { r.matched = how; return .reply(r) }
        return self
    }
}
