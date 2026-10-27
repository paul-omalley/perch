import Foundation

/// An injectable clock (tests fix it) and the one ISO 8601 writer the API uses (a time with its offset).
public struct AutomationClock: @unchecked Sendable {
    public var now: () -> Date
    public var timeZone: TimeZone
    public init(now: @escaping () -> Date = { Date() }, timeZone: TimeZone = .current) { self.now = now; self.timeZone = timeZone }

    public func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = timeZone
        return f.string(from: date)
    }
    public func isoNow() -> String { iso(now()) }
}

/// The `meta` member of an envelope (section 3.1).
public struct EnvelopeMeta: Equatable, Sendable {
    public var platform: String
    public var requestId: String
    public var revision: String?
    public var matched: String?
    public var warnings: [String] = []
    public var idempotentReplay = false
    public var timedOut = false
    public init(platform: String, requestId: String, revision: String? = nil, matched: String? = nil, warnings: [String] = [], idempotentReplay: Bool = false, timedOut: Bool = false) {
        self.platform = platform; self.requestId = requestId; self.revision = revision; self.matched = matched
        self.warnings = warnings; self.idempotentReplay = idempotentReplay; self.timedOut = timedOut
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["apiVersion": .string(AutomationAPI.version), "platform": .string(platform), "requestId": .string(requestId)]
        if let revision { o["revision"] = .string(revision) }
        if let matched { o["matched"] = .string(matched) }
        if !warnings.isEmpty { o["warnings"] = .array(warnings.map { .string($0) }) }
        if idempotentReplay { o["idempotentReplay"] = .bool(true) }
        if timedOut { o["timedOut"] = .bool(true) }
        return .object(o)
    }
}

public enum Envelope {
    public static func success(_ data: JSONValue, meta: EnvelopeMeta) -> JSONValue {
        // `data` is always an object (section 3.1); anything else is wrapped so a client never has to guess.
        let object: JSONValue = data.asObject != nil ? data : ["value": data]
        return ["ok": true, "data": object, "meta": meta.json]
    }
    public static func failure(_ failure: Failure, meta: EnvelopeMeta) -> JSONValue {
        ["ok": false, "error": failure.json, "meta": meta.json]
    }
}
