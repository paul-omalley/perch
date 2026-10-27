import Foundation

/// What changed between two macro lists, for `macro.changed` events about edits the API did not make itself (the Macros page, sync, undo).
public enum MacroChanges {
    public struct Change: Equatable, Sendable {
        public var id: String, action: String, name: String
        public init(id: String, action: String, name: String) { self.id = id; self.action = action; self.name = name }
    }

    /// `create` for an id that is new, `delete` for one that is gone, `rename` when only the name differs, `update` otherwise. Ids are lower case; the result is in id order.
    public static func diff(old: [PerchMacro], new: [PerchMacro]) -> [Change] {
        let before = Dictionary(old.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let after = Dictionary(new.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Change] = []
        for (id, m) in after {
            guard let was = before[id] else { out.append(Change(id: id, action: "create", name: m.name)); continue }
            var sameId = was; sameId.id = m.id                      // ids are compared in lower case, not by how they were written
            guard sameId != m else { continue }
            var renamed = sameId; renamed.name = m.name
            out.append(Change(id: id, action: renamed == m ? "rename" : "update", name: m.name))
        }
        for (id, m) in before where after[id] == nil { out.append(Change(id: id, action: "delete", name: m.name)) }
        return out.sorted { $0.id < $1.id }
    }

    /// A create that is then edited stays a create (the burst is one event); a delete wins.
    public static func merge(_ pending: Change?, _ next: Change) -> Change {
        if let pending, pending.action == "create", next.action == "update" || next.action == "rename" { return Change(id: next.id, action: "create", name: next.name) }
        return next
    }
}
