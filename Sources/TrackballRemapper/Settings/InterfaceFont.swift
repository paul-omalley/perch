import AppKit
import CoreText
import RemapperCore
import SwiftUI

/// The typeface the settings window and welcome window use. Roboto Flex, the Material face, is the default;
/// the rest are San Francisco and common sans serifs, a few of them bundled with the app (Resources/Fonts).
///
/// What each saved value means is `InterfaceFontResolution` in RemapperCore. `system` is the value that has always meant "the
/// default"; it now resolves to Roboto Flex, and people who want San Francisco choose `sanFrancisco`.
///
/// Native chrome that the system draws itself (the menu bar, the window toolbar, the lists
/// inside pop-up menus) keeps San Francisco, which is how it should be.
enum InterfaceFont: String, CaseIterable, Identifiable {
    case system, robotoFlex, sanFrancisco, rounded, avenirNext, helveticaNeue, inter, geist, manrope, dmSans, jakarta
    var id: String { rawValue }

    /// The choices the picker shows. `system` (the default) is the same face as `robotoFlex`, so it is shown as that card.
    static var pickerChoices: [InterfaceFont] { allCases.filter { $0 != .system } }

    /// The card that is selected for a saved choice: the default is shown as Roboto Flex.
    var pickerChoice: InterfaceFont { self == .system ? .robotoFlex : self }

    /// The typeface this saved value means.
    var face: InterfaceFontFace { InterfaceFontResolution.face(forStoredValue: rawValue) }

    var title: String {
        switch self {
        case .system: return "Default (Roboto Flex)"
        case .robotoFlex: return "Roboto Flex (Material)"
        case .sanFrancisco: return "System (San Francisco)"
        case .rounded: return "Rounded"
        case .avenirNext: return "Avenir Next"
        case .helveticaNeue: return "Helvetica Neue"
        case .inter: return "Inter"
        case .geist: return "Geist"
        case .manrope: return "Manrope"
        case .dmSans: return "DM Sans"
        case .jakarta: return "Plus Jakarta Sans"
        }
    }

    var blurb: String {
        switch self {
        case .system: return "Roboto Flex, the default"
        case .robotoFlex: return "Material's own face, and the default"
        case .sanFrancisco: return "The Mac's own"
        case .rounded: return "San Francisco with soft corners"
        case .avenirNext: return "Humanist and elegant"
        case .helveticaNeue: return "The classic neutral sans"
        case .inter: return "Crisp, made for screens"
        case .geist: return "Modern and technical"
        case .manrope: return "Geometric and warm"
        case .dmSans: return "Clean, low-contrast geometric"
        case .jakarta: return "Contemporary and friendly"
        }
    }

    // MARK: Fonts

    /// The Perch text style for a SwiftUI one (its name and, in the old scale, its size). Kept for the few places that still read the old scale.
    static func perchStyle(_ style: Font.TextStyle) -> PerchTextStyle {
        switch style {
        case .largeTitle: return PerchTypeScale.largeTitle
        case .title: return PerchTypeScale.title
        case .title2: return PerchTypeScale.title2
        case .title3: return PerchTypeScale.title3
        case .headline: return PerchTypeScale.headline
        case .body: return PerchTypeScale.body
        case .callout: return PerchTypeScale.callout
        case .subheadline: return PerchTypeScale.subheadline
        case .footnote: return PerchTypeScale.footnote
        case .caption: return PerchTypeScale.caption
        default: return PerchTypeScale.caption2
        }
    }

    /// A SwiftUI text style's name, as `MaterialTypeMapping` knows it.
    static func name(of style: Font.TextStyle) -> String {
        switch style {
        case .largeTitle: return "largeTitle"
        case .title: return "title"
        case .title2: return "title2"
        case .title3: return "title3"
        case .headline: return "headline"
        case .body: return "body"
        case .callout: return "callout"
        case .subheadline: return "subheadline"
        case .footnote: return "footnote"
        case .caption: return "caption"
        default: return "caption2"
        }
    }

    /// A text style in this typeface. The style maps to a Material role (largeTitle is headlineMedium, body is bodyMedium and so on:
    /// `MaterialTypeMapping`), which sets the size and weight; a `weight` overrides the role's weight. Variable fonts open at their
    /// lightest weight, so a weight is always set explicitly.
    func font(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        let entry = MaterialTypeMapping.role(forTextStyleNamed: Self.name(of: style))
        return materialFont(entry.role, emphasised: entry.emphasised, weight: weight.map(Self.numericWeight))
    }

    /// A sample line for the picker, drawn in this typeface.
    func sample(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        font(size: size, weight: Self.numericWeight(weight))
    }

    // MARK: Registration

    /// Make the bundled fonts available to this process. Call once at launch. Roboto Flex is registered by `MaterialFonts.register()`, so it is skipped here.
    static func registerBundled() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls where url.deletingPathExtension().lastPathComponent != MaterialFonts.fileName {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                Log.info("could not register font \(url.lastPathComponent): \(error?.takeRetainedValue().localizedDescription ?? "unknown")")
            }
        }
    }
}

/// The chosen font, shared by every window and saved in the app's defaults.
@MainActor
final class InterfaceFontStore: ObservableObject {
    static let shared = InterfaceFontStore()
    private static let key = "interfaceFont"
    /// Set by a test flag so a screenshot can show one font without changing the preference.
    nonisolated(unsafe) static var forced: InterfaceFont?

    @Published var selected: InterfaceFont {
        didSet { UserDefaults.standard.set(selected.rawValue, forKey: Self.key) }
    }

    /// Run once at launch, before the store is first used: keeps an explicit "System" choice as San Francisco now the default is Roboto Flex.
    /// See `InterfaceFontMigration`.
    static func migrateSavedChoice(_ defaults: UserDefaults = .standard) {
        let result = InterfaceFontMigration.migrate(stored: defaults.string(forKey: key),
                                                    alreadyMigrated: defaults.bool(forKey: InterfaceFontMigration.flagKey))
        if let stored = result.stored, stored != defaults.string(forKey: key) { defaults.set(stored, forKey: key) }
        defaults.set(result.migrated, forKey: InterfaceFontMigration.flagKey)
    }

    private init() {
        selected = Self.forced ?? InterfaceFont(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .system   // an unknown value is the default, as it always was
    }
}

private struct InterfaceFontKey: EnvironmentKey {
    static let defaultValue = InterfaceFont.system
}

extension EnvironmentValues {
    var interfaceFont: InterfaceFont {
        get { self[InterfaceFontKey.self] }
        set { self[InterfaceFontKey.self] = newValue }
    }
}

/// Put at the root of each window: it hands the chosen font to everything below and updates
/// them all when the choice changes.
struct InterfaceFontRoot: ViewModifier {
    @ObservedObject private var store = InterfaceFontStore.shared

    func body(content: Content) -> some View {
        content
            .environment(\.interfaceFont, store.selected)
            .font(store.selected.font(.body))
    }
}

/// `.perchFont(.caption, .medium)`: a text style in the chosen typeface.
private struct PerchFontModifier: ViewModifier {
    @Environment(\.interfaceFont) private var interfaceFont
    let style: Font.TextStyle
    let weight: Font.Weight?

    func body(content: Content) -> some View {
        // The Material role sets size and weight only; its tracking is left at the typeface's own.
        content.font(interfaceFont.font(style, weight: weight))
    }
}

extension View {
    func perchFont(_ style: Font.TextStyle, _ weight: Font.Weight? = nil) -> some View {
        modifier(PerchFontModifier(style: style, weight: weight))
    }

    func interfaceFontRoot() -> some View { modifier(InterfaceFontRoot()) }
}

// MARK: - The picker

/// Cards that show each typeface in itself.
struct InterfaceFontPicker: View {
    @ObservedObject private var store = InterfaceFontStore.shared
    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 10)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(InterfaceFont.pickerChoices) { option in
                let isSelected = store.selected.pickerChoice == option
                Button { store.selected = option } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Aa").font(option.sample(size: 26, weight: .semibold))
                        Text(option.title).font(option.sample(size: 13, weight: .semibold)).lineLimit(1)
                        Text(option.blurb).font(option.sample(size: 12)).foregroundStyle(Color.perchSecondary).lineLimit(2)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96, alignment: .topLeading)
                    .background(.quaternary.opacity(isSelected ? 0.9 : 0.4),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .perchPress(radius: 12)
                .accessibilityLabel(option.title)
                .accessibilityHint(option.blurb)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}
