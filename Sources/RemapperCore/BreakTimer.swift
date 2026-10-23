import Foundation

// The break timer's state machine: a countdown that can be adjusted while it runs, that says when it reaches zero, and that then counts up the
// time since. Times are a steady clock's seconds (the system uptime), passed in, so it is tested with no waiting.

public struct BreakTimer: Equatable, Sendable {
    public static let minutesRange = 1...180

    public enum Phase: Equatable, Sendable { case idle, running, expired }

    /// What a tick found.
    public enum Event: Equatable, Sendable { case none, expired }

    public private(set) var phase: Phase = .idle
    private var endsAt: TimeInterval = 0

    public init() {}

    public var isActive: Bool { phase != .idle }

    /// Start counting down `minutes` (kept between 1 and 180).
    public mutating func start(minutes: Int, at now: TimeInterval) {
        let m = min(max(minutes, Self.minutesRange.lowerBound), Self.minutesRange.upperBound)
        endsAt = now + Double(m) * 60
        phase = .running
    }

    /// Start again while it runs ends it (what the hot key does). True when it is running afterwards.
    @discardableResult
    public mutating func startOrStop(minutes: Int, at now: TimeInterval) -> Bool {
        if isActive { stop(); return false }
        start(minutes: minutes, at: now)
        return true
    }

    public mutating func stop() { phase = .idle }

    /// Up and Down arrows or plus and minus: a minute more or less. It never goes below one second, so taking time off cannot end the break,
    /// and never above three hours. Nothing happens once the break is over.
    public mutating func adjust(minutes: Int, at now: TimeInterval) {
        guard phase == .running else { return }
        let top = Double(Self.minutesRange.upperBound) * 60
        let left = min(max(endsAt + Double(minutes) * 60 - now, 1), top)
        endsAt = now + left
    }

    /// Call a few times a second. Reports the moment the countdown reaches zero, once.
    public mutating func tick(at now: TimeInterval) -> Event {
        guard phase == .running, now >= endsAt else { return .none }
        phase = .expired
        return .expired
    }

    /// Whole seconds left, counted up to the next second so the first moment still reads the full time. Zero unless it is running.
    public func remainingSeconds(at now: TimeInterval) -> Int {
        guard phase == .running else { return 0 }
        return max(Int((endsAt - now).rounded(.up)), 0)
    }

    /// Whole seconds since it reached zero (zero unless it is over).
    public func elapsedSeconds(at now: TimeInterval) -> Int {
        guard phase == .expired else { return 0 }
        return max(Int((now - endsAt).rounded(.down)), 0)
    }

    /// 9:58, or 1:05:00 from an hour up.
    public static func format(seconds: Int) -> String {
        let s = max(seconds, 0)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// The words to show now.
    public struct Display: Equatable, Sendable {
        public var headline: String
        public var detail: String?
    }

    public func display(at now: TimeInterval, showElapsed: Bool) -> Display {
        switch phase {
        case .idle: return Display(headline: "", detail: nil)
        case .running: return Display(headline: Self.format(seconds: remainingSeconds(at: now)), detail: nil)
        case .expired: return Display(headline: "Break over", detail: showElapsed ? "+" + Self.format(seconds: elapsedSeconds(at: now)) : nil)
        }
    }
}
