import Foundation

// Home quick actions (docs/cli-api-v2.md section 9.1): the ordered list of ids the Home page shows, with the validation of its Edit list.

enum HomeApi {
    struct Tile: Equatable { var id: String, title: String, kind: String, summary: String }

    static func tile(_ a: HomeAction) -> Tile { Tile(id: a.id, title: a.title, kind: a.kind == .toggle ? "toggle" : "act", summary: a.summary) }

    static func workspaceTile(_ w: HomeWorkspaceInfo) -> Tile { Tile(id: HomeCatalog.workspacePrefix + w.id, title: w.name, kind: "act", summary: "Run the workspace \(w.name)") }

    /// Everything that may be chosen: the fixed actions, then a tile for each saved workspace.
    static func available(_ workspaces: [HomeWorkspaceInfo]) -> [Tile] { HomeCatalog.actions.map(tile) + workspaces.map(workspaceTile) }

    static func json(_ t: Tile) -> [String: JSONValue] { ["id": .string(t.id), "title": .string(t.title), "kind": .string(t.kind), "summary": .string(t.summary)] }
}

extension ExtrasRoutes {
    private func homeJSON(_ ids: [String], _ ctx: RouteContext, extra: [String: JSONValue] = [:]) -> JSONValue {
        let all = HomeApi.available(host.homeWorkspaces())
        let known = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let shown = ids.compactMap { known[$0] }
        var o = extra
        o["ids"] = .array(ids.map { .string($0) })
        o["items"] = .array(shown.map { t in var j = HomeApi.json(t); j["shown"] = true; return .object(j) })
        o["available"] = .array(all.map { t in var j = HomeApi.json(t); j["inUse"] = .bool(ids.contains(t.id)); return .object(j) })
        o["default"] = .array(HomeSettings.defaultQuickActions.map { .string($0) })
        return .object(o)
    }

    func homeShow(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("home", ctx) { return .failure(f) }
        return .ok(homeJSON(host.homeQuickActions(), ctx))
    }

    private func editHome(_ ctx: RouteContext, _ change: @escaping ([String]) -> [String]?) -> Failure? {
        switch host.editHome(source: source(ctx), change) {
        case .applied: return nil
        case .declined: return Failure(.conflict, "The Home list changed while it was being edited. Nothing was changed.", details: ["reason": "changed"], hint: "Read it again and repeat the change.")
        case .timedOut: return timeBusy()
        }
    }

    private func homeChanged(_ ctx: RouteContext, ids: [String]) {
        ctx.events.publish("home.changed", ["ids": .array(ids.map { .string($0) }), "revision": .string(ctx.services.revision.current), "source": .string(source(ctx))])
    }

    func homeSet(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("home", ctx) { return .failure(f) }
        guard let list = ctx.body["ids"]?.asArray else { return .failure(.invalid("ids must be a list of quick action ids.", reason: "wrong-type", member: "ids")) }
        var ids: [String] = []
        for item in list {
            guard let s = item.asString else { return .failure(.invalid("ids must be a list of quick action ids.", reason: "wrong-type", member: "ids")) }
            ids.append(s)
        }
        let workspaces = host.homeWorkspaces()
        let known = Set(HomeApi.available(workspaces).map(\.id))
        var problems: [JSONValue] = []
        var seen = Set<String>()
        for (i, id) in ids.enumerated() {
            if !known.contains(id) {
                let why = HomeCatalog.isWorkspaceID(id) ? "There is no workspace for \"\(id)\"." : "\"\(id)\" is not a quick action. perch home list shows the choices."
                problems.append(Failure.problem(path: "ids[\(i)]", code: "unknown", message: why))
            } else if !seen.insert(id).inserted {
                problems.append(Failure.problem(path: "ids[\(i)]", code: "duplicate", message: "\"\(id)\" is in the list more than once."))
            }
        }
        if !problems.isEmpty { return .failure(.validation("That is not a Home list.", problems: problems)) }
        let previous = host.homeQuickActions()
        let kept = previous.filter { !known.contains($0) && !ids.contains($0) }
        let final = ids + kept
        let changed = final != previous
        let data: JSONValue = ["ids": .array(final.map { .string($0) }), "previous": .array(previous.map { .string($0) }), "changed": .bool(changed), "kept": .array(kept.map { .string($0) }),
                               "message": .string(changed ? "Set the Home quick actions" : "Nothing to change.")]
        if ctx.dryRun { return .ok(data.merging(["dryRun": true])) }
        if changed {
            let wanted = ids, keep = known
            if let f = editHome(ctx, { live in wanted + live.filter { !keep.contains($0) && !wanted.contains($0) } }) { return .failure(f) }
            homeChanged(ctx, ids: final)
        }
        return .ok(data)
    }

    func homeReset(_ ctx: RouteContext) -> HandlerResult {
        if let f = unavailable("home", ctx) { return .failure(f) }
        let previous = host.homeQuickActions()
        let defaults = HomeSettings.defaultQuickActions
        let changed = previous != defaults
        let data: JSONValue = ["ids": .array(defaults.map { .string($0) }), "previous": .array(previous.map { .string($0) }), "changed": .bool(changed), "kept": [],
                               "message": .string(changed ? "Reset the Home quick actions" : "Nothing to change.")]
        if ctx.dryRun { return .ok(data.merging(["dryRun": true])) }
        if changed {
            if let f = editHome(ctx, { _ in defaults }) { return .failure(f) }
            homeChanged(ctx, ids: defaults)
        }
        return .ok(data)
    }
}
