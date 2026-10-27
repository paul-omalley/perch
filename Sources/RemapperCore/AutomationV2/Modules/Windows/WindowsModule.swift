import Foundation

/// The `windows` module (docs/cli-api-v2.md section 15): actions, displays, windows and layouts. The routes and every rule are pure; the platform host
/// (`WindowsAreaHost`) does the system calls. With no host the module is a stub that reports `available: false`, which is what the conformance
/// suite's default fixture and a build with no window support get.
public enum WindowsModule {
    public static func descriptor(host: WindowsAreaHost? = nil) -> ModuleDescriptor {
        guard let host else { return ModuleDescriptor.stub("windows", reason: "The windows area is not built yet.", features: stubFeatures) }
        let impl = WindowsRoutes(host: host)
        return ModuleDescriptor(
            id: "windows", routes: impl.routes(), events: ["display.changed"], schemas: [],
            capabilities: { _ in
                var features: [String: ModuleFeature] = [
                    "windowTargeting": ModuleFeature(available: true),
                    "alwaysOnTop": ModuleFeature(available: true, mode: host.pinMode),
                    "events.displayChanged": ModuleFeature(available: true),
                ]
                if let elevated = host.elevatedWindowMove {
                    features["elevatedWindowMove"] = ModuleFeature(available: elevated, reason: elevated ? nil : "An elevated window cannot be moved unless Perch is elevated too.")
                }
                return ModuleCapabilities(area: ModuleFeature(available: true), features: features)
            },
            cliFragments: ["windows.json"])
    }

    static let stubFeatures: [String: ModuleFeature] = [
        "windowTargeting": ModuleFeature(available: false, reason: "Acting on a chosen window arrives with the windows area."),
    ]

    /// The `display.changed` event data: how many displays there are now, and each one (no windows, no titles).
    public static func displayChangedData(_ displays: [DisplayRecord]) -> JSONValue {
        let numbered = DisplayCatalog.number(displays)
        return ["count": .num(numbered.count), "displays": .array(numbered.map { WindowsRoutes.displayBasics($0) })]
    }
}

/// What the routes need, kept apart so the tests can drive it with a fake host.
final class WindowsRoutes {
    let host: WindowsAreaHost
    init(host: WindowsAreaHost) { self.host = host }

    func routes() -> [Route] {
        let run = ["target", "dryRun"]
        let place = ["target", "layout", "frame", "x", "y", "w", "h", "toDisplay", "dryRun"]
        return [
            Route("GET", "/v2/actions", handler: actionList),
            Route("GET", "/v2/actions/{id}", handler: actionShow),
            Route("POST", "/v2/actions/{id}/check", body: ["target"], handler: actionCheck),
            Route("POST", "/v2/actions/{id}/run", tier: .guarded, dryRun: true, body: run, handler: actionRun),
            Route("GET", "/v2/displays", handler: displayList),
            Route("GET", "/v2/displays/{ref}", handler: displayShow),
            Route("GET", "/v2/windows", handler: windowList),
            Route("GET", "/v2/windows:pinned", handler: windowPinned),
            Route("GET", "/v2/windows/{id}", handler: windowShow),
            Route("GET", "/v2/layouts", handler: layoutList),
            Route("POST", "/v2/windows:place", tier: .guarded, dryRun: true, body: place, handler: { self.windowPlace($0, id: nil) }),
            Route("POST", "/v2/windows:focus", tier: .guarded, body: ["target"], handler: { self.windowFocus($0, id: nil) }),
            Route("POST", "/v2/windows:pin", tier: .safe, body: ["target"], handler: { self.windowPin($0, id: nil, pin: true) }),
            Route("POST", "/v2/windows:unpin", tier: .safe, body: ["target"], handler: { self.windowPin($0, id: nil, pin: false) }),
            Route("POST", "/v2/windows/{id}/place", tier: .guarded, dryRun: true, body: place, handler: { self.windowPlace($0, id: $0.params["id"]) }),
            Route("POST", "/v2/windows/{id}/focus", tier: .guarded, body: [], handler: { self.windowFocus($0, id: $0.params["id"]) }),
            Route("POST", "/v2/windows/{id}/pin", tier: .safe, body: [], handler: { self.windowPin($0, id: $0.params["id"], pin: true) }),
            Route("POST", "/v2/windows/{id}/unpin", tier: .safe, body: [], handler: { self.windowPin($0, id: $0.params["id"], pin: false) }),
        ]
    }

    // MARK: Views of the desktop

    struct Desktop {
        var displays: [NumberedDisplay]
        var windows: [WindowRecord]
        var frontId: String?
        var pinned: Set<String>
    }

    func desktop(all: Bool = true) -> Desktop {
        Desktop(displays: DisplayCatalog.number(host.displays()), windows: host.windows(all: all), frontId: host.frontWindowId(), pinned: Set(host.pinnedWindowIds()))
    }

    func windowJSON(_ w: WindowRecord, _ d: Desktop, verbose: Bool = false) -> JSONValue {
        var app: [String: JSONValue] = ["name": .string(w.appName), "pid": .num(w.pid)]
        if let b = w.bundleId { app["bundleId"] = .string(b) }
        if let e = w.exe { app["exe"] = .string(e) }
        var o: [String: JSONValue] = [
            "id": .string(w.id), "app": .object(app), "title": .string(host.titlesAvailable ? w.title : ""), "frame": w.frame.json,
            "display": .string(DisplayCatalog.holding(w.frame, in: d.displays)?.id ?? ""),
            "minimised": .bool(w.minimised), "fullscreen": .bool(w.fullscreen), "frontmost": .bool(w.id == d.frontId), "pinned": .bool(d.pinned.contains(w.id)),
            "canMove": .bool(w.canMove), "canResize": .bool(w.canResize),
        ]
        if let e = w.elevated { o["elevated"] = .bool(e) }
        if verbose { o["layer"] = .num(w.layer); o["standard"] = .bool(w.ordinary) }
        return .object(o)
    }

    /// A display without its windows (what the `display.changed` event carries).
    static func displayBasics(_ n: NumberedDisplay) -> JSONValue {
        let r = n.record
        return ["id": .string(r.id), "index": .num(n.index), "name": .string(r.name), "main": .bool(r.main), "scale": .number(r.scale),
                "frame": r.frame.json, "usable": r.usable.json, "pixels": ["w": .num(r.pixelsWide), "h": .num(r.pixelsHigh)]]
    }

    func displayJSON(_ n: NumberedDisplay, _ d: Desktop) -> JSONValue {
        var o = Self.displayBasics(n).asObject ?? [:]
        o["windows"] = .array(d.windows.filter { $0.ordinary && !$0.minimised && DisplayCatalog.holding($0.frame, in: d.displays)?.id == n.id }.map { .string($0.id) })
        return .object(o)
    }

    /// `{items, next?}` for a list, with `limit` and `cursor` (an offset) from the query.
    func page(_ ctx: RouteContext, _ items: [JSONValue], warnings: [String] = []) -> HandlerResult {
        let limit = min(max(ctx.queryInt("limit") ?? 200, 1), 1000)
        let start = max(ctx.queryInt("cursor") ?? 0, 0)
        let slice = Array(items.dropFirst(start).prefix(limit))
        var data: [String: JSONValue] = ["items": .array(slice)]
        if start + slice.count < items.count { data["next"] = .string(String(start + slice.count)) }
        var reply = Reply(.object(data))
        reply.warnings = warnings
        return .reply(reply)
    }

    func who(_ w: WindowRecord) -> String { "\(w.appName) (\(w.id))" }

    func accessibilityFailure(_ ctx: RouteContext) -> Failure? {
        guard ctx.host.permissions()["accessibility"] == .denied else { return nil }
        return Failure.permission("accessibility", message: "Perch cannot move windows without Accessibility permission.", pane: "macos:Privacy_Accessibility",
                                  hint: "Allow Perch in Privacy and Security, Accessibility.")
    }

    // MARK: Displays

    func displayList(_ ctx: RouteContext) -> HandlerResult {
        let d = desktop()
        return page(ctx, d.displays.map { displayJSON($0, d) })
    }

    func displayShow(_ ctx: RouteContext) -> HandlerResult {
        let d = desktop()
        switch DisplayCatalog.resolve(ctx.params["ref"] ?? "", in: d.displays, options: ctx.refOptions) {
        case .failure(let f): return .failure(f)
        case .success(let (n, how)): return .ok(displayJSON(n, d), matched: how)
        }
    }

    // MARK: Windows

    func windowList(_ ctx: RouteContext) -> HandlerResult {
        let all = ctx.queryBool("all")
        let d = desktop(all: all)
        var list = all ? d.windows : d.windows.filter(\.ordinary)
        if let app = ctx.query["app"] {
            var apps: [String: WindowRecord] = [:]
            for w in list where apps[w.appKey] == nil { apps[w.appKey] = w }
            switch Ref.resolve(kind: "app", ref: app, in: apps.values.map { RefCandidate(id: $0.appKey, name: $0.appName) }, options: ctx.refOptions) {
            case .failure(let f): return .failure(f)
            case .success(let (c, _)): list = list.filter { $0.appKey == c.id }
            }
        }
        if let display = ctx.query["display"] {
            switch DisplayCatalog.resolve(display, in: d.displays, options: ctx.refOptions) {
            case .failure(let f): return .failure(f)
            case .success(let (n, _)): list = list.filter { DisplayCatalog.holding($0.frame, in: d.displays)?.id == n.id }
            }
        }
        if let title = ctx.query["title"] { let needle = Ref.fold(title); list = list.filter { Ref.fold($0.title).contains(needle) } }
        var warnings: [String] = []
        if !host.titlesAvailable { warnings.append("Window titles are empty: Perch needs Screen Recording permission to read them.") }
        return page(ctx, list.map { windowJSON($0, d, verbose: all) }, warnings: warnings)
    }

    func windowShow(_ ctx: RouteContext) -> HandlerResult {
        let ref = ctx.params["id"] ?? ""
        guard let id = WindowIds.normalise(ref) else { return .failure(.invalid("A window is given by its id, such as w4182.", reason: "bad-window-id", member: "id", hint: "perch window list shows the ids.")) }
        let d = desktop()
        guard let w = d.windows.first(where: { $0.id == id }) else {
            return .failure(Failure(.notFound, "There is no window \(id).", details: ["kind": "window", "ref": .string(ref)], hint: "Window ids last only while the window exists."))
        }
        return .ok(windowJSON(w, d, verbose: true), matched: .id)
    }

    func windowPinned(_ ctx: RouteContext) -> HandlerResult {
        let d = desktop()
        let items = host.pinnedWindowIds().compactMap { id in d.windows.first { $0.id == id } }.map { windowJSON($0, d) }
        return .ok(["items": .array(items), "mode": .string(host.pinMode)])
    }

    // MARK: Layouts

    func layoutList(_ ctx: RouteContext) -> HandlerResult {
        let d = desktop()
        let displayRef = ctx.query["display"] ?? "main"
        let chosen: NumberedDisplay
        switch DisplayCatalog.resolve(displayRef, in: d.displays, options: ctx.refOptions) { case .failure(let f): return .failure(f); case .success(let (n, _)): chosen = n }
        var current: WRect?
        if let ref = ctx.query["window"] {
            guard let id = WindowIds.normalise(ref), let w = d.windows.first(where: { $0.id == id }) else { return .failure(.notFound(kind: "window", ref: ref)) }
            current = w.frame
        }
        var items: [JSONValue] = []
        for name in LayoutNames.all {
            var o: [String: JSONValue] = ["id": .string(name), "name": .string(LayoutNames.kebab(name)), "relative": .bool(LayoutNames.relative.contains(name))]
            if let action = LayoutNames.action(for: name) { o["action"] = .string(action); o["title"] = .string(ActionCatalog.title(for: action)) }
            let needsWindow = LayoutNames.relative.contains(name)
            if (!needsWindow || current != nil), let rect = LayoutMath.target(name, in: chosen.record.usable, current: current ?? chosen.record.usable) { o["rect"] = rect.json } else { o["rect"] = .null }
            items.append(.object(o))
        }
        return .ok(["display": .string(chosen.id), "items": .array(items)])
    }

    // MARK: Actions

    func actionInfo(_ ctx: RouteContext, _ ref: String) -> Result<(ActionInfo, RefMatch), Failure> {
        let all = ActionTable.all()
        switch ctx.resolve(kind: "action", ref: ref, in: all.map { RefCandidate(id: $0.id, name: $0.title) }) {
        case .failure(let f): return .failure(f)
        case .success(let (c, how)): return .success((all.first { $0.id == c.id }!, how))
        }
    }

    func actionList(_ ctx: RouteContext) -> HandlerResult {
        var list = ActionTable.all()
        if let c = ctx.query["category"] {
            guard CatalogCategory(rawValue: c.lowercased()) != nil else {
                return .failure(Failure.validation("Unknown category \"\(c)\".", problems: [Failure.problem(path: "category", code: "not-allowed", message: "Not a category.", allowed: CatalogCategory.allCases.map(\.rawValue))]))
            }
            list = list.filter { $0.category == c.lowercased() }
        }
        if let p = ctx.query["platform"] {
            guard ["mac", "windows"].contains(p.lowercased()) else {
                return .failure(Failure.validation("Unknown platform \"\(p)\".", problems: [Failure.problem(path: "platform", code: "not-allowed", message: "mac or windows.", allowed: ["mac", "windows"])]))
            }
            list = list.filter { $0.available(on: p.lowercased()) }
        }
        if let t = ctx.query["targetable"] { let want = Automation.parseBool(t) ?? true; list = list.filter { $0.targetable == want } }
        if let r = ctx.query["runnable"] { let want = Automation.parseBool(r) ?? true; list = list.filter { $0.runnable == want } }
        if let q = ctx.query["q"] { let needle = Ref.fold(q); list = list.filter { Ref.fold($0.id).contains(needle) || Ref.fold($0.title).contains(needle) } }
        return page(ctx, list.map(\.json))
    }

    func actionShow(_ ctx: RouteContext) -> HandlerResult {
        switch actionInfo(ctx, ctx.params["id"] ?? "") {
        case .failure(let f): return .failure(f)
        case .success(let (info, how)): return .ok(info.json, matched: how)
        }
    }

    func notRunnableFailure(_ info: ActionInfo) -> Failure {
        let why: String
        switch info.notRunnableReason ?? "" {
        case "needs-held-button": why = "\(info.title) needs a button to hold or toggle it, so it cannot run on its own."
        case "use-macro-run": why = "Run a macro with macro run."
        default: why = "\(info.title) needs a parameter, so it cannot run on its own."
        }
        return Failure(.invalidArgument, why, details: ["reason": "not-runnable", "notRunnableReason": .string(info.notRunnableReason ?? "needs-parameter"), "member": "id"],
                       hint: info.notRunnableReason == "use-macro-run" ? "perch macro run <name>" : "Bind it to a button in Perch.")
    }

    func notTargetable(_ info: ActionInfo) -> Failure {
        .invalid("\(info.title) does not take a window target.", reason: "not-targetable", member: "target", hint: "Targets work on window actions: perch action list --targetable.")
    }

    /// Why an action cannot run now, as `{code, message}` entries; empty when it can.
    func blockers(_ ctx: RouteContext, _ info: ActionInfo, target: TargetSpec) -> [JSONValue] {
        func reason(_ code: String, _ message: String, _ extra: [String: JSONValue] = [:]) -> JSONValue {
            var o: [String: JSONValue] = ["code": .string(code), "message": .string(message)]
            for (k, v) in extra { o[k] = v }
            return .object(o)
        }
        var out: [JSONValue] = []
        if !info.available(on: ctx.host.platform) { out.append(reason("not-on-this-platform", info.windowsReason ?? "This action is not available on this platform.")) }
        if !info.runnable { out.append(reason("not-runnable", notRunnableFailure(info).message, ["reason": .string(info.notRunnableReason ?? "needs-parameter")])) }
        if ctx.host.stateSnapshot()?.paused == true { out.append(reason("paused", "Perch is paused.")) }
        if info.targetable {
            if let f = accessibilityFailure(ctx) { out.append(reason("permission-denied", f.message, ["permission": "accessibility"])) }
            if info.id == ActionTable.togglePin, ctx.host.permissions()["screenRecording"] == .denied {
                out.append(reason("permission-denied", "Always On Top needs Screen Recording permission to show the live copy.", ["permission": "screenRecording"]))
            }
            let d = desktop()
            switch WindowTargeting.resolve(target, windows: d.windows, displays: d.displays, frontId: d.frontId, options: ctx.refOptions) {
            case .failure(let f): out.append(reason(f.code.rawValue, f.message))
            case .success(let r):
                if !r.window.canMove && info.id != ActionTable.togglePin { out.append(reason("permission-denied", "Perch cannot move that window.", ["permission": r.window.elevated == true ? "unelevated-window" : "accessibility"])) }
            }
        }
        return out
    }

    func actionCheck(_ ctx: RouteContext) -> HandlerResult {
        let info: ActionInfo, how: RefMatch
        switch actionInfo(ctx, ctx.params["id"] ?? "") { case .failure(let f): return .failure(f); case .success(let (i, h)): info = i; how = h }
        let target: TargetSpec
        switch TargetSpec.parse(body: ctx.body, query: ctx.query) { case .failure(let f): return .failure(f); case .success(let t): target = t }
        if !target.isEmpty && !info.targetable { return .failure(notTargetable(info)) }
        let reasons = blockers(ctx, info, target: target)
        return .ok(["id": .string(info.id), "canRun": .bool(reasons.isEmpty), "reasons": .array(reasons)], matched: how)
    }

    func actionRun(_ ctx: RouteContext) -> HandlerResult {
        let info: ActionInfo, how: RefMatch
        switch actionInfo(ctx, ctx.params["id"] ?? "") { case .failure(let f): return .failure(f); case .success(let (i, h)): info = i; how = h }
        let target: TargetSpec
        switch TargetSpec.parse(body: ctx.body, query: ctx.query) { case .failure(let f): return .failure(f); case .success(let t): target = t }
        if let v = ctx.body["dryRun"], v.asBool == nil { return .failure(.invalid("dryRun must be true or false.", reason: "wrong-type", member: "dryRun")) }
        let dry = ctx.dryRun || ctx.body["dryRun"]?.asBool == true

        if !info.available(on: ctx.host.platform) {
            return .failure(Failure.unsupported(feature: "action:\(info.id)", platform: ctx.host.platform, reason: info.windowsReason ?? "This action is not available on this platform."))
        }
        if !info.runnable { return .failure(notRunnableFailure(info)) }
        if !target.isEmpty && !info.targetable { return .failure(notTargetable(info)) }
        if ctx.host.stateSnapshot()?.paused == true { return .failure(Failure(.busy, "Perch is paused.", hint: "perch perch resume")) }

        guard info.targetable else {
            if dry { return .ok(["action": .string(info.id), "title": .string(info.title), "wouldRun": true, "dryRun": true, "message": .string("Would run \(info.title)")], matched: how) }
            switch ctx.host.run(AutomationInvocation(command: "action.run", args: ["id": .string(info.id)]), channel: ctx.channel, source: ctx.channel == .token ? "api" : ctx.channel.rawValue) {
            case .failure(let e): return .failure(e.failure)
            case .success(let r): return .ok(["action": .string(info.id), "title": .string(info.title), "ran": true, "message": .string(r.message)], matched: how)
            }
        }

        if let f = accessibilityFailure(ctx) { return .failure(f) }
        let d = desktop()
        let resolved: ResolvedWindow
        switch WindowTargeting.resolve(target, windows: d.windows, displays: d.displays, frontId: d.frontId, options: ctx.refOptions) {
        case .failure(let f): return .failure(f)
        case .success(let r): resolved = r
        }
        let w = resolved.window

        if dry {
            var plan: [String: JSONValue] = ["action": .string(info.id), "title": .string(info.title), "wouldRun": true, "dryRun": true, "window": windowJSON(w, d), "matched": .string(resolved.matched),
                                        "message": .string("Would run \(info.title) on \(who(w))")]
            if let layout = info.layout, let rect = plannedFrame(layout, window: w, d) { plan["frame"] = rect.json }
            if info.id == ActionTable.togglePin { plan["wouldPin"] = .bool(!d.pinned.contains(w.id)) }
            return .ok(.object(plan), matched: how)
        }
        if info.layout != nil || info.id == ActionTable.minimise, !w.canMove { return .failure(cannotMove(w)) }

        var pinNow: Bool?
        let result: Result<WindowRecord, Failure>
        var extra: [String: JSONValue] = [:]
        if let layout = info.layout {
            result = host.applyLayout(layout, to: w.id)
        } else if info.id == ActionTable.minimise {
            result = host.minimise(windowId: w.id)
        } else {
            let wasPinned = d.pinned.contains(w.id)
            switch wasPinned ? host.unpin(windowId: w.id) : host.pin(windowId: w.id) {
            case .failure(let f): return .failure(f)
            case .success(let o): pinNow = !wasPinned; extra = ["pinned": .bool(!wasPinned), "changed": .bool(o.changed), "mode": .string(host.pinMode)]; result = .success(w)
            }
        }
        switch result {
        case .failure(let f): return .failure(f)
        case .success(let after):
            var d2 = desktop()
            if let pinNow { if pinNow { d2.pinned.insert(after.id) } else { d2.pinned.remove(after.id) } }
            var data: [String: JSONValue] = ["action": .string(info.id), "title": .string(info.title), "ran": true, "window": windowJSON(after, d2), "matched": .string(resolved.matched),
                                          "message": .string(pinNow == nil ? "\(info.title): \(who(after))" : "\(pinNow == true ? "Pinned" : "Unpinned") \(who(after))")]
            for (k, v) in extra { data[k] = v }
            return .ok(.object(data), matched: how)
        }
    }

    func cannotMove(_ w: WindowRecord) -> Failure {
        Failure.permission(w.elevated == true ? "unelevated-window" : "accessibility", message: "Perch cannot move that window.",
                           hint: w.elevated == true ? "It is an elevated window. Run Perch as administrator to move it." : "That window does not allow it.")
    }

    /// The frame a layout would give a window, or nil when it cannot be told in advance (restore).
    func plannedFrame(_ layout: String, window: WindowRecord, _ d: Desktop) -> WRect? {
        guard let on = DisplayCatalog.holding(window.frame, in: d.displays) else { return nil }
        if layout == "nextDisplay" || layout == "previousDisplay" {
            guard d.displays.count > 1, let at = d.displays.firstIndex(where: { $0.id == on.id }) else { return nil }
            let step = layout == "nextDisplay" ? 1 : -1
            let other = d.displays[(at + step + d.displays.count) % d.displays.count]
            return LayoutMath.moved(window.frame, from: on.record.usable, to: other.record.usable)
        }
        return LayoutMath.target(layout, in: on.record.usable, current: window.frame)
    }

    // MARK: Place, focus, pin

    func windowFor(_ ctx: RouteContext, id: String?) -> Result<(ResolvedWindow, Desktop), Failure> {
        let d = desktop()
        var target: TargetSpec
        switch TargetSpec.parse(body: ctx.body, query: ctx.query) { case .failure(let f): return .failure(f); case .success(let t): target = t }
        if let id {
            guard WindowIds.normalise(id) != nil else { return .failure(.invalid("A window is given by its id, such as w4182.", reason: "bad-window-id", member: "id", hint: "perch window list shows the ids.")) }
            target = TargetSpec(window: id)
        }
        switch WindowTargeting.resolve(target, windows: d.windows, displays: d.displays, frontId: d.frontId, options: ctx.refOptions) {
        case .failure(let f): return .failure(f)
        case .success(let r): return .success((r, d))
        }
    }

    func windowPlace(_ ctx: RouteContext, id: String?) -> HandlerResult {
        if let f = accessibilityFailure(ctx) { return .failure(f) }
        let b = ctx.body
        let hasFrame = b["frame"] != nil, hasParts = ["x", "y", "w", "h"].contains { b[$0] != nil }
        let layoutText = b["layout"]?.asString
        if b["layout"] != nil && layoutText == nil { return .failure(.invalid("layout must be text.", reason: "wrong-type", member: "layout")) }
        let kinds = [layoutText != nil, hasFrame, hasParts].filter { $0 }.count
        if kinds > 1 { return .failure(.invalid("Give a layout, a frame, or x, y, w and h: one of them.", reason: "conflicting-members", member: "layout")) }
        if kinds == 0 && b["toDisplay"] == nil { return .failure(.invalid("Say where to put the window: layout, frame, x, y, w or h, or toDisplay.", reason: "missing-member", member: "layout")) }

        let resolved: ResolvedWindow, d: Desktop
        switch windowFor(ctx, id: id) { case .failure(let f): return .failure(f); case .success(let pair): (resolved, d) = pair }
        let w = resolved.window

        var toDisplay: NumberedDisplay?
        if let ref = b["toDisplay"] {
            guard let text = ref.asString ?? ref.asDouble.map({ String(Int($0)) }) else { return .failure(.invalid("toDisplay must be a display ref.", reason: "wrong-type", member: "toDisplay")) }
            switch DisplayCatalog.resolve(text, in: d.displays, options: ctx.refOptions) { case .failure(let f): return .failure(f); case .success(let (n, _)): toDisplay = n }
        }
        let from = DisplayCatalog.holding(w.frame, in: d.displays)

        // What to do: a named layout (done by the host's own layout code, with its restore history, unless it goes to another display), or an exact frame.
        var layout: String?
        var frame: WRect?
        if let text = layoutText {
            guard let name = LayoutNames.normalise(text) else {
                return .failure(Failure.validation("Unknown layout \"\(text)\".", problems: [Failure.problem(path: "layout", code: "not-allowed", message: "Not a layout.", allowed: LayoutNames.all)], hint: "perch window layouts lists them."))
            }
            layout = name
            if toDisplay != nil, ["nextDisplay", "previousDisplay", "restoreWindow"].contains(name) {
                return .failure(.invalid("\(name) cannot be combined with toDisplay.", reason: "conflicting-members", member: "toDisplay"))
            }
            if let to = toDisplay, to.id != from?.id {
                frame = LayoutMath.target(name, in: to.record.usable, current: w.frame)
                layout = nil
            }
        } else if hasFrame || hasParts {
            if hasFrame {
                guard let r = WRect.parse(b["frame"]) else { return .failure(.invalid("frame is {x, y, w, h} or the text x,y,w,h.", reason: "wrong-type", member: "frame")) }
                frame = r
            } else {
                var r = w.frame
                for key in ["x", "y", "w", "h"] {
                    guard let v = b[key] else { continue }
                    guard let n = v.asDouble else { return .failure(.invalid("\(key) must be a number.", reason: "wrong-type", member: key)) }
                    switch key { case "x": r.x = n; case "y": r.y = n; case "w": r.w = n; default: r.h = n }
                }
                frame = r
            }
        } else if let to = toDisplay, let from {
            frame = LayoutMath.moved(w.frame, from: from.record.usable, to: to.record.usable)
        }
        if let f = frame {
            var problems: [JSONValue] = []
            if !(f.w.isFinite && f.h.isFinite && f.x.isFinite && f.y.isFinite) { problems.append(Failure.problem(path: "frame", code: "not-a-number", message: "x, y, w and h must be numbers.")) }
            else if f.w < 1 || f.h < 1 { problems.append(Failure.problem(path: "frame", code: "out-of-range", message: "w and h must be at least 1.", min: 1)) }
            if !problems.isEmpty { return .failure(Failure.validation("That frame is not acceptable.", problems: problems)) }
        }
        if ctx.dryRun || b["dryRun"]?.asBool == true {
            var plan: [String: JSONValue] = ["wouldRun": true, "dryRun": true, "window": windowJSON(w, d), "matched": .string(resolved.matched),
                                        "message": .string("Would place \(who(w))")]
            if let layout, let rect = plannedFrame(layout, window: w, d) { plan["frame"] = rect.json; plan["layout"] = .string(layout) }
            else if let frame { plan["frame"] = frame.json }
            return .ok(.object(plan))
        }
        if !w.canMove { return .failure(cannotMove(w)) }
        let result: Result<WindowRecord, Failure>
        if let layout { result = host.applyLayout(layout, to: w.id) }
        else if let frame { result = host.place(frame: frame, windowId: w.id) }
        else { return .failure(.internalError("Nothing to do.")) }
        switch result {
        case .failure(let f): return .failure(f)
        case .success(let after):
            var data: [String: JSONValue] = ["window": windowJSON(after, desktop()), "matched": .string(resolved.matched), "message": .string("Placed \(who(after))")]
            if let layout { data["layout"] = .string(layout) }
            return .ok(.object(data))
        }
    }

    func windowFocus(_ ctx: RouteContext, id: String?) -> HandlerResult {
        if let f = accessibilityFailure(ctx) { return .failure(f) }
        let resolved: ResolvedWindow
        switch windowFor(ctx, id: id) { case .failure(let f): return .failure(f); case .success(let (r, _)): resolved = r }
        switch host.focus(windowId: resolved.window.id) {
        case .failure(let f): return .failure(f)
        case .success(let after): return .ok(["window": windowJSON(after, desktop()), "matched": .string(resolved.matched), "message": .string("Focused \(who(after))")])
        }
    }

    func windowPin(_ ctx: RouteContext, id: String?, pin: Bool) -> HandlerResult {
        let resolved: ResolvedWindow, d: Desktop
        switch windowFor(ctx, id: id) { case .failure(let f): return .failure(f); case .success(let pair): (resolved, d) = pair }
        let w = resolved.window
        let was = d.pinned.contains(w.id)
        let outcome: Result<PinOutcome, Failure>
        if pin { outcome = was ? .success(PinOutcome(changed: false)) : host.pin(windowId: w.id) }
        else { outcome = was ? host.unpin(windowId: w.id) : .success(PinOutcome(changed: false)) }
        switch outcome {
        case .failure(let f): return .failure(f)
        case .success(let o):
            var d2 = desktop()
            if pin { d2.pinned.insert(w.id) } else { d2.pinned.remove(w.id) }
            let current = d2.windows.first { $0.id == w.id } ?? w
            return .ok(["window": windowJSON(current, d2), "pinned": .bool(pin), "changed": .bool(o.changed), "mode": .string(host.pinMode), "matched": .string(resolved.matched),
                        "message": .string(o.changed ? "\(pin ? "Pinned" : "Unpinned") \(who(w))" : "\(who(w)) \(pin ? "is already pinned" : "is not pinned")")])
        }
    }
}
