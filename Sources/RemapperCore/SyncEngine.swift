import Foundation

/// What sits on the server: every synced item with when and by which Mac it last changed, as one JSON file. One file means one
/// compare-and-swap (an `If-Match` write) covers everything, so two Macs can never half-overwrite each other.
public struct SyncDocument: Codable, Equatable, Sendable {
    public static let format = "perch-sync"
    public static let currentSchema = 1

    public struct Entry: Codable, Equatable, Sendable {
        public var value: JSONValue
        public var modifiedAt: Date
        public var writerID: String
    }

    public var format: String
    public var schemaVersion: Int
    public var revision: Int
    public var updatedAt: Date
    public var writerID: String
    public var writerName: String
    public var items: [String: Entry]

    public var values: [String: JSONValue] { items.mapValues(\.value) }

    static func encoder() -> JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }
    static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

/// What this Mac and the server last agreed on. It is also exactly what the server held at `etag`, which is what lets the next
/// sync tell a change made here from a change made there.
public struct SyncBase: Codable, Equatable, Sendable {
    public var items: [String: JSONValue]
    public var etag: String?
    public var revision: Int
    public var syncedAt: Date
    public init(items: [String: JSONValue], etag: String?, revision: Int, syncedAt: Date) { self.items = items; self.etag = etag; self.revision = revision; self.syncedAt = syncedAt }
}

/// What to do the first time a Mac meets a synced copy that already exists.
public enum FirstSyncChoice: String, Sendable { case useThisMac, useSyncedCopy, merge }

public struct SyncSummary: Equatable, Sendable {
    public var items: Int
    public var writerName: String
    public var updatedAt: Date
    public init(items: Int, writerName: String, updatedAt: Date) { self.items = items; self.writerName = writerName; self.updatedAt = updatedAt }
}

public struct SyncResult: Sendable {
    public enum Kind: Equatable, Sendable {
        /// Nothing differed.
        case upToDate
        /// This Mac's changes were sent.
        case pushed
        /// The other Mac's changes arrived (`fromRemote` lists them).
        case pulled
        /// Both had changes, in different items, and both were combined.
        case merged
        /// The server had no copy, so this Mac's was put there.
        case created
        /// A copy already exists and this Mac has never synced: someone has to choose.
        case needsChoice(local: Int, remote: SyncSummary)
        /// The same item was changed on both sides. Nothing was sent.
        case conflicts([SyncConflict])
    }

    public var kind: Kind
    /// The new agreed state (the old one, when nothing was agreed).
    public var base: SyncBase?
    /// What this Mac should now hold.
    public var items: [String: JSONValue]
    public var fromRemote: [String] = []
    public var sent: [String] = []
}

public final class SyncEngine: Sendable {
    public static let fileName = "state.json"
    private let client: WebDAVClient
    private let hostID: String
    private let hostName: String
    private let conditionalWrites: Bool
    private let clock: @Sendable () -> Date

    public init(client: WebDAVClient, hostID: String, hostName: String, conditionalWrites: Bool = true, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client; self.hostID = hostID; self.hostName = hostName; self.conditionalWrites = conditionalWrites; self.clock = clock
    }

    /// One round of sync: read the server, merge with this Mac against the last agreed state, and write back only what changed.
    /// Never writes before it has read, and never overwrites a copy it has not read.
    public func sync(local: [String: JSONValue], base: SyncBase?, choice: FirstSyncChoice? = nil, resolutions: [String: SyncChoice] = [:]) async throws -> SyncResult {
        var lastError: Error = WebDAVError.preconditionFailed
        for attempt in 0..<4 {
            do { return try await once(local: local, base: base, choice: choice, resolutions: resolutions, useCache: attempt == 0) }
            catch let e as WebDAVError where e.isStale { lastError = e; continue }       // someone wrote in between: read again
        }
        throw lastError
    }

    private func once(local: [String: JSONValue], base: SyncBase?, choice: FirstSyncChoice?, resolutions: [String: SyncChoice], useCache: Bool) async throws -> SyncResult {
        let fetched = try await client.get(Self.fileName, ifNoneMatch: useCache ? base?.etag : nil)
        var remoteDoc: SyncDocument?
        var remoteItems: [String: JSONValue]
        var remoteETag: String?
        switch fetched {
        case .missing:
            // Nothing on the server (never made, or lost): put this Mac's copy there.
            let doc = makeDocument(merged: local, previous: nil, revision: 1)
            let etag = try await write(doc, replacing: nil)
            let new = SyncBase(items: local, etag: etag, revision: 1, syncedAt: clock())
            return SyncResult(kind: .created, base: new, items: local, sent: Array(local.keys))
        case .notModified:
            guard let base else { throw WebDAVError.unreadable("The server said nothing changed, but this Mac has no earlier copy.") }
            // Nothing to send either: done, for the price of one conditional request. Otherwise read the whole copy, so entries
            // that are not changing keep who wrote them and when.
            if local != base.items { return try await once(local: local, base: base, choice: choice, resolutions: resolutions, useCache: false) }
            remoteItems = base.items; remoteETag = base.etag
        case .found(let data, let etag):
            let doc: SyncDocument
            do { doc = try SyncDocument.decoder().decode(SyncDocument.self, from: data) } catch { throw WebDAVError.unreadable("\(error.localizedDescription)") }
            guard doc.format == SyncDocument.format else { throw WebDAVError.unreadable("That file is not a Perch sync copy.") }
            guard doc.schemaVersion <= SyncDocument.currentSchema else { throw WebDAVError.newerFormat(doc.schemaVersion) }
            remoteDoc = doc; remoteItems = doc.values; remoteETag = etag
        }
        let revision = remoteDoc?.revision ?? base?.revision ?? 1

        var effectiveBase = base?.items
        if base == nil {
            if remoteItems == local { return SyncResult(kind: .upToDate, base: SyncBase(items: local, etag: remoteETag, revision: revision, syncedAt: clock()), items: local) }
            guard let choice else {
                let summary = SyncSummary(items: remoteItems.count, writerName: remoteDoc?.writerName ?? "another Mac", updatedAt: remoteDoc?.updatedAt ?? clock())
                return SyncResult(kind: .needsChoice(local: local.count, remote: summary), base: nil, items: local)
            }
            switch choice {
            case .useThisMac:
                let doc = makeDocument(merged: local, previous: remoteDoc, revision: revision + 1)
                let etag = try await write(doc, replacing: remoteETag)
                return SyncResult(kind: .pushed, base: SyncBase(items: local, etag: etag, revision: revision + 1, syncedAt: clock()), items: local, sent: Array(local.keys))
            case .useSyncedCopy:
                return SyncResult(kind: .pulled, base: SyncBase(items: remoteItems, etag: remoteETag, revision: revision, syncedAt: clock()), items: remoteItems,
                                  fromRemote: Array(remoteItems.keys))
            case .merge: effectiveBase = [:]
            }
        }

        let merge = SyncMerge.merge(base: effectiveBase ?? [:], local: local, remote: remoteItems, resolutions: resolutions)
        if !merge.conflicts.isEmpty {
            return SyncResult(kind: .conflicts(merge.conflicts), base: base, items: merge.merged, fromRemote: merge.fromRemote)
        }
        if merge.merged == remoteItems {
            let new = SyncBase(items: merge.merged, etag: remoteETag, revision: revision, syncedAt: clock())
            return SyncResult(kind: merge.fromRemote.isEmpty ? .upToDate : .pulled, base: new, items: merge.merged, fromRemote: merge.fromRemote)
        }
        let doc = makeDocument(merged: merge.merged, previous: remoteDoc, revision: revision + 1)
        let etag = try await write(doc, replacing: remoteETag)
        let new = SyncBase(items: merge.merged, etag: etag, revision: revision + 1, syncedAt: clock())
        return SyncResult(kind: merge.fromRemote.isEmpty ? .pushed : .merged, base: new, items: merge.merged, fromRemote: merge.fromRemote, sent: merge.fromLocal)
    }

    private func makeDocument(merged: [String: JSONValue], previous: SyncDocument?, revision: Int) -> SyncDocument {
        let now = clock()
        var entries: [String: SyncDocument.Entry] = [:]
        for (key, value) in merged {
            if let old = previous?.items[key], old.value == value { entries[key] = old }
            else { entries[key] = .init(value: value, modifiedAt: now, writerID: hostID) }
        }
        return SyncDocument(format: SyncDocument.format, schemaVersion: SyncDocument.currentSchema, revision: revision, updatedAt: now, writerID: hostID, writerName: hostName, items: entries)
    }

    /// Write the document only over the copy that was read. A server that cannot refuse a stale write is checked just before.
    private func write(_ doc: SyncDocument, replacing etag: String?) async throws -> String? {
        let data = try SyncDocument.encoder().encode(doc)
        if !conditionalWrites {
            let current = try await client.etag(Self.fileName)
            if !WebDAVClient.sameETag(current, etag) { throw WebDAVError.staleWrite(read: etag, now: current) }
        }
        let returned = try await client.put(Self.fileName, data, ifMatch: etag, conditional: conditionalWrites)
        if let returned { return returned }
        return try await client.etag(Self.fileName)
    }
}
