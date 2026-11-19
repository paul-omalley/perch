import Foundation

/// A swipe direction on screen. Raw mouse counts have y growing downwards, so "up" is
/// negative y.
public enum GestureDirection: String, Codable, CaseIterable, Sendable {
    case up, down, left, right

    public var title: String { rawValue.capitalized }
    public var arrow: String {
        switch self {
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        }
    }
}

/// How a gesture reads the movement. `ball` is the trackball's gesture and is exactly what Perch has always done: judge the
/// whole swipe, optionally previewed with a trail. `mouse` is the mouse's: continuous, so a swipe fires the moment it is long
/// enough and keeps firing while the movement goes on, tolerant of the small shift that pressing a button causes.
public enum GestureStyle: String, Codable, CaseIterable, Sendable {
    case ball, mouse

    /// A style this build does not know (a file from a newer one) reads as `ball` rather than failing the whole config.
    public init(from decoder: Decoder) throws {
        // Anything that is not a word we know (a number, null, a word from a newer build) reads as ball.
        let raw = try? decoder.singleValueContainer().decode(String.self)
        self = raw.flatMap { GestureStyle(rawValue: $0) } ?? .ball
    }

    /// The style that suits a device: a trackball swipes like a ball, anything else like a mouse.
    public static func natural(isTrackball: Bool) -> GestureStyle { isTrackball ? .ball : .mouse }
}

/// What a gesture button does: hold it, swipe the ball in one of four directions.
///
/// This is Logi's gesture button: four directions plus a plain press. With the trail off the
/// action runs the moment the swipe is long enough, without waiting for the button to be let
/// go. With the trail on, the swipe is previewed and runs on release.
public struct GestureSpec: Codable, Equatable, Sendable {
    public static let tapKey = "tap"

    /// How far the ball has to travel, in raw counts, to count as a swipe.
    public var threshold: Double
    /// Hold the pointer still during the gesture (the swipe moves nothing on screen).
    public var freezePointer: Bool
    /// Show the trail and a floating label of what will happen, and run the action on release.
    /// Off, the action runs as soon as the swipe is long enough.
    public var showFeedback: Bool
    /// Actions by key: "tap" (released without a swipe) and "up", "down", "left", "right".
    public var actions: [String: ActionSpec]
    /// How the movement is read. A file with no `style` is a ball gesture, and a ball gesture is written without one, so rows
    /// that have not changed stay byte-for-byte what older builds wrote and read.
    public var style: GestureStyle

    public init(threshold: Double = 100, freezePointer: Bool = true, showFeedback: Bool = true,
                actions: [String: ActionSpec] = [:], style: GestureStyle = .ball) {
        self.threshold = threshold
        self.freezePointer = freezePointer
        self.showFeedback = showFeedback
        self.actions = actions
        self.style = style
    }

    /// A mouse gesture as Logi Options+ sets one up: 120 counts, the pointer held still, no trail, and a preset's actions.
    public static func mouseDefaults(preset: GesturePreset = .windowNavigation) -> GestureSpec {
        GestureSpec(threshold: 120, freezePointer: true, showFeedback: false, actions: preset.actions, style: .mouse)
    }

    private enum CodingKeys: String, CodingKey {
        case threshold, freezePointer, showFeedback, actions, style
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? 100
        freezePointer = try c.decodeIfPresent(Bool.self, forKey: .freezePointer) ?? true
        showFeedback = try c.decodeIfPresent(Bool.self, forKey: .showFeedback) ?? true
        actions = try c.decodeIfPresent([String: ActionSpec].self, forKey: .actions) ?? [:]
        style = try c.decodeIfPresent(GestureStyle.self, forKey: .style) ?? .ball
        // Older files may carry a "sequences" list (multi-stroke patterns, since removed); it is ignored.
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(threshold, forKey: .threshold)
        try c.encode(freezePointer, forKey: .freezePointer)
        try c.encode(showFeedback, forKey: .showFeedback)
        try c.encode(actions, forKey: .actions)
        // Only a mouse gesture says so: a ball gesture is written as it always was.
        if style == .mouse { try c.encode(style, forKey: .style) }
    }

    public func action(for direction: GestureDirection) -> ActionSpec? { actions[direction.rawValue] }
    public var tapAction: ActionSpec? { actions[GestureSpec.tapKey] }
}

/// What a finished gesture amounts to.
public enum GestureOutcome: Equatable, Sendable {
    /// Released without a swipe.
    case tap(ActionSpec?)
    /// One clear swipe in a direction.
    case swipe(GestureDirection, ActionSpec?)
    /// Moved, but not decisively (a diagonal, or out and back): nothing happens.
    case cancelled

    public var action: ActionSpec? {
        switch self {
        case .tap(let a), .swipe(_, let a): return a
        case .cancelled: return nil
        }
    }
}

/// Turns the raw ball movement during a gesture into a direction. Pure, so it is unit tested.
///
/// The direction is judged from the *net* movement so far, so swiping out and rolling back
/// ends up as no direction at all, a cancel rather than an accidental swipe.
public struct GestureRecognizer: Sendable {
    /// How much larger the main axis has to be than the other for a direction to count.
    public static let dominance = 1.5
    /// A press moving less than this fraction of the threshold still counts as a tap.
    public static let tapMovement = 0.5

    public private(set) var netX = 0.0
    public private(set) var netY = 0.0
    /// The furthest the ball has been from where it began. Out and back is not a tap.
    public private(set) var peak = 0.0
    public var threshold: Double

    public init(threshold: Double = 100) { self.threshold = threshold }

    public mutating func reset() { netX = 0; netY = 0; peak = 0 }

    /// Feed raw movement. Returns true when the direction (or the lack of one) changed.
    @discardableResult
    public mutating func move(dx: Double, dy: Double) -> Bool {
        let before = direction
        netX += dx; netY += dy
        peak = max(peak, hypot(netX, netY))
        return direction != before
    }

    /// The direction of a displacement if it is long and clear enough.
    public static func direction(x: Double, y: Double, threshold: Double) -> GestureDirection? {
        let ax = abs(x), ay = abs(y)
        let major = max(ax, ay), minor = min(ax, ay)
        guard major >= threshold, major >= minor * dominance else { return nil }
        if ax >= ay { return x > 0 ? .right : .left }
        return y > 0 ? .down : .up
    }

    /// The direction of the whole movement so far, if decisive.
    public var direction: GestureDirection? {
        GestureRecognizer.direction(x: netX, y: netY, threshold: threshold)
    }

    /// What this gesture means for `spec`, now or on release.
    public func outcome(for spec: GestureSpec) -> GestureOutcome {
        if let d = direction { return .swipe(d, spec.action(for: d)) }
        // A press that barely moved is a tap. A big roll with no clear direction (a diagonal)
        // is not a tap, or it would fire the tap action by accident.
        if peak < threshold * GestureRecognizer.tapMovement {
            return .tap(spec.tapAction)
        }
        return .cancelled
    }
}
