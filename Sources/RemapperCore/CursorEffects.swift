import Foundation

/// The shape of the ring. "Square" has rounded corners; "squircle" is the smoother shape between a square and a circle.
public enum RingShape: String, Codable, Sendable, CaseIterable { case square, squircle, rhombus, circle }
public enum RingStyle: String, Codable, Sendable, CaseIterable { case solid, dashed }
/// What a click does to the ring.
public enum ClickBehavior: String, Codable, Sendable, CaseIterable { case shrink, grow, none }
/// When the ring hides: when the pointer rests, while it moves, or never.
public enum HideBehavior: String, Codable, Sendable, CaseIterable { case never, whenResting, whenMoving }
/// Whether the ring pulses when it appears.
public enum PulseBehavior: String, Codable, Sendable, CaseIterable { case animated, still }
/// The key that, held, turns the ring into a magnifier. Left and right keys are told apart.
public enum MagnifierKey: String, Codable, Sendable, CaseIterable {
    case optionLeft, optionRight, controlLeft, controlRight, commandLeft, commandRight, shiftLeft, shiftRight, function
    /// No modifier key opens the lens; a mouse button or key bound to "Cursor ring magnifier" does.
    case none
    public var title: String {
        switch self {
        case .none: return "None (use a button or key binding)"
        case .optionLeft: return "Left Option"; case .optionRight: return "Right Option"
        case .controlLeft: return "Left Control"; case .controlRight: return "Right Control"
        case .commandLeft: return "Left Command"; case .commandRight: return "Right Command"
        case .shiftLeft: return "Left Shift"; case .shiftRight: return "Right Shift"
        case .function: return "Fn (Globe)"
        }
    }
    /// The virtual key code of the modifier, as a flagsChanged event reports it.
    public var keyCode: Int {
        switch self {
        case .optionLeft: return 58; case .optionRight: return 61; case .controlLeft: return 59; case .controlRight: return 62
        case .commandLeft: return 55; case .commandRight: return 54; case .shiftLeft: return 56; case .shiftRight: return 60; case .function: return 63
        case .none: return -1
        }
    }
    /// The device-dependent bit in the event's modifier flags that says this particular key is down.
    public var deviceMask: UInt {
        switch self {
        case .controlLeft: return 0x1; case .shiftLeft: return 0x2; case .shiftRight: return 0x4; case .commandLeft: return 0x8
        case .commandRight: return 0x10; case .optionLeft: return 0x20; case .optionRight: return 0x40; case .controlRight: return 0x2000
        case .function: return 0x800000
        case .none: return 0
        }
    }
}
/// How often the ring pulses to catch your eye while the pointer rests ("Beg for attention" in Cursor Pro).
public enum AttentionBehavior: String, Codable, Sendable, CaseIterable {
    case never, sometimes, often
    /// Seconds of rest between pulses, or nil for never.
    public var interval: Double? { switch self { case .never: return nil; case .sometimes: return 12; case .often: return 4 } }
}
/// When the scroll wheel (or two-finger scroll) changes the lens's zoom instead of scrolling the page behind it.
public extension EffectSettings {
    /// The effects a double press cycles through: the ticked ones, except the ring while it is on all the time (then it is a separate
    /// thing, not one of the effects that take turns). Never empty.
    func cycle(ringAlwaysOn: Bool) -> [EffectKind] {
        let list = selected.filter { !($0 == .ring && ringAlwaysOn) }
        return list.isEmpty ? [.vignette] : list
    }
}

public enum ScrollZoomMode: String, Codable, Sendable, CaseIterable {
    case off, withShift, whileOpen
    /// Whether a scroll event, with or without Shift held, should change the lens's zoom instead of scrolling the page.
    public func takes(shift: Bool) -> Bool {
        switch self { case .off: return false; case .withShift: return shift; case .whileOpen: return true }
    }
}

/// How the magnifier scales its picture: sharp pixels, or smoothed.
public enum MagnifierQuality: String, Codable, Sendable, CaseIterable { case crisp, smooth }

/// The cursor ring: always on if asked, with the look, click reactions, hiding, a shortcut, and a magnifier that opens while a key is held.
/// The defaults are the values Cursor Pro was set to on this Mac when the feature was built.
public struct RingSettings: Codable, Equatable, Sendable {
    /// Keep the ring on the pointer.
    public var alwaysOn: Bool
    public var shape: RingShape
    public var style: RingStyle
    /// Ring diameter in points.
    public var diameter: Double
    /// Line width in points.
    public var thickness: Double
    /// Glow radius in points. 0 is none.
    public var glow: Double
    /// Use the system accent colour for the ring (it follows the Mac's setting), else `color`.
    public var useAccent: Bool
    public var color: RGBA
    /// How strongly the inside of the ring is tinted with its colour, 0 to 0.5.
    public var fill: Double
    /// How solid the ring is, 0.1 to 1.
    public var opacity: Double
    /// A different colour while the left or right button is down.
    public var leftClickColorEnabled: Bool
    public var leftClickColor: RGBA
    public var rightClickColorEnabled: Bool
    public var rightClickColor: RGBA
    public var clickBehavior: ClickBehavior
    /// The size the ring shrinks to while a button is down, as a fraction.
    public var pressedScale: Double
    /// Tilt the ring in 3D on a click: the left side dips for the left button, the right side for the right button.
    public var clickUsesPerspective: Bool
    /// A ripple spreads out when a button is let go.
    public var ripple: Bool
    public var pulse: PulseBehavior
    public var hide: HideBehavior
    /// Pulse now and then while the pointer rests, to help you find it.
    public var attention: AttentionBehavior
    /// A shortcut that turns the ring on and off: a key code and modifier names ("command", "option", "control", "shift"), or nil.
    public var toggleKeyCode: Int?
    public var toggleModifiers: [String]
    /// Turn the ring into a magnifier while `magnifierKey` is held (the ring has to be on).
    public var magnifierEnabled: Bool
    public var magnifierKey: MagnifierKey
    /// Lens diameter in points.
    public var magnifierLength: Double
    public var magnifierScale: Double
    public var magnifierQuality: MagnifierQuality
    /// Pinching on a trackpad changes the zoom while the lens is up.
    public var magnifierPinchZoom: Bool
    /// Whether two-finger scroll or the wheel changes the zoom while the lens is open: never, only with Shift held, or always.
    public var magnifierScrollZoom: ScrollZoomMode

    public init(alwaysOn: Bool = false, shape: RingShape = .circle, style: RingStyle = .solid, diameter: Double = 40, thickness: Double = 3,
                glow: Double = 22, useAccent: Bool = true, color: RGBA = RGBA(1.0, 0.78, 0.10), fill: Double = 0, opacity: Double = 0.95,
                leftClickColorEnabled: Bool = false, leftClickColor: RGBA = RGBA(0.20, 0.55, 1.0),
                rightClickColorEnabled: Bool = false, rightClickColor: RGBA = RGBA(1.0, 0.30, 0.30),
                clickBehavior: ClickBehavior = .shrink, pressedScale: Double = 0.8, clickUsesPerspective: Bool = true, ripple: Bool = false,
                pulse: PulseBehavior = .animated, hide: HideBehavior = .never, attention: AttentionBehavior = .never, toggleKeyCode: Int? = nil, toggleModifiers: [String] = [],
                magnifierEnabled: Bool = true, magnifierKey: MagnifierKey = .optionRight, magnifierLength: Double = 310,
                magnifierScale: Double = 2, magnifierQuality: MagnifierQuality = .crisp, magnifierPinchZoom: Bool = true,
                magnifierScrollZoom: ScrollZoomMode = .withShift) {
        self.alwaysOn = alwaysOn; self.shape = shape; self.style = style; self.diameter = diameter; self.thickness = thickness; self.glow = glow
        self.useAccent = useAccent; self.color = color; self.fill = fill; self.opacity = opacity
        self.leftClickColorEnabled = leftClickColorEnabled; self.leftClickColor = leftClickColor
        self.rightClickColorEnabled = rightClickColorEnabled; self.rightClickColor = rightClickColor
        self.clickBehavior = clickBehavior; self.pressedScale = pressedScale; self.clickUsesPerspective = clickUsesPerspective; self.ripple = ripple
        self.pulse = pulse; self.hide = hide; self.attention = attention; self.toggleKeyCode = toggleKeyCode; self.toggleModifiers = toggleModifiers
        self.magnifierEnabled = magnifierEnabled; self.magnifierKey = magnifierKey; self.magnifierLength = magnifierLength
        self.magnifierScale = magnifierScale; self.magnifierQuality = magnifierQuality; self.magnifierPinchZoom = magnifierPinchZoom
        self.magnifierScrollZoom = magnifierScrollZoom
    }

    // Every field is optional on decode, so a file from a build before a field existed still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RingSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        alwaysOn = get(.alwaysOn, d.alwaysOn); shape = get(.shape, d.shape); style = get(.style, d.style); diameter = get(.diameter, d.diameter)
        thickness = get(.thickness, d.thickness); glow = get(.glow, d.glow); useAccent = get(.useAccent, d.useAccent); color = get(.color, d.color)
        fill = get(.fill, d.fill); opacity = get(.opacity, d.opacity)
        leftClickColorEnabled = get(.leftClickColorEnabled, d.leftClickColorEnabled); leftClickColor = get(.leftClickColor, d.leftClickColor)
        rightClickColorEnabled = get(.rightClickColorEnabled, d.rightClickColorEnabled); rightClickColor = get(.rightClickColor, d.rightClickColor)
        clickBehavior = get(.clickBehavior, d.clickBehavior); pressedScale = get(.pressedScale, d.pressedScale)
        clickUsesPerspective = get(.clickUsesPerspective, d.clickUsesPerspective); ripple = get(.ripple, d.ripple)
        pulse = get(.pulse, d.pulse); hide = get(.hide, d.hide); attention = get(.attention, d.attention)
        toggleKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .toggleKeyCode)) ?? nil; toggleModifiers = get(.toggleModifiers, d.toggleModifiers)
        magnifierEnabled = get(.magnifierEnabled, d.magnifierEnabled); magnifierKey = get(.magnifierKey, d.magnifierKey)
        magnifierLength = get(.magnifierLength, d.magnifierLength); magnifierScale = get(.magnifierScale, d.magnifierScale)
        magnifierQuality = get(.magnifierQuality, d.magnifierQuality); magnifierPinchZoom = get(.magnifierPinchZoom, d.magnifierPinchZoom)
        magnifierScrollZoom = get(.magnifierScrollZoom, d.magnifierScrollZoom)
    }

    /// The same settings with every value held inside the range the controls allow, so a hand-edited file cannot draw nonsense.
    public var clamped: RingSettings {
        var s = self
        s.diameter = min(max(diameter, 16), 400)
        s.thickness = min(max(thickness, 0.5), 30)
        s.glow = min(max(glow, 0), 60)
        s.fill = min(max(fill, 0), 0.5)
        s.opacity = min(max(opacity, 0.1), 1)
        s.pressedScale = min(max(pressedScale, 0.3), 1)
        s.magnifierLength = min(max(magnifierLength, 80), 900)
        s.magnifierScale = min(max(magnifierScale, Magnification.range.lowerBound), Magnification.range.upperBound)
        return s
    }

    /// Named glow strengths, as the sliders' presets.
    public static let glowPresets: [(name: String, value: Double)] = [("None", 0), ("Decent", 8), ("Shiny", 14), ("Cyberpunk", 22)]
    /// Named sizes.
    public static let sizePresets: [(name: String, value: Double)] = [("Tiny", 40), ("Extra small", 52), ("Small", 64), ("Regular", 78), ("Medium", 96), ("Large", 120), ("Extra large", 150)]
    /// Named line weights.
    public static let weightPresets: [(name: String, value: Double)] = [("Thin", 3), ("Bold", 6), ("Heavy", 10)]
    /// Named zoom levels.
    public static let scalePresets: [(name: String, value: Double)] = [("1.5x", 1.5), ("2x", 2), ("3x", 3), ("4x", 4), ("10x", 8)]

    /// Whether the ring is showing, and how solid: it follows `hide`, which hides it while the pointer is resting or while it is moving.
    /// `sinceMove` is the time since the pointer last moved.
    public func alpha(sinceMove: Double) -> Double {
        switch hide {
        case .never: return opacity
        case .whenResting: return sinceMove > 0.7 ? 0 : opacity
        case .whenMoving: return sinceMove > 0.25 ? opacity : 0
        }
    }

    /// The tilt, in radians, for a click: positive tips the right side away. The left button dips the left side and the right button the right;
    /// both together leave it flat.
    public static func tilt(left: Bool, right: Bool, degrees: Double = 32) -> Double {
        let sign: Double = (right ? 1 : 0) - (left ? 1 : 0)
        return sign * degrees * .pi / 180
    }
}

/// The magnifier's zoom level: how the scroll wheel changes it, and the eased glide to a new level.
public extension LensShape {
    /// The lens that matches a ring: a ring that is a square gives a rounded square lens, and so on.
    static func matching(_ ring: RingShape) -> LensShape {
        switch ring { case .circle: return .circle; case .square: return .roundedSquare; case .squircle: return .squircle; case .rhombus: return .rhombus }
    }
}

public enum Magnification {
    public static let range: ClosedRange<Double> = 1.25...8

    /// The level after `steps` notches of the wheel (positive zooms in): each notch is 12% more or less, held inside the range.
    public static func adjusted(_ current: Double, steps: Double) -> Double {
        let next = current * pow(1.12, steps)
        return min(max(next, range.lowerBound), range.upperBound)
    }
}

/// Glides a value to a target with an ease-out curve, for the lens zooming in as it appears and moving between levels.
public struct EasedValue: Equatable, Sendable {
    public private(set) var from: Double
    public private(set) var target: Double
    private var started: Double
    public let duration: Double

    public init(_ value: Double, duration: Double = 0.18) { from = value; target = value; started = 0; self.duration = max(duration, 0.001) }

    /// Start gliding from wherever it is at `time` to `newTarget`.
    public mutating func move(to newTarget: Double, at time: Double) {
        from = value(at: time); target = newTarget; started = time
    }

    public func value(at time: Double) -> Double {
        let t = min(max((time - started) / duration, 0), 1)
        let eased = 1 - pow(1 - t, 3)
        return from + (target - from) * eased
    }
}
