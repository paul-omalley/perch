import Foundation

/// `Idempotency-Key` on job-starting POSTs (docs/cli-api-v2.md section 6.3): the same key, route and body within 10 minutes is the same job.
public final class IdempotencyStore: @unchecked Sendable {
    public enum Outcome: Equatable, Sendable { case fresh, replay(jobId: String), conflict }
    private struct Entry { var route: String; var bodyHash: UInt64; var jobId: String?; var at: Date }
    private var entries: [String: Entry] = [:]
    private let lock = NSLock()
    private let clock: AutomationClock
    private let ttl: TimeInterval

    public init(clock: AutomationClock = AutomationClock(), ttl: TimeInterval = 600) { self.clock = clock; self.ttl = ttl }

    public static func validKey(_ key: String) -> Bool {
        !key.isEmpty && key.count <= 64 && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    public static func hash(_ data: Data) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in data { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return h
    }

    public func check(key: String, route: String, body: Data) -> Outcome {
        lock.lock(); defer { lock.unlock() }
        let now = clock.now()
        entries = entries.filter { now.timeIntervalSince($0.value.at) < ttl }
        guard let e = entries[key] else { return .fresh }
        if e.route != route || e.bodyHash != IdempotencyStore.hash(body) { return .conflict }
        if let id = e.jobId { return .replay(jobId: id) }
        return .fresh
    }

    public func remember(key: String, route: String, body: Data, jobId: String) {
        lock.lock(); defer { lock.unlock() }
        entries[key] = Entry(route: route, bodyHash: IdempotencyStore.hash(body), jobId: jobId, at: clock.now())
    }
}
