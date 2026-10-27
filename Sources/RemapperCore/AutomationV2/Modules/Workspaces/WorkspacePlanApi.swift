import CoreGraphics
import Foundation

// `GET /v2/workspaces/{ref}/plan` and `POST .../run?dryRun=true`: what a run would do, item by item, with no side effects. It is built from the
// same pure functions a run uses (`WorkspacePlan.make`, `WorkspaceLayout.resolve`), so a plan says what a run then does. See docs/workspaces.md.

/// Why an item is skipped, unchanged or failed, as codes a script can test (the note says it in words).
public enum WorkspaceReason {
    public static let noTarget = "no-target-for-this-platform"
    public static let notRunningLaunchOff = "app-not-running-and-launch-off"
    public static let notInstalled = "not-installed"
    public static let noDisplays = "no-displays"
    public static let noPlaceSaved = "no-place-saved"
    public static let fullScreen = "full-screen"
    public static let elevatedWindow = "elevated-window"
    public static let noWindow = "no-window"
    public static let launchFailed = "launch-failed"
    public static let timedOut = "no-window-in-time"
    public static let stoppedBeforeRun = "cancelled"
    /// A skip for one of these is a problem (the run is `partial`); the others are what the workspace asked for.
    public static let problems: Set<String> = [notInstalled, noDisplays, fullScreen, elevatedWindow, noWindow]
}

public struct WorkspacePlanEntry: Equatable, Sendable {
    public var index: Int
    public var item: WorkspaceItem
    public var name: String
    /// launch, move, unchanged or skip.
    public var action: String
    public var reason: String?
    public var note: String?
    public var running: Bool
    public var display: WorkspaceDisplay?
    public var requested: String?
    public var fallback = false
    public var missing = false
    public var rect: CGRect?
    public var clamped = false

    public var whereText: String? {
        guard let rect, let display else { return nil }
        func n(_ v: CGFloat) -> Int { Int(Double(v).rounded(.toNearestOrAwayFromZero)) }
        return "\(n(rect.minX)),\(n(rect.minY)) \(n(rect.width))x\(n(rect.height)) on \(display.name)"
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["item": ["id": .string(item.id), "name": .string(name)], "action": .string(action), "running": .bool(running)]
        if let reason { o["reason"] = .string(reason) }
        if let note { o["note"] = .string(note) }
        if let display {
            var d: [String: JSONValue] = ["id": .string(display.id), "index": .num(display.info.index + 1), "name": .string(display.name), "fallback": .bool(fallback)]
            if let requested { d["requested"] = .string(requested) }
            if missing { d["missing"] = true }
            o["display"] = .object(d)
        }
        if let rect { o["rect"] = WorkspaceApi.rect(rect); o["unit"] = "points" }
        if rect != nil { o["clamped"] = .bool(clamped) }
        if let w = whereText { o["where"] = .string(w) }
        return .object(o)
    }
}

public struct WorkspacePlanResult: Equatable, Sendable {
    public var workspace: Workspace
    public var entries: [WorkspacePlanEntry]
    public var needs: [String]

    public var counts: [String: Int] {
        var c = ["launch": 0, "move": 0, "unchanged": 0, "skip": 0]
        for e in entries { c[e.action, default: 0] += 1 }
        return c
    }

    public var missingDisplays: [String] {
        var out: [String] = []
        for e in entries where e.fallback { if let r = e.requested, !out.contains(r) { out.append(r) } }
        return out
    }

    public var json: JSONValue {
        let c = counts
        return ["workspace": WorkspaceApi.summaryRef(workspace), "items": .array(entries.map(\.json)),
                "counts": ["launch": .num(c["launch"] ?? 0), "move": .num(c["move"] ?? 0), "unchanged": .num(c["unchanged"] ?? 0), "skip": .num(c["skip"] ?? 0)],
                "missingDisplays": .array(missingDisplays.map { .string($0) }), "needs": .array(needs.map { .string($0) })]
    }
}

public enum WorkspacePlanApi {
    /// "Mac" here; the Windows module says "Windows". It only changes the note about an item for the other platform.
    public static let platformName = "Mac"

    public static func make(workspace: Workspace, displays: [WorkspaceDisplay], running: [RunningAppInfo], isInstalled: (String) -> Bool?, missingPermissions: [String]) -> WorkspacePlanResult {
        let steps = WorkspacePlan.make(workspace: workspace, running: running)
        var entries: [WorkspacePlanEntry] = []
        for step in steps {
            let item = step.item
            let label = WorkspaceApi.label(item)
            var e = WorkspacePlanEntry(index: step.itemIndex, item: item, name: label, action: "skip", reason: nil, note: nil, running: step.app != nil)
            switch step.action {
            case .skip:
                if WorkspaceApi.targetHere(item) == nil { e.reason = WorkspaceReason.noTarget; e.note = "\(label) has no \(platformName) app" }
                else { e.reason = WorkspaceReason.notRunningLaunchOff; e.note = "\(label) is not open" }
            case .launch:
                if let bundle = WorkspaceApi.targetHere(item), isInstalled(bundle) == false { e.reason = WorkspaceReason.notInstalled; e.note = "\(label) is not installed" }
                else { e.action = "launch" }
            case .move:
                if item.frame == nil { e.action = "unchanged"; e.reason = WorkspaceReason.noPlaceSaved; e.note = "\(label) has no saved place, so there is nothing to move" }
                else { e.action = "move" }
            }
            if (e.action == "launch" || e.action == "move"), item.frame != nil {
                if displays.isEmpty { e.action = "skip"; e.reason = WorkspaceReason.noDisplays; e.note = "There are no displays to place \(label) on" }
                else if let r = WorkspaceApi.resolvedDisplay(item, displays: displays) {
                    e.display = r.display; e.requested = r.requested; e.fallback = r.fallback; e.missing = r.missing
                    if let p = WorkspaceLayout.resolve(item: item, displays: displays.map(\.info)) { e.rect = p.rect; e.clamped = item.frame.map { $0.clamped != $0 } ?? false }
                }
            }
            entries.append(e)
        }
        let actionable = entries.contains { $0.action == "launch" || $0.action == "move" }
        return WorkspacePlanResult(workspace: workspace, entries: entries, needs: actionable ? missingPermissions : [])
    }
}

// MARK: What a run reports

public enum WorkspaceRunResults {
    public static let outcomes = ["launched", "moved", "unchanged", "skipped", "failed", "stopped"]

    public static func itemJSON(item: WorkspaceItem, name: String, _ r: WorkspaceRunItemResult) -> JSONValue {
        var o: [String: JSONValue] = ["item": ["id": .string(item.id), "name": .string(name)], "outcome": .string(r.outcome)]
        if let note = r.note { o["note"] = .string(note) }
        if let reason = r.reason { o["reason"] = .string(reason) }
        if let w = r.windowId { o["windowId"] = .string(w) }
        if let d = r.displayId { o["display"] = .string(d) }
        if let f = r.rect { o["frame"] = WorkspaceApi.rect(f) }
        if let e = r.errorCode { o["errorCode"] = .string(e) }
        return .object(o)
    }

    public static func counts(_ results: [WorkspaceRunItemResult]) -> [String: Int] {
        var c: [String: Int] = [:]
        for r in results { c[r.outcome, default: 0] += 1 }
        return c
    }

    /// ok, or partial when an item failed or was skipped for a problem (not installed, full screen, an elevated window, no displays).
    public static func status(_ results: [WorkspaceRunItemResult]) -> String {
        results.contains { $0.outcome == "failed" || ($0.outcome == "skipped" && WorkspaceReason.problems.contains($0.reason ?? "")) } ? "partial" : "ok"
    }

    /// "Launched 1, moved 2, skipped 1: Foo has no Mac app". Zero counts are left out; at most two notes are given.
    public static func summary(_ results: [WorkspaceRunItemResult]) -> String {
        guard !results.isEmpty else { return "Nothing to do" }
        let c = counts(results)
        var parts: [String] = []
        for (key, word) in [("launched", "launched"), ("moved", "moved"), ("unchanged", "unchanged"), ("skipped", "skipped"), ("failed", "failed"), ("stopped", "stopped")] {
            if let n = c[key], n > 0 { parts.append("\(word) \(n)") }
        }
        var line = parts.joined(separator: ", ")
        line = line.prefix(1).uppercased() + line.dropFirst()
        let notes = results.filter { ($0.outcome == "skipped" || $0.outcome == "failed") && !($0.note ?? "").isEmpty }.compactMap(\.note)
        if !notes.isEmpty { line += ": " + notes.prefix(2).joined(separator: "; ") + (notes.count > 2 ? " and \(notes.count - 2) more" : "") }
        return line
    }

    /// The job's `result` once every item has an outcome.
    public static func result(items: [JSONValue], results: [WorkspaceRunItemResult]) -> JSONValue {
        let c = counts(results)
        var counts: [String: JSONValue] = [:]
        for (k, v) in c { counts[k] = .num(v) }
        return ["status": .string(status(results)), "counts": .object(counts), "items": .array(items), "summary": .string(summary(results))]
    }
}

extension WorkspaceRunResults {
    /// What the app's own run reports for one item, as the API's per-item result. A move that found nothing to place is `unchanged`, the way the plan says it.
    /// `displays` turns the 0-based display position the run used into the display's id.
    public static func from(_ o: WorkspaceOutcome, displays: [WorkspaceDisplay]) -> WorkspaceRunItemResult {
        var outcome = o.kind.rawValue
        if o.kind == .skipped, o.reason == WorkspaceReason.noPlaceSaved { outcome = "unchanged" }
        let displayId = o.displayIndex.flatMap { i in displays.first { $0.info.index == i }?.id }
        return WorkspaceRunItemResult(outcome: outcome, note: o.note.isEmpty ? nil : o.note, reason: o.reason, errorCode: o.errorCode, windowId: nil, displayId: displayId, rect: o.frame)
    }
}
