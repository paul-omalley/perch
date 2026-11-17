import Foundation

/// The colour the whole Material look grows from (the setting `computer.appearance.colourSeed`, Mac only). One choice
/// picks one seed; `MaterialScheme.make` turns the seed into every colour role, in light and dark.
public enum ColourSeed: String, Codable, CaseIterable, Sendable {
    /// Perch's own green.
    case perchGreen
    /// The accent colour chosen in System Settings, so Perch follows it.
    case systemAccent
    case violet, ocean, amber, rose

    /// What a missing or unrecognised value means.
    public static let `default`: ColourSeed = .perchGreen

    /// A value that is not one of the six, or is missing, is the default rather than an error, so a settings file from a
    /// newer or older Perch still opens.
    public init(tolerant raw: String?) {
        self = raw.flatMap(ColourSeed.init(rawValue:)) ?? .default
    }

    public init(from decoder: Decoder) throws {
        let raw = try? decoder.singleValueContainer().decode(String.self)
        self.init(tolerant: raw)
    }

    /// `0xRRGGBB` for each fixed choice: Perch green, then the Appearance presets (violet is Material's own baseline seed,
    /// amber its Amber 500). `systemAccent` has none: it is whatever the Mac says it is.
    private var fixedHex: UInt32? {
        switch self {
        case .perchGreen: return 0x4BB04A
        case .systemAccent: return nil
        case .violet: return 0x6750A4
        case .ocean: return 0x006494
        case .amber: return 0xFFC107
        case .rose: return 0x984061
        }
    }

    /// The `0xRRGGBB` of every fixed choice, in `allCases` order without `systemAccent`. The scheme tests run over this
    /// list, so it is the one place the seed colours are written down.
    public static var presetSeedHexes: [UInt32] { allCases.compactMap(\.fixedHex) }

    /// The colour to build a scheme from. `systemAccent` is the Mac's accent colour, or Perch green when the accent is not
    /// known (nil). Always opaque: a seed's alpha means nothing to the scheme.
    public func seedColour(systemAccent accent: DesignColour?) -> DesignColour {
        if let hex = fixedHex { return DesignColour(hex: hex) }
        guard let accent else { return ColourSeed.perchGreen.seedColour(systemAccent: nil) }
        return DesignColour(r: accent.r, g: accent.g, b: accent.b)
    }
}

extension MaterialScheme {
    /// The scheme the app's theme shows for its four inputs: the chosen seed, the Mac's accent colour (nil when unknown),
    /// whether the app is drawing dark, and whether Increase Contrast is on. Increase Contrast selects the high level and
    /// everything else the standard one; the medium level stays available to `make(seed:dark:contrast:)` but is not
    /// chosen automatically.
    public static func make(seed: ColourSeed, systemAccent: DesignColour?, dark: Bool, increaseContrast: Bool,
                            variant: MaterialVariant = .vivid) -> MaterialScheme {
        make(seed: seed.seedColour(systemAccent: systemAccent), dark: dark, contrast: increaseContrast ? .high : .standard, variant: variant)
    }
}
