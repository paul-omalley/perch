// How Perch's existing text styles (the names SwiftUI's Font.TextStyle has, which `perchFont` takes at 467 call sites) map onto the Material 3
// type scale, and which typeface a saved interface-font choice means. Both are pure so they can be tested without a window.

/// The Material role a text style takes. The role sets size and weight only; the typeface comes from the interface font setting.
public enum MaterialTypeMapping {
    public struct Entry: Equatable, Sendable {
        public let role: MaterialTypeRole
        /// Whether the role's emphasised weight is used.
        public let emphasised: Bool
    }

    /// The role for a text style, by its SwiftUI name: largeTitle, title, title2, title3, headline, body, callout, subheadline,
    /// footnote, caption or caption2. Any other name takes the smallest body role, as the old scale did.
    ///
    ///     largeTitle  headlineMedium   28
    ///     title       headlineSmall    24
    ///     title2      titleLarge       22
    ///     title3      titleMedium      16
    ///     headline    titleSmall       14, emphasised
    ///     body        bodyMedium       14
    ///     callout, subheadline, footnote, caption, caption2: bodySmall, 12
    ///
    /// Every size is at least 12 points (bodySmall is 12 in the Material scale, and the others are larger).
    public static func role(forTextStyleNamed name: String) -> Entry {
        switch name {
        case "largeTitle": return Entry(role: .headlineMedium, emphasised: false)
        case "title": return Entry(role: .headlineSmall, emphasised: false)
        case "title2": return Entry(role: .titleLarge, emphasised: false)
        case "title3": return Entry(role: .titleMedium, emphasised: false)
        case "headline": return Entry(role: .titleSmall, emphasised: true)
        case "body": return Entry(role: .bodyMedium, emphasised: false)
        default: return Entry(role: .bodySmall, emphasised: false)      // callout, subheadline, footnote, caption, caption2
        }
    }
}

/// The typeface an interface-font choice resolves to.
public enum InterfaceFontFace: Hashable, Sendable {
    /// Roboto Flex, the bundled Material face (falls back to San Francisco if the file could not be loaded).
    case robotoFlex
    /// San Francisco, the Mac's own.
    case sanFrancisco
    /// San Francisco with soft corners.
    case sanFranciscoRounded
    /// A named family: an installed one (Avenir Next, Helvetica Neue) or a bundled one (Inter and the rest).
    case family(String)
}

/// Resolves the value saved under `interfaceFont` (and set through `computer.appearance.interfaceFont`) to a typeface.
///
/// "system" has always been the saved value for "the default", and it still is: it now resolves to Roboto Flex. Every other value
/// that was ever saved means the same face as before. Two values are new: "robotoFlex" (Roboto Flex chosen on purpose) and
/// "sanFrancisco" (San Francisco chosen on purpose, which is how someone who wants it keeps it). An empty, missing or unknown value is the default.
public enum InterfaceFontResolution {
    /// The saved value that means "the default".
    public static let defaultStoredValue = "system"

    /// The families by saved value, for the choices that name a family.
    public static let families: [String: String] = [
        "avenirNext": "Avenir Next",
        "helveticaNeue": "Helvetica Neue",
        "inter": "Inter",
        "geist": "Geist",
        "manrope": "Manrope",
        "dmSans": "DM Sans",
        "jakarta": "Plus Jakarta Sans",
        "allo": "Allo",
    ]

    /// The font files each bundled family ships in Resources/Fonts (the variable faces are one file; Allo is static, one file per weight).
    /// Allo's four are the weights the type scale and the picker ask for: Regular (400), Medium (500), SemiBold (600) and Bold (700).
    /// Perch never asks for italic, so there is no Oblique; the Mono family is not used.
    public static let bundledFiles: [String: [String]] = [
        "inter": ["Inter.ttf"],
        "geist": ["Geist.ttf"],
        "manrope": ["Manrope.ttf"],
        "dmSans": ["DMSans.ttf"],
        "jakarta": ["PlusJakartaSans.ttf"],
        "allo": ["Allo-Regular.otf", "Allo-Medium.otf", "Allo-SemiBold.otf", "Allo-Bold.otf"],
    ]

    /// The file extensions of the bundled fonts, so the launch code and the build script pick up each kind.
    public static let bundledFontExtensions = ["ttf", "otf"]

    public static func face(forStoredValue value: String?) -> InterfaceFontFace {
        switch value ?? defaultStoredValue {
        case "robotoFlex", "system": return .robotoFlex
        case "sanFrancisco": return .sanFrancisco
        case "rounded": return .sanFranciscoRounded
        case let other: return families[other].map(InterfaceFontFace.family) ?? .robotoFlex
        }
    }
}

/// The one-time step that keeps an explicit "System" choice as San Francisco when the default becomes Roboto Flex.
///
/// Before Roboto Flex, `interfaceFont` was never written until `selected` was assigned: a click in the picker (even on the card that was
/// already highlighted) or a write through the settings API. So a saved "system" means the person acted, and an absent key means the
/// default. Once this build has run on a Mac the flag is set, and from then on "system" means "the default" again (an API write of it
/// must not be converted). The flag is set on the first launch whatever the stored value was.
public enum InterfaceFontMigration {
    /// The `UserDefaults` flag that records the step has run.
    public static let flagKey = "interfaceFontMigratedToRobotoFlexDefault"

    /// The stored value and flag to leave behind. `stored` is nil when the key is absent.
    public static func migrate(stored: String?, alreadyMigrated: Bool) -> (stored: String?, migrated: Bool) {
        if !alreadyMigrated, stored == InterfaceFontResolution.defaultStoredValue { return ("sanFrancisco", true) }
        return (stored, true)
    }
}

/// What identifies one built interface font: the typeface, the size and the numeric weight. Two requests with the same key get the same font,
/// so a font is built once. Weights are held to the weight axis (100 to 1000) and sizes to a quarter point.
public struct MaterialFontKey: Hashable, Sendable {
    public let face: InterfaceFontFace
    public let quarterPoints: Int
    public let weight: Int

    public init(face: InterfaceFontFace, size: Double, weight: Int) {
        self.face = face
        self.quarterPoints = Int((size * 4).rounded())
        self.weight = min(max(weight, 100), 1000)
    }
}
