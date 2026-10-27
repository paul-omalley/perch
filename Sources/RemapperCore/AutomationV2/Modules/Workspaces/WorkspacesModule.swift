import Foundation

/// The `workspaces` module (docs/cli-api-v2.md sections 9, 10 and 13; docs/workspaces.md "Command line and API"). The routes, the lookup, the plan,
/// import and export, the run job and its results are pure code in this folder. Everything that needs the app goes through `WorkspacesHost`.
public enum WorkspacesModule {
    /// The module without a host: registered, nothing in it. The app registers `descriptor(host:)`; tests that do not care about workspaces keep this.
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor.stub("workspaces", reason: "The workspaces area is not built yet.", features: features)
    }
    static let features: [String: ModuleFeature] = [
        "workspaceCancel": ModuleFeature(available: false, reason: "Cancelling a workspace run arrives with the workspaces area."),
    ]

    public static func descriptor(host: WorkspacesHost, makeId: @escaping () -> String = { UUID().uuidString }) -> ModuleDescriptor {
        let routes = WorkspaceRoutes(host: host, makeId: makeId)
        return ModuleDescriptor(
            id: "workspaces",
            routes: routes.all(),
            jobKinds: ["workspace.run"],
            events: ["workspace.changed"],
            schemas: [],
            capabilities: { _ in
                let missing = host.missingPermissions()
                return ModuleCapabilities(area: ModuleFeature(available: true), features: [
                    "workspaceCancel": ModuleFeature(available: true),
                    "workspaceCapture": missing.isEmpty ? ModuleFeature(available: true) : ModuleFeature(available: false, reason: "Needs \(missing.joined(separator: ", ")) permission."),
                ])
            },
            cliFragments: ["workspaces.json"])
    }
}

/// The routes. One instance per module registration; it holds the host and the id source.
final class WorkspaceRoutes {
    let host: WorkspacesHost
    let makeId: () -> String
    init(host: WorkspacesHost, makeId: @escaping () -> String) { self.host = host; self.makeId = makeId }

    func all() -> [Route] {
        var r: [Route] = []
        r.append(Route("GET", "/v2/workspaces", etag: true, handler: list))
        r.append(Route("POST", "/v2/workspaces", tier: .guarded, dryRun: true, body: ["name", "items", "from"], handler: create))
        r.append(Route("GET", "/v2/workspaces:status", handler: status))
        r.append(Route("POST", "/v2/workspaces:cancel", body: [], handler: cancel))
        r.append(Route("GET", "/v2/workspaces:capture", handler: candidates))
        r.append(Route("POST", "/v2/workspaces:capture", tier: .guarded, dryRun: true, body: ["name", "windows", "apps", "all"], handler: capture))
        r.append(Route("GET", "/v2/workspaces:export", tier: .safe, escalate: { $0.queryBool("includeSensitive") ? .guarded : .safe }, handler: export))
        r.append(Route("POST", "/v2/workspaces:import", tier: .guarded, dryRun: true, body: ["file", "onConflict", "allowRedacted"], bodyRequired: true,
                       escalate: { [unowned self] ctx in self.importTier(ctx) }, confirmPlan: { [unowned self] ctx in self.importConfirmation(ctx) }, handler: importFile))
        r.append(Route("GET", "/v2/workspaces/{ref}", etag: true, handler: show))
        r.append(Route("PATCH", "/v2/workspaces/{ref}", tier: .guarded, dryRun: true, ifMatch: true, etag: true, body: ["name", "items", "fromOpen"], bodyRequired: true, handler: patch))
        r.append(Route("DELETE", "/v2/workspaces/{ref}", tier: .destructive, dryRun: true, confirmPlan: { [unowned self] ctx in self.deleteConfirmation(ctx) }, handler: delete))
        r.append(Route("POST", "/v2/workspaces/{ref}/duplicate", tier: .guarded, dryRun: true, body: ["name"], handler: duplicate))
        r.append(Route("GET", "/v2/workspaces/{ref}/plan", handler: plan))
        r.append(Route("POST", "/v2/workspaces/{ref}/run", tier: .guarded, async: true, dryRun: true, body: [], handler: run))
        r.append(Route("POST", "/v2/workspaces/{ref}/items", tier: .guarded, dryRun: true,
                       body: ["app", "window", "display", "layout", "frame", "titleContains", "launchIfClosed", "launchTimeoutSeconds", "minimised"], bodyRequired: true, handler: itemAdd))
        r.append(Route("PATCH", "/v2/workspaces/{ref}/items/{item}", tier: .guarded, dryRun: true, ifMatch: true,
                       body: ["display", "layout", "frame", "titleContains", "launchIfClosed", "launchTimeoutSeconds", "minimised", "appName"], bodyRequired: true, handler: itemSet))
        r.append(Route("DELETE", "/v2/workspaces/{ref}/items/{item}", tier: .guarded, dryRun: true, handler: itemRemove))
        r.append(Route("POST", "/v2/workspaces/{ref}/items/{item}/move", tier: .guarded, dryRun: true, body: ["to"], bodyRequired: true, handler: itemMove))
        return r
    }

    // MARK: Helpers

    private func source(_ ctx: RouteContext) -> String { ctx.headers["x-perch-client"] == "cli" ? "cli" : "api" }

    private func sorted(_ list: [Workspace]) -> [Workspace] {
        let order = list.map { RefCandidate(id: $0.id, name: $0.name) }.sorted { Ref.order($0, $1) }.map(\.id)
        return order.compactMap { id in list.first { $0.id == id } }
    }

    /// `limit` and `cursor` (an offset) for a list reply.
    private func page(_ ctx: RouteContext, _ rows: [JSONValue]) -> Result<JSONValue, Failure> {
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
        let slice = Array(rows.dropFirst(start).prefix(limit))
        var o: [String: JSONValue] = ["items": .array(slice)]
        if start + limit < rows.count { o["next"] = .string(String(start + limit)) }
        return .success(.object(o))
    }

    /// Look the `{ref}` up and hand the workspace (and the whole list it came from) to `body`.
    private func withWorkspace(_ ctx: RouteContext, _ body: (_ w: Workspace, _ matched: RefMatch, _ all: [Workspace]) -> HandlerResult) -> HandlerResult {
        let all = host.workspaces()
        switch ctx.resolve(kind: "workspace", ref: ctx.params["ref"] ?? "", in: WorkspaceApi.candidates(all)) {
        case .failure(let f): return .failure(f)
        case .success(let (c, m)):
            guard let w = all.first(where: { $0.id == c.id }) else { return .failure(.internalError()) }
            return body(w, m, all)
        }
    }

    private func findItem(_ ctx: RouteContext, in w: Workspace) -> Result<WorkspaceItem, Failure> {
        switch ctx.resolve(kind: "workspace item", ref: ctx.params["item"] ?? "", in: WorkspaceApi.itemCandidates(w)) {
        case .failure(let f): return .failure(f)
        case .success(let (c, _)): return .success(w.items.first { $0.id == c.id }!)
        }
    }

    private func edit(_ ctx: RouteContext, undo: String? = nil, _ change: @escaping ([Workspace]) -> [Workspace]?) -> Failure? {
        switch host.edit(source: source(ctx), undo: undo, change) {
        case .applied: return nil
        case .declined: return Failure(.conflict, "The workspace changed while it was being edited. Nothing was changed.", details: ["reason": "changed"], hint: "Read it again and repeat the change.")
        case .timedOut: return .busy("Perch's main thread did not answer in time.")
        }
    }

    private func changed(_ ctx: RouteContext, _ action: String, _ w: Workspace) {
        ctx.events.publish("workspace.changed", ["action": .string(action), "id": .string(w.id), "name": .string(w.name), "revision": .string(ctx.services.revision.current), "source": .string(source(ctx))])
    }

    private func counts(_ n: Int) -> String { "\(n) app\(n == 1 ? "" : "s")" }

    private func permission() -> Failure {
        Failure.permission("accessibility", message: "Workspaces needs Accessibility permission to move windows.", pane: "macos:Privacy_Accessibility",
                           hint: "Allow Perch in System Settings, Privacy & Security, Accessibility.")
    }

    private func summaryOf(_ w: Workspace) -> JSONValue { ["id": .string(w.id), "name": .string(w.name), "itemCount": .num(w.items.count)] }

    // MARK: Reads

    func list(_ ctx: RouteContext) -> HandlerResult {
        let rows = sorted(host.workspaces()).map { WorkspaceApi.listEntry($0) }
        switch page(ctx, rows) { case .failure(let f): return .failure(f); case .success(let d): return .ok(d) }
    }

    func show(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w, m, _ in .ok(WorkspaceApi.showJSON(w, displays: host.displays()), matched: m) }
    }

    func plan(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w, m, _ in .ok(buildPlan(w).json, matched: m) }
    }

    func buildPlan(_ w: Workspace) -> WorkspacePlanResult {
        WorkspacePlanApi.make(workspace: w, displays: host.displays(), running: host.runningApps(), isInstalled: { [host] in host.isInstalled(bundleID: $0) }, missingPermissions: host.missingPermissions())
    }

    // MARK: Create, update, delete

    func create(_ ctx: RouteContext) -> HandlerResult {
        let existing = host.workspaces()
        var raw: JSONValue
        let given = ctx.body["name"]
        if let g = given, g.asString == nil { return .failure(.invalid("name must be text.", reason: "wrong-type", member: "name")) }
        if ctx.body["items"] != nil && ctx.body["from"] != nil { return .failure(.invalid("Give items or from, not both.", reason: "conflicting-members", member: "from")) }
        if let from = ctx.body["from"] {
            guard var o = from.asObject else { return .failure(.invalid("from must be a workspace object.", reason: "wrong-type", member: "from")) }
            o["id"] = nil                                              // a new workspace gets new ids, as a duplicate does
            if let items = o["items"]?.asArray { o["items"] = .array(items.map { e in if var io = e.asObject { io["id"] = nil; return .object(io) }; return e }) }
            if let n = given?.asString, !n.trimmingCharacters(in: .whitespaces).isEmpty { o["name"] = .string(n) }
            raw = .object(o)
        } else {
            if let items = ctx.body["items"], items.asArray == nil { return .failure(.invalid("items must be a list.", reason: "wrong-type", member: "items")) }
            let name = given?.asString?.trimmingCharacters(in: .whitespaces) ?? ""
            raw = ["name": .string(name.isEmpty ? WorkspaceNames.suggested(existing: existing) : name), "items": ctx.body["items"] ?? []]
        }
        guard let norm = WorkspaceNormaliser.normalise(raw, makeId: makeId), var w = WorkspaceNormaliser.decode(norm.json) else {
            return .failure(.validation("That is not a workspace.", problems: [Failure.problem(path: "from", code: "not-a-workspace", message: "Expected a workspace object with a name and items.")]))
        }
        let wanted = w.name
        w.name = WorkspaceNames.unique(wanted, existing: existing)
        w.createdAt = Workspace.timestamp(ctx.clock.now())
        var warnings: [String] = []
        if w.name != wanted { warnings.append("A workspace called \"\(wanted)\" exists, so this one is called \"\(w.name)\".") }
        let data: JSONValue = ["workspace": WorkspaceApi.workspaceJSON(w), "repaired": .array(norm.repaired.map { .string($0) }), "problems": .array(norm.problems.map { .string($0) }),
                               "message": .string("Created \(w.name) (\(counts(w.items.count)))")]
        if ctx.dryRun {
            var r = Reply(data.merging(["dryRun": true])); r.warnings = warnings; return .reply(r)
        }
        let made = w
        if let f = edit(ctx, { var l = $0; l.append(made); return l }) { return .failure(f) }
        changed(ctx, "create", w)
        var reply = Reply(data, status: 201)
        reply.warnings = warnings
        reply.headers["Location"] = "/v2/workspaces/\(w.id)"
        return .reply(reply)
    }

    func patch(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w0, matched, all in
            if ctx.body.asObject?.isEmpty ?? true { return .failure(.invalid("There is nothing to change.", reason: "empty-patch", hint: "Give name, items or fromOpen.")) }
            var newName: String?
            if let n = ctx.body["name"] {
                guard let s = n.asString else { return .failure(.invalid("name must be text.", reason: "wrong-type", member: "name")) }
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return .failure(.validation("The name cannot be empty.", problems: [Failure.problem(path: "name", code: "empty", message: "Give the workspace a name.")])) }
                newName = t
            }
            var fromOpen = false
            if let f = ctx.body["fromOpen"] { guard let b = f.asBool else { return .failure(.invalid("fromOpen must be true or false.", reason: "wrong-type", member: "fromOpen")) }; fromOpen = b }
            if ctx.body["items"] != nil && fromOpen { return .failure(.invalid("Give items or fromOpen, not both.", reason: "conflicting-members", member: "fromOpen")) }
            var newItems: [WorkspaceItem]?
            var repaired: [String] = [], problems: [String] = []
            if let items = ctx.body["items"] {
                guard items.asArray != nil else { return .failure(.invalid("items must be a list.", reason: "wrong-type", member: "items")) }
                let pseudo: JSONValue = ["id": .string(w0.id), "name": .string(w0.name), "items": items]
                guard let norm = WorkspaceNormaliser.normalise(pseudo, makeId: makeId), let decoded = WorkspaceNormaliser.decode(norm.json) else { return .failure(.internalError()) }
                newItems = decoded.items; repaired = norm.repaired; problems = norm.problems
            }
            var updatedCount: Int?, missing: [String] = []
            if fromOpen {
                guard let result = host.updatedFromOpen(w0) else { return .failure(permission()) }
                newItems = result.workspace.items; updatedCount = result.updated; missing = result.missing
            }
            let wanted = newName, id = w0.id, items = newItems
            let change: ([Workspace]) -> [Workspace]? = { list in
                guard let i = list.firstIndex(where: { $0.id == id }) else { return nil }
                var l = list
                if let n = wanted { l[i].name = WorkspaceNames.unique(n, existing: list, except: id) }
                if let items { l[i].items = items }
                return l
            }
            guard let preview = change(all), let w1 = preview.first(where: { $0.id == id }) else { return .failure(.internalError()) }
            let didChange = w1 != w0
            var warnings: [String] = []
            if let n = wanted, w1.name != n { warnings.append("A workspace called \"\(n)\" exists, so this one is called \"\(w1.name)\".") }
            let renameOnly = newItems == nil && w1.name != w0.name
            var data: [String: JSONValue] = ["workspace": WorkspaceApi.workspaceJSON(w1), "changed": .bool(didChange), "repaired": .array(repaired.map { .string($0) }), "problems": .array(problems.map { .string($0) })]
            if let updatedCount { data["updated"] = .num(updatedCount); data["missing"] = .array(missing.map { .string($0) }) }
            if !didChange { data["message"] = .string("Nothing changed in \(w0.name)") }
            else if renameOnly { data["message"] = .string("Renamed \(w0.name) to \(w1.name)") }
            else { data["message"] = .string("Updated \(w1.name)" + (updatedCount.map { " (\($0) from the open windows)" } ?? "")) }
            if ctx.dryRun { data["dryRun"] = true; var r = Reply(.object(data)); r.warnings = warnings; r.matched = matched.rawValue; return .reply(r) }
            if didChange {
                if let f = edit(ctx, change) { return .failure(f) }
                changed(ctx, renameOnly ? "rename" : "update", w1)
            }
            var reply = Reply(.object(data)); reply.warnings = warnings; reply.matched = matched.rawValue
            return .reply(reply)
        }
    }

    func deleteConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        var out = ConfirmationPlan(effects: ["Deletes a workspace."], plan: ["removes": ["workspaces": 1]], undo: nil)
        _ = withWorkspace(ctx) { w, _, _ in
            out = ConfirmationPlan(effects: ["Deletes the workspace \(w.name) and its \(counts(w.items.count)). The apps and windows are not touched."],
                                   plan: ["removes": ["workspaces": 1, "apps": .num(w.items.count)]], undo: "Perch shows an Undo button for ten seconds.")
            return .ok([:])
        }
        return out
    }

    func delete(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w, m, _ in
            let plan: JSONValue = ["removes": ["workspaces": 1, "apps": .num(w.items.count)]]
            if ctx.dryRun { return .ok(["dryRun": true, "workspace": summaryOf(w), "plan": plan], matched: m) }
            let id = w.id
            if let f = edit(ctx, undo: "Deleted \(w.name)", { list in list.contains { $0.id == id } ? list.filter { $0.id != id } : nil }) { return .failure(f) }
            changed(ctx, "delete", w)
            return .ok(["deleted": summaryOf(w), "undo": "Perch shows an Undo button for ten seconds.", "message": .string("Deleted \(w.name)")], matched: m)
        }
    }

    func duplicate(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w, m, all in
            var name: String?
            if let n = ctx.body["name"] {
                guard let s = n.asString, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.invalid("name must be text.", reason: "wrong-type", member: "name")) }
                name = s.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var copy = WorkspaceEdit.duplicate(w, existing: all, now: ctx.clock.now())
            copy.id = makeId()
            for i in copy.items.indices { copy.items[i].id = makeId() }
            if let name { copy.name = WorkspaceNames.unique(name, existing: all) }
            let data: JSONValue = ["workspace": WorkspaceApi.workspaceJSON(copy), "message": .string("Duplicated \(w.name) as \(copy.name)")]
            if ctx.dryRun { return .ok(data.merging(["dryRun": true]), matched: m) }
            let made = copy, sourceId = w.id
            if let f = edit(ctx, { list in var l = list; let at = (l.firstIndex { $0.id == sourceId } ?? (l.count - 1)) + 1; l.insert(made, at: min(max(at, 0), l.count)); return l }) { return .failure(f) }
            changed(ctx, "create", copy)
            var reply = Reply(data, status: 201)
            reply.matched = m.rawValue
            reply.headers["Location"] = "/v2/workspaces/\(copy.id)"
            return .reply(reply)
        }
    }

    // MARK: Items

    private func itemReply(_ w: Workspace, _ item: WorkspaceItem?, _ message: String, extra: [String: JSONValue] = [:]) -> JSONValue {
        var o: [String: JSONValue] = ["workspace": summaryOf(w), "message": .string(message)]
        if let item { o["item"] = .object(WorkspaceApi.itemJSON(item)); if let p = WorkspaceItemEdits.position(of: item.id, in: w.items) { o["position"] = .num(p) } }
        for (k, v) in extra { o[k] = v }
        return .object(o)
    }

    func itemAdd(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w, m, _ in
            let fields: WorkspaceItemFields
            switch WorkspaceItemEdits.parse(ctx.body, adding: true) { case .failure(let f): return .failure(f); case .success(let v): fields = v }
            let displays = host.displays()
            var base: WorkspaceItem
            if let windowText = fields.window {
                guard let candidates = host.captureCandidates() else { return .failure(permission()) }
                guard let win = candidates.first(where: { "w\($0.id)" == windowText.lowercased() }) else {
                    return .failure(Failure(.notFound, "There is no open window \(windowText) that capture can save.", details: ["kind": "window", "ref": .string(windowText)], hint: "perch workspace candidates lists them."))
                }
                guard let made = WorkspaceCapture.makeItems(from: [win], displays: displays.map(\.info)).first else { return .failure(.internalError()) }
                base = made
            } else {
                let text = fields.app ?? ""
                guard !text.trimmingCharacters(in: .whitespaces).isEmpty, let app = host.resolveApp(text) else {
                    return .failure(Failure(.notFound, "There is no app \"\(text)\" here.", details: ["kind": "app", "ref": .string(text)], hint: "Give a bundle id such as com.apple.Safari, or the name of an app that is open."))
                }
                base = WorkspaceItemEdits.newItem(app: app, makeId: makeId)
            }
            base.id = makeId()
            let item: WorkspaceItem
            switch WorkspaceItemEdits.apply(fields, to: base, displays: displays) { case .failure(let f): return .failure(f); case .success(let v): item = v }
            var preview = w; preview.items.append(item)
            let data = itemReply(preview, item, "Added \(WorkspaceApi.label(item)) to \(w.name)")
            if ctx.dryRun { return .ok(data.merging(["dryRun": true]), matched: m) }
            let id = w.id
            if let f = edit(ctx, { list in guard let i = list.firstIndex(where: { $0.id == id }) else { return nil }; var l = list; l[i].items.append(item); return l }) { return .failure(f) }
            changed(ctx, "update", preview)
            var reply = Reply(data, status: 201)
            reply.matched = m.rawValue
            return .reply(reply)
        }
    }

    func itemSet(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w, m, _ in
            let old: WorkspaceItem
            switch findItem(ctx, in: w) { case .failure(let f): return .failure(f); case .success(let i): old = i }
            let fields: WorkspaceItemFields
            switch WorkspaceItemEdits.parse(ctx.body, adding: false) { case .failure(let f): return .failure(f); case .success(let v): fields = v }
            let item: WorkspaceItem
            switch WorkspaceItemEdits.apply(fields, to: old, displays: host.displays()) { case .failure(let f): return .failure(f); case .success(let v): item = v }
            var preview = w
            if let at = preview.items.firstIndex(where: { $0.id == old.id }) { preview.items[at] = item }
            let data = itemReply(preview, item, item != old ? "Changed \(WorkspaceApi.label(item)) in \(w.name)" : "Nothing changed for \(WorkspaceApi.label(item))", extra: ["changed": .bool(item != old)])
            if ctx.dryRun { return .ok(data.merging(["dryRun": true]), matched: m) }
            if item != old {
                let wid = w.id, iid = old.id
                if let f = edit(ctx, { list in
                    guard let i = list.firstIndex(where: { $0.id == wid }), let k = list[i].items.firstIndex(where: { $0.id == iid }) else { return nil }
                    var l = list; l[i].items[k] = item; return l
                }) { return .failure(f) }
                changed(ctx, "update", preview)
            }
            var reply = Reply(data); reply.matched = m.rawValue
            return .reply(reply)
        }
    }

    func itemRemove(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w, m, _ in
            let item: WorkspaceItem
            switch findItem(ctx, in: w) { case .failure(let f): return .failure(f); case .success(let i): item = i }
            var preview = w; preview.items.removeAll { $0.id == item.id }
            let name = WorkspaceApi.label(item)
            let data = itemReply(preview, nil, "Removed \(name) from \(w.name)", extra: ["removed": ["id": .string(item.id), "name": .string(name)], "undo": "Perch shows an Undo button for ten seconds."])
            if ctx.dryRun { return .ok(data.merging(["dryRun": true]), matched: m) }
            let wid = w.id, iid = item.id
            if let f = edit(ctx, undo: "Removed \(name) from \(w.name)", { list in
                guard let i = list.firstIndex(where: { $0.id == wid }), list[i].items.contains(where: { $0.id == iid }) else { return nil }
                var l = list; l[i].items.removeAll { $0.id == iid }; return l
            }) { return .failure(f) }
            changed(ctx, "update", preview)
            var reply = Reply(data); reply.matched = m.rawValue
            return .reply(reply)
        }
    }

    func itemMove(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w, m, _ in
            let item: WorkspaceItem
            switch findItem(ctx, in: w) { case .failure(let f): return .failure(f); case .success(let i): item = i }
            guard let to = ctx.body["to"]?.asInt else { return .failure(.invalid("to must be a whole number (1 is first).", reason: "wrong-type", member: "to")) }
            guard let moved = WorkspaceItemEdits.move(w.items, id: item.id, to: to) else {
                return .failure(.validation("to must be from 1 to \(w.items.count).", problems: [Failure.problem(path: "to", code: "out-of-range", message: "Must be from 1 to \(w.items.count).", min: 1, max: Double(w.items.count))]))
            }
            var preview = w; preview.items = moved
            let data = itemReply(preview, item, "Moved \(WorkspaceApi.label(item)) to position \(to) in \(w.name)", extra: ["changed": .bool(moved != w.items)])
            if ctx.dryRun { return .ok(data.merging(["dryRun": true]), matched: m) }
            if moved != w.items {
                let wid = w.id, iid = item.id
                if let f = edit(ctx, { list in
                    guard let i = list.firstIndex(where: { $0.id == wid }), let ms = WorkspaceItemEdits.move(list[i].items, id: iid, to: to) else { return nil }
                    var l = list; l[i].items = ms; return l
                }) { return .failure(f) }
                changed(ctx, "reorder", preview)
            }
            var reply = Reply(data); reply.matched = m.rawValue
            return .reply(reply)
        }
    }

    // MARK: Capture

    private func windowJSON(_ w: OpenWindow, displays: [WorkspaceDisplay]) -> JSONValue {
        var app: [String: JSONValue] = ["name": .string(w.appName), "pid": .num(Int(w.pid))]
        if let b = w.bundleID { app["bundleId"] = .string(b) }
        var o: [String: JSONValue] = ["id": .string("w\(w.id)"), "app": .object(app), "title": .string(w.title)]
        let infos = displays.map(\.info)
        if let place = WorkspaceLayout.capture(w.frame, displays: infos), let d = WorkspaceLayout.displayHolding(w.frame, in: infos), let wd = displays.first(where: { $0.info.index == d.index }) {
            o["display"] = ["id": .string(wd.id), "index": .num(wd.info.index + 1), "name": .string(wd.name)]
            o["frame"] = WorkspaceApi.frame(place.frame)
            o["place"] = .string("\(WorkspaceLayouts.words(place.frame)) of \(wd.name)")
        }
        return .object(o)
    }

    func candidates(_ ctx: RouteContext) -> HandlerResult {
        guard let windows = host.captureCandidates() else { return .failure(permission()) }
        let displays = host.displays()
        return .ok(["items": .array(windows.map { windowJSON($0, displays: displays) })])
    }

    func capture(_ ctx: RouteContext) -> HandlerResult {
        let existing = host.workspaces()
        var name: String?
        if let n = ctx.body["name"] { guard let s = n.asString else { return .failure(.invalid("name must be text.", reason: "wrong-type", member: "name")) }; name = s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var windowIds: [String] = [], apps: [String] = []
        var all = false
        if let v = ctx.body["windows"] {
            guard let a = v.asArray, a.allSatisfy({ $0.asString != nil }) else { return .failure(.invalid("windows must be a list of window ids.", reason: "wrong-type", member: "windows")) }
            windowIds = a.compactMap(\.asString)
        }
        if let v = ctx.body["apps"] {
            guard let a = v.asArray, a.allSatisfy({ $0.asString != nil }) else { return .failure(.invalid("apps must be a list of app names.", reason: "wrong-type", member: "apps")) }
            apps = a.compactMap(\.asString)
        }
        if let v = ctx.body["all"] { guard let b = v.asBool else { return .failure(.invalid("all must be true or false.", reason: "wrong-type", member: "all")) }; all = b }
        if all && (!windowIds.isEmpty || !apps.isEmpty) { return .failure(.invalid("Give all, or windows and apps, not both.", reason: "conflicting-members", member: "all")) }
        if !all && windowIds.isEmpty && apps.isEmpty { return .failure(.invalid("Say which windows to save: windows (ids), apps, or all.", reason: "missing-member", member: "windows", hint: "perch workspace candidates lists the windows.")) }
        guard let windows = host.captureCandidates() else { return .failure(permission()) }
        var chosenIds = Set<Int>()
        if all { windows.forEach { chosenIds.insert($0.id) } }
        for text in windowIds {
            guard let w = windows.first(where: { "w\($0.id)" == text.lowercased() }) else {
                return .failure(Failure(.notFound, "There is no open window \(text) that capture can save.", details: ["kind": "window", "ref": .string(text)], hint: "perch workspace candidates lists them."))
            }
            chosenIds.insert(w.id)
        }
        if !apps.isEmpty {
            var seen = Set<String>(), known: [RefCandidate] = []
            for w in windows { let id = w.bundleID ?? w.appName; if seen.insert(id).inserted { known.append(RefCandidate(id: id, name: w.appName)) } }
            for text in apps {
                switch Ref.resolve(kind: "app", ref: text, in: known, options: ctx.refOptions) {
                case .failure(let f): return .failure(f)
                case .success(let (c, _)): for w in windows where (w.bundleID ?? w.appName) == c.id { chosenIds.insert(w.id) }
                }
            }
        }
        let chosen = windows.filter { chosenIds.contains($0.id) }
        let displays = host.displays()
        let wanted = (name ?? "").isEmpty ? WorkspaceNames.suggested(existing: existing) : name!
        var w = Workspace(id: makeId(), name: WorkspaceNames.unique(wanted, existing: existing),
                          items: WorkspaceCapture.makeItems(from: chosen, displays: displays.map(\.info)), createdAt: Workspace.timestamp(ctx.clock.now()))
        for i in w.items.indices { w.items[i].id = makeId() }
        let data: JSONValue = ["workspace": WorkspaceApi.workspaceJSON(w), "windows": .array(chosen.map { .string("w\($0.id)") }), "message": .string("Saved \(w.name) (\(counts(w.items.count)))")]
        if ctx.dryRun { return .ok(data.merging(["dryRun": true])) }
        let made = w
        if let f = edit(ctx, { var l = $0; l.append(made); return l }) { return .failure(f) }
        changed(ctx, "create", w)
        var reply = Reply(data, status: 201)
        reply.headers["Location"] = "/v2/workspaces/\(w.id)"
        return .reply(reply)
    }

    // MARK: Export and import

    func export(_ ctx: RouteContext) -> HandlerResult {
        let all = host.workspaces()
        var chosen: [Workspace] = all
        var matched: RefMatch?
        if let ids = ctx.query["ids"], !ids.isEmpty {
            // The whole text may be one name that has a comma in it ("Mornings, quiet"); otherwise it is a list.
            if case .success(let (c, m)) = ctx.resolve(kind: "workspace", ref: ids, in: WorkspaceApi.candidates(all)) { chosen = all.filter { $0.id == c.id }; matched = m }
            else {
                var picked: [Workspace] = []
                for part in ids.split(separator: ",").map({ String($0) }) {
                    switch ctx.resolve(kind: "workspace", ref: part, in: WorkspaceApi.candidates(all)) {
                    case .failure(let f): return .failure(f)
                    case .success(let (c, _)): if let w = all.first(where: { $0.id == c.id }), !picked.contains(where: { $0.id == w.id }) { picked.append(w) }
                    }
                }
                chosen = picked
            }
        }
        let file = WorkspaceImportExport.exportFile(chosen, includeSensitive: ctx.queryBool("includeSensitive"), appVersion: ctx.host.appVersion, platform: ctx.host.platform, exportedAt: ctx.clock.isoNow())
        return .ok(file, matched: matched)
    }

    private func importArguments(_ ctx: RouteContext) -> Result<(file: JSONValue, onConflict: String, allowRedacted: Bool), Failure> {
        guard let file = ctx.body["file"] else { return .failure(.invalid("The body needs the export file as \"file\".", reason: "missing-member", member: "file")) }
        var onConflict = "skip"
        if let c = ctx.body["onConflict"] {
            guard let s = c.asString else { return .failure(.invalid("onConflict must be text.", reason: "wrong-type", member: "onConflict")) }
            guard ["skip", "replace", "rename"].contains(s) else {
                return .failure(.validation("onConflict is skip, replace or rename.", problems: [Failure.problem(path: "onConflict", code: "not-allowed", message: "Not a conflict policy.", allowed: ["skip", "replace", "rename"])]))
            }
            onConflict = s
        }
        var allow = false
        if let a = ctx.body["allowRedacted"] { guard let b = a.asBool else { return .failure(.invalid("allowRedacted must be true or false.", reason: "wrong-type", member: "allowRedacted")) }; allow = b }
        return .success((file, onConflict, allow))
    }

    private func importPlan(_ ctx: RouteContext) -> Result<WorkspaceImportExport.ImportPlan, Failure> {
        switch importArguments(ctx) {
        case .failure(let f): return .failure(f)
        case .success(let a): return WorkspaceImportExport.plan(file: a.file, existing: host.workspaces(), onConflict: a.onConflict, allowRedacted: a.allowRedacted, makeId: makeId, now: ctx.clock.isoNow())
        }
    }

    func importTier(_ ctx: RouteContext) -> Tier {
        if case .success(let p) = importPlan(ctx), !p.replaced.isEmpty { return .destructive }
        return .guarded
    }

    func importConfirmation(_ ctx: RouteContext) -> ConfirmationPlan {
        guard case .success(let p) = importPlan(ctx) else { return ConfirmationPlan(effects: ["Replaces existing workspaces."], plan: [:], undo: nil) }
        return ConfirmationPlan(effects: ["Replaces \(p.replaced.count) existing workspace\(p.replaced.count == 1 ? "" : "s"): \(p.replaced.joined(separator: ", "))."], plan: p.json, undo: "Perch shows an Undo button for ten seconds.")
    }

    func importFile(_ ctx: RouteContext) -> HandlerResult {
        let args: (file: JSONValue, onConflict: String, allowRedacted: Bool)
        switch importArguments(ctx) { case .failure(let f): return .failure(f); case .success(let a): args = a }
        let plan: WorkspaceImportExport.ImportPlan
        switch WorkspaceImportExport.plan(file: args.file, existing: host.workspaces(), onConflict: args.onConflict, allowRedacted: args.allowRedacted, makeId: makeId, now: ctx.clock.isoNow()) {
        case .failure(let f): return .failure(f)
        case .success(let p): plan = p
        }
        if ctx.dryRun { return .ok(plan.json.merging(["dryRun": true])) }
        var data = plan.json.asObject ?? [:]
        let applied = plan.entries.filter { !$0.invalid && $0.action != "skip" }.count
        data["message"] = .string(applied == 0 ? "Nothing to import" : "Imported \(applied) workspace\(applied == 1 ? "" : "s")")
        if plan.changes {
            let file = args.file, conflict = args.onConflict, allow = args.allowRedacted, ids = makeId, stamp = ctx.clock.isoNow()
            let undo = plan.replaced.isEmpty ? nil : "Imported \(plan.replaced.count) workspace\(plan.replaced.count == 1 ? "" : "s")"
            if let f = edit(ctx, undo: undo, { live in
                guard case .success(let p) = WorkspaceImportExport.plan(file: file, existing: live, onConflict: conflict, allowRedacted: allow, makeId: ids, now: stamp) else { return nil }
                return p.result
            }) { return .failure(f) }
            if !plan.replaced.isEmpty { data["undo"] = "Perch shows an Undo button for ten seconds." }
            for e in plan.entries where !e.invalid && e.action != "skip" {
                let id = e.action == "rename" ? (plan.result.last { $0.name == e.newName }?.id ?? e.id) : e.id
                ctx.events.publish("workspace.changed", ["action": "import", "id": .string(id), "name": .string(e.newName ?? e.name), "revision": .string(ctx.services.revision.current), "source": .string(source(ctx))])
            }
        }
        return .ok(.object(data))
    }

    // MARK: Run, status, cancel

    func status(_ ctx: RouteContext) -> HandlerResult {
        let jobs = ctx.jobs.list(kind: "workspace.run")
        let active = jobs.first { !$0.state.isFinished }
        let last = jobs.first { $0.state.isFinished }
        let run = host.currentRun()
        var o: [String: JSONValue] = ["running": .bool(active != nil || run != nil)]
        if let run {
            o["workspace"] = ["id": .string(run.id), "name": .string(run.name)]
            if run.of > 0 { o["step"] = .num(run.step); o["of"] = .num(run.of) }
            if let l = run.label { o["label"] = .string(l) }
        }
        if let active {
            if o["workspace"] == nil, let t = active.target { o["workspace"] = ["id": .string(t.id), "name": .string(t.name ?? "")] }
            if let p = active.progress { o["step"] = .num(p.step); o["of"] = .num(p.of); if let l = p.label { o["label"] = .string(l) } }
            o["job"] = active.json(ctx.clock)
        }
        if let last { o["last"] = last.json(ctx.clock) }
        return .ok(.object(o))
    }

    func cancel(_ ctx: RouteContext) -> HandlerResult {
        let active = ctx.jobs.list(kind: "workspace.run").first { !$0.state.isFinished }
        let hadRun = host.cancelCurrentRun()
        if let active {
            let job = ctx.jobs.cancel(active.jobId) ?? active
            return .ok(["cancelled": true, "running": true, "job": job.json(ctx.clock), "message": .string("Asked \(active.target?.name ?? "the workspace") to stop before its next app.")])
        }
        if hadRun { return .ok(["cancelled": true, "running": true, "message": "Asked the workspace to stop before its next app."]) }
        return .ok(["cancelled": false, "running": false, "message": "No workspace is running."])
    }

    func run(_ ctx: RouteContext) -> HandlerResult {
        withWorkspace(ctx) { w, m, _ in
            let plan = buildPlan(w)
            if ctx.dryRun { return .ok(plan.json.merging(["dryRun": true]), matched: m) }
            if w.items.isEmpty { return .failure(.validation("\(w.name) has no apps yet.", problems: [Failure.problem(path: "items", code: "empty", message: "The workspace has no apps to run.")])) }
            if !plan.needs.isEmpty { return .failure(permission()) }
            if let busy = host.currentRun(), !ctx.jobs.list(kind: "workspace.run").contains(where: { !$0.state.isFinished }) {
                return .failure(.busy("\(busy.name) is already running."))
            }
            let handle: JobHandle
            switch ctx.jobs.begin(kind: "workspace.run", target: JobTarget(kind: "workspace", id: w.id, name: w.name), singleton: true) { case .failure(let f): return .failure(f); case .success(let h): handle = h }
            let runner = WorkspaceRunJob(handle: handle, plan: plan)
            if let failure = host.startRun(w, hooks: runner.hooks()) {
                handle.fail(failure)
                return .failure(failure)
            }
            return ctx.jobReply(handle, matched: m)
        }
    }
}

/// Turns what the host reports into the job: progress, one result per item, and the final result. One per run.
final class WorkspaceRunJob: @unchecked Sendable {
    let handle: JobHandle
    let plan: WorkspacePlanResult
    private let lock = NSLock()
    private var results: [Int: WorkspaceRunItemResult] = [:]
    private var finished = false

    init(handle: JobHandle, plan: WorkspacePlanResult) { self.handle = handle; self.plan = plan }

    func hooks() -> WorkspaceRunHooks {
        WorkspaceRunHooks(
            shouldCancel: { [handle] in handle.cancelRequested },
            begin: { [handle] _ in handle.start() },
            step: { [handle, plan] index, label in handle.progress(step: index + 1, of: plan.entries.count, label: label) },
            item: { [self] index, result in record(index, result) },
            end: { [self] in finish() },
            fail: { [self] failure in lock.lock(); finished = true; lock.unlock(); handle.fail(failure) })
    }

    private func record(_ index: Int, _ result: WorkspaceRunItemResult) {
        guard plan.entries.indices.contains(index) else { return }
        lock.lock()
        let first = results[index] == nil && !finished
        if first { results[index] = result }
        lock.unlock()
        if first { handle.item(WorkspaceRunResults.itemJSON(item: plan.entries[index].item, name: plan.entries[index].name, result)) }
    }

    private func finish() {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        var ordered: [WorkspaceRunItemResult] = []
        var stopped: [Int] = []
        for i in plan.entries.indices {
            if let r = results[i] { ordered.append(r) }
            else {
                ordered.append(WorkspaceRunItemResult(outcome: "stopped", note: "\(plan.entries[i].name) was not run because the run was cancelled.", reason: WorkspaceReason.stoppedBeforeRun))
                stopped.append(i)
            }
        }
        lock.unlock()
        if !stopped.isEmpty {
            for i in stopped { handle.item(WorkspaceRunResults.itemJSON(item: plan.entries[i].item, name: plan.entries[i].name, ordered[i])) }
            handle.cancelled(result: ["status": "partial"])
        } else {
            let items = plan.entries.indices.map { WorkspaceRunResults.itemJSON(item: plan.entries[$0].item, name: plan.entries[$0].name, ordered[$0]) }
            handle.finish(WorkspaceRunResults.result(items: items, results: ordered))
        }
    }
}

extension JSONValue {
    func withoutKey(_ key: String) -> JSONValue { if case .object(var o) = self { o[key] = nil; return .object(o) }; return self }
    func merging(_ more: [String: JSONValue]) -> JSONValue { if case .object(var o) = self { for (k, v) in more { o[k] = v }; return .object(o) }; return self }
}
