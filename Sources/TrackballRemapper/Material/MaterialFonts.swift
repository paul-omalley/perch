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
    func materialFont(_ role: MaterialTypeRole, emphasised: Bool = false, weight: Int? = nil) -> Font {
        let style = MaterialTextStyle.style(role, emphasised: emphasised)
        return font(size: style.size, weight: weight ?? style.weight)
    }

    /// A font at a size and a numeric weight in this typeface.
    func font(size: CGFloat, weight: Int) -> Font {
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
