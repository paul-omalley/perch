import Foundation

// The numbers behind Perch's look, kept apart from SwiftUI so they can be tested and so Windows can read the same values from
// docs/design-system.md. The Mac's Design.swift, Motion.swift and InterfaceFont.swift build their colours, springs and type from these.

// MARK: - Colour and contrast (WCAG 2.x)

/// An sRGB colour, 0...1 per channel, with an alpha for tokens that are drawn over a surface.
public struct DesignColour: Equatable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }

    /// `0xRRGGBB`.
    public init(hex: UInt32, a: Double = 1) {
        self.init(r: Double((hex >> 16) & 0xFF) / 255, g: Double((hex >> 8) & 0xFF) / 255, b: Double(hex & 0xFF) / 255, a: a)
    }

    /// This colour drawn over an opaque one.
    public func over(_ background: DesignColour) -> DesignColour {
        DesignColour(r: r * a + background.r * (1 - a), g: g * a + background.g * (1 - a), b: b * a + background.b * (1 - a), a: 1)
    }
}

public enum Contrast {
    /// WCAG relative luminance of an opaque colour.
    public static func luminance(_ c: DesignColour) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }

    /// WCAG contrast ratio, 1 to 21. A colour with some transparency is first laid over `background`.
    public static func ratio(_ foreground: DesignColour, on background: DesignColour) -> Double {
        let fg = foreground.a < 1 ? foreground.over(background) : foreground
        let a = luminance(fg), b = luminance(background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The least contrast Perch accepts for text that carries meaning (WCAG AA, normal size).
    public static let minimumText = 4.5
}

/// The colour tokens, light and dark. Surfaces were measured on the Mac (docs/home-design.md); the text colours are chosen to hold at least
/// 4.5 to 1 on every surface in `surfaces`, which the system's own secondary label colour does not do in light mode (about 3.7 to 1 on a card).
public enum PerchPalette {
    public enum Mode: CaseIterable, Sendable { case light, dark }

    public struct Surface: Sendable {
        public let name: String
        public let colour: DesignColour
    }

    /// The window and the card on it, and a card under the pointer (the card with primary text at 4 percent over it).
    public static func surfaces(_ mode: Mode) -> [Surface] {
        switch mode {
        case .light:
            return [Surface(name: "window", colour: DesignColour(hex: 0xFFFFFF)),
                    Surface(name: "card", colour: DesignColour(hex: 0xF6F6F6)),
                    Surface(name: "card hovered", colour: DesignColour(r: 0, g: 0, b: 0, a: 0.04).over(DesignColour(hex: 0xF6F6F6)))]
        case .dark:
            return [Surface(name: "window", colour: DesignColour(hex: 0x262220)),
                    Surface(name: "card", colour: DesignColour(hex: 0x2D2A28)),
                    Surface(name: "card hovered", colour: DesignColour(r: 1, g: 1, b: 1, a: 0.04).over(DesignColour(hex: 0x2D2A28)))]
        }
    }

    /// Secondary text: captions, state lines, helper text.
    public static func secondary(_ mode: Mode) -> DesignColour { mode == .light ? DesignColour(hex: 0x5A5A60) : DesignColour(hex: 0xB3AFAD) }
    /// Tertiary text: chevrons, the least important hints. Still readable, just quieter than secondary.
    public static func tertiary(_ mode: Mode) -> DesignColour { mode == .light ? DesignColour(hex: 0x66666B) : DesignColour(hex: 0xA6A2A0) }
    /// Primary text.
    public static func primary(_ mode: Mode) -> DesignColour { mode == .light ? DesignColour(hex: 0x1D1D1F) : DesignColour(hex: 0xF5F3F1) }
    /// A solid surface to fall back to when Reduce Transparency is on (a material becomes this).
    public static func solidSurface(_ mode: Mode) -> DesignColour { mode == .light ? DesignColour(hex: 0xF2F2F2) : DesignColour(hex: 0x2A2624) }
}

// MARK: - Motion

/// The springs and durations. A spring is described the way Apple does: a response (seconds to reach the target) and a damping ratio
/// (1 is critically damped, no overshoot). SwiftUI's `.spring(response:dampingFraction:)` takes them as they are.
public struct MotionSpec: Equatable, Sendable {
    public enum Curve: Sendable, Equatable { case spring, easeOut }
    public let curve: Curve
    /// Spring: response in seconds. Ease out: the duration.
    public let seconds: Double
    /// Spring only; 1 for an ease out.
    public let damping: Double
    public init(curve: Curve, seconds: Double, damping: Double = 1) { self.curve = curve; self.seconds = seconds; self.damping = damping }
}

public enum PerchMotionTokens {
    /// Any change of state: a tile lit, a group opened, a row inserted, removed or moved, a sheet's content.
    public static let state = MotionSpec(curve: .spring, seconds: 0.30, damping: 1.0)
    /// Only after a drag released with some speed: a little overshoot because the hand threw it.
    public static let momentum = MotionSpec(curve: .spring, seconds: 0.30, damping: 0.8)
    /// Hover and the release of a press.
    public static let quick = MotionSpec(curve: .easeOut, seconds: 0.12)
    /// Moving between pages.
    public static let page = MotionSpec(curve: .spring, seconds: 0.35, damping: 1.0)
    /// With Reduce Motion on, movement becomes a cross-fade this long.
    public static let reducedFadeSeconds = 0.20
    /// How far the old page drifts toward the leading edge while the new one slides in, as a share of the page width.
    public static let pageParallax = 0.12
    /// How long a toast with an Undo stays.
    public static let undoSeconds = 10.0
    /// A working spinner shows for at least this long so it does not flicker.
    public static let minimumWorkingSeconds = 0.25
}

// MARK: - Type

/// One text style: its size, its tracking and its usual weight. Tracking is in em, so the Swift side multiplies by the point size
/// (large text is tightened, small text is opened up a little, as Apple's own faces are).
public struct PerchTextStyle: Equatable, Sendable {
    public let name: String
    public let size: Double
    public let trackingEm: Double
    public var tracking: Double { size * trackingEm }
}

public enum PerchTypeScale {
    /// The smallest size Perch draws text at.
    public static let minimumSize = 12.0

    public static let largeTitle = PerchTextStyle(name: "largeTitle", size: 26, trackingEm: -0.02)
    public static let title = PerchTextStyle(name: "title", size: 22, trackingEm: -0.02)
    public static let title2 = PerchTextStyle(name: "title2", size: 17, trackingEm: -0.015)
    public static let title3 = PerchTextStyle(name: "title3", size: 15, trackingEm: -0.01)
    public static let headline = PerchTextStyle(name: "headline", size: 13, trackingEm: -0.01)
    public static let body = PerchTextStyle(name: "body", size: 13, trackingEm: 0)
    public static let callout = PerchTextStyle(name: "callout", size: 12, trackingEm: 0)
    public static let subheadline = PerchTextStyle(name: "subheadline", size: 12, trackingEm: 0.005)
    public static let footnote = PerchTextStyle(name: "footnote", size: 12, trackingEm: 0.01)
    public static let caption = PerchTextStyle(name: "caption", size: 12, trackingEm: 0.01)
    public static let caption2 = PerchTextStyle(name: "caption2", size: 12, trackingEm: 0.01)

    public static let all: [PerchTextStyle] = [largeTitle, title, title2, title3, headline, body, callout, subheadline, footnote, caption, caption2]
}

// MARK: - Navigation

/// Where you were, newest last: the Back command (Command-[) and the back button take the last one off. Passing through the same place
/// twice in a row records it once, and the list is capped so a long session cannot grow it without end.
public struct NavigationBackStack<Place: Equatable>: Equatable {
    public private(set) var places: [Place] = []
    public let limit: Int
    public init(limit: Int = 40) { self.limit = limit }

    public var isEmpty: Bool { places.isEmpty }
    /// Where Back would go.
    public var top: Place? { places.last }

    public mutating func push(_ place: Place) {
        if places.last == place { return }
        places.append(place)
        if places.count > limit { places.removeFirst(places.count - limit) }
    }

    public mutating func pop() -> Place? { places.popLast() }
    public mutating func clear() { places.removeAll() }
}
