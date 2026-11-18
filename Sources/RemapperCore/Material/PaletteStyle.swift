import Foundation

/// How much colour the Material palette carries (the setting `computer.appearance.paletteStyle`, Mac only). One choice picks one
/// `MaterialVariant`, which `MaterialScheme.make` turns into every colour role. The choice is one of two fixed values (quantised),
/// stored on its own (flat), and nothing is stored while it is the default.
public enum PaletteStyle: String, Codable, CaseIterable, Sendable {
    /// Bold: the primary palette keeps the seed's own chroma, at least 48 (Material's baseline look). The default.
    case vivid
    /// Calm: Google's TonalSpot, the default Material You theme on Android. A less saturated accent (primary chroma 36 against at least 48); its greys carry slightly more tint of the colour (chroma 6 against 4), not less.
    case soft

    /// What a missing or unrecognised value means.
    public static let `default`: PaletteStyle = .vivid

    /// The palette rule this choice uses.
    public var variant: MaterialVariant {
        switch self {
        case .vivid: return .vivid
        case .soft: return .tonalSpot
        }
    }

    /// A value that is not one of the two, or is missing, is the default rather than an error, so a settings file from a newer or older
    /// Perch still opens.
    public init(tolerant raw: String?) {
        self = raw.flatMap(PaletteStyle.init(rawValue:)) ?? .default
    }

    public init(from decoder: Decoder) throws {
        let raw = try? decoder.singleValueContainer().decode(String.self)
        self.init(tolerant: raw)
    }

    /// What to keep in the app's defaults for this choice: nothing at all (nil, so the key is removed) while it is the default, so a Mac
    /// that never chose one has no trace of the setting and a later change of default reaches it.
    public var storedValue: String? { self == .default ? nil : rawValue }
}

extension MaterialScheme {
    /// The scheme the app's theme shows for its five inputs: the seed, the Mac's accent colour (nil when unknown), light or dark,
    /// Increase Contrast, and the palette style.
    public static func make(seed: ColourSeed, systemAccent: DesignColour?, dark: Bool, increaseContrast: Bool, style: PaletteStyle) -> MaterialScheme {
        make(seed: seed, systemAccent: systemAccent, dark: dark, increaseContrast: increaseContrast, variant: style.variant)
    }
}
