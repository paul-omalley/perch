import Foundation

// Workspace export and import (docs/cli-api-v2.md section 10). The file is `perch.export` kind `workspaces`; items are the stored workspace JSON. Export
// leaves window title rules out unless asked. Import reads each item tolerantly, says what it repaired, and applies a conflict policy (skip, replace,
// rename) by workspace id. A dry run is the same plan without the apply. No system calls.

public enum WorkspaceImportExport {
    public static func exportFile(_ list: [Workspace], includeSensitive: Bool, appVersion: String, platform: String, exportedAt: String) -> JSONValue {
        var items: [JSONValue] = []
        var sensitive = false
        for w in list {
            let (json, s) = WorkspaceApi.exportItem(w, includeSensitive: includeSensitive)
            items.append(json)
            sensitive = sensitive || s
        }
        return ["format": "perch.export", "version": 1, "kind": "workspaces", "exportedAt": .string(exportedAt),
                "source": ["app": "Perch", "version": .string(appVersion), "platform": .string(platform), "apiVersion": .string(AutomationAPI.version)],
                "redacted": .bool(!includeSensitive), "containsSensitive": .bool(includeSensitive && sensitive), "items": .array(items)]
    }

    public struct Entry: Equatable, Sendable {
        public var id: String
        public var name: String
        /// create, skip, replace or rename.
        public var action: String
        public var newName: String?
        public var repaired: [String]
        public var problems: [String]
        public var noTargetHere: Bool
        public var invalid: Bool

        public var json: JSONValue {
            var o: [String: JSONValue] = ["item": ["id": .string(id), "name": .string(name)], "action": .string(action), "repaired": .array(repaired.map { .string($0) }),
                                          "problems": .array(problems.map { .string($0) }), "noTargetHere": .bool(noTargetHere)]
            if let newName { o["newName"] = .string(newName) }
            return .object(o)
        }
    }

    public struct ImportPlan: Equatable, Sendable {
        public var entries: [Entry]
        /// The whole list after the import (what `apply` would store), in order.
        public var result: [Workspace]
        /// The names of the existing workspaces a `replace` overwrites.
        public var replaced: [String]
        public var changes: Bool

        public var summary: JSONValue {
            func n(_ f: (Entry) -> Bool) -> JSONValue { .num(entries.filter(f).count) }
            return ["create": n { !$0.invalid && $0.action == "create" }, "skip": n { !$0.invalid && $0.action == "skip" }, "replace": n { $0.action == "replace" },
                    "rename": n { $0.action == "rename" }, "invalid": n { $0.invalid }]
        }

        public var json: JSONValue { ["plan": .array(entries.map(\.json)), "summary": summary] }
    }

    /// Read and plan an import. A file that is not a workspaces export, or holds redacted items without `allowRedacted`, is `validation-failed`; an item that
    /// is not an object is reported and the others still import.
    public static func plan(file: JSONValue, existing: [Workspace], onConflict: String, allowRedacted: Bool, makeId: () -> String, now: String) -> Result<ImportPlan, Failure> {
        var problems: [JSONValue] = []
        guard file.asObject != nil else {
            return .failure(.validation("The file is not a Perch export.", problems: [Failure.problem(path: "file", code: "not-an-export", message: "The file must be an object with format perch.export.")]))
        }
        if file["format"]?.asString != "perch.export" { problems.append(Failure.problem(path: "file.format", code: "wrong-format", message: "format must be perch.export.")) }
        if file["version"]?.asInt != 1 { problems.append(Failure.problem(path: "file.version", code: "wrong-version", message: "This Perch reads version 1 export files.")) }
        if file["kind"]?.asString != "workspaces" { problems.append(Failure.problem(path: "file.kind", code: "wrong-kind", message: "This is not a workspaces export (kind is \(file["kind"]?.asString ?? "missing")).")) }
        guard let rawItems = file["items"]?.asArray else {
            problems.append(Failure.problem(path: "file.items", code: "missing", message: "The file has no items list."))
            return .failure(.validation("The file is not a workspaces export.", problems: problems))
        }
        if !problems.isEmpty { return .failure(.validation("The file is not a workspaces export.", problems: problems)) }
        if !allowRedacted {
            for (i, raw) in rawItems.enumerated() where !WorkspaceApi.redactedItems(in: raw).isEmpty {
                let n = i + 1
                problems.append(Failure.problem(path: "file.items[\(n)]", code: "redacted", message: "Workspace \(n) has fields that were left out when it was exported."))
            }
            if !problems.isEmpty {
                return .failure(Failure.validation("The file has fields that were left out when it was exported.", problems: problems, hint: "Import with allowRedacted (--allow-redacted) to bring those in empty, or export again with --include-sensitive."))
            }
        }

        var working = existing
        var entries: [Entry] = []
        var replaced: [String] = []
        var changes = false
        for (i, raw) in rawItems.enumerated() {
            let n = i + 1
            var source = raw
            var redactedIn: [String: Set<String>] = [:]            // item id to the fields that were left out
            if var o = source.asObject, var items = o["items"]?.asArray {
                for (k, e) in items.enumerated() {
                    guard var io = e.asObject else { continue }
                    if let r = io["_redacted"]?.asArray, !r.isEmpty, let id = io["id"]?.asString { redactedIn[id.lowercased()] = Set(r.compactMap(\.asString)) }
                    io["_redacted"] = nil
                    items[k] = .object(io)
                }
                o["items"] = .array(items)
                source = .object(o)
            }
            guard let norm = WorkspaceNormaliser.normalise(source, makeId: makeId), var w = WorkspaceNormaliser.decode(norm.json) else {
                entries.append(Entry(id: "", name: "", action: "skip", newName: nil, repaired: [], problems: ["workspace \(n) is not an object"], noTargetHere: false, invalid: true))
                continue
            }
            let clash = working.firstIndex { $0.id.lowercased() == w.id.lowercased() }
            var entry = Entry(id: w.id, name: w.name, action: "create", newName: nil, repaired: norm.repaired, problems: norm.problems, noTargetHere: !w.items.isEmpty && !WorkspaceApi.runnableHere(w), invalid: false)
            if let k = clash {
                switch onConflict {
                case "replace":
                    // A field that was left out never overwrites what is there.
                    let current = working[k]
                    for j in w.items.indices {
                        if redactedIn[w.items[j].id.lowercased()]?.contains("titleContains") == true, let was = current.items.first(where: { $0.id.lowercased() == w.items[j].id.lowercased() }) { w.items[j].titleContains = was.titleContains }
                    }
                    entry.action = "replace"
                    replaced.append(current.name)
                    working[k] = w
                    changes = true
                case "rename":
                    let fresh = WorkspaceNames.unique(w.name, existing: working)
                    entry.action = "rename"; entry.newName = fresh
                    w.id = makeId(); w.name = fresh
                    for j in w.items.indices { w.items[j].id = makeId() }
                    working.append(w)
                    changes = true
                default:
                    entry.action = "skip"
                }
            } else {
                working.append(w)
                changes = true
            }
            entries.append(entry)
        }
        return .success(ImportPlan(entries: entries, result: working, replaced: replaced, changes: changes))
    }
}
