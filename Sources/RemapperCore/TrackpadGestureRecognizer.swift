import Foundation

/// One contact on the pad in one frame. Positions run 0 to 1 across the pad with the origin at the bottom left, as the
/// multitouch driver reports them.
public struct TrackpadFinger: Equatable, Sendable {
    public var id: Int
    public var x: Double
    public var y: Double
    /// The driver's touch state: 0 not tracking, 1 starting, 2 hovering, 3 touching down, 4 touching, 5 lifting, 6 lingering, 7 gone.
    public var state: Int
    /// How big the contact is. A palm is far bigger than a fingertip.
    public var size: Double

    public init(id: Int, x: Double, y: Double, state: Int = 4, size: Double = 0.5) {
        self.id = id; self.x = x; self.y = y; self.state = state; self.size = size
    }

    /// On the pad, as opposed to hovering above it or just lifted.
    public var isTouching: Bool { state == 3 || state == 4 }
}

/// Everything the pad reported at one moment. `time` is in seconds on any steady clock.
public struct TrackpadFrame: Sendable {
    public var time: Double
    public var fingers: [TrackpadFinger]
    public init(time: Double, fingers: [TrackpadFinger]) { self.time = time; self.fingers = fingers }
}

public struct TrackpadGestureEvent: Equatable, Sendable {
    public var gesture: TrackpadGesture
    public var time: Double
    public init(_ gesture: TrackpadGesture, at time: Double) { self.gesture = gesture; self.time = time }
}

/// Turns frames from the pad into gestures: taps with two to five fingers, three and four finger swipes, and one finger
/// tapped in a corner. It has no clock and no randomness of its own, so the same frames always give the same events.
///
/// A touch sequence runs from the first finger down to the last finger up. Within it:
///   - a swipe fires once, when three or four fingers have travelled together far enough along one axis (fingers moving
///     apart or round each other, as in a pinch, do not count);
///   - a tap fires when the last finger lifts, if every finger landed together, none moved far, and it was quick;
///   - a corner tap is a tap of one finger that landed in a corner zone.
/// Whatever fires, nothing else fires for `debounce` seconds.
public struct TrackpadGestureRecognizer: Sendable {
    public var settings: TrackpadGestureSettings
    /// The fingers on the pad now, palms left out.
    public private(set) var fingerCount = 0
    /// The biggest contact in the latest frame, palms included. For tuning the palm limit.
    public private(set) var largestSize = 0.0

    private struct Track {
        var startX: Double, startY: Double
        var x: Double, y: Double
        var travel = 0.0
    }

    private struct TouchRun {
        var start: Double
        var firstX: Double, firstY: Double
        var peak = 0
        var tapPossible = true
        var swipeFired = false
        var anchorIDs: Set<Int> = []
        var anchor: [Int: (x: Double, y: Double)] = [:]
    }

    private var tracks: [Int: Track] = [:]
    private var sequence: TouchRun?
    private var lastEmit = -Double.infinity
    private var lastTime: Double?

    public init(settings: TrackpadGestureSettings = TrackpadGestureSettings()) { self.settings = settings }

    /// Forget everything in progress (the pad was restarted, or the Mac woke up).
    public mutating func reset() {
        tracks.removeAll(); sequence = nil; fingerCount = 0; largestSize = 0; lastTime = nil
    }

    public mutating func process(_ frame: TrackpadFrame) -> [TrackpadGestureEvent] {
        let t = frame.time
        // A clock that jumps back means the device was restarted: start clean rather than judge across the gap.
        if let last = lastTime, t < last - 0.5 { reset() }
        lastTime = t

        largestSize = frame.fingers.filter(\.isTouching).map(\.size).max() ?? 0
        var seen = Set<Int>()
        let touching = frame.fingers.filter { $0.isTouching && $0.size <= settings.palmSize && seen.insert($0.id).inserted }
        let ids = Set(touching.map(\.id))
        fingerCount = touching.count
        var events: [TrackpadGestureEvent] = []

        for id in tracks.keys where !ids.contains(id) { tracks.removeValue(forKey: id) }

        for f in touching {
            if var track = tracks[f.id] {
                track.x = f.x; track.y = f.y
                track.travel = max(track.travel, hypot(f.x - track.startX, f.y - track.startY))
                tracks[f.id] = track
                if track.travel > settings.tapTravel { sequence?.tapPossible = false }
            } else {
                if sequence == nil {
                    sequence = TouchRun(start: t, firstX: f.x, firstY: f.y)
                } else if t - (sequence?.start ?? t) > settings.tapGroupWindow {
                    sequence?.tapPossible = false      // a late finger: this is not fingers tapping together
                }
                tracks[f.id] = Track(startX: f.x, startY: f.y, x: f.x, y: f.y)
            }
        }
        guard var run = sequence else { return events }
        run.peak = max(run.peak, tracks.count)
        if tracks.count > 5 { run.tapPossible = false }
        sequence = run

        if !tracks.isEmpty {
            if let swipe = swipeIfDone(touching) { emit(swipe, at: t, into: &events) }
        } else {
            if let tap = tapIfDone(at: t) { emit(tap, at: t, into: &events) }
            sequence = nil
        }
        return events
    }

    private mutating func emit(_ gesture: TrackpadGesture, at t: Double, into events: inout [TrackpadGestureEvent]) {
        guard t - lastEmit >= settings.debounce else { return }
        lastEmit = t
        events.append(TrackpadGestureEvent(gesture, at: t))
    }

    // MARK: Swipes

    private mutating func swipeIfDone(_ touching: [TrackpadFinger]) -> TrackpadGesture? {
        guard var s = sequence else { return nil }
        let ids = Set(touching.map(\.id))
        // Measure from where the fingers were once this many of them were down, so fingers landing a moment apart
        // do not count their approach as a swipe.
        if ids != s.anchorIDs {
            s.anchorIDs = ids
            s.anchor = Dictionary(uniqueKeysWithValues: touching.map { ($0.id, (x: $0.x, y: $0.y)) })
            sequence = s
            return nil
        }
        guard !s.swipeFired, touching.count == 3 || touching.count == 4 else { return nil }

        var dx = 0.0, dy = 0.0
        var moves: [(x: Double, y: Double)] = []
        for f in touching {
            guard let a = s.anchor[f.id] else { return nil }
            moves.append((f.x - a.x, f.y - a.y))
            dx += f.x - a.x; dy += f.y - a.y
        }
        dx /= Double(touching.count); dy /= Double(touching.count)
        let major = max(abs(dx), abs(dy)), minor = min(abs(dx), abs(dy))
        guard major >= settings.swipeDistance, major >= settings.swipeAxisRatio * minor else { return nil }

        // Every finger has to be going the same way as the group, or it is a pinch, a spread or a twist.
        let length = hypot(dx, dy)
        let along = moves.map { ($0.x * dx + $0.y * dy) / length }
        guard along.allSatisfy({ $0 >= 0.5 * length }) else { return nil }

        let direction: TrackpadSwipeDirection = abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .up : .down)
        s.swipeFired = true
        s.tapPossible = false
        sequence = s
        return TrackpadGesture.swipe(fingers: touching.count, direction)
    }

    // MARK: Taps

    private func tapIfDone(at t: Double) -> TrackpadGesture? {
        guard let s = sequence, s.tapPossible, !s.swipeFired, t - s.start <= settings.tapTime else { return nil }
        if s.peak >= 2 { return TrackpadGesture.tap(fingers: s.peak) }
        guard s.peak == 1 else { return nil }
        let c = settings.cornerSize
        let left = s.firstX <= c, right = s.firstX >= 1 - c, bottom = s.firstY <= c, top = s.firstY >= 1 - c
        switch (left, right, bottom, top) {
        case (true, _, true, _): return .cornerTapBottomLeft
        case (_, true, true, _): return .cornerTapBottomRight
        case (true, _, _, true): return .cornerTapTopLeft
        case (_, true, _, true): return .cornerTapTopRight
        default: return nil
        }
    }
}
