import AppKit
import CoreText
import RemapperCore
import SwiftUI

/// Roboto Flex, the Material typeface, and the fonts the Material type scale is drawn in.
///
/// Roboto Flex is one variable font file (Resources/Fonts/RobotoFlex-VariableFont.ttf, SIL Open Font License 1.1, from
/// github.com/googlefonts/roboto-flex; the licence is docs/third-party/roboto-flex-OFL.txt). scripts/build-app.sh copies every
/// Resources/Fonts/*.ttf into the app, and `register()` makes this one available to the process. If it cannot be loaded, the
/// text is drawn in San Francisco and Perch carries on.
///
/// Of the font's axes (opsz, wght, GRAD, wdth, slnt and the parametric ones) only wght is set. Optical size is left to CoreText,
/// which sets it from the point size, and grade, width and slant stay at their defaults.
enum MaterialFonts {
    /// The file name in Resources/Fonts.
    static let fileName = "RobotoFlex-VariableFont"
    static let fileExtension = "ttf"
    /// The family name the font registers under.
    static let family = "Roboto Flex"

    /// Whether Roboto Flex was loaded and can be used. False until `register()` has succeeded.
    private(set) static var isAvailable = false

    /// The weight axis tag, 'wght'.
    private static let weightAxis = 0x7767_6874 as CFNumber
    /// The weight axis runs 100 to 1000 in this font.
    private static let weightRange: ClosedRange<CGFloat> = 100...1000

    /// Register Roboto Flex for this process. Call once at launch. Returns whether it is available afterwards.
    /// A failure is logged and means San Francisco is used instead; it never throws or crashes.
    @discardableResult
    static func register() -> Bool {
        register(from: Bundle.main.url(forResource: fileName, withExtension: fileExtension))
    }

    /// `register()` with the file given (nil when the bundle does not have one). Separate so a failure can be tried without touching files.
    @discardableResult
    static func register(from url: URL?) -> Bool {
        isAvailable = false
        clearCache()      // fonts built for the old state (Roboto Flex or its San Francisco stand-in) are no longer right
        guard let url else {
            Log.info("Roboto Flex is not in the app (\(fileName).\(fileExtension)); using San Francisco")
            return false
        }
        var error: Unmanaged<CFError>?
        let registered = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        let failure = error?.takeRetainedValue()
        // Registering a file that is already registered is not a failure.
        let alreadyThere = failure.map { CFErrorGetCode($0) == CTFontManagerError.alreadyRegistered.rawValue } ?? false
        guard registered || alreadyThere else {
            Log.info("could not register Roboto Flex from \(url.lastPathComponent): \(failure?.localizedDescription ?? "unknown"); using San Francisco")
            return false
        }
        // Check the name resolves to this font and that it has a weight axis, so a wrong or damaged file does not end up half in use.
        let probe = CTFontCreateWithName(family as CFString, 14, nil)
        let axes = (CTFontCopyVariationAxes(probe) as? [[String: Any]]) ?? []
        let hasWeight = axes.contains { ($0[kCTFontVariationAxisIdentifierKey as String] as? Int) == 0x7767_6874 }
        guard CTFontCopyFamilyName(probe) as String == family, hasWeight else {
            Log.info("\(url.lastPathComponent) registered but is not a usable Roboto Flex (no \(family) family with a weight axis); using San Francisco")
            return false
        }
        isAvailable = true
        return true
    }

    // MARK: Cache

    /// Fonts already built, by face, size and weight. A CTFont costs about 60 microseconds to build and `perchFont` runs it for every
    /// text view each time a view body is evaluated, so each distinct font is built once. Only a handful of combinations exist (the type
    /// scale's sizes and weights in one face), so it stays tiny and is never trimmed.
    ///
    /// Guarded by a lock, not the main actor: the builders are plain functions called from view bodies and from nonisolated helpers
    /// (`sample`, `font(size:weight:)`), and a dictionary read under an uncontended lock is far cheaper than a font build.
    /// The face is part of the key, so choosing another interface font needs no invalidation; `register(from:)` clears it because the
    /// Roboto Flex entry means something different once the font is (or is no longer) available.
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [MaterialFontKey: Font] = [:]

    private static func clearCache() {
        cacheLock.lock(); defer { cacheLock.unlock() }
        cache.removeAll()
    }

    /// The font for a key, building it with `build` the first time. Building happens outside the lock (two threads may both build; the same font results).
    static func cachedFont(_ key: MaterialFontKey, build: () -> Font) -> Font {
        cacheLock.lock()
        let hit = cache[key]
        cacheLock.unlock()
        if let hit { return hit }
        let font = build()
        cacheLock.lock(); cache[key] = font; cacheLock.unlock()
        return font
    }

    /// How many fonts are cached (for tests and the log).
    static var cachedCount: Int { cacheLock.lock(); defer { cacheLock.unlock() }; return cache.count }

    /// Roboto Flex at a size and a numeric weight (400 regular, 500 medium, 700 bold), or nil when it is not available.
    static func robotoFlex(size: CGFloat, weight: Int) -> Font? {
        guard isAvailable else { return nil }
        let base = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: family,
            kCTFontSizeAttribute: size,
        ] as CFDictionary)
        let weighted = CTFontDescriptorCreateCopyWithVariation(base, weightAxis, min(max(CGFloat(weight), weightRange.lowerBound), weightRange.upperBound))
        return Font(CTFontCreateWithFontDescriptor(weighted, size, nil))
    }
}

// MARK: - Material fonts

extension InterfaceFont {
    /// The font for a Material type role in this typeface. The role sets size and weight; the typeface is this one. A `weight`
    /// overrides the role's own (a numeric weight: 400 regular, 500 medium, 700 bold). Sizes are never below 12 points.
    ///
    /// `step` is the text size the view is asked to show: the size is scaled by `PerchTypeScale` (bounded, never below 12 points). The default,
    /// `.standard`, is the role's own size. This is the one place every Material and `perchFont` text size passes through.
    func materialFont(_ role: MaterialTypeRole, emphasised: Bool = false, weight: Int? = nil, step: PerchTextStep = .standard) -> Font {
        let style = MaterialTextStyle.style(role, emphasised: emphasised)
        return font(size: style.size, weight: weight ?? style.weight, step: step)
    }

    /// A font at a size and a numeric weight in this typeface, at a text size step (scaled by `PerchTypeScale`).
    func font(size: CGFloat, weight: Int, step: PerchTextStep = .standard) -> Font {
        let scaled = CGFloat(PerchTypeScale.size(base: Double(size), step: step))
        return MaterialFonts.cachedFont(MaterialFontKey(face: face, size: Double(scaled), weight: weight)) {
            buildFont(size: scaled, weight: weight)
        }
    }

    private func buildFont(size: CGFloat, weight: Int) -> Font {
        let swiftUIWeight = Self.weight(fromNumeric: weight)
        switch face {
        case .robotoFlex:
            // Roboto Flex, or San Francisco when the file could not be loaded.
            return MaterialFonts.robotoFlex(size: size, weight: weight) ?? .system(size: size, weight: swiftUIWeight)
        case .sanFrancisco: return .system(size: size, weight: swiftUIWeight)
        case .sanFranciscoRounded: return .system(size: size, weight: swiftUIWeight, design: .rounded)
        case .family(let name): return Font.custom(name, size: size).weight(swiftUIWeight)
        }
    }

    /// The numeric weight (100 to 900) of a SwiftUI weight.
    static func numericWeight(_ weight: Font.Weight) -> Int {
        switch weight {
        case .ultraLight: return 100
        case .thin: return 200
        case .light: return 300
        case .regular: return 400
        case .medium: return 500
        case .semibold: return 600
        case .bold: return 700
        case .heavy: return 800
        case .black: return 900
        default: return 400
        }
    }

    /// The SwiftUI weight nearest a numeric one.
    static func weight(fromNumeric value: Int) -> Font.Weight {
        switch value {
        case ..<150: return .ultraLight
        case ..<250: return .thin
        case ..<350: return .light
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        case ..<750: return .bold
        case ..<850: return .heavy
        default: return .black
        }
    }
}

/// The font for a Material type role in the typeface the person chose in Settings (Roboto Flex unless they picked another).
/// Use `interfaceFont.materialFont(...)` where the chosen font comes from the environment; this reads the saved choice.
@MainActor
func materialFont(_ role: MaterialTypeRole, emphasised: Bool = false) -> Font {
    InterfaceFontStore.shared.selected.materialFont(role, emphasised: emphasised)
}
