import Foundation

// Momentum: the small decisions the Mac cursor-coast driver makes around the launch policy. Each is pure (time arrives as an
// argument), so the driver keeps only threads, clocks and events, and every rule here has its own test.
//
// The contact-freshness rule and the silent-reader watchdog are Coast's ideas (MIT licence, Copyright (c) 2026 Seth Eastwood;
// licence copy in docs/third-party/coast-LICENSE.txt): its `mtStale`, `mtSilentRebuild` and timestamp-unit detection.

/// Finger contact on the trackpad, as the per-frame finger counts report it.
public struct CoastContact: Equatable, Sendable {
    /// What one frame changed.
    public enum Change: Equatable, Sendable {
        case none
        /// The first finger landed: brake any glide and start a fresh stroke.
        case touchDown
        /// The last finger lifted: time to consider a launch.
        case lift
    }

    /// Contact frames older than this (seconds) mean the pad reader has gone quiet, so a lift cannot be trusted. Coast's `mtStale`.
    public static let staleAfter = 0.25

    /// Fingers on the pad in the newest frame.
    public private(set) var fingers = 0
    /// When the newest frame arrived, on the caller's monotonic clock. Nil before any frame.
    public private(set) var lastFrame: Double?

    public init() {}

    public var fingersDown: Bool { fingers > 0 }

    /// Records a frame. A negative count reads as none.
    public mutating func frame(fingers count: Int, at time: Double) -> Change {
        let was = fingers > 0
        fingers = max(count, 0)
        if time.isFinite { lastFrame = time }
        let down = fingers > 0
        if down && !was { return .touchDown }
        if was && !down { return .lift }
        return .none
    }

    /// The pad has reported a frame recently. A frame stamped after `now` (clocks that disagree) does not count as fresh.
    public func isLive(now: Double) -> Bool {
        guard let lastFrame, now.isFinite else { return false }
        let age = now - lastFrame
        return age >= 0 && age < Self.staleAfter
    }

    /// Forgets everything: the reader stopped, or the Mac slept.
    public mutating func reset() { fingers = 0; lastFrame = nil }
}

/// Which mouse buttons count as held when a launch is considered.
public enum CoastButtons {
    /// Reconciles the buttons the tap saw go down (one bit per button number) with the system's own button state.
    ///
    /// The system's state is the authority on whether anything is held: it counts posted presses too (a button Perch holds down,
    /// a three-finger or drag-lock drag), and it cannot miss a release. So when it says nothing is down, the tracked bits are
    /// dropped: a release the tap missed (while the tap was briefly disabled, say) must not refuse every launch from then on.
    /// When it says something is down, a button is held whatever the tap saw, and the tracked bits are kept.
    public static func reconcile(tracked: UInt32, systemSaysAnyDown: Bool) -> (tracked: UInt32, held: Bool) {
        systemSaysAnyDown ? (tracked, true) : (0, false)
    }
}

/// The per-app off list.
public enum MomentumAppList {
    /// Whether `bundleID` is on `list`. Bundle ids are matched whole, ignoring case and surrounding spaces. No app (nil or empty)
    /// is never on the list.
    public static func contains(_ bundleID: String?, in list: [String]) -> Bool {
        guard let id = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return false }
        return list.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(id) == .orderedSame }
    }
}

/// When the trackpad reader has died quietly (typically after a long sleep) and should be rebuilt.
public enum CoastWatchdog {
    /// No contact frame for this long counts as silent.
    public static let silentAfter = 1.0
    /// The pointer counts as in use if it moved this recently.
    public static let pointerInUse = 2.0
    /// A mouse or ball reporting this recently explains the pointer motion, so silence is expected.
    public static let mouseExplains = 2.0
    /// The least time between rebuilds triggered by silence alone. Coast's `mtSilentRebuild`.
    public static let minimumGap = 30.0

    /// The dead-reader signature: real pointer motion arriving, no contact frames, and no mouse or ball to account for the motion.
    /// (Coast rebuilds on silence alone, throttled, because it cannot tell a mouse from a dead pad; Perch knows when a mouse moved,
    /// so a mouse user's pad is not restarted every half minute.) All times are seconds on one monotonic clock; nil is never.
    public static func shouldRebuild(now: Double, lastFrame: Double?, lastPointerMove: Double?, lastMouseActivity: Double?,
                                     lastRebuild: Double?) -> Bool {
        guard now.isFinite, let lastPointerMove, now - lastPointerMove < pointerInUse else { return false }
        if let lastFrame, now - lastFrame <= silentAfter { return false }
        if let lastMouseActivity, now - lastMouseActivity < mouseExplains { return false }
        if let lastRebuild, now - lastRebuild < minimumGap { return false }
        return true
    }
}

/// The unit of `CGEvent.timestamp`, which is not guaranteed (mach ticks on some Macs, nanoseconds on others).
public enum CoastEventClock {
    /// Seconds per timestamp unit, worked out from one real event's timestamp and the mach clock read at the same moment: a ratio
    /// far above 1 means the timestamp is in nanoseconds, otherwise it is in mach ticks. Nil when there is nothing to go on.
    public static func secondsPerUnit(timestamp: UInt64, machNow: UInt64, machToSeconds: Double) -> Double? {
        guard timestamp > 0, machNow > 0, machToSeconds.isFinite, machToSeconds > 0 else { return nil }
        return Double(timestamp) / Double(machNow) > 5 ? 1e-9 : machToSeconds
    }
}
