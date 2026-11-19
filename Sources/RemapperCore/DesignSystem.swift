import Foundation

// The numbers behind Perch's look, kept apart from SwiftUI so they can be tested. On the Mac the colours, shapes, type and springs
// are Material 3 Expressive tokens (RemapperCore/Material); this file says which of them the shared helpers in Design.swift and
// Motion.swift use, and holds contrast, the state layers and the back stack. The Windows app's values are docs/design-system-classic.md.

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

// MARK: - What the Perch helpers mean in Material

/// The Material roles behind the Mac's shared look helpers (`Color.perchSecondary`, `perchCard`, `perchFloatingSurface` and the rest in
/// Design.swift). The helpers kept their names when the Mac moved to Material 3 Expressive; this is what each one now draws, kept
/// here so the mapping is written down once and the contrast of every pair the app draws is tested (DesignSystemTests).
public enum PerchRoles {
    /// Primary text, and the default foreground of every window.
    public static let primaryText: MaterialRole = .onSurface
    /// Secondary text (`Color.perchSecondary`): captions, state lines, helper text.
    public static let secondaryText: MaterialRole = .onSurfaceVariant
    /// Tertiary text (`Color.perchTertiary`). The same role as secondary text: Material has one quiet text colour, and `outline`
    /// is for borders, not text. A call site that needs a quieter line uses a smaller size or a lighter weight, not a fainter colour.
    public static let tertiaryText: MaterialRole = .onSurfaceVariant
    /// The window behind every page.
    public static let window: MaterialRole = .surface
    /// A card (`perchCard`, `perchCardSurface`).
    public static let card: MaterialRole = .surfaceContainer
    /// The corner a card has unless its caller asks for another.
    public static let cardCorner: MaterialCorner = .large
    /// A solid raised surface (surface-container-high). No helper draws it on its own now; it stays in `textSurfaces` so text is held to it.
    public static let solidSurface: MaterialRole = .surfaceContainerHigh
    /// A floating surface (`perchFloatingSurface`, once the translucent `perchMaterial`): a toast, the search palette, a value being typed. Solid.
    public static let floating: MaterialRole = .surfaceContainerHigh
    /// A sheet's background: Material's dialog container (what `materialNativeSheet` paints a native sheet window with).
    public static let sheet: MaterialRole = .surfaceContainerHigh
    /// The accent: links, the back button, and the tint of system controls.
    public static let accent: MaterialRole = .primary
    /// The keyboard focus ring.
    public static let focusRing: MaterialRole = .secondary
    /// The edge a card or floating surface gets with Increase Contrast on. Without it, cards have no edge.
    public static let strongEdge: MaterialRole = .outline
    /// The quiet edge a floating surface keeps at standard contrast, so it stays apart from the page under it.
    public static let quietEdge: MaterialRole = .outlineVariant
    /// Text that reports a failure.
    public static let errorText: MaterialRole = .error

    /// Every surface the helpers draw text on, so a test can hold each text colour to each of them.
    public static let textSurfaces: [MaterialRole] = [window, card, solidSurface, floating, sheet]
}

/// Material's state layers: a wash of the content colour over a control's container while it is hovered, focused or pressed.
///
/// Source (read 2026-11-18): Material Web design tokens, md.sys.state.*: github.com/material-components/material-web,
/// tokens/versions/latest/sass/_md-sys-state.scss (file last changed in commit 763a973, 2026-04-06): hover 0.08, focus 0.1,
/// pressed 0.1, dragged 0.16. The focus indicator is _md-sys-state-focus-indicator.scss in the same folder: 3 thick, 2 outside.
public enum MaterialStateLayer {
    public static let hover = 0.08
    public static let focus = 0.10
    public static let pressed = 0.10
    public static let dragged = 0.16

    /// The focus ring's thickness and how far outside the control it sits, in points.
    public static let focusRingThickness = 3.0
    public static let focusRingOffset = 2.0

    /// The layer for a control's state. One layer is drawn, never a stack: pressed wins over focus, and focus over hover.
    public static func opacity(hovered: Bool, focused: Bool, pressed: Bool) -> Double {
        if pressed { return Self.pressed }
        if focused { return focus }
        if hovered { return hover }
        return 0
    }

    /// What a container looks like with its state layer on: the content colour at `opacity` over it.
    public static func layered(_ content: DesignColour, over container: DesignColour, opacity: Double) -> DesignColour {
        DesignColour(r: content.r, g: content.g, b: content.b, a: opacity).over(container)
    }
}

/// The shape a pressed surface takes. Material 3 Expressive buttons go squarer while they are held and spring back on release;
/// this takes a corner one step down the Material corner scale (`MaterialCorner`), so a 16 point card is 12 under the finger
/// and an 8 point chip is 4. The step is Perch's rule; the radii are all tokens on the official scale.
public enum MaterialPressMorph {
    /// The fixed corners of the scale, smallest first (none and full are left out: none has nowhere to go, and full is not a fixed radius).
    static let steps: [CGFloat] = [MaterialCorner.extraSmall, .small, .medium, .large, .largeIncreased, .extraLarge,
                                   .extraLargeIncreased, .extraExtraLarge].map { $0.radius(forHeight: 0) }

    /// The corner a surface with `radius` takes while pressed: the largest step on the scale that is smaller than it, or the radius
    /// itself when nothing on the scale is smaller.
    public static func pressedRadius(for radius: CGFloat) -> CGFloat {
        steps.last { $0 < radius } ?? radius
    }
}

// MARK: - Motion

/// Which Material spring each of Perch's motions uses. Movement and shape (a tile settling, a group opening, a page sliding, a
/// press morph) use the spatial springs, which overshoot a little; colour and opacity (a hover, a fade, the release of a press)
/// use the effects springs, which never overshoot. The springs themselves are `MaterialSpring` (MaterialMotion.swift, from the
/// official Expressive motion tokens).
public enum PerchMotionTokens {
    /// Any change of state that moves something: a tile lit, a group opened, a row inserted, removed or moved, a sheet's content.
    public static let state: MaterialMotionToken = .defaultSpatial
    /// After a drag released with some speed: the fast spatial spring, the bounciest, because the hand threw it.
    public static let momentum: MaterialMotionToken = .fastSpatial
    /// Hover and the release of a press: a colour or opacity change, so an effects spring.
    public static let quick: MaterialMotionToken = .fastEffects
    /// A colour or opacity change that is not a hover: a state layer, a fade in or out.
    public static let effects: MaterialMotionToken = .defaultEffects
    /// Moving between pages.
    public static let page: MaterialMotionToken = .defaultSpatial
    /// A pressed surface changing shape.
    public static let morph: MaterialMotionToken = .fastSpatial
    /// With Reduce Motion on, movement becomes a cross-fade this long.
    public static let reducedFadeSeconds = 0.20
    /// How far the old page drifts toward the leading edge while the new one slides in, as a share of the page width.
    public static let pageParallax = 0.12
    /// How long a toast with an Undo stays.
    public static let undoSeconds = 10.0
    /// A working spinner shows for at least this long so it does not flicker.
    public static let minimumWorkingSeconds = 0.25
}

extension MaterialSpring {
    /// The spring as SwiftUI and Apple describe one: the response, in seconds, is the period of the undamped spring
    /// (2 pi over the square root of the stiffness, for the unit mass Material's springs assume).
    public var responseSeconds: Double { 2 * Double.pi / stiffness.squareRoot() }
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
