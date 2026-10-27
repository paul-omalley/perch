import Foundation

/// One event of `GET /v2/events` (schema `event.schema.json`).
public struct AutomationEvent: Equatable, Sendable {
    public var id: Int
    public var type: String
    public var time: String
    public var data: JSONValue
    public init(id: Int, type: String, time: String, data: JSONValue) { self.id = id; self.type = type; self.time = time; self.data = data }

    public var json: JSONValue { ["id": .num(id), "type": .string(type), "time": .string(time), "data": data] }

    /// The Server-Sent Events framing: `id:`, `event:`, one `data:` line, a blank line.
    public var frame: String { "id: \(id)\nevent: \(type)\ndata: \(json.jsonText)\n\n" }
}

/// What a client asked for with `GET /v2/events` (section 7).
public struct EventStreamRequest: Equatable, Sendable {
    public var since: Int?
    public var types: [String]
    public var heartbeat: Int
    public init(since: Int? = nil, types: [String] = [], heartbeat: Int = AutomationAPI.defaultHeartbeat) { self.since = since; self.types = types; self.heartbeat = heartbeat }

    /// `device.*` globs by a trailing `*`; an empty filter lets everything through. `stream.*` always passes.
    public func accepts(_ type: String) -> Bool {
        if types.isEmpty || type.hasPrefix("stream.") { return true }
        return types.contains { pattern in
            if pattern == "*" { return true }
            if pattern.hasSuffix("*") { return type.hasPrefix(String(pattern.dropLast())) }
            return pattern == type
        }
    }
}

/// What a stream hands the transport next.
public enum StreamItem: Equatable, Sendable {
    case event(AutomationEvent)
    /// Nothing happened for a heartbeat interval: write `: hb`.
    case heartbeat
    /// The stream is over (the bus closed it, or the client was too slow).
    case end
}

/// The shared event bus: a ring of the last 500 events, replay, and a queue per connected client (docs/cli-api-v2.md section 7).
public final class EventBus: @unchecked Sendable {
    public let epoch: String
    private let clock: AutomationClock
    private let ringSize: Int
    private let maxClients: Int
    private let queueLimit: Int
    private let lock = NSLock()
    private var ring: [AutomationEvent] = []
    private var last = 1                    // id 1 is the first stream.hello, so real events start at 2
    private var floor = 1                   // the highest id that has fallen out of the ring (or 1)
    private var streams: [ObjectIdentifier: EventStream] = [:]
    private var revisionProvider: () -> String

    public init(clock: AutomationClock = AutomationClock(), epoch: String = RevisionCounter.randomEpoch(), ringSize: Int = AutomationAPI.eventsRetained,
                maxClients: Int = AutomationAPI.maxEventStreams, queueLimit: Int = AutomationAPI.eventQueue, revision: @escaping () -> String = { "" }) {
        self.clock = clock; self.epoch = epoch; self.ringSize = ringSize; self.maxClients = maxClients; self.queueLimit = queueLimit; self.revisionProvider = revision
    }

    public func setRevisionProvider(_ provider: @escaping () -> String) { lock.lock(); revisionProvider = provider; lock.unlock() }

    public var lastId: Int { lock.lock(); defer { lock.unlock() }; return last }
    public var clientCount: Int { lock.lock(); defer { lock.unlock() }; return streams.count }
    public var allEvents: [AutomationEvent] { lock.lock(); defer { lock.unlock() }; return ring }

    @discardableResult
    public func publish(_ type: String, _ data: JSONValue) -> AutomationEvent {
        lock.lock()
        last += 1
        let event = AutomationEvent(id: last, type: type, time: clock.isoNow(), data: data)
        ring.append(event)
        if ring.count > ringSize { floor = ring.removeFirst().id }
        let targets = Array(streams.values)
        lock.unlock()
        for stream in targets { stream.offer(event) }
        return event
    }

    /// Open a stream. Nil when 8 are open already. The stream begins with `stream.hello`, then any replay (or `stream.lost`), then live events.
    public func open(_ request: EventStreamRequest) -> EventStream? {
        lock.lock()
        if streams.count >= maxClients { lock.unlock(); return nil }
        let hello = AutomationEvent(id: last, type: "stream.hello", time: clock.isoNow(),
                                    data: ["apiVersion": .string(AutomationAPI.version), "epoch": .string(epoch), "lastId": .num(last), "revision": .string(revisionProvider())])
        var initial: [AutomationEvent] = [hello]
        if let since = request.since {
            if since > last {
                initial.append(lost("restarted", missed: nil, oldest: nil))
            } else if since < floor && floor > 1 {
                initial.append(lost("since-too-old", missed: floor - since, oldest: ring.first?.id))
            } else {
                initial += ring.filter { $0.id > since && request.accepts($0.type) }
            }
        }
        let stream = EventStream(request: request, initial: initial, queueLimit: queueLimit) { [weak self] s in self?.remove(s) }
        streams[ObjectIdentifier(stream)] = stream
        lock.unlock()
        return stream
    }

    private func lost(_ reason: String, missed: Int?, oldest: Int?) -> AutomationEvent {
        var d: [String: JSONValue] = ["reason": .string(reason)]
        if let missed { d["missed"] = .num(missed) }
        if let oldest { d["oldestId"] = .num(oldest) }
        return AutomationEvent(id: last, type: "stream.lost", time: clock.isoNow(), data: .object(d))
    }

    fileprivate func remove(_ stream: EventStream) { lock.lock(); streams[ObjectIdentifier(stream)] = nil; lock.unlock() }

    /// End every stream (the app is quitting).
    public func closeAll() { lock.lock(); let all = Array(streams.values); lock.unlock(); all.forEach { $0.close() } }
}

/// One client's view of the bus: a queue the transport drains with `next`.
public final class EventStream: @unchecked Sendable {
    public let request: EventStreamRequest
    private var queue: [AutomationEvent]
    private let limit: Int
    private let condition = NSCondition()
    private var closed = false
    private var overflowed = false
    private let onClose: (EventStream) -> Void

    fileprivate init(request: EventStreamRequest, initial: [AutomationEvent], queueLimit: Int, onClose: @escaping (EventStream) -> Void) {
        self.request = request; self.queue = initial; self.limit = queueLimit; self.onClose = onClose
    }

    fileprivate func offer(_ event: AutomationEvent) {
        guard request.accepts(event.type) else { return }
        condition.lock(); defer { condition.unlock() }
        if closed || overflowed { return }
        if queue.count >= limit {
            overflowed = true
            queue.append(AutomationEvent(id: event.id, type: "stream.lost", time: event.time, data: ["reason": "slow-client"]))
        } else { queue.append(event) }
        condition.signal()
    }

    /// The next thing to write, waiting up to `timeout` seconds (then a heartbeat). Never blocks when `timeout` is 0.
    public func next(timeout: TimeInterval) -> StreamItem {
        condition.lock(); defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while queue.isEmpty && !closed {
            if timeout <= 0 || !condition.wait(until: deadline) { return queue.isEmpty ? (closed ? .end : .heartbeat) : .event(queue.removeFirst()) }
        }
        if !queue.isEmpty {
            let event = queue.removeFirst()
            if overflowed && queue.isEmpty { closed = true }
            return .event(event)
        }
        return .end
    }

    /// Everything waiting now, without blocking: used by tests and by the conformance harness.
    public func drain() -> [AutomationEvent] {
        condition.lock(); defer { condition.unlock() }
        let all = queue; queue = []; return all
    }

    public func close() {
        condition.lock(); let was = closed; closed = true; condition.broadcast(); condition.unlock()
        if !was { onClose(self) }
    }
}
