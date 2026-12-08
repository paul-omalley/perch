import Foundation

/// Keeps a background re-import of a script's source file from being applied to the wrong script. Opening a script takes a ticket; when the
/// re-import finishes, its result is applied only if its ticket is still the latest and the script open now is the one it was for.
public struct ReloadTracker {
    public struct Ticket: Equatable, Sendable {
        let generation: Int
        public let scriptID: String
    }

    private var generation = 0

    public init() {}

    /// A ticket for a re-import of `scriptID`. Every earlier ticket is stale from now on.
    public mutating func begin(scriptID: String) -> Ticket {
        generation += 1
        return Ticket(generation: generation, scriptID: scriptID)
    }

    /// Makes every ticket stale (the window was closed, or Perch is quitting).
    public mutating func invalidate() { generation += 1 }

    /// True while nothing has begun or invalidated since `ticket` (an open, whose script is not known until it is read, uses this).
    public func isLatest(_ ticket: Ticket) -> Bool { ticket.generation == generation }

    public func accepts(_ ticket: Ticket, openScriptID: String?) -> Bool {
        ticket.generation == generation && ticket.scriptID == openScriptID
    }
}
