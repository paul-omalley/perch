import CoreGraphics
import Foundation
@testable import RemapperCore

/// The fake `WorkspacesHost` the workspaces conformance cases and unit tests run against. It is built from the `workspaces` section of
/// docs/conformance/hosts/workspaces.json (the Windows tests build theirs from the same section):
/// `displays`, `apps` (name, bundleId, exe, running, installed), `windows` (open windows capture may save), `workspaces` (stored JSON) and
/// `run` (`failApps`: apps whose launch fails; `holdAfter`: run that many items inline, then wait up to 5 seconds for a cancel before going on).
final class FakeWorkspacesHost: WorkspacesHost, @unchecked Sendable {
    struct App { var name: String, bundleID: String, running: Bool, installed: Bool }

    private let lock = NSLock()
    var list: [Workspace]
    var displayList: [WorkspaceDisplay]
    var apps: [App]
    var windowList: [(id: Int, app: String, title: String, frame: CGRect)]
    var missing: [String]
    var failApps: Set<String>
    var holdAfter: Int?
    /// Called once for every applied edit, as the app's store bumps the config revision.
    var changed: () -> Void = {}
    private var run: WorkspaceRunState?
    private var thread: Thread?
    var edits = 0
    var lastUndo: String?

    init(fixture f: JSONValue, permissions: [String: PermissionState] = ["accessibility": .granted]) {
        func rect(_ v: JSONValue?) -> CGRect { CGRect(x: v?["x"]?.asDouble ?? 0, y: v?["y"]?.asDouble ?? 0, width: v?["w"]?.asDouble ?? 0, height: v?["h"]?.asDouble ?? 0) }
        list = (f["workspaces"]?.asArray ?? []).compactMap { try? $0.decoded(Workspace.self) }
        displayList = (f["displays"]?.asArray ?? []).map { d in
            WorkspaceDisplay(id: d["id"]?.asString ?? "", info: DisplayInfo(name: d["name"]?.asString ?? "", index: d["index"]?.asInt ?? 0, frame: rect(d["frame"]), usable: rect(d["usable"]), isMain: d["main"]?.asBool ?? false))
        }
        apps = (f["apps"]?.asArray ?? []).map { App(name: $0["name"]?.asString ?? "", bundleID: $0["bundleId"]?.asString ?? "", running: $0["running"]?.asBool ?? false, installed: $0["installed"]?.asBool ?? true) }
        windowList = (f["windows"]?.asArray ?? []).map { (id: $0["id"]?.asInt ?? 0, app: $0["app"]?.asString ?? "", title: $0["title"]?.asString ?? "", frame: rect($0["frame"])) }
        missing = permissions["accessibility"] == .granted || permissions["accessibility"] == nil ? [] : ["accessibility"]
        failApps = Set((f["run"]?["failApps"]?.asArray ?? []).compactMap(\.asString))
        holdAfter = f["run"]?["holdAfter"]?.asInt
    }

    // MARK: WorkspacesHost

    func workspaces() -> [Workspace] { lock.lock(); defer { lock.unlock() }; return list }
    func displays() -> [WorkspaceDisplay] { displayList }
    func runningApps() -> [RunningAppInfo] { apps.enumerated().filter { $0.element.running }.map { RunningAppInfo(bundleID: $0.element.bundleID, name: $0.element.name, pid: Int32(1000 + $0.offset)) } }
    func isInstalled(bundleID: String) -> Bool? { apps.first { $0.bundleID.lowercased() == bundleID.lowercased() }?.installed }
    func missingPermissions() -> [String] { missing }

    func edit(source: String, undo: String?, _ change: @escaping ([Workspace]) -> [Workspace]?) -> WorkspaceEditOutcome {
        lock.lock(); defer { lock.unlock() }
        guard let new = change(list) else { return .declined }
        if new == list { return .applied(list) }
        list = new; edits += 1; lastUndo = undo
        changed()
        return .applied(new)
    }

    func captureCandidates() -> [OpenWindow]? {
        guard missing.isEmpty else { return nil }
        return windowList.enumerated().map { i, w in
            let app = apps.first { $0.name == w.app }
            return OpenWindow(id: w.id, pid: Int32(2000 + i), appName: w.app, bundleID: app?.bundleID, title: w.title, frame: w.frame)
        }
    }

    func resolveApp(_ text: String) -> WorkspaceAppInfo? {
        let t = text.lowercased()
        guard let a = apps.first(where: { $0.installed && ($0.bundleID.lowercased() == t || $0.name.lowercased() == t) }) else { return nil }
        return WorkspaceAppInfo(name: a.name, bundleID: a.bundleID)
    }

    func updatedFromOpen(_ workspace: Workspace) -> (workspace: Workspace, updated: Int, missing: [String])? {
        guard missing.isEmpty else { return nil }
        var w = workspace, updated = 0, notOpen: [String] = []
        let infos = displayList.map(\.info)
        for i in w.items.indices {
            guard let bundle = WorkspaceApi.targetHere(w.items[i]) else { continue }
            if let app = apps.first(where: { $0.running && $0.bundleID.lowercased() == bundle.lowercased() }), let win = windowList.first(where: { $0.app == app.name }),
               let place = WorkspaceLayout.capture(win.frame, displays: infos) {
                w.items[i].display = place.display; w.items[i].frame = place.frame; updated += 1
            } else { notOpen.append(WorkspaceApi.label(w.items[i])) }
        }
        return (w, updated, notOpen)
    }

    func currentRun() -> WorkspaceRunState? { lock.lock(); defer { lock.unlock() }; return run }

    func startRun(_ workspace: Workspace, hooks: WorkspaceRunHooks) -> Failure? {
        let plan = WorkspacePlanApi.make(workspace: workspace, displays: displayList, running: runningApps(), isInstalled: { [self] in isInstalled(bundleID: $0) }, missingPermissions: missing)
        lock.lock(); run = WorkspaceRunState(id: workspace.id, name: workspace.name); lock.unlock()
        hooks.begin(plan.entries.count)
        let stopAt = holdAfter ?? plan.entries.count
        var next = 0
        while next < min(stopAt, plan.entries.count) { if !step(plan, next, hooks) { finish(hooks); return nil }; next += 1 }
        if next >= plan.entries.count { finish(hooks); return nil }
        let from = next
        let t = Thread { [self] in
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline && !hooks.shouldCancel() { Thread.sleep(forTimeInterval: 0.01) }
            var n = from
            while n < plan.entries.count { if !step(plan, n, hooks) { break }; n += 1 }
            finish(hooks)
        }
        thread = t
        t.start()
        return nil
    }

    private func finish(_ hooks: WorkspaceRunHooks) {
        lock.lock(); run = nil; lock.unlock()
        hooks.end()
    }

    /// One item: false when the run was cancelled before it.
    private func step(_ plan: WorkspacePlanResult, _ i: Int, _ hooks: WorkspaceRunHooks) -> Bool {
        if hooks.shouldCancel() { return false }
        let e = plan.entries[i]
        hooks.step(i, e.name)
        lock.lock(); run?.step = i + 1; run?.of = plan.entries.count; run?.label = e.name; lock.unlock()
        var r: WorkspaceRunItemResult
        switch e.action {
        case "launch":
            if failApps.contains(e.name) { r = WorkspaceRunItemResult(outcome: "failed", note: "\(e.name) could not be opened", reason: WorkspaceReason.launchFailed, errorCode: "internal") }
            else { r = WorkspaceRunItemResult(outcome: "launched", displayId: e.display?.id, rect: e.rect) }
        case "move": r = WorkspaceRunItemResult(outcome: "moved", displayId: e.display?.id, rect: e.rect)
        case "unchanged": r = WorkspaceRunItemResult(outcome: "unchanged", note: e.note, reason: e.reason)
        default: r = WorkspaceRunItemResult(outcome: "skipped", note: e.note, reason: e.reason)
        }
        hooks.item(i, r)
        return true
    }

    @discardableResult func cancelCurrentRun() -> Bool { currentRun() != nil }
}
