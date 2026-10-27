import Foundation

/// What changed between two lists of workspaces, as `workspace.changed` events (docs/cli-api-v2.md section 7): create, delete, rename (only the name
/// differs), update (anything else differs) and reorder (the same workspaces in another order). Used for edits made in the app, by sync or by Undo;
/// edits made through the API publish their own event. No system calls.
public enum WorkspaceChangeEvents {
    public struct Change: Equatable, Sendable {
        public var action: String
        public var id: String
        public var name: String
    }

    public static func diff(old: [Workspace], new: [Workspace]) -> [Change] {
        var out: [Change] = []
        let oldById = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newIds = Set(new.map(\.id))
        for w in new {
            guard let before = oldById[w.id] else { out.append(Change(action: "create", id: w.id, name: w.name)); continue }
            if before == w { continue }
            var renamedOnly = before; renamedOnly.name = w.name
            out.append(Change(action: renamedOnly == w ? "rename" : "update", id: w.id, name: w.name))
        }
        for w in old where !newIds.contains(w.id) { out.append(Change(action: "delete", id: w.id, name: w.name)) }
        if out.isEmpty {
            let a = old.map(\.id), b = new.map(\.id)
            if a != b, Set(a) == Set(b), let first = new.enumerated().first(where: { $0.offset < a.count && a[$0.offset] != $0.element.id }) {
                out.append(Change(action: "reorder", id: first.element.id, name: first.element.name))
            }
        }
        return out
    }
}
