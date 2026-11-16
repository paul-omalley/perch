import Foundation

// Momentum: how fast the pointer was moving at the instant the finger left the trackpad (or the ball stopped).
//
// The estimator is pure arithmetic over a short history of motion samples. It owns no clock: time arrives on the samples and in
// `release(now:)`, so it behaves the same on every platform and is trivial to test.
//
// The method is a port of `Engine.recentVelocity` from Coast (MIT licence, Copyright (c) 2026 Seth Eastwood; licence copy in
// docs/third-party/coast-LICENSE.txt). The ideas are Coast's: a window anchored to the newest sample so the speed at release dominates, a majority vote for
// "the motion happened under finger contact", a captured-mouse check that falls back to the delta fields, and a dt that cannot be
// shrunk by batched events. The code is written for Perch: Coast's thresholds are kept, but the public units are pixels per
// second rather than pixels per animation frame (Coast ticks at 120 Hz, so one Coast px-per-frame is 120 px per second).

/// One pointer-motion event, as the driver saw it.
public struct MotionSample: Equatable, Sendable {
    /// On-screen position after the event.
    public var x, y: Double
    /// The event's own delta fields (what the device reported, before the position was clamped or pinned).
    public var dx, dy: Double
    /// When the event happened, in seconds, by the event's own clock.
    public var time: Double
    /// Whether fingers were on the trackpad when the event arrived. Always true for a ball, which has no contact signal.
    public var fingersDown: Bool
    /// When the driver processed the event, in seconds on the same monotonic clock the caller passes to `release(now:)`.
    /// Defaults to `time` for a source that has only one clock.
    public var processedTime: Double

    public init(x: Double, y: Double, dx: Double, dy: Double, time: Double, fingersDown: Bool, processedTime: Double? = nil) {
        self.x = x; self.y = y; self.dx = dx; self.dy = dy
        self.time = time; self.fingersDown = fingersDown
        self.processedTime = processedTime ?? time
    }
}

/// The speed estimated at release, in pixels per second.
public struct ReleaseVelocity: Equatable, Sendable {
    public var vx, vy: Double
    /// An app has grabbed the mouse (a game or remote-desktop client): the on-screen position stays pinned while the deltas keep
    /// reporting motion, so `vx` and `vy` came from the deltas.
    public var captured: Bool
    /// Most of the window's motion happened with fingers on the trackpad.
    public var touched: Bool
    /// Seconds between the newest sample and `now`. A large age means the pointer paused before the release.
    public var age: Double

    public init(vx: Double, vy: Double, captured: Bool, touched: Bool, age: Double) {
        self.vx = vx; self.vy = vy; self.captured = captured; self.touched = touched; self.age = age
    }
}

public struct ReleaseVelocityEstimator: Sendable {
    /// Coast's `captureMinDelta`: delta motion under 1 px per 120 Hz frame never reads as a captured mouse.
    static let captureMinDeltaSpeed = 120.0
    /// Coast's `capturePosRatio`: captured means on-screen speed under this fraction of the delta speed.
    static let capturePositionRatio = 0.25
    /// Coast's smallest dt, so two samples with identical stamps cannot divide by zero.
    static let minimumDT = 1e-4
    /// A wall-clock jump beyond the monotonic clock by more than this is a sleep and wake.
    static let sleepGap = 0.5

    private let window: Double
    private let historyLength: Int
    private var samples: [MotionSample] = []

    /// - Parameters:
    ///   - window: seconds of recent motion to average over, ending at the newest sample.
    ///   - historyLength: how many samples to remember (at least 2).
    public init(window: Double = 0.08, historyLength: Int = 24) {
        self.window = window.isFinite && window > 0 ? window : 0.08
        self.historyLength = max(2, historyLength)
    }

    /// Records a motion event, dropping the oldest once the history is full.
    public mutating func add(_ s: MotionSample) {
        samples.append(s)
        if samples.count > historyLength { samples.removeFirst(samples.count - historyLength) }
    }

    /// Forgets everything: a finger has just touched down (a new stroke), or the machine slept.
    public mutating func reset() { samples.removeAll() }

    /// Clears the history after a sleep and wake. Wall-clock time advances through sleep while the monotonic clock freezes, so the
    /// two deltas between consecutive events diverge by about the length of the sleep. Without this the stale flick would still look
    /// fresh and could relaunch a glide from a pre-sleep position.
    public mutating func noteGap(wallDelta: Double, monotonicDelta: Double) {
        if wallDelta - monotonicDelta > Self.sleepGap { reset() }
    }

    /// The release velocity at `now`, or nil with fewer than two samples.
    public func release(now: Double) -> ReleaseVelocity? {
        guard samples.count >= 2, let newest = samples.last else { return nil }
        // Anchor the window to the newest sample so the speed at release dominates; keep at least the newest pair.
        var recent = samples.filter { $0.time >= newest.time - window }
        if recent.count < 2 { recent = Array(samples.suffix(2)) }
        let first = recent[0], last = recent[recent.count - 1]
        let touched = recent.filter(\.fingersDown).count * 2 >= recent.count
        // The larger of event-clock and processing-clock elapsed time: a burst of batched events must not inflate the speed.
        let dt = max(last.time - first.time, last.processedTime - first.processedTime, Self.minimumDT)
        var vx = (last.x - first.x) / dt
        var vy = (last.y - first.y) / dt
        // The same window's motion by the delta fields. The first sample's delta describes motion from before the window,
        // so it is skipped, mirroring how the positions are differenced.
        let rest = recent.dropFirst()
        let dvx = rest.reduce(0) { $0 + $1.dx } / dt
        let dvy = rest.reduce(0) { $0 + $1.dy } / dt
        let positionSpeed = hypot(vx, vy), deltaSpeed = hypot(dvx, dvy)
        // Normally the two agree, so a pinned position under real delta motion is the signature of a grabbed mouse.
        let captured = deltaSpeed > Self.captureMinDeltaSpeed && positionSpeed < Self.capturePositionRatio * deltaSpeed
        if captured { vx = dvx; vy = dvy }
        return ReleaseVelocity(vx: vx, vy: vy, captured: captured, touched: touched, age: now - newest.processedTime)
    }
}
