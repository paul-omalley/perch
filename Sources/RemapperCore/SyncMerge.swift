import Foundation

/// An item both sides changed, differently, since they last agreed.
public struct SyncConflict: Equatable, Identifiable, Sendable {
    public let key: String
    /// This Mac's value, or nil if this Mac deleted it.
    public let local: JSONValue?
    /// The synced copy's value, or nil if the other side deleted it.
    public let remote: JSONValue?
    public var id: String { key }
    public init(key: String, local: JSONValue?, remote: JSONValue?) { self.key = key; self.local = local; self.remote = remote }
}

public enum SyncChoice: String, Codable, Sendable { case mine, theirs }

public struct MergeResult: Equatable, Sendable {
    public var merged: [String: JSONValue]
    public var conflicts: [SyncConflict]
    /// Items the merge took from the synced copy (changes to apply here).
    public var fromRemote: [String]
    /// Items only this Mac had changed (changes to send).
    public var fromLocal: [String]
}

/// A three-way merge of two sets of items against the last set both agreed on. For each item: the same on both sides is kept;
/// changed only on one side takes that side (a deletion counts as a change); changed on both is a conflict, left as this Mac has
/// it until the person chooses.
public enum SyncMerge {
    public static func merge(base: [String: JSONValue], local: [String: JSONValue], remote: [String: JSONValue],
                             resolutions: [String: SyncChoice] = [:]) -> MergeResult {
        var result = MergeResult(merged: [:], conflicts: [], fromRemote: [], fromLocal: [])
        for key in Set(base.keys).union(local.keys).union(remote.keys).sorted() {
            let b = base[key], l = local[key], r = remote[key]
            let chosen: JSONValue?
            if l == r { chosen = l }
            else if l == b { chosen = r; result.fromRemote.append(key) }
            else if r == b { chosen = l; result.fromLocal.append(key) }
            else if let choice = resolutions[key] {
                chosen = choice == .mine ? l : r
                if choice == .theirs { result.fromRemote.append(key) } else { result.fromLocal.append(key) }
            } else {
                result.conflicts.append(SyncConflict(key: key, local: l, remote: r))
                chosen = l
            }
            if let chosen { result.merged[key] = chosen }
        }
        return result
    }
}
