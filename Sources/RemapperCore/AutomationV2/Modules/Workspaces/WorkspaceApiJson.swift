import CoreGraphics
import Foundation

// The API's JSON for workspaces (schema `resources.schema.json`: workspace, workspaceItem, workspaceListEntry) and the one function that cleans incoming
// workspaces (create, patch, import) before the app's tolerant decoder reads them. Members that are absent are left out, never written as null, so
// the Mac and Windows modules print the same bytes. No system calls.

public enum WorkspaceApi {
    /// What an item is called: its app name, else its bundle id, else "An app".
    public static func label(_ item: WorkspaceItem) -> String {
        let name = item.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        if let b = item.mac?.bundleID, !b.isEmpty { return b }
        return "An app"
    }

    /// How this computer finds the item's app: the bundle id. Nil when the item has no Mac target (it is for the other platform).
    public static func targetHere(_ item: WorkspaceItem) -> String? {
        guard let b = item.mac?.bundleID, !b.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return b
    }

    public static func itemsWithoutTarget(_ w: Workspace) -> Int { w.items.filter { targetHere($0) == nil }.count }
    public static func runnableHere(_ w: Workspace) -> Bool { w.items.contains { targetHere($0) != nil } }

    /// How many different displays the items name (by name, or by position when there is no name). Items with no display do not count.
    public static func displayCount(_ w: Workspace) -> Int {
        var keys = Set<String>()
        for item in w.items {
            guard let d = item.display else { continue }
            let name = d.name.trimmingCharacters(in: .whitespaces).lowercased()
            keys.insert(name.isEmpty ? "#\(d.index)" : name)
        }
        return keys.count
    }

    public static func rect(_ r: CGRect) -> JSONValue { ["x": .number(Double(r.minX)), "y": .number(Double(r.minY)), "w": .number(Double(r.width)), "h": .number(Double(r.height))] }
    public static func frame(_ f: WorkspaceFrame) -> JSONValue { ["x": .number(f.x), "y": .number(f.y), "w": .number(f.w), "h": .number(f.h)] }

    /// An item as stored (and as exported), nothing added.
    public static func itemJSON(_ i: WorkspaceItem) -> [String: JSONValue] {
        var o: [String: JSONValue] = i.extras
        o["id"] = .string(i.id)
        o["appName"] = .string(i.appName)
        if let m = i.mac { o["mac"] = ["bundleID": .string(m.bundleID)] }
        if let w = i.windows { o["windows"] = w }
        if let t = i.titleContains { o["titleContains"] = .string(t) }
        if let d = i.display { o["display"] = ["index": .num(d.index), "name": .string(d.name)] }
        if let f = i.frame { o["frame"] = frame(f) }
        o["launchIfClosed"] = .bool(i.launchIfClosed)
        o["launchTimeoutSeconds"] = .number(i.launchTimeoutSeconds)
        o["minimised"] = .bool(i.minimised)
        return o
    }

    /// A workspace as stored (and as exported), nothing added.
    public static func workspaceJSON(_ w: Workspace) -> JSONValue {
        var o: [String: JSONValue] = w.extras
        o["id"] = .string(w.id)
        o["name"] = .string(w.name)
        o["items"] = .array(w.items.map { .object(itemJSON($0)) })
        if !w.createdAt.isEmpty { o["createdAt"] = .string(w.createdAt) }
        return .object(o)
    }

    /// `GET /v2/workspaces` rows.
    public static func listEntry(_ w: Workspace) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string(w.id), "name": .string(w.name), "itemCount": .num(w.items.count), "displayCount": .num(displayCount(w)),
                                      "runnableHere": .bool(runnableHere(w)), "itemsWithoutTarget": .num(itemsWithoutTarget(w))]
        if !w.createdAt.isEmpty { o["createdAt"] = .string(w.createdAt) }
        return .object(o)
    }

    public static func summaryRef(_ w: Workspace) -> JSONValue { ["id": .string(w.id), "name": .string(w.name)] }

    /// The refs a lookup runs over: the contract's order is by name, case-insensitive ordinal, then id.
    public static func candidates(_ list: [Workspace]) -> [RefCandidate] { list.map { RefCandidate(id: $0.id, name: $0.name) } }
    public static func itemCandidates(_ w: Workspace) -> [RefCandidate] { w.items.map { RefCandidate(id: $0.id, name: label($0)) } }

    // MARK: Show

    /// A display as the API names it for an item: its id, 1-based number, name, what the item asked for, and whether another display was used.
    public static func resolvedDisplay(_ item: WorkspaceItem, displays: [WorkspaceDisplay]) -> (display: WorkspaceDisplay, requested: String, fallback: Bool, missing: Bool)? {
        guard !displays.isEmpty, let found = WorkspaceLayout.display(for: item.display, in: displays.map(\.info)) else { return nil }
        let d = displays.first { $0.info.index == found.display.index } ?? displays[0]
        let requested = requestedLabel(item.display)
        let name = (item.display?.name ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let missing = !name.isEmpty && !displays.contains { $0.info.name.lowercased() == name }
        return (d, requested, found.fallback, missing)
    }

    /// What an item asked for, in words: the display's name, or "display 2" (1-based) when it has none.
    public static func requestedLabel(_ ref: WorkspaceDisplayRef?) -> String {
        guard let ref else { return "main" }
        let name = ref.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "display \(ref.index + 1)" : name
    }

    /// `GET /v2/workspaces/{ref}`: the workspace as stored, with, for each item, whether it has a target here, its place in words, the layout it is, and
    /// the display and rectangle it gets on the displays that are here now.
    public static func showJSON(_ w: Workspace, displays: [WorkspaceDisplay]) -> JSONValue {
        guard case .object(var o) = workspaceJSON(w) else { return .null }
        var items: [JSONValue] = []
        var missing: [String] = []
        for item in w.items {
            var i = itemJSON(item)
            if let t = targetHere(item) { i["hereTarget"] = .string(t) }
            i["hasTarget"] = .bool(targetHere(item) != nil)
            if let f = item.frame {
                i["placeWords"] = .string(WorkspaceLayouts.words(f))
                if let l = WorkspaceLayouts.matching(f) { i["layout"] = .string(l.name) }
            }
            if item.frame != nil, let r = resolvedDisplay(item, displays: displays) {
                var d: [String: JSONValue] = ["id": .string(r.display.id), "index": .num(r.display.info.index + 1), "name": .string(r.display.name), "requested": .string(r.requested), "fallback": .bool(r.fallback)]
                if r.missing { d["missing"] = true }
                var resolved: [String: JSONValue] = ["display": .object(d)]
                if let p = WorkspaceLayout.resolve(item: item, displays: displays.map(\.info)) { resolved["rect"] = rect(p.rect); resolved["unit"] = "points" }
                i["resolved"] = .object(resolved)
                if r.fallback, !missing.contains(r.requested) { missing.append(r.requested) }
            }
            items.append(.object(i))
        }
        o["items"] = .array(items)
        o["itemCount"] = .num(w.items.count)
        o["displayCount"] = .num(displayCount(w))
        o["runnableHere"] = .bool(runnableHere(w))
        o["itemsWithoutTarget"] = .num(itemsWithoutTarget(w))
        o["missingDisplays"] = .array(missing.map { .string($0) })
        return .object(o)
    }

    // MARK: Redaction

    public static let redactedFields = ["titleContains"]

    /// A workspace for an export: with `includeSensitive` false a window title rule is set to null and named in the item's `_redacted` array.
    public static func exportItem(_ w: Workspace, includeSensitive: Bool) -> (json: JSONValue, sensitive: Bool) {
        guard case .object(var o) = workspaceJSON(w) else { return (.null, false) }
        var sensitive = false
        var items: [JSONValue] = []
        for e in o["items"]?.asArray ?? [] {
            guard case .object(var i) = e else { items.append(e); continue }
            if i["titleContains"]?.asString != nil {
                sensitive = true
                if !includeSensitive { i["titleContains"] = .null; i["_redacted"] = ["titleContains"] }
            }
            items.append(.object(i))
        }
        o["items"] = .array(items)
        return (.object(o), sensitive)
    }

    /// Whether an incoming workspace has an item with fields left out when it was exported.
    public static func redactedItems(in raw: JSONValue) -> [Int] {
        var out: [Int] = []
        for (n, e) in (raw["items"]?.asArray ?? []).enumerated() {
            if let r = e["_redacted"]?.asArray, !r.isEmpty { out.append(n + 1) }
        }
        return out
    }
}

// MARK: Cleaning what comes in

public struct NormalisedWorkspace {
    public var json: JSONValue
    /// What was fixed, for the reply ("item 2: frame clamped").
    public var repaired: [String]
    /// What could not be used at all ("item 3 is not an object"); those items are left out.
    public var problems: [String]
}

public enum WorkspaceNormaliser {
    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Clean one workspace as JSON before the tolerant decoder reads it: ids for what has none, a name, items that are objects, frames inside the display,
    /// launch timeouts from 1 to 120 seconds, a blank title rule dropped. Unknown members are kept. Nil when `raw` is not an object.
    public static func normalise(_ raw: JSONValue, makeId: () -> String) -> NormalisedWorkspace? {
        guard case .object(var o) = raw else { return nil }
        var repaired: [String] = [], problems: [String] = []
        if trimmed(o["id"]?.asString ?? "").isEmpty { o["id"] = .string(makeId()) }
        let name = trimmed(o["name"]?.asString ?? "")
        if name.isEmpty { o["name"] = "Workspace"; repaired.append("name defaulted") } else { o["name"] = .string(name) }
        if o["createdAt"]?.asString == nil { o["createdAt"] = nil }
        var items: [JSONValue] = []
        for (index, e) in (o["items"]?.asArray ?? []).enumerated() {
            let n = index + 1
            guard case .object(var i) = e else { problems.append("item \(n) is not an object"); continue }
            if trimmed(i["id"]?.asString ?? "").isEmpty { i["id"] = .string(makeId()); repaired.append("item \(n): id assigned") }
            if i["appName"]?.asString == nil { i["appName"] = "" }
            if i["mac"] != nil, i["mac"]?.asObject == nil { i["mac"] = nil }
            if i["windows"] != nil, i["windows"]?.asObject == nil { i["windows"] = nil }
            if let t = i["titleContains"] {
                if let s = t.asString, !trimmed(s).isEmpty { i["titleContains"] = .string(s) }
                else { if let s = t.asString, !s.isEmpty { repaired.append("item \(n): title rule cleared") }; i["titleContains"] = nil }
            }
            if let d = i["display"] {
                if var dd = d.asObject {
                    let idx = dd["index"]?.asInt ?? 0
                    dd["index"] = .num(idx); dd["name"] = .string(dd["name"]?.asString ?? "")
                    i["display"] = .object(dd)
                } else { i["display"] = nil }
            }
            if let f = i["frame"] {
                if var fo = f.asObject {
                    func num(_ k: String, _ d: Double) -> Double { if let v = fo[k]?.asDouble, v.isFinite { return v }; return d }
                    let given = WorkspaceFrame(x: num("x", 0), y: num("y", 0), w: num("w", 1), h: num("h", 1))
                    let c = given.clamped
                    if c != given { repaired.append("item \(n): frame clamped") }
                    fo["x"] = .number(c.x); fo["y"] = .number(c.y); fo["w"] = .number(c.w); fo["h"] = .number(c.h)
                    i["frame"] = .object(fo)
                } else { i["frame"] = nil; repaired.append("item \(n): frame ignored") }
            }
            if let t = i["launchTimeoutSeconds"]?.asDouble, t.isFinite {
                let c = min(max(t, 1), 120)
                if c != t { repaired.append("item \(n): launch timeout clamped") }
                i["launchTimeoutSeconds"] = .number(c)
            } else { i["launchTimeoutSeconds"] = .number(15) }
            if i["launchIfClosed"]?.asBool == nil { i["launchIfClosed"] = true }
            if i["minimised"]?.asBool == nil { i["minimised"] = false }
            items.append(.object(i))
        }
        o["items"] = .array(items)
        return NormalisedWorkspace(json: .object(o), repaired: repaired, problems: problems)
    }

    /// The workspace the app's own decoder makes from cleaned JSON.
    public static func decode(_ json: JSONValue) -> Workspace? { try? json.decoded(Workspace.self) }
}
