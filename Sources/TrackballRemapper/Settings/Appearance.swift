import AppKit
import RemapperCore
import SwiftUI

/// Light, dark, or follow the system. It is a preference of this Mac rather than part of the
/// button configuration, so it lives in the app's defaults.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    private static let key = "appearance"
    /// Set by a test flag so a screenshot can show one mode without changing the preference.
    nonisolated(unsafe) static var forced: AppearanceMode?

    static var saved: AppearanceMode {
        get { forced ?? AppearanceMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            apply()
        }
    }

    /// Nil follows the system, including its automatic light/dark switching.
    static func apply() {
        switch saved {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

// MARK: - Colour

/// The colour the Material look is built from. A preference of this Mac, kept in the app's defaults. A value saved by a
/// different version that this one does not know is read as Perch green.
@MainActor
final class ColourSeedStore: ObservableObject {
    static let shared = ColourSeedStore()
    private static let key = "colourSeed"

    @Published var selected: ColourSeed {
        didSet { UserDefaults.standard.set(selected.rawValue, forKey: Self.key) }
    }

    private init() {
        selected = ColourSeed(tolerant: UserDefaults.standard.string(forKey: Self.key))
    }
}

/// How much colour the Material look carries: Vivid or Soft. A preference of this Mac, kept in the app's defaults. While it is the default (Vivid)
/// nothing is stored, so a Mac that never chose has no key. A value saved by a different version that this one does not know is read as Vivid.
@MainActor
final class PaletteStyleStore: ObservableObject {
    static let shared = PaletteStyleStore()
    private static let key = "paletteStyle"

    @Published var selected: PaletteStyle {
        didSet {
            if let stored = selected.storedValue { UserDefaults.standard.set(stored, forKey: Self.key) } else { UserDefaults.standard.removeObject(forKey: Self.key) }
        }
    }

    private init() {
        selected = PaletteStyle(tolerant: UserDefaults.standard.string(forKey: Self.key))
    }
}

extension PaletteStyle {
    var title: String {
        switch self {
        case .vivid: return "Vivid"
        case .soft: return "Soft"
        }
    }

    var blurb: String {
        switch self {
        case .vivid: return "Bold colour, the Material baseline"
        case .soft: return "A calmer, less saturated accent"
        }
    }
}

/// Vivid or Soft, as one button group (a single choice, one Tab stop, arrow keys between the two), on the saved choice. Choosing changes the
/// whole window at once.
struct PaletteStylePicker: View {
    @ObservedObject private var store = PaletteStyleStore.shared

    var body: some View {
        PaletteStyleGroup(selected: Binding(get: { store.selected }, set: { store.selected = $0 }))
    }
}

/// The two-choice group itself, on any binding, so it can be checked without touching the saved choice.
struct PaletteStyleGroup: View {
    @Binding var selected: PaletteStyle

    var body: some View {
        MaterialButtonGroup(label: "Palette style",
                            items: PaletteStyle.allCases.map { MaterialButtonGroupItem(id: $0, title: $0.title) },
                            selected: Binding(get: { selected }, set: { if let new = $0 { selected = new } }),
                            variant: .connected, size: .small)
            .padding(.vertical, 4)
    }
}

extension ColourSeed {
    var title: String {
        switch self {
        case .perchGreen: return "Perch green"
        case .systemAccent: return "System accent"
        case .violet: return "Violet"
        case .ocean: return "Ocean"
        case .amber: return "Amber"
        case .rose: return "Rose"
        }
    }

    var blurb: String {
        switch self {
        case .perchGreen: return "Perch's own green"
        case .systemAccent: return "Follows the accent colour in System Settings"
        case .violet: return "Material's own baseline purple"
        case .ocean: return "A deep blue"
        case .amber: return "A warm yellow"
        case .rose: return "A muted pink-red"
        }
    }
}

/// One swatch per colour choice, in a row (Task 15b: a set of choice cards). It is ONE Tab stop with roving focus: Tab moves into it, the arrows move
/// between the swatches without choosing, and Space or Return picks the one in focus. VoiceOver reads a group named "Colour theme" whose members are buttons
/// with their names, the chosen one selected. It works on any binding (the Perch Settings page hands it the saved choice).
struct ColourSeedPicker: View {
    @Binding var selection: ColourSeed
    /// The accent colour for the System accent swatch, read each time the view draws so it stays current.
    private var accent: Color { Color(nsColor: .controlAccentColor) }

    var body: some View {
        MaterialChoiceCards(label: "Colour theme", ids: ColourSeed.allCases, name: { $0.title }, hint: { $0.blurb }, selection: $selection,
                            arrangement: .grid(minimum: 96, maximum: 96), corner: 12) { seed, isSelected in
            swatch(seed, isSelected: isSelected)
        }
        .padding(.vertical, 4)
    }

    private func swatch(_ seed: ColourSeed, isSelected: Bool) -> some View {
        let fill: Color = seed == .systemAccent ? accent : swatchColour(seed)
        return VStack(spacing: 6) {
            ZStack {
                Circle().fill(fill)
                if isSelected {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(checkColour(on: seed))
                }
            }
            .frame(width: 36, height: 36)
            // Selected: a primary ring. The others: the outline-variant edge Material uses for a quiet border.
            .overlay(Circle().strokeBorder(.material(isSelected ? PerchRoles.accent : PerchRoles.quietEdge), lineWidth: isSelected ? 2 : 1).padding(-3))
            .padding(4)
            Text(seed.title).perchFont(.caption).foregroundStyle(isSelected ? Color.material(PerchRoles.primaryText) : Color.perchSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 76)
        .padding(.vertical, 4)
    }

    /// Black or white, whichever stands out more on the swatch (white on Perch green is under 3 : 1, so a fixed white tick was hard to see).
    private func checkColour(on seed: ColourSeed) -> Color {
        let c = seed == .systemAccent ? (NSColor.controlAccentColor.usingColorSpace(.sRGB).map { DesignColour(r: Double($0.redComponent), g: Double($0.greenComponent), b: Double($0.blueComponent)) }
                                         ?? seed.seedColour(systemAccent: nil))
                                      : seed.seedColour(systemAccent: nil)
        let white = DesignColour(hex: 0xFFFFFF), black = DesignColour(hex: 0x000000)
        return Contrast.ratio(white, on: c) >= Contrast.ratio(black, on: c) ? .white : .black
    }

    private func swatchColour(_ seed: ColourSeed) -> Color {
        let c = seed.seedColour(systemAccent: nil)
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1)
    }
}
