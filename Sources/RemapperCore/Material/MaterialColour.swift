import Foundation

// Material 3 colour roles and scheme generation from one seed colour, in light and dark, at three contrast levels.
//
// Sources (read 2026-11-18):
//   - Roles and their meaning: m3.material.io/styles/color/roles, and the role list in the Material Expressive skill's
//     references/design-foundations.md (github.com/asimawdah/material-expressive-skill).
//   - Palettes from the seed: material-color-utilities palettes/core_palette.ts, CorePalette.of (the non-content rule
//     that produced the published M3 baseline scheme): primary keeps the seed hue at chroma max(48, seed chroma),
//     secondary chroma 16, tertiary the hue turned 60 degrees at chroma 24, neutral chroma 4, neutral variant chroma 8,
//     error hue 25 chroma 84.
//   - Role tones, contrast curves and container pairs: material-color-utilities dynamiccolor/color_spec_2021.ts
//     (DynamicScheme's default spec) and the 2021 tone calculation in dynamiccolor/dynamic_color.ts
//     (ColorCalculationDelegateImpl2021.getTone), contrast_curve.ts and tone_delta_pair.ts.
//     Repository github.com/material-foundation/material-color-utilities, main at commit f242efc, 2026-11-16.
//   - Contrast levels: material-color-utilities uses -1 (reduced), 0 (standard), 0.5 (medium) and 1 (high); Perch uses
//     the last three and maps them to macOS Increase Contrast.
// MaterialColourTests checks every role, for five seeds in all six schemes, against Google's npm package
// @material/material-color-utilities 0.4.0, and the #6750A4 scheme against Material Web's published baseline tokens
// (tokens/versions/v0_192), which an earlier generator produced and which differ by a step or two in some channels.
//
// The HCT colour space and tonal palettes this builds on are in MaterialHCT.swift.

/// Every Material 3 colour role Perch uses.
public enum MaterialRole: CaseIterable, Hashable, Sendable {
    case primary, onPrimary, primaryContainer, onPrimaryContainer
    case secondary, onSecondary, secondaryContainer, onSecondaryContainer
    case tertiary, onTertiary, tertiaryContainer, onTertiaryContainer
    case error, onError, errorContainer, onErrorContainer
    case surface, onSurface, surfaceVariant, onSurfaceVariant
    case surfaceDim, surfaceBright
    case surfaceContainerLowest, surfaceContainerLow, surfaceContainer, surfaceContainerHigh, surfaceContainerHighest
    case outline, outlineVariant
    case inverseSurface, inverseOnSurface, inversePrimary
    case scrim, shadow
}

/// Material's contrast levels. Medium and high push on-colours and outlines further from what they sit on.
public enum MaterialContrast: Hashable, Sendable {
    case standard, medium, high

    /// The contrast level number material-color-utilities uses for this level.
    var level: Double {
        switch self {
        case .standard: return 0
        case .medium: return 0.5
        case .high: return 1
        }
    }
}

/// A full set of colour roles generated from one seed.
public struct MaterialScheme: Equatable, Sendable {
    private let colours: [MaterialRole: DesignColour]

    public subscript(_ role: MaterialRole) -> DesignColour { colours[role]! }

    public static func make(seed: DesignColour, dark: Bool, contrast: MaterialContrast) -> MaterialScheme {
        let resolver = MaterialSchemeResolver(seed: seed.argb, dark: dark, contrastLevel: contrast.level)
        var colours: [MaterialRole: DesignColour] = [:]
        for role in MaterialRole.allCases { colours[role] = DesignColour(hex: resolver.argb(role) & 0xFF_FFFF) }
        return MaterialScheme(colours: colours)
    }
}

extension DesignColour {
    /// Opaque `0xFFRRGGBB`, each channel rounded to 8 bits.
    var argb: UInt32 {
        func byte(_ v: Double) -> Int { Int((MaterialMaths.clamp(0, 1, v) * 255).rounded()) }
        return MaterialMaths.argb(r: byte(r), g: byte(g), b: byte(b))
    }
}

// MARK: - Scheme rules (color_spec_2021.ts)

/// A contrast ratio that rises with the contrast level: reduced, standard, medium, high (contrast_curve.ts).
struct MaterialContrastCurve {
    let low: Double, normal: Double, medium: Double, high: Double

    init(_ low: Double, _ normal: Double, _ medium: Double, _ high: Double) {
        self.low = low; self.normal = normal; self.medium = medium; self.high = high
    }

    func value(at level: Double) -> Double {
        if level <= -1 { return low }
        if level < 0 { return MaterialMaths.lerp(low, normal, level + 1) }
        if level < 0.5 { return MaterialMaths.lerp(normal, medium, level / 0.5) }
        if level < 1 { return MaterialMaths.lerp(medium, high, (level - 0.5) / 0.5) }
        return high
    }
}

enum MaterialPaletteName { case primary, secondary, tertiary, neutral, neutralVariant, error }

/// How one role finds its tone: a starting tone, and optionally a background it must contrast with and a container it
/// must stay 10 tones from (dynamic_color.ts's DynamicColor fields).
struct MaterialRoleRule {
    var palette: MaterialPaletteName
    var tone: (_ dark: Bool, _ level: Double) -> Double
    var isBackground = false
    var background: ((_ dark: Bool) -> MaterialRole)? = nil
    var contrastCurve: MaterialContrastCurve? = nil
    /// The container and accent roles of a tone delta pair ("nearer" polarity, delta 10, not kept together).
    var deltaPair: (container: MaterialRole, accent: MaterialRole)? = nil
}

extension MaterialRole {
    /// The 2021 spec rule for this role, with the fidelity and monochrome branches left out (Perch uses neither).
    var rule: MaterialRoleRule {
        let highestSurface: (Bool) -> MaterialRole = { $0 ? .surfaceBright : .surfaceDim }
        let accentCurve = MaterialContrastCurve(3, 4.5, 7, 7)
        let onAccentCurve = MaterialContrastCurve(4.5, 7, 11, 21)
        let containerCurve = MaterialContrastCurve(1, 1, 3, 4.5)
        let onContainerCurve = MaterialContrastCurve(3, 4.5, 7, 11)
        func fixed(_ dark: Double, _ light: Double) -> (Bool, Double) -> Double { { isDark, _ in isDark ? dark : light } }
        func curved(_ dark: MaterialContrastCurve?, _ light: MaterialContrastCurve?, _ darkTone: Double = 0, _ lightTone: Double = 0)
            -> (Bool, Double) -> Double {
            { isDark, level in isDark ? (dark?.value(at: level) ?? darkTone) : (light?.value(at: level) ?? lightTone) }
        }
        func accent(_ p: MaterialPaletteName, _ container: MaterialRole, _ me: MaterialRole) -> MaterialRoleRule {
            MaterialRoleRule(palette: p, tone: fixed(80, 40), isBackground: true, background: highestSurface,
                             contrastCurve: accentCurve, deltaPair: (container, me))
        }
        func onAccent(_ p: MaterialPaletteName, _ on: MaterialRole) -> MaterialRoleRule {
            MaterialRoleRule(palette: p, tone: fixed(20, 100), background: { _ in on }, contrastCurve: onAccentCurve)
        }
        func container(_ p: MaterialPaletteName, _ accent: MaterialRole) -> MaterialRoleRule {
            MaterialRoleRule(palette: p, tone: fixed(30, 90), isBackground: true, background: highestSurface,
                             contrastCurve: containerCurve, deltaPair: (self, accent))
        }
        func onContainer(_ p: MaterialPaletteName, _ on: MaterialRole) -> MaterialRoleRule {
            MaterialRoleRule(palette: p, tone: fixed(90, 30), background: { _ in on }, contrastCurve: onContainerCurve)
        }
        func surfaceTone(_ tone: @escaping (Bool, Double) -> Double) -> MaterialRoleRule {
            MaterialRoleRule(palette: .neutral, tone: tone, isBackground: true)
        }

        switch self {
        case .primary: return accent(.primary, .primaryContainer, self)
        case .onPrimary: return onAccent(.primary, .primary)
        case .primaryContainer: return container(.primary, .primary)
        case .onPrimaryContainer: return onContainer(.primary, .primaryContainer)
        case .secondary: return accent(.secondary, .secondaryContainer, self)
        case .onSecondary: return onAccent(.secondary, .secondary)
        case .secondaryContainer: return container(.secondary, .secondary)
        case .onSecondaryContainer: return onContainer(.secondary, .secondaryContainer)
        case .tertiary: return accent(.tertiary, .tertiaryContainer, self)
        case .onTertiary: return onAccent(.tertiary, .tertiary)
        case .tertiaryContainer: return container(.tertiary, .tertiary)
        case .onTertiaryContainer: return onContainer(.tertiary, .tertiaryContainer)
        case .error: return accent(.error, .errorContainer, self)
        case .onError: return onAccent(.error, .error)
        case .errorContainer: return container(.error, .error)
        case .onErrorContainer: return onContainer(.error, .errorContainer)

        case .surface: return surfaceTone(fixed(6, 98))
        case .surfaceDim: return surfaceTone(curved(nil, MaterialContrastCurve(87, 87, 80, 75), 6))
        case .surfaceBright: return surfaceTone(curved(MaterialContrastCurve(24, 24, 29, 34), nil, 0, 98))
        case .surfaceContainerLowest: return surfaceTone(curved(MaterialContrastCurve(4, 4, 2, 0), nil, 0, 100))
        case .surfaceContainerLow:
            return surfaceTone(curved(MaterialContrastCurve(10, 10, 11, 12), MaterialContrastCurve(96, 96, 96, 95)))
        case .surfaceContainer:
            return surfaceTone(curved(MaterialContrastCurve(12, 12, 16, 20), MaterialContrastCurve(94, 94, 92, 90)))
        case .surfaceContainerHigh:
            return surfaceTone(curved(MaterialContrastCurve(17, 17, 21, 25), MaterialContrastCurve(92, 92, 88, 85)))
        case .surfaceContainerHighest:
            return surfaceTone(curved(MaterialContrastCurve(22, 22, 26, 30), MaterialContrastCurve(90, 90, 84, 80)))
        case .onSurface:
            return MaterialRoleRule(palette: .neutral, tone: fixed(90, 10), background: highestSurface,
                                    contrastCurve: MaterialContrastCurve(4.5, 7, 11, 21))
        case .surfaceVariant:
            return MaterialRoleRule(palette: .neutralVariant, tone: fixed(30, 90), isBackground: true)
        case .onSurfaceVariant:
            return MaterialRoleRule(palette: .neutralVariant, tone: fixed(80, 30), background: highestSurface,
                                    contrastCurve: MaterialContrastCurve(3, 4.5, 7, 11))
        case .outline:
            return MaterialRoleRule(palette: .neutralVariant, tone: fixed(60, 50), background: highestSurface,
                                    contrastCurve: MaterialContrastCurve(1.5, 3, 4.5, 7))
        case .outlineVariant:
            return MaterialRoleRule(palette: .neutralVariant, tone: fixed(30, 80), background: highestSurface,
                                    contrastCurve: MaterialContrastCurve(1, 1, 3, 4.5))
        case .inverseSurface: return surfaceTone(fixed(90, 20))
        case .inverseOnSurface:
            return MaterialRoleRule(palette: .neutral, tone: fixed(20, 95), background: { _ in .inverseSurface },
                                    contrastCurve: MaterialContrastCurve(4.5, 7, 11, 21))
        case .inversePrimary:
            return MaterialRoleRule(palette: .primary, tone: fixed(40, 80), background: { _ in .inverseSurface },
                                    contrastCurve: MaterialContrastCurve(3, 4.5, 7, 7))
        case .scrim, .shadow: return MaterialRoleRule(palette: .neutral, tone: { _, _ in 0 })
        }
    }
}

// MARK: - Tone calculation (dynamic_color.ts, ColorCalculationDelegateImpl2021)

/// Resolves each role's tone for one seed, mode and contrast level. A class so tones can be memoised while resolving.
final class MaterialSchemeResolver {
    let dark: Bool
    let contrastLevel: Double
    private let palettes: [MaterialPaletteName: MaterialTonalPalette]
    private var tones: [MaterialRole: Double] = [:]

    init(seed: UInt32, dark: Bool, contrastLevel: Double) {
        self.dark = dark
        self.contrastLevel = contrastLevel
        let hct = MaterialHct(argb: seed)
        palettes = [
            .primary: MaterialTonalPalette(hue: hct.hue, chroma: max(48, hct.chroma)),
            .secondary: MaterialTonalPalette(hue: hct.hue, chroma: 16),
            .tertiary: MaterialTonalPalette(hue: MaterialMaths.sanitizeDegrees(hct.hue + 60), chroma: 24),
            .neutral: MaterialTonalPalette(hue: hct.hue, chroma: 4),
            .neutralVariant: MaterialTonalPalette(hue: hct.hue, chroma: 8),
            .error: MaterialTonalPalette(hue: 25, chroma: 84),
        ]
    }

    func argb(_ role: MaterialRole) -> UInt32 { palettes[role.rule.palette]!.argb(tone: tone(role)) }

    func tone(_ role: MaterialRole) -> Double {
        if let cached = tones[role] { return cached }
        let answer = computeTone(role)
        tones[role] = answer
        return answer
    }

    private func computeTone(_ role: MaterialRole) -> Double {
        let rule = role.rule
        let decreasingContrast = contrastLevel < 0

        if let pair = rule.deltaPair {
            // "nearer" polarity: the container is the nearer role, the accent the farther one; they keep 10 tones apart.
            let nearer = pair.container.rule, farther = pair.accent.rule
            let delta = 10.0
            let expansionDir: Double = dark ? 1 : -1
            var nTone = nearer.tone(dark, contrastLevel)
            var fTone = farther.tone(dark, contrastLevel)

            if let background = rule.background, let nCurve = nearer.contrastCurve, let fCurve = farther.contrastCurve {
                let bgTone = tone(background(dark))
                let nContrast = nCurve.value(at: contrastLevel), fContrast = fCurve.value(at: contrastLevel)
                if MaterialToneContrast.ratio(bgTone, nTone) < nContrast { nTone = Self.foregroundTone(bgTone, nContrast) }
                if MaterialToneContrast.ratio(bgTone, fTone) < fContrast { fTone = Self.foregroundTone(bgTone, fContrast) }
                if decreasingContrast {
                    nTone = Self.foregroundTone(bgTone, nContrast)
                    fTone = Self.foregroundTone(bgTone, fContrast)
                }
            }

            if (fTone - nTone) * expansionDir < delta {
                fTone = MaterialMaths.clamp(0, 100, nTone + delta * expansionDir)
                if (fTone - nTone) * expansionDir < delta {
                    nTone = MaterialMaths.clamp(0, 100, fTone - delta * expansionDir)
                }
            }

            // Avoid tones 50 to 59, where neither black nor white text reads well.
            if 50 <= nTone && nTone < 60 {
                if expansionDir > 0 {
                    nTone = 60; fTone = max(fTone, nTone + delta * expansionDir)
                } else {
                    nTone = 49; fTone = min(fTone, nTone + delta * expansionDir)
                }
            } else if 50 <= fTone && fTone < 60 {
                fTone = expansionDir > 0 ? 60 : 49  // stayTogether is false for every 2021 pair
            }

            return role == pair.container ? nTone : fTone
        }

        var answer = rule.tone(dark, contrastLevel)
        guard let background = rule.background, let curve = rule.contrastCurve else { return answer }

        let bgTone = tone(background(dark))
        let desiredRatio = curve.value(at: contrastLevel)
        if MaterialToneContrast.ratio(bgTone, answer) < desiredRatio { answer = Self.foregroundTone(bgTone, desiredRatio) }
        if decreasingContrast { answer = Self.foregroundTone(bgTone, desiredRatio) }
        if rule.isBackground && 50 <= answer && answer < 60 {
            answer = MaterialToneContrast.ratio(49, bgTone) >= desiredRatio ? 49 : 60
        }
        // No 2021 role used here has a second background, so the secondBackground step is not needed.
        return answer
    }

    /// The tone nearest the background that reaches `ratio`, preferring light text on darker backgrounds.
    static func foregroundTone(_ bgTone: Double, _ ratio: Double) -> Double {
        let lighterTone = MaterialToneContrast.lighterUnsafe(bgTone, ratio)
        let darkerTone = MaterialToneContrast.darkerUnsafe(bgTone, ratio)
        let lighterRatio = MaterialToneContrast.ratio(lighterTone, bgTone)
        let darkerRatio = MaterialToneContrast.ratio(darkerTone, bgTone)
        if tonePrefersLightForeground(bgTone) {
            let negligible = abs(lighterRatio - darkerRatio) < 0.1 && lighterRatio < ratio && darkerRatio < ratio
            return lighterRatio >= ratio || lighterRatio >= darkerRatio || negligible ? lighterTone : darkerTone
        }
        return darkerRatio >= ratio || darkerRatio >= lighterRatio ? darkerTone : lighterTone
    }

    static func tonePrefersLightForeground(_ tone: Double) -> Bool { tone.rounded() < 60 }
}
