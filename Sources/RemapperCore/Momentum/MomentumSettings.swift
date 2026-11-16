import Foundation

// Momentum (cursor coast and inertia scrolling): the settings every driver shares. Pure data, no clock and no screen, so it is
// the same on every platform. The glide physics that reads these numbers lives beside it.

/// A named starting point for the three tuning sliders. `custom` means the sliders have been moved by hand.
public enum MomentumPreset: String, Codable, CaseIterable, Sendable { case off, lightBall, heavyBall, silky, custom }

/// What a cursor glide does when it reaches the edge of the display layout.
public enum MomentumEdge: String, Codable, Sendable { case slide, bounce }

/// The three sliders behind a glide, each 0 to 1.
///
/// - `glide`: how long it keeps going. 0 is the shortest glide (a time constant of about 0.25 s), not no glide; 1 is the longest.
/// - `firmness`: how the glide ends. 0 is a pure lazy exponential tail that fades slowly; 1 is a firm stop that settles quickly.
///   (The spec called this "Weight". It is firmness because a heavier ball glides longer, which would make a Weight slider read backwards.)
/// - `sensitivity`: how readily a flick launches a glide. 0 needs a hard flick, 1 launches from a gentle one.
public struct MomentumTuning: Codable, Equatable, Sendable {
    public var preset: MomentumPreset
    public var glide: Double
    public var firmness: Double
    public var sensitivity: Double

    /// Starts from Coast's defaults (glide 0.6, sensitivity 0.7), with a middling firmness.
    public init(preset: MomentumPreset = .custom, glide: Double = 0.6, firmness: Double = 0.5, sensitivity: Double = 0.7) {
        self.preset = preset; self.glide = glide; self.firmness = firmness; self.sensitivity = sensitivity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MomentumTuning()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        preset = get(.preset, d.preset); glide = get(.glide, d.glide); firmness = get(.firmness, d.firmness); sensitivity = get(.sensitivity, d.sensitivity)
    }

    /// Every slider held to 0 through 1. A value that is not a number falls back to its default.
    public var clamped: MomentumTuning {
        let d = MomentumTuning()
        func unit(_ v: Double, _ fallback: Double) -> Double { v.isNaN ? fallback : min(max(v, 0), 1) }
        var t = self
        t.glide = unit(glide, d.glide); t.firmness = unit(firmness, d.firmness); t.sensitivity = unit(sensitivity, d.sensitivity)
        return t
    }

    /// The slider values for a named preset. These are starting values, to be tuned by feel on real hardware.
    /// `off` is the shortest glide, not an off switch (the Enable toggle is that), and `custom` is the plain defaults.
    public static func preset(_ p: MomentumPreset) -> MomentumTuning {
        switch p {
        case .off:       return MomentumTuning(preset: .off, glide: 0, firmness: 0.5, sensitivity: 0.7)
        case .lightBall: return MomentumTuning(preset: .lightBall, glide: 0.4, firmness: 0.6, sensitivity: 0.7)
        case .heavyBall: return MomentumTuning(preset: .heavyBall, glide: 0.75, firmness: 0.35, sensitivity: 0.6)
        case .silky:     return MomentumTuning(preset: .silky, glide: 0.95, firmness: 0.1, sensitivity: 0.8)
        case .custom:    return MomentumTuning()
        }
    }
}

/// Cursor coast (trackpads): flick and lift, and the pointer keeps gliding.
public struct CursorMomentum: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var tuning: MomentumTuning
    public var edge: MomentumEdge
    /// A key press ends a glide. Any new finger contact always does, whatever this says.
    public var stopOnKey: Bool

    public init(enabled: Bool = false, tuning: MomentumTuning = MomentumTuning(), edge: MomentumEdge = .slide, stopOnKey: Bool = true) {
        self.enabled = enabled; self.tuning = tuning; self.edge = edge; self.stopOnKey = stopOnKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CursorMomentum()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        enabled = get(.enabled, d.enabled); tuning = get(.tuning, d.tuning); edge = get(.edge, d.edge); stopOnKey = get(.stopOnKey, d.stopOnKey)
    }

    public var clamped: CursorMomentum { var s = self; s.tuning = tuning.clamped; return s }
}

/// Inertia scrolling: the mouse wheel flywheel, trackball scroll mode and trackpad scroll all read this.
public struct ScrollMomentum: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var tuning: MomentumTuning
    /// Trackball scroll mode: a fast roll that stops keeps the page gliding, and so does letting the scroll button go while the ball
    /// is still turning. (The key keeps its old name so existing configs still read.)
    public var keepGlidingAfterBallRelease: Bool
    /// A click ends a glide. Wheel ticks, ball movement and new finger contact always do, whatever this says.
    public var stopOnClick: Bool

    public init(enabled: Bool = false, tuning: MomentumTuning = MomentumTuning(), keepGlidingAfterBallRelease: Bool = true, stopOnClick: Bool = true) {
        self.enabled = enabled; self.tuning = tuning; self.keepGlidingAfterBallRelease = keepGlidingAfterBallRelease; self.stopOnClick = stopOnClick
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScrollMomentum()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        enabled = get(.enabled, d.enabled); tuning = get(.tuning, d.tuning)
        keepGlidingAfterBallRelease = get(.keepGlidingAfterBallRelease, d.keepGlidingAfterBallRelease); stopOnClick = get(.stopOnClick, d.stopOnClick)
    }

    public var clamped: ScrollMomentum { var s = self; s.tuning = tuning.clamped; return s }
}

/// Everything momentum, for one device: cursor coast, inertia scrolling, and the apps where neither runs. Off until switched on.
public struct MomentumSettings: Codable, Equatable, Sendable {
    public var cursor: CursorMomentum
    public var scroll: ScrollMomentum
    /// Bundle ids of apps where momentum stays out of the way.
    public var disabledApps: [String]

    public init(cursor: CursorMomentum = CursorMomentum(), scroll: ScrollMomentum = ScrollMomentum(), disabledApps: [String] = []) {
        self.cursor = cursor; self.scroll = scroll; self.disabledApps = disabledApps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MomentumSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        cursor = get(.cursor, d.cursor); scroll = get(.scroll, d.scroll); disabledApps = get(.disabledApps, d.disabledApps)
    }

    public var clamped: MomentumSettings { var s = self; s.cursor = cursor.clamped; s.scroll = scroll.clamped; return s }
}
