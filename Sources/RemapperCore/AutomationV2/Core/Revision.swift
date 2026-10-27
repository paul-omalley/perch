import Foundation

/// One counter for the whole shared config (docs/cli-api-v2.md section 8.5). The value is opaque: `<epoch>-<n>`, where the epoch is
/// random per app run so a revision from before a restart never matches.
public final class RevisionCounter: @unchecked Sendable {
    public let epoch: String
    private var n: Int
    private let lock = NSLock()

    public init(epoch: String = RevisionCounter.randomEpoch(), start: Int = 1) { self.epoch = epoch; self.n = start }

    public static func randomEpoch() -> String { String(format: "%08x", UInt32.random(in: 0...UInt32.max)) }

    public var current: String { lock.lock(); defer { lock.unlock() }; return "\(epoch)-\(n)" }

    /// Called on every config change, whatever its source. Returns the new value.
    @discardableResult
    public func bump() -> String { lock.lock(); defer { lock.unlock() }; n += 1; return "\(epoch)-\(n)" }

    /// Nil when the request may go ahead; a `conflict` failure when `If-Match` names another revision. `*` matches anything.
    public func check(ifMatch header: String?) -> Failure? {
        guard let header else { return nil }
        let wanted = RevisionCounter.parse(header)
        if wanted.contains("*") { return nil }
        let now = current
        if wanted.contains(now) { return nil }
        return Failure(.conflict, "The settings changed since you read them.", details: ["expected": .string(wanted.first ?? header), "current": .string(now)],
                       hint: "Read them again, then re-apply your change (or use --retry-on-conflict).", status: 412)
    }

    /// The values in an `If-Match` header: quotes and weak markers removed.
    public static func parse(_ header: String) -> [String] {
        header.split(separator: ",").map { part in
            var t = part.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("W/") { t.removeFirst(2) }
            return t.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
    }
}
