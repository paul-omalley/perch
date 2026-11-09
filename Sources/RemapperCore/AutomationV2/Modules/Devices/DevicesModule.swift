import Foundation

/// The `devices` module (docs/cli-api-v2.md sections 9, 10 and 13): devices (list, show, controls, rename, forget), bindings (list, show, add, set, remove, move, clear, export, import), per-app profiles (list, show,
/// add, remove, active) and a keyboard's keymap (read only). It works on the shared file format's JSON through `DevicesHost`, so it never touches the app. Mirrors DevicesModule.cs.
public enum DevicesModule {
    /// A module that is registered but has no host behind it (the pure core on its own): only reports `available: false` in /v2/capabilities.
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor.stub("devices", reason: "The devices area is not built yet.", features: stubFeatures)
    }

    static let switchingReason = "Profiles are chosen by device and front app, automatically: there is no profile to switch to."
    static let stubFeatures: [String: ModuleFeature] = ["profileSwitching": ModuleFeature(available: false, reason: switchingReason)]

    public static func make(host: DevicesHost) -> ModuleDescriptor {
        let r = DevicesRoutes(host: host)
        return ModuleDescriptor(id: "devices", routes: r.routes(), events: ["device.connected", "device.disconnected", "device.changed", "binding.changed"],
                                capabilities: { _ in
                                    var f: [String: ModuleFeature] = ["profileSwitching": ModuleFeature(available: false, reason: switchingReason), "profileRemove": ModuleFeature(available: true)]
                                    if let why = host.keymapSupport() { f["keyboardKeymap"] = ModuleFeature(available: false, reason: why) } else { f["keyboardKeymap"] = ModuleFeature(available: true) }
                                    f["keyboardKeyWrite"] = ModuleFeature(available: false, reason: "A keyboard's keys are stored in the keyboard (VIA or Vial). Writing them is not part of this release: use the Keys page.")
                                    return ModuleCapabilities(area: ModuleFeature(available: true), features: f)
                                }, cliFragments: ["devices.json"])
    }
}

final class DevicesRoutes {
    let host: DevicesHost
    init(host: DevicesHost) { self.host = host }

    static let undoText = "Click Undo in the Perch window within 10 seconds (it is offered while the Perch window is open)."

    func source(_ ctx: RouteContext) -> String { ctx.headers["x-perch-client"] == "cli" ? "cli" : "api" }

    func routes() -> [Route] {
        var l: [Route] = []
        l.append(Route("GET", "/v2/devices", handler: deviceList))
        l.append(Route("GET", "/v2/devices/{ref}", handler: deviceShow))
        l.append(Route("GET", "/v2/devices/{ref}/controls", handler: deviceControls))
        l.append(Route("PATCH", "/v2/devices/{ref}", tier: .guarded, dryRun: true, body: ["name"], bodyRequired: true, handler: deviceRename))
        l.append(Route("POST", "/v2/devices/{ref}/forget", tier: .destructive, dryRun: true, confirmPlan: { [unowned self] c in self.forgetConfirmation(c) }, handler: deviceForget))
        l.append(Route("GET", "/v2/bindings", handler: bindingList))
        l.append(Route("POST", "/v2/bindings", tier: .guarded, dryRun: true, ifMatch: true, etag: true, body: ["device", "app", "appName", "trigger", "action", "note"], bodyRequired: true, handler: bindingAdd))
        l.append(Route("GET", "/v2/bindings:export", tier: .safe, escalate: { $0.queryBool("includeSensitive") ? .guarded : .safe }, handler: bindingExport))
        l.append(Route("POST", "/v2/bindings:import", tier: .guarded, dryRun: true, ifMatch: true, body: ["file", "onConflict", "allowRedacted", "dryRun"], bodyRequired: true,
                       escalate: { [unowned self] c in self.importTier(c) }, confirmPlan: { [unowned self] c in self.importConfirmation(c) }, handler: bindingImport))
        l.append(Route("POST", "/v2/bindings:clear", tier: .destructive, dryRun: true, ifMatch: true, body: ["device", "app"], bodyRequired: true,
                       confirmPlan: { [unowned self] c in self.clearConfirmation(c) }, handler: bindingClear))
        l.append(Route("GET", "/v2/bindings/{id}", etag: true, handler: bindingShow))
        l.append(Route("PATCH", "/v2/bindings/{id}", tier: .guarded, dryRun: true, ifMatch: true, etag: true, body: ["trigger", "action", "note"], bodyRequired: true, handler: bindingSet))
        l.append(Route("DELETE", "/v2/bindings/{id}", tier: .guarded, dryRun: true, ifMatch: true, handler: bindingRemove))
        l.append(Route("POST", "/v2/bindings/{id}/move", tier: .guarded, dryRun: true, ifMatch: true, body: ["to"], bodyRequired: true, handler: bindingMove))
        l.append(Route("GET", "/v2/profiles", handler: profileList))
        l.append(Route("POST", "/v2/profiles", tier: .guarded, dryRun: true, ifMatch: true, body: ["app", "device", "appName"], bodyRequired: true, handler: profileAdd))
        l.append(Route("GET", "/v2/profiles:active", handler: profileActive))
        l.append(Route("GET", "/v2/profiles/{ref}", handler: profileShow))
        l.append(Route("DELETE", "/v2/profiles/{ref}", tier: .destructive, dryRun: true, ifMatch: true, confirmPlan: { [unowned self] c in self.profileRemoveConfirmation(c) }, handler: profileRemove))
        l.append(Route("GET", "/v2/keyboards/{board}/keymap", handler: keymapShow))
        return l
    }

    // MARK: Shared

    func actionContext() -> BindingCodec.ActionContext {
        BindingCodec.ActionContext(macros: host.macros(), parseShortcut: { [host] in host.parseShortcut($0) }, describeShortcut: { [host] in host.describeShortcut($0) }, support: { [host] in host.actionSupport($0) })
    }

    func devices() -> Result<[DeviceFact], Failure> { host.devices() }
    func snapshot() -> Result<BindingSnapshot, Failure> { host.bindings() }

    static func candidates(_ list: [DeviceFact]) -> [RefCandidate] { list.map { RefCandidate(id: $0.id, name: $0.name) } }

    func page(_ ctx: RouteContext, _ items: [JSONValue]) -> HandlerResult {
        let limit = min(max(ctx.queryInt("limit") ?? 200, 1), 1000)
        var offset = 0
        if let c = ctx.query["cursor"] { guard let n = Int(c), n >= 0 else { return .failure(.invalid("cursor is from a previous reply.", reason: "wrong-type", member: "cursor")) }; offset = n }
        var data: [String: JSONValue] = ["items": .array(Array(items.dropFirst(offset).prefix(limit)))]
        if offset + limit < items.count { data["next"] = .string(String(offset + limit)) }
        return .ok(.object(data))
    }

    func device(_ ctx: RouteContext, _ text: String, in list: [DeviceFact]) -> Result<(DeviceFact, RefMatch), Failure> {
        switch ctx.resolve(kind: "device", ref: text, in: Self.candidates(list)) {
        case .failure(let f): return .failure(f)
        case .success(let (c, m)):
            guard let f = list.first(where: { $0.id == c.id }) else { return .failure(.notFound(kind: "device", ref: c.id)) }
            return .success((f, m))
        }
    }

    func publishBindings(_ ctx: RouteContext, _ edit: BindingEdit, applied: Bool) {
        guard applied else { return }
        for c in edit.changes {
            ctx.events.publish("binding.changed", ["action": c["action"] ?? .null, "id": c["id"] ?? .null, "device": c["device"] ?? .null, "app": c["app"] ?? .null,
                                                   "revision": .string(ctx.services.revision.current), "source": .string(source(ctx))])
        }
    }

    func finish(_ ctx: RouteContext, _ result: Result<BindingEdit, Failure>, matched: RefMatch? = nil) -> HandlerResult {
        switch result {
        case .failure(let f): return .failure(f)
        case .success(let edit):
            publishBindings(ctx, edit, applied: !ctx.dryRun && edit.writes)
            return .ok(edit.data, matched: matched)
        }
    }

    func publishDevice(_ ctx: RouteContext, action: String, id: String, name: String, family: String?) {
        ctx.events.publish("device.changed", ["action": .string(action), "device": DeviceRecords.eventDevice(id: id, name: name, family: family), "revision": .string(ctx.services.revision.current), "source": .string(source(ctx))])
    }

    func problemsFailure(_ message: String, _ problems: [JSONValue]) -> Failure { .validation(message, problems: problems) }

    /// Reads the device list or hands back the failure.
    func withDevices(_ body: ([DeviceFact]) -> HandlerResult) -> HandlerResult {
        switch devices() { case .failure(let f): return .failure(f); case .success(let l): return body(l) }
    }

    func withDevicesAndBindings(_ body: ([DeviceFact], BindingSnapshot) -> HandlerResult) -> HandlerResult {
        switch (devices(), snapshot()) {
        case (.failure(let f), _), (_, .failure(let f)): return .failure(f)
        case (.success(let d), .success(let s)): return body(d, s)
        }
    }

    // MARK: Devices

    func deviceList(_ ctx: RouteContext) -> HandlerResult {
        withDevicesAndBindings { devs, snap in
            var list = devs
            if ctx.queryBool("connected") { list = list.filter(\.connected) }
            if let fam = ctx.query["family"] {
                guard DeviceRecords.families.contains(fam) else { return .failure(.invalid("family is one of \(DeviceRecords.families.joined(separator: ", ")).", reason: "not-allowed", member: "family")) }
                list = list.filter { $0.family == fam }
            }
            let sorted = list.sorted { Ref.order(RefCandidate(id: $0.id, name: $0.name), RefCandidate(id: $1.id, name: $1.name)) }
            return page(ctx, sorted.map { DeviceRecords.listEntry($0, snap) })
        }
    }

    func deviceShow(_ ctx: RouteContext) -> HandlerResult {
        withDevicesAndBindings { devs, snap in
            switch device(ctx, ctx.params["ref"] ?? "", in: devs) {
            case .failure(let f): return .failure(f)
            case .success(let (d, m)): return .ok(DeviceRecords.show(d, snap, actionContext()), matched: m)
            }
        }
    }

    func deviceControls(_ ctx: RouteContext) -> HandlerResult {
        withDevices { devs in
            switch device(ctx, ctx.params["ref"] ?? "", in: devs) {
            case .failure(let f): return .failure(f)
            case .success(let (d, m)):
                let items: [JSONValue] = d.controls.map { c in
                    let t = TriggerRef(kind: c.kind, value: c.value)
                    return ["trigger": BindingTable.triggerView(t, controls: d.controls), "hardwareId": .string(BindingCodec.hardwareId(t))]
                }
                return .ok(["device": .string(d.id), "items": .array(items)], matched: m)
            }
        }
    }

    func deviceRename(_ ctx: RouteContext) -> HandlerResult {
        guard let raw = ctx.body["name"]?.asString else { return .failure(.invalid("Send {\"name\": \"...\"}.", reason: "wrong-type", member: "name")) }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return withDevicesAndBindings { devs, snap in
            switch device(ctx, ctx.params["ref"] ?? "", in: devs) {
            case .failure(let f): return .failure(f)
            case .success(let (d, m)):
                if name.isEmpty || name.count > 80 { return .failure(.validation("A name is 1 to 80 characters.", problems: [Failure.problem(path: "name", code: name.isEmpty ? "empty" : "too-long", message: "A name is 1 to 80 characters.", min: 1, max: 80)])) }
                if !d.renamable { return .failure(.unsupported(feature: "deviceRename", platform: ctx.host.platform, reason: "\(d.name) is built in: only a mouse you set up yourself can be renamed.")) }
                if devs.contains(where: { $0.id != d.id && Ref.fold($0.name) == Ref.fold(name) }) {
                    return .failure(.validation("Another device is already called \"\(name)\".", problems: [Failure.problem(path: "name", code: "duplicate", message: "Another device has that name.")]))
                }
                switch host.renameDevice(id: d.id, name: name, source: source(ctx), apply: !ctx.dryRun) {
                case .failure(let f): return .failure(f)
                case .success:
                    if !ctx.dryRun, d.name != name { publishDevice(ctx, action: "rename", id: d.id, name: name, family: d.family) }
                    var shown = d; shown.name = name
                    var data = DeviceRecords.listEntry(shown, snap).asObject ?? [:]
                    data["previousName"] = .string(d.name); data["changed"] = .bool(d.name != name)
                    if ctx.dryRun { data["dryRun"] = true }
                    return .ok(.object(data), matched: m)
                }
            }
        }
    }

    func forgetConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        guard case .success(let devs) = devices(), case .success(let snap) = snapshot(), case .success(let (d, _)) = device(ctx, ctx.params["ref"] ?? "", in: devs) else {
            return ConfirmationPlan(effects: ["Forgets the device."], plan: [:], undo: Self.undoText)
        }
        let n = DeviceRecords.bindingCount(d.id, snap), apps = DeviceRecords.appProfileCount(d.id, snap)
        var effects = ["Forgets \(d.name) and removes it from Perch's list of devices."]
        if d.hasOwnSettings { effects.append("Removes the device's own settings.") }
        if n > 0 { effects.append("Removes \(n) binding\(n == 1 ? "" : "s")\(apps > 0 ? " and \(apps) app profile\(apps == 1 ? "" : "s")" : "").") }
        return ConfirmationPlan(effects: effects, plan: ["id": .string(d.id), "name": .string(d.name), "removed": ["settings": .bool(d.hasOwnSettings), "bindings": .num(n), "appProfiles": .num(apps)], "dryRun": true], undo: Self.undoText)
    }

    func deviceForget(_ ctx: RouteContext) -> HandlerResult {
        withDevices { devs in
            switch device(ctx, ctx.params["ref"] ?? "", in: devs) {
            case .failure(let f): return .failure(f)
            case .success(let (d, m)):
                if !d.forgettable { return .failure(.unsupported(feature: "deviceForget", platform: ctx.host.platform, reason: "\(d.name) \(d.builtIn ? "is built in" : "is set up with its keyboard"): only a mouse you set up yourself can be forgotten.")) }
                switch host.forgetDevice(id: d.id, source: source(ctx), apply: !ctx.dryRun) {
                case .failure(let f): return .failure(f)
                case .success(let out):
                    if !ctx.dryRun { publishDevice(ctx, action: "forget", id: d.id, name: d.name, family: d.family) }
                    var data: [String: JSONValue] = ["id": .string(d.id), "name": .string(out.name), "removed": ["settings": .bool(out.removedSettings), "bindings": .num(out.removedBindings), "appProfiles": .num(out.removedProfiles)]]
                    if ctx.dryRun { data["dryRun"] = true } else { data["undo"] = .string(Self.undoText) }
                    return .ok(.object(data), matched: m)
                }
            }
        }
    }

    // MARK: Bindings: reading

    func controls(of id: String, _ list: [DeviceFact]) -> [ControlFact] { list.first { $0.id == id }?.controls ?? [] }

    func bindingList(_ ctx: RouteContext) -> HandlerResult {
        withDevicesAndBindings { devs, snap in
            let actx = actionContext()
            var deviceId: String?
            if let d = ctx.query["device"], !d.isEmpty {
                switch device(ctx, d, in: devs) { case .failure(let f): return .failure(f); case .success(let (f, _)): deviceId = f.id }
            }
            let app = ctx.query["app"].flatMap { $0.isEmpty ? nil : (host.normaliseApp($0) ?? $0) }
            var trigger: TriggerRef?
            if let t = ctx.query["trigger"], !t.isEmpty {
                guard let parsed = BindingCodec.parseTrigger(t) else { return .failure(.invalid("\"\(t)\" is not a trigger id (see perch device show).", reason: "wrong-value", member: "trigger")) }
                trigger = parsed
            }
            if ctx.queryBool("effective") {
                guard let dev = deviceId else { return .failure(.invalid("effective=true needs a device.", reason: "missing-member", member: "device")) }
                let rows = BindingTable.effective(snap, device: dev, app: app).filter { trigger == nil || $0.record.trigger == trigger }
                    .map { BindingTable.view($0.record, controls: controls(of: dev, devs), ctx: actx, source: $0.source) }
                return page(ctx, rows)
            }
            let rows = BindingTable.records(snap).filter { r in
                (deviceId == nil || r.scope.device == deviceId) && (app == nil || r.scope.app == app) && (trigger == nil || r.trigger == trigger)
            }.map { BindingTable.view($0, controls: controls(of: $0.scope.device ?? "", devs), ctx: actx) }
            return page(ctx, rows)
        }
    }

    func lookup(_ text: String, _ snap: BindingSnapshot) -> Result<BindingRecord, Failure> {
        guard let (d, a, t) = BindingCodec.parseBindingId(text) else {
            return .failure(.invalid("\"\(text)\" is not a binding id.", reason: "wrong-value", member: "id", hint: "A binding id looks like istPro~~hidBit-5 (device, app, control). `perch binding list` prints them."))
        }
        guard let r = BindingTable.find(snap, device: d, app: a, trigger: t) else { return .failure(.notFound(kind: "binding", ref: text)) }
        return .success(r)
    }

    func bindingShow(_ ctx: RouteContext) -> HandlerResult {
        withDevicesAndBindings { devs, snap in
            switch lookup(ctx.params["id"] ?? "", snap) {
            case .failure(let f): return .failure(f)
            case .success(let r): return .ok(BindingTable.view(r, controls: controls(of: r.scope.device ?? "", devs), ctx: actionContext()), matched: .id)
            }
        }
    }

    // MARK: Bindings: writing

    /// A device named in a body: its id, by the one lookup rule.
    func bodyDevice(_ ctx: RouteContext, _ devs: [DeviceFact]) -> Result<DeviceFact, Failure> {
        guard let text = ctx.body["device"]?.asString, !text.isEmpty else { return .failure(.invalid("A binding belongs to a device: send \"device\".", reason: "missing-member", member: "device")) }
        switch device(ctx, text, in: devs) { case .failure(let f): return .failure(f); case .success(let (d, _)): return .success(d) }
    }

    func bodyApp(_ ctx: RouteContext) -> Result<String?, Failure> {
        guard let a = ctx.body["app"], !a.isNull else { return .success(nil) }
        guard let text = a.asString, let n = host.normaliseApp(text) else {
            return .failure(problemsFailure("That is not an app on this computer.", [Failure.problem(path: "app", code: "not-an-app-here", message: "An app here is named like \(host.appExample).")]))
        }
        return .success(n)
    }

    func checkTrigger(_ t: TriggerRef, _ d: DeviceFact, path: String = "trigger") -> [JSONValue] {
        if !d.controls.isEmpty, !d.controls.contains(where: { $0.kind == t.kind && $0.value == t.value }) {
            return [Failure.problem(path: path, code: "unknown-control", message: "\(d.name) has no control \(BindingCodec.triggerId(t)).", allowed: d.controls.map { BindingCodec.triggerId(TriggerRef(kind: $0.kind, value: $0.value)) })]
        }
        return []
    }

    func ids(_ r: BindingRecord, _ action: String) -> JSONValue { ["action": .string(action), "id": .string(r.id), "device": .opt(r.scope.device), "app": .opt(r.scope.app)] }

    func bindingAdd(_ ctx: RouteContext) -> HandlerResult {
        withDevices { devs in
            let d: DeviceFact
            switch bodyDevice(ctx, devs) { case .failure(let f): return .failure(f); case .success(let x): d = x }
            let app: String?
            switch bodyApp(ctx) { case .failure(let f): return .failure(f); case .success(let x): app = x }
            guard let triggerText = ctx.body["trigger"]?.asString, let trig = BindingCodec.parseTrigger(triggerText) else {
                return .failure(problemsFailure("The trigger is missing or not one Perch knows.", [Failure.problem(path: "trigger", code: "unreadable", message: "A trigger looks like hidBit-5, wheel-up, control-0x53 or gesture-30 (perch device show lists them).")]))
            }
            var problems = checkTrigger(trig, d)
            let actx = actionContext()
            var action: JSONValue = .null
            switch BindingCodec.buildAction(ctx.body["action"], actx) { case .failure(let p): problems += p; case .success(let a): action = a }
            if !problems.isEmpty { return .failure(problemsFailure("That binding is not valid.", problems)) }
            let note = ctx.body["note"]?.asString ?? BindingCodec.defaultNote(action, actx)
            let scope = BindingScope2(device: d.id, app: app)
            let id = BindingCodec.bindingId(device: d.id, app: app, trigger: trig)
            let result = host.editBindings(source: source(ctx), apply: !ctx.dryRun) { [self] snap in
                if BindingTable.find(snap, device: d.id, app: app, trigger: trig) != nil {
                    return .failure(problemsFailure("That control already has a binding here.", [Failure.problem(path: "trigger", code: "already-bound", message: "Use binding set to change \(id).")]))
                }
                var work = snap
                var own = BindingTable.own(work, scope)
                own.append(BindingTable.make(trigger: trig, action: action, note: note))
                BindingTable.setOwn(&work, scope, own, appName: ctx.body["appName"]?.asString)
                var data = BindingTable.find(work, device: d.id, app: app, trigger: trig).map { BindingTable.view($0, controls: d.controls, ctx: actx) }?.asObject ?? [:]
                if ctx.dryRun { data["dryRun"] = true }
                return .success(BindingEdit(newBase: work.base == snap.base ? nil : work.base, newProfiles: work.profiles == snap.profiles ? nil : work.profiles, data: .object(data),
                                            changes: [["action": "create", "id": .string(id), "device": .string(d.id), "app": .opt(app)]]))
            }
            return finish(ctx, result)
        }
    }

    func bindingSet(_ ctx: RouteContext) -> HandlerResult {
        withDevices { devs in
            let actx = actionContext()
            let body = ctx.body.asObject ?? [:]
            if body.isEmpty { return .failure(.invalid("Send trigger, action or note to change.", reason: "empty-body", member: "trigger")) }
            let givenId = ctx.params["id"] ?? ""
            let result = host.editBindings(source: source(ctx), apply: !ctx.dryRun) { [self] snap in
                switch lookup(givenId, snap) {
                case .failure(let f): return .failure(f)
                case .success(let r):
                    let dev = devs.first { $0.id == r.scope.device }
                    var problems: [JSONValue] = []
                    var trig = r.trigger
                    if let t = body["trigger"] {
                        if let text = t.asString, let parsed = BindingCodec.parseTrigger(text) { trig = parsed } else { problems.append(Failure.problem(path: "trigger", code: "unreadable", message: "A trigger looks like hidBit-5, wheel-up or control-0x53.")) }
                    }
                    if trig != r.trigger, let dev { problems += checkTrigger(trig, dev) }
                    var action = r.stored["action"] ?? .null
                    if let a = body["action"] { switch BindingCodec.buildAction(a, actx) { case .failure(let p): problems += p; case .success(let built): action = built } }
                    var note = r.stored["note"]?.asString
                    if let n = body["note"] {
                        if n.isNull { note = nil } else if let s = n.asString { note = s } else { problems.append(Failure.problem(path: "note", code: "wrong-type", message: "note is text, or null to clear it.")) }
                    } else if body["action"] != nil, let old = r.stored["note"]?.asString, old == BindingCodec.defaultNote(r.stored["action"] ?? .null, actx) { note = BindingCodec.defaultNote(action, actx) }
                    if !problems.isEmpty { return .failure(problemsFailure("That change is not valid.", problems)) }
                    var work = snap
                    var own = BindingTable.own(work, r.scope)
                    if trig != r.trigger, own.contains(where: { BindingTable.triggerOf($0) == trig }) {
                        return .failure(problemsFailure("That control already has a binding here.", [Failure.problem(path: "trigger", code: "already-bound", message: "Remove or change \(BindingCodec.bindingId(device: r.scope.device, app: r.scope.app, trigger: trig)) first.")]))
                    }
                    guard let at = own.firstIndex(where: { BindingTable.triggerOf($0) == r.trigger }) else { return .failure(.notFound(kind: "binding", ref: givenId)) }
                    own[at] = BindingTable.make(trigger: trig, action: action, note: note)
                    BindingTable.setOwn(&work, r.scope, own)
                    let newId = BindingCodec.bindingId(device: r.scope.device, app: r.scope.app, trigger: trig)
                    let changed = work != snap
                    var data = BindingTable.find(work, device: r.scope.device, app: r.scope.app, trigger: trig).map { BindingTable.view($0, controls: dev?.controls ?? [], ctx: actx) }?.asObject ?? [:]
                    data["previousId"] = .string(r.id); data["changed"] = .bool(changed)
                    if ctx.dryRun { data["dryRun"] = true }
                    var changes: [JSONValue] = []
                    if changed {
                        if newId != r.id { changes = [ids(r, "delete"), ["action": "create", "id": .string(newId), "device": .opt(r.scope.device), "app": .opt(r.scope.app)]] } else { changes = [ids(r, "update")] }
                    }
                    return .success(BindingEdit(newBase: changed && work.base != snap.base ? work.base : nil, newProfiles: changed && work.profiles != snap.profiles ? work.profiles : nil, data: .object(data), changes: changes))
                }
            }
            return finish(ctx, result, matched: .id)
        }
    }

    func bindingRemove(_ ctx: RouteContext) -> HandlerResult {
        withDevices { devs in
            let actx = actionContext()
            let givenId = ctx.params["id"] ?? ""
            let result = host.editBindings(source: source(ctx), apply: !ctx.dryRun) { [self] snap in
                switch lookup(givenId, snap) {
                case .failure(let f): return .failure(f)
                case .success(let r):
                    var work = snap
                    BindingTable.setOwn(&work, r.scope, BindingTable.own(work, r.scope).filter { BindingTable.triggerOf($0) != r.trigger })
                    let controls = devs.first { $0.id == r.scope.device }?.controls ?? []
                    let name = BindingTable.triggerView(r.trigger, controls: controls)["name"]?.asString ?? ""
                    var data = BindingTable.view(r, controls: controls, ctx: actx).asObject ?? [:]
                    data["removed"] = true
                    if ctx.dryRun { data["dryRun"] = true } else { data["undo"] = .string(Self.undoText) }
                    return .success(BindingEdit(newBase: work.base != snap.base ? work.base : nil, newProfiles: work.profiles != snap.profiles ? work.profiles : nil, data: .object(data),
                                                undoMessage: "Removed the \(name) binding", changes: [ids(r, "delete")]))
                }
            }
            return finish(ctx, result, matched: .id)
        }
    }

    func bindingMove(_ ctx: RouteContext) -> HandlerResult {
        guard let to = ctx.body["to"]?.asInt else { return .failure(.invalid("Send {\"to\": <position>} (1 is first).", reason: "wrong-type", member: "to")) }
        let givenId = ctx.params["id"] ?? ""
        let result = host.editBindings(source: source(ctx), apply: !ctx.dryRun) { [self] snap in
            switch lookup(givenId, snap) {
            case .failure(let f): return .failure(f)
            case .success(let r):
                var work = snap
                let own = BindingTable.own(work, r.scope)
                guard to >= 1, to <= own.count else { return .failure(problemsFailure("There is no position \(to).", [Failure.problem(path: "to", code: "out-of-range", message: "to is 1 to \(own.count).", min: 1, max: Double(own.count))])) }
                BindingTable.setOwn(&work, r.scope, BindingTable.moved(own, from: r.order - 1, to: to - 1))
                let moved = BindingTable.find(work, device: r.scope.device, app: r.scope.app, trigger: r.trigger)
                var data = moved.map { BindingTable.view($0, controls: [], ctx: actionContext()) }?.asObject ?? [:]
                data["previousOrder"] = .num(r.order); data["changed"] = .bool(to != r.order)
                if ctx.dryRun { data["dryRun"] = true }
                let changed = to != r.order
                return .success(BindingEdit(newBase: changed && work.base != snap.base ? work.base : nil, newProfiles: changed && work.profiles != snap.profiles ? work.profiles : nil, data: .object(data),
                                            changes: changed ? [ids(r, "move")] : []))
            }
        }
        return finish(ctx, result, matched: .id)
    }

    // MARK: Clear

    func clearTarget(_ ctx: RouteContext, _ devs: [DeviceFact]) -> Result<BindingScope2, Failure> {
        let d: DeviceFact
        switch bodyDevice(ctx, devs) { case .failure(let f): return .failure(f); case .success(let x): d = x }
        switch bodyApp(ctx) { case .failure(let f): return .failure(f); case .success(let a): return .success(BindingScope2(device: d.id, app: a)) }
    }

    func clearConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        guard case .success(let devs) = devices(), case .success(let scope) = clearTarget(ctx, devs), case .success(let snap) = snapshot() else { return ConfirmationPlan(effects: ["Removes the bindings."], plan: [:], undo: Self.undoText) }
        let n = BindingTable.own(snap, scope).count
        let name = devs.first { $0.id == scope.device }?.name ?? scope.device ?? ""
        let place = scope.app.map { "\(name) in \($0)" } ?? "\(name) (all apps)"
        return ConfirmationPlan(effects: ["Removes \(n) binding\(n == 1 ? "" : "s") from \(place)."], plan: ["scope": scope.json, "removed": .num(n), "dryRun": true], undo: Self.undoText)
    }

    func bindingClear(_ ctx: RouteContext) -> HandlerResult {
        withDevices { devs in
            let scope: BindingScope2
            switch clearTarget(ctx, devs) { case .failure(let f): return .failure(f); case .success(let s): scope = s }
            let name = devs.first { $0.id == scope.device }?.name ?? ""
            let result = host.editBindings(source: source(ctx), apply: !ctx.dryRun) { [self] snap in
                var work = snap
                let own = BindingTable.records(snap).filter { $0.scope == scope }
                BindingTable.setOwn(&work, scope, [])
                var data: [String: JSONValue] = ["scope": scope.json, "removed": .num(own.count)]
                if ctx.dryRun { data["dryRun"] = true } else if !own.isEmpty { data["undo"] = .string(Self.undoText) }
                return .success(BindingEdit(newBase: work.base != snap.base ? work.base : nil, newProfiles: work.profiles != snap.profiles ? work.profiles : nil, data: .object(data),
                                            undoMessage: own.isEmpty ? nil : "Cleared \(own.count) binding\(own.count == 1 ? "" : "s") from \(name)", changes: own.map { ids($0, "delete") }))
            }
            return finish(ctx, result)
        }
    }

    // MARK: Export and import

    func bindingExport(_ ctx: RouteContext) -> HandlerResult {
        withDevicesAndBindings { devs, snap in
            var deviceId: String?
            if let d = ctx.query["device"], !d.isEmpty { switch device(ctx, d, in: devs) { case .failure(let f): return .failure(f); case .success(let (f, _)): deviceId = f.id } }
            let app = ctx.query["app"].flatMap { $0.isEmpty ? nil : (host.normaliseApp($0) ?? $0) }
            let include = ctx.queryBool("includeSensitive")
            let actx = actionContext()
            var items: [JSONValue] = [], sensitive = false
            for r in BindingTable.records(snap) where r.scope.device != nil && (deviceId == nil || r.scope.device == deviceId) && (app == nil || r.scope.app == app) {
                let (item, s) = BindingPorts.exportItem(r, controls: controls(of: r.scope.device ?? "", devs), ctx: actx, includeSensitive: include)
                items.append(item); sensitive = sensitive || s
            }
            return .ok(BindingPorts.exportFile(items: items, sensitive: sensitive, includeSensitive: include, app: "Perch", version: ctx.host.appVersion, platform: ctx.host.platform, exportedAt: ctx.clock.isoNow()))
        }
    }

    struct ImportOptions { var file: JSONValue; var onConflict: String; var allowRedacted: Bool; var dry: Bool }

    func importOptions(_ ctx: RouteContext) -> Result<ImportOptions, Failure> {
        guard let file = ctx.body["file"] else { return .failure(.invalid("Send {\"file\": <export file>}.", reason: "missing-member", member: "file")) }
        let policy = ctx.body["onConflict"]?.asString ?? "skip"
        guard ["skip", "replace", "rename"].contains(policy) else {
            return .failure(.validation("onConflict is skip or replace.", problems: [Failure.problem(path: "onConflict", code: "not-allowed", message: "Not a conflict policy.", allowed: ["skip", "replace"])]))
        }
        if let a = ctx.body["allowRedacted"], a.asBool == nil { return .failure(.invalid("allowRedacted is true or false.", reason: "wrong-type", member: "allowRedacted")) }
        return .success(ImportOptions(file: file, onConflict: policy, allowRedacted: ctx.body["allowRedacted"]?.asBool ?? false, dry: ctx.dryRun || ctx.body["dryRun"]?.asBool == true))
    }

    func importOutcome(_ o: ImportOptions, devs: [DeviceFact], snap: BindingSnapshot) -> Result<BindingPorts.ImportOutcome, Failure> {
        BindingPorts.plan(file: o.file, snap: snap, knownDevices: Set(devs.map(\.id)), onConflict: o.onConflict, allowRedacted: o.allowRedacted, ctx: actionContext(),
                          normaliseApp: { [host] in host.normaliseApp($0) }, appExample: host.appExample, controlsOf: { [self] in controls(of: $0, devs) })
    }

    func importPlan(_ ctx: RouteContext) -> Result<BindingPorts.ImportOutcome, Failure> {
        switch (importOptions(ctx), devices(), snapshot()) {
        case (.failure(let f), _, _), (_, .failure(let f), _), (_, _, .failure(let f)): return .failure(f)
        case (.success(let o), .success(let devs), .success(let snap)): return importOutcome(o, devs: devs, snap: snap)
        }
    }

    func importTier(_ ctx: RouteContext) -> Tier {
        guard case .success(let o) = importOptions(ctx), !o.dry, o.onConflict == "replace", case .success(let plan) = importPlan(ctx) else { return .guarded }
        return plan.replaced == 0 ? .guarded : .destructive
    }

    func importConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        guard case .success(let plan) = importPlan(ctx) else { return ConfirmationPlan(effects: ["Replaces existing bindings."], plan: [:], undo: Self.undoText) }
        return ConfirmationPlan(effects: ["Replaces \(plan.replaced) existing binding\(plan.replaced == 1 ? "" : "s")."], plan: ["plan": .array(plan.plan), "summary": plan.summary, "dryRun": true, "undo": .string(Self.undoText)], undo: Self.undoText)
    }

    func bindingImport(_ ctx: RouteContext) -> HandlerResult {
        switch (importOptions(ctx), devices()) {
        case (.failure(let f), _), (_, .failure(let f)): return .failure(f)
        case (.success(let o), .success(let devs)):
            let result = host.editBindings(source: source(ctx), apply: !o.dry) { [self] snap in
                switch importOutcome(o, devs: devs, snap: snap) {
                case .failure(let f): return .failure(f)
                case .success(let plan):
                    var data: [String: JSONValue] = ["plan": .array(plan.plan), "summary": plan.summary]
                    if o.dry { data["dryRun"] = true }
                    if plan.replaced > 0 { data["undo"] = .string(Self.undoText) }
                    let n = plan.newSnap
                    return .success(BindingEdit(newBase: plan.wouldChange && n.base != snap.base ? n.base : nil, newProfiles: plan.wouldChange && n.profiles != snap.profiles ? n.profiles : nil, data: .object(data),
                                                undoMessage: plan.replaced > 0 ? "Replaced \(plan.replaced) binding\(plan.replaced == 1 ? "" : "s") from an import" : nil, changes: plan.changes))
                }
            }
            return finish(ctx, result)
        }
    }

    // MARK: Profiles

    func profileEntry(_ scope: BindingScope2, _ appName: String?, _ count: Int, _ devs: [DeviceFact]) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string(BindingCodec.profileId(device: scope.device, app: scope.app)), "scope": BindingTable.scopeView(scope, appName: appName), "bindingCount": .num(count)]
        o["device"] = .opt(scope.device); o["app"] = .opt(scope.app); o["appName"] = .opt(appName)
        o["deviceName"] = .opt(scope.device.flatMap { d in devs.first { $0.id == d }?.name })
        return .object(o)
    }

    func profileList(_ ctx: RouteContext) -> HandlerResult {
        withDevicesAndBindings { devs, snap in
            var rows: [JSONValue] = []
            let appFilter = ctx.query["app"].map { host.normaliseApp($0) ?? $0 }
            for p in BindingTable.scopes(snap) where !p.scope.isEverything && (appFilter == nil || p.scope.app == appFilter) && (ctx.query["device"] == nil || p.scope.device == ctx.query["device"]) {
                rows.append(profileEntry(p.scope, p.appName, p.bindings.count, devs))
            }
            return page(ctx, rows)
        }
    }

    /// A profile by its id (`device~app`) or by a bare app id (every profile of that app).
    func profileScopes(_ ref: String, _ snap: BindingSnapshot) -> [BindingScope2] {
        let all = BindingTable.scopes(snap).map(\.scope).filter { !$0.isEverything }
        if let (d, a) = BindingCodec.parseProfileId(ref) { return all.filter { $0.device == d && $0.app == a } }
        let app = host.normaliseApp(ref) ?? ref
        return all.filter { $0.app == app }
    }

    func profileShow(_ ctx: RouteContext) -> HandlerResult {
        withDevicesAndBindings { devs, snap in
            let ref = ctx.params["ref"] ?? ""
            let found = profileScopes(ref, snap)
            guard !found.isEmpty else { return .failure(.notFound(kind: "profile", ref: ref)) }
            let actx = actionContext()
            let appName = BindingTable.scopes(snap).first { $0.scope == found[0] }?.appName
            var entry = profileEntry(found[0], appName, BindingTable.own(snap, found[0]).count, devs).asObject ?? [:]
            entry["bindings"] = .array(BindingTable.records(snap).filter { $0.scope == found[0] }.map { BindingTable.view($0, controls: controls(of: $0.scope.device ?? "", devs), ctx: actx) })
            if found.count > 1 { entry["alsoOn"] = .array(found.dropFirst().map { .string(BindingCodec.profileId(device: $0.device, app: $0.app)) }) }
            return .ok(.object(entry), matched: .id)
        }
    }

    func profileAdd(_ ctx: RouteContext) -> HandlerResult {
        withDevices { devs in
            guard let text = ctx.body["app"]?.asString, !text.isEmpty else { return .failure(.invalid("Send {\"app\": \"...\"}.", reason: "missing-member", member: "app")) }
            guard let app = host.normaliseApp(text) else {
                return .failure(problemsFailure("That is not an app on this computer.", [Failure.problem(path: "app", code: "not-an-app-here", message: "An app here is named like \(host.appExample).")]))
            }
            var deviceId: String?
            if let d = ctx.body["device"], !d.isNull {
                guard let t = d.asString else { return .failure(.invalid("device is text.", reason: "wrong-type", member: "device")) }
                switch device(ctx, t, in: devs) { case .failure(let f): return .failure(f); case .success(let (f, _)): deviceId = f.id }
            }
            let scope = BindingScope2(device: deviceId, app: app)
            let appName = ctx.body["appName"]?.asString
            let result = host.editBindings(source: source(ctx), apply: !ctx.dryRun) { [self] snap in
                if BindingTable.profileIndex(snap, scope) != nil {
                    return .success(BindingEdit(data: ["created": false, "profile": profileEntry(scope, appName, BindingTable.own(snap, scope).count, devs)]))
                }
                var work = snap
                BindingTable.setOwn(&work, scope, [], appName: appName)
                var data: [String: JSONValue] = ["created": true, "profile": profileEntry(scope, appName, 0, devs)]
                if ctx.dryRun { data["dryRun"] = true }
                return .success(BindingEdit(newProfiles: work.profiles, data: .object(data), changes: []))
            }
            return finish(ctx, result)
        }
    }

    func profileRemoveConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        guard case .success(let snap) = snapshot() else { return ConfirmationPlan(effects: ["Removes the profile."], plan: [:], undo: Self.undoText) }
        let found = profileScopes(ctx.params["ref"] ?? "", snap).filter { $0.app != nil }
        let n = found.reduce(0) { $0 + BindingTable.own(snap, $1).count }
        let app = found.first?.app ?? ctx.params["ref"] ?? ""
        let name = BindingTable.scopes(snap).first { $0.scope.app == app && $0.appName != nil }?.appName ?? app
        return ConfirmationPlan(effects: ["Removes the profile for \(name) on \(found.count) device\(found.count == 1 ? "" : "s"), with \(n) binding\(n == 1 ? "" : "s")."],
                                plan: ["app": .string(app), "removed": ["profiles": .num(found.count), "bindings": .num(n)], "dryRun": true], undo: Self.undoText)
    }

    func profileRemove(_ ctx: RouteContext) -> HandlerResult {
        let ref = ctx.params["ref"] ?? ""
        let result = host.editBindings(source: source(ctx), apply: !ctx.dryRun) { [self] snap in
            let found = profileScopes(ref, snap)
            guard !found.isEmpty else { return .failure(.notFound(kind: "profile", ref: ref)) }
            guard found.allSatisfy({ $0.app != nil }) else { return .failure(problemsFailure("Only an app's profile can be removed.", [Failure.problem(path: "ref", code: "not-an-app-profile", message: "To clear a device's bindings use binding clear.")])) }
            var work = snap
            var removed = 0
            var changes: [JSONValue] = []
            for s in found {
                for r in BindingTable.records(snap) where r.scope == s { removed += 1; changes.append(ids(r, "delete")) }
                work.profiles.removeAll { BindingTable.profileScope($0) == s }
            }
            let app = found[0].app ?? ""
            let name = BindingTable.scopes(snap).first { $0.scope.app == app && $0.appName != nil }?.appName ?? app
            var data: [String: JSONValue] = ["app": .string(app), "removed": ["profiles": .num(found.count), "bindings": .num(removed)]]
            if ctx.dryRun { data["dryRun"] = true } else { data["undo"] = .string(Self.undoText) }
            return .success(BindingEdit(newProfiles: work.profiles, data: .object(data), undoMessage: "Removed the profile for \(name)", changes: changes))
        }
        return finish(ctx, result, matched: .id)
    }

    /// Which bindings apply now and why: the device and app that decide it, the scopes looked at from most to least specific, and the plain fact that nothing switches.
    func profileActive(_ ctx: RouteContext) -> HandlerResult {
        withDevicesAndBindings { devs, snap in
            let active = host.activeContext()
            var deviceId = active.device
            if let d = ctx.query["device"], !d.isEmpty { switch device(ctx, d, in: devs) { case .failure(let f): return .failure(f); case .success(let (f, _)): deviceId = f.id } }
            var app = active.app, appName = active.appName
            if let a = ctx.query["app"], !a.isEmpty { app = host.normaliseApp(a) ?? a; appName = BindingTable.scopes(snap).first { $0.scope.app == app && $0.appName != nil }?.appName }
            let want = BindingScope2(device: deviceId, app: app)
            let chain = BindingTable.scopeChain(want).map { s -> JSONValue in
                let exists = s.isEverything ? !snap.base.isEmpty : BindingTable.profileIndex(snap, s) != nil
                return ["scope": s.json, "id": .string(BindingCodec.profileId(device: s.device, app: s.app)), "exists": .bool(exists), "bindingCount": .num(BindingTable.own(snap, s).count)]
            }
            let applies = BindingTable.scopeChain(want).filter { !BindingTable.own(snap, $0).isEmpty }.map { JSONValue.string(BindingCodec.profileId(device: $0.device, app: $0.app)) }
            let reason: String
            if active.paused { reason = "Perch is paused, so no binding runs." }
            else if deviceId == nil { reason = "No device has sent a press yet, so Perch has no device to choose bindings for. Name one with --device." }
            else if app == nil { reason = "The app in front is not known, so only the device's bindings for all apps apply." }
            else { reason = applies.isEmpty ? "Nothing is bound for this device and app: its controls do what the hardware does." : "Bindings come from the most specific profile that has the control: device and app, then the app, then the device, then everything." }
            return .ok(["device": .opt(deviceId), "deviceName": .opt(devs.first { $0.id == deviceId }?.name), "app": .opt(app), "appName": .opt(appName), "paused": .bool(active.paused),
                        "chain": .array(chain), "applies": .array(applies), "reason": .string(reason), "switching": ["available": false, "reason": .string(DevicesModule.switchingReason)]])
        }
    }

    // MARK: Keyboard keymap

    func keymapShow(_ ctx: RouteContext) -> HandlerResult {
        withDevices { devs in
            let boards = devs.filter { $0.family == "keyboard" }
            let board: DeviceFact, m: RefMatch
            switch device(ctx, ctx.params["board"] ?? "", in: boards) { case .failure(let f): return .failure(f); case .success(let x): (board, m) = x }
            var layer: Int?
            if let l = ctx.query["layer"] { guard let n = Int(l), n >= 0 else { return .failure(.invalid("layer is a number from 0.", reason: "wrong-type", member: "layer")) }; layer = n }
            switch host.keymap(board: board.id) {
            case .unknownBoard: return .failure(.notFound(kind: "board", ref: ctx.params["board"] ?? ""))
            case .notAvailable(let why): return .failure(.unsupported(feature: "keyboardKeymap", platform: ctx.host.platform, reason: why))
            case .keymap(let k):
                if let layer, layer >= k.layers { return .failure(.validation("\(k.name) has \(k.layers) layers.", problems: [Failure.problem(path: "layer", code: "out-of-range", message: "layer is 0 to \(k.layers - 1).", min: 0, max: Double(k.layers - 1))])) }
                func rows(_ l: Int) -> JSONValue { .array(k.keys[l].map { .array($0.map { JSONValue.opt($0) }) }) }
                var o: [String: JSONValue] = ["board": .string(k.board), "name": .string(k.name), "layers": .num(k.layers), "rows": .num(k.rows), "columns": .num(k.columns), "writable": false]
                if let layer { o["layer"] = .num(layer); o["keys"] = rows(layer) } else { o["keys"] = .array((0..<k.keys.count).map { rows($0) }) }
                return .ok(.object(o), matched: m)
            }
        }
    }
}
