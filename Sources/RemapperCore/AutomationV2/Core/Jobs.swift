import Foundation

public enum JobState: String, Sendable { case accepted, running, succeeded, failed, cancelled
    public var isFinished: Bool { self == .succeeded || self == .failed || self == .cancelled }
}

/// What a job is about (a workspace, a macro, a device...).
public struct JobTarget: Equatable, Sendable {
    public var kind: String, id: String, name: String?
    public init(kind: String, id: String, name: String? = nil) { self.kind = kind; self.id = id; self.name = name }
    var json: JSONValue { var o: [String: JSONValue] = ["kind": .string(kind), "id": .string(id)]; if let name { o["name"] = .string(name) }; return .object(o) }
}

/// A job as the API shows it (schema `job.schema.json`).
public struct Job: Equatable, Sendable {
    public var jobId: String
    public var kind: String
    public var state: JobState
    public var target: JobTarget?
    public var cancelRequested = false
    public var createdAt: Date
    public var startedAt: Date?
    public var finishedAt: Date?
    public var progress: (step: Int, of: Int, label: String?)?
    public var items: [JSONValue] = []
    public var result: JSONValue?
    public var error: Failure?
    public var updateSeq = 1

    public static func == (a: Job, b: Job) -> Bool { a.jobId == b.jobId && a.updateSeq == b.updateSeq && a.state == b.state }

    public func json(_ clock: AutomationClock) -> JSONValue {
        var o: [String: JSONValue] = ["jobId": .string(jobId), "kind": .string(kind), "state": .string(state.rawValue), "createdAt": .string(clock.iso(createdAt)), "updateSeq": .num(updateSeq)]
        if let target { o["target"] = target.json }
        if cancelRequested { o["cancelRequested"] = .bool(true) }
        if let startedAt { o["startedAt"] = .string(clock.iso(startedAt)) }
        if let finishedAt { o["finishedAt"] = .string(clock.iso(finishedAt)) }
        if let progress {
            var p: [String: JSONValue] = ["step": .num(progress.step), "of": .num(progress.of)]
            if let label = progress.label { p["label"] = .string(label) }
            o["progress"] = .object(p)
        }
        var r = result
        if state.isFinished, !items.isEmpty {
            var obj = result?.asObject ?? [:]
            if obj["items"] == nil { obj["items"] = .array(items) }
            if obj["status"] == nil { obj["status"] = .string(state == .succeeded ? "ok" : "failed") }
            r = .object(obj)
        }
        if let r { o["result"] = r }
        if let error { o["error"] = error.json }
        return .object(o)
    }
}

/// What a runner holds while it works: report progress and items, check for cancellation, and finish exactly once.
public final class JobHandle: @unchecked Sendable {
    public let id: String
    private unowned let registry: JobRegistry
    fileprivate init(id: String, registry: JobRegistry) { self.id = id; self.registry = registry }

    /// The first step began: accepted becomes running.
    public func start() { registry.mutate(id) { j, now in if j.state == .accepted { j.state = .running; j.startedAt = now } } }
    public func progress(step: Int, of: Int, label: String? = nil) {
        registry.mutate(id) { j, now in
            if j.state == .accepted { j.state = .running; j.startedAt = now }
            if !j.state.isFinished { j.progress = (step, of, label) }
        }
    }
    /// Record the outcome of one item (schema `itemResult`). Shows in `result.items` when the job finishes.
    public func item(_ result: JSONValue) { registry.mutate(id) { j, _ in if !j.state.isFinished { j.items.append(result) } } }
    /// Runners check this between steps.
    public var cancelRequested: Bool { registry.job(id)?.cancelRequested ?? false }
    /// The job ran to the end. `result` is an object with `status` (ok, partial or failed).
    public func finish(_ result: JSONValue = ["status": "ok"]) {
        registry.mutate(id) { j, now in
            if j.state.isFinished { return }
            if j.state == .accepted { j.startedAt = now }
            j.state = .succeeded; j.finishedAt = now; j.result = result
        }
    }
    public func fail(_ failure: Failure, result: JSONValue? = nil) {
        registry.mutate(id) { j, now in
            if j.state.isFinished { return }
            if j.state == .accepted { j.startedAt = now }
            j.state = .failed; j.finishedAt = now; j.error = failure; if let result { j.result = result }
        }
    }
    /// The runner saw `cancelRequested` and stopped.
    public func cancelled(result: JSONValue? = nil) {
        registry.mutate(id) { j, now in
            if j.state.isFinished { return }
            j.state = .cancelled; j.finishedAt = now; j.cancelRequested = true; if let result { j.result = result }
        }
    }
    /// Called (on the cancelling thread) when someone asks to cancel, so a runner can wake up.
    public func onCancel(_ hook: @escaping () -> Void) { registry.setCancelHook(id, hook) }
}

/// The in-memory job registry (docs/cli-api-v2.md section 6.3). Keeps every active job and the 100 most recent finished ones, drops finished
/// jobs older than an hour. The clock and the id source are injected so tests are deterministic.
public final class JobRegistry: @unchecked Sendable {
    public let clock: AutomationClock
    private let makeId: () -> String
    private let condition = NSCondition()
    private var jobs: [String: Job] = [:]
    private var order: [String] = []
    private var hooks: [String: () -> Void] = [:]
    private let events: EventBus?
    private let retained: Int
    private let maxAge: TimeInterval

    public static func randomId() -> String {
        var g = SystemRandomNumberGenerator()
        let hex = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &g)) }.joined()
        return "j_" + hex
    }

    public init(clock: AutomationClock = AutomationClock(), events: EventBus? = nil, retained: Int = AutomationAPI.jobsRetained, maxAge: TimeInterval = 3600, idSource: @escaping () -> String = JobRegistry.randomId) {
        self.clock = clock; self.events = events; self.retained = retained; self.maxAge = maxAge; self.makeId = idSource
    }

    /// Start a job. With `singleton`, a second job of the same kind while one is active is `busy` (with the id of the one in the way).
    public func begin(kind: String, target: JobTarget? = nil, singleton: Bool = false) -> Result<JobHandle, Failure> {
        condition.lock()
        prune()
        if singleton, let active = jobs.values.filter({ $0.kind == kind && !$0.state.isFinished }).sorted(by: { $0.createdAt < $1.createdAt }).first {
            condition.unlock()
            return .failure(.busy("A \(kind) job is already running.", jobId: active.jobId))
        }
        let id = makeId()
        let job = Job(jobId: id, kind: kind, state: .accepted, target: target, createdAt: clock.now())
        jobs[id] = job; order.append(id)
        condition.unlock()
        publish(job)
        return .success(JobHandle(id: id, registry: self))
    }

    public func job(_ id: String) -> Job? { condition.lock(); defer { condition.unlock() }; return jobs[id] }

    public func list(state: JobState? = nil, kind: String? = nil) -> [Job] {
        condition.lock(); defer { condition.unlock() }
        prune()
        return order.compactMap { jobs[$0] }.filter { (state == nil || $0.state == state) && (kind == nil || $0.kind == kind) }.reversed()
    }

    public var activeCount: Int { condition.lock(); defer { condition.unlock() }; return jobs.values.filter { !$0.state.isFinished }.count }

    /// Ask a job to stop. Cooperative: the runner sees `cancelRequested`. A job nobody has started yet is cancelled straight away.
    @discardableResult
    public func cancel(_ id: String) -> Job? {
        var hook: (() -> Void)?
        var changed: Job?
        condition.lock()
        guard var j = jobs[id] else { condition.unlock(); return nil }
        if !j.state.isFinished && !j.cancelRequested {
            j.cancelRequested = true; j.updateSeq += 1
            if j.state == .accepted && hooks[id] == nil { j.state = .cancelled; j.finishedAt = clock.now() }
            jobs[id] = j; changed = j; hook = hooks[id]
            condition.broadcast()
        }
        let result = jobs[id]
        condition.unlock()
        if let changed { publish(changed) }
        hook?()
        return result
    }

    /// Block until the job is finished, or (with `since`) its `updateSeq` is above it, or `timeout` seconds pass. Returns the job as it is then.
    public func wait(_ id: String, timeout: TimeInterval, since: Int? = nil) -> (job: Job, timedOut: Bool)? {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock(); defer { condition.unlock() }
        while true {
            guard let j = jobs[id] else { return nil }
            if j.state.isFinished || (since != nil && j.updateSeq > since!) { return (j, false) }
            if timeout <= 0 || !condition.wait(until: deadline) { return (jobs[id] ?? j, true) }
        }
    }

    fileprivate func mutate(_ id: String, _ change: (inout Job, Date) -> Void) {
        condition.lock()
        guard var j = jobs[id] else { condition.unlock(); return }
        let before = j
        change(&j, clock.now())
        var snapshot: Job?
        if j.state != before.state || j.progress?.step != before.progress?.step || j.progress?.label != before.progress?.label || j.items.count != before.items.count
            || j.result != before.result || j.cancelRequested != before.cancelRequested || j.error != before.error {
            j.updateSeq = before.updateSeq + 1
            jobs[id] = j; snapshot = j
            if j.state.isFinished { hooks[id] = nil }
            condition.broadcast()
        }
        condition.unlock()
        if let snapshot { publish(snapshot) }
    }

    fileprivate func setCancelHook(_ id: String, _ hook: @escaping () -> Void) { condition.lock(); hooks[id] = hook; condition.unlock() }

    private func publish(_ job: Job) { events?.publish("job.updated", ["job": job.json(clock)]) }

    /// Called with the lock held.
    private func prune() {
        let now = clock.now()
        let expired = order.filter { id in jobs[id].map { $0.state.isFinished && now.timeIntervalSince($0.finishedAt ?? $0.createdAt) > maxAge } ?? true }
        for id in expired { jobs[id] = nil; hooks[id] = nil }
        order.removeAll { jobs[$0] == nil }
        let finished = order.filter { jobs[$0]?.state.isFinished == true }
        if finished.count > retained { for id in finished.prefix(finished.count - retained) { jobs[id] = nil; hooks[id] = nil }; order.removeAll { jobs[$0] == nil } }
    }
}
