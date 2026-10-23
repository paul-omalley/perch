import Foundation

/// The unlock, as a plain state machine so it can be tested without a keyboard: Perch asks which keys to hold, tells the
/// keyboard to start, then polls it until the keyboard says it is unlocked, gives up, or the time runs out.
///
///     idle -> started(keys) -> polling(keys, counter) -> unlocked
///                                  \-> failed(reason)
public struct VialUnlock: Equatable, Sendable {
    public enum Phase: Equatable, Sendable, CustomStringConvertible {
        case idle
        /// The keys to hold are known and the start command is being sent.
        case started(keys: [Vial.UnlockKey])
        /// The keyboard is waiting for the keys to be held; `counter` is its hold counter, once it has reported one.
        case polling(keys: [Vial.UnlockKey], counter: Int?)
        case unlocked
        case failed(String)

        public var description: String {
            switch self {
            case .idle: return "idle"
            case .started: return "started"
            case .polling: return "polling"
            case .unlocked: return "unlocked"
            case .failed(let why): return "failed (\(why))"
            }
        }
    }

    /// The firmware's counter starts here and counts down while the keys are held (Vial's own firmware; unconfirmed for RMK).
    public static let counterStart = 50

    public private(set) var phase: Phase = .idle
    /// The keys the keyboard last said unlock it, so they can be shown before the person starts.
    public private(set) var knownKeys: [Vial.UnlockKey] = []
    public var timeout: TimeInterval

    public init(timeout: TimeInterval = Vial.unlockTimeout) { self.timeout = timeout }

    public var isUnlocked: Bool { phase == .unlocked }
    public var isBusy: Bool {
        switch phase { case .started, .polling: return true; default: return false }
    }

    /// The keys to hold now, while an unlock is under way.
    public var keysToHold: [Vial.UnlockKey] {
        switch phase {
        case .started(let keys), .polling(let keys, _): return keys
        default: return []
        }
    }

    /// How far the hold has got, 0 to 1, when the keyboard has reported its counter.
    public var progress: Double? {
        guard case .polling(_, let counter?) = phase else { return nil }
        let held = Self.counterStart - min(max(counter, 0), Self.counterStart)
        return Double(held) / Double(Self.counterStart)
    }

    // MARK: Events

    /// The answer to a status question (on connect, and every few seconds while the page is open).
    public mutating func statusRead(_ status: Vial.UnlockStatus) {
        if !status.keys.isEmpty { knownKeys = status.keys }
        if status.unlocked { phase = .unlocked; return }
        switch phase {
        case .unlocked: phase = .idle                           // it was locked again (from here or by the keyboard)
        case .idle, .failed: break
        case .started, .polling: break                          // the poll decides how an unlock in progress ends
        }
    }

    /// The person asked to unlock. Nothing is sent yet; the keys must be known from the status read.
    @discardableResult
    public mutating func begin() -> Bool {
        guard !isUnlocked, !isBusy else { return false }
        guard !knownKeys.isEmpty else { phase = .failed("The keyboard did not say which keys unlock it."); return false }
        phase = .started(keys: knownKeys)
        return true
    }

    /// The keyboard took the start command.
    public mutating func startAccepted() {
        if case .started(let keys) = phase { phase = .polling(keys: keys, counter: nil) }
    }

    /// The start command did not get through.
    public mutating func startFailed() {
        if case .started = phase { phase = .failed("The keyboard did not answer the unlock request.") }
    }

    /// One poll answer, `elapsed` seconds after the unlock began.
    public mutating func poll(_ poll: Vial.UnlockPoll, elapsed: TimeInterval) {
        guard case .polling(let keys, _) = phase else { return }
        if poll.unlocked { phase = .unlocked; return }
        if !poll.inProgress { phase = .failed("The keyboard stopped waiting for the unlock. Try again."); return }
        if elapsed >= timeout { phase = .failed("The unlock timed out. Press Unlock again and hold the keys until it finishes."); return }
        phase = .polling(keys: keys, counter: poll.counter)
    }

    /// A poll got no answer.
    public mutating func pollLost(elapsed: TimeInterval) {
        guard case .polling = phase else { return }
        if elapsed >= timeout { phase = .failed("The unlock timed out. Press Unlock again and hold the keys until it finishes.") }
    }

    public mutating func cancel() { if isBusy { phase = .idle } }

    /// The keyboard was told to lock (or was found locked).
    public mutating func locked() { phase = .idle }

    /// A failed unlock is cleared when the person tries again or looks away.
    public mutating func clearFailure() { if case .failed = phase { phase = .idle } }
}
