import AppKit
import CoreText
import SwiftUI

/// The typeface the settings window and welcome window use. The system font is the default;
/// the rest are common sans serifs, a few of them bundled with the app (Resources/Fonts).
///
/// Native chrome that the system draws itself (the menu bar, the window toolbar, the lists
/// inside pop-up menus) keeps San Francisco, which is how it should be.
enum InterfaceFont: String, CaseIterable, Identifiable {
    case system, rounded, avenirNext, helveticaNeue, inter, geist, manrope, dmSans, jakarta
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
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
        case .system: return "San Francisco, the Mac's own"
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

    /// The family name for fonts other than the two system designs.
    var family: String? {
        switch self {
        case .system, .rounded: return nil
        case .avenirNext: return "Avenir Next"
        case .helveticaNeue: return "Helvetica Neue"
        case .inter: return "Inter"
        case .geist: return "Geist"
        case .manrope: return "Manrope"
        case .dmSans: return "DM Sans"
        case .jakarta: return "Plus Jakarta Sans"
        }
    }

    // MARK: Fonts

    /// macOS's point sizes for the text styles.
    private static func size(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 26
        case .title: return 22
        case .title2: return 17
        case .title3: return 15
        case .headline, .body: return 13
        case .callout: return 12
        case .subheadline: return 11
        default: return 10        // footnote, caption, caption2
        }
    }

    /// A text style in this typeface. Variable fonts open at their lightest weight, so a weight
    /// is always set explicitly.
    func font(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        switch self {
        case .system:
            let f = Font.system(style)
            return weight.map { f.weight($0) } ?? f
        case .rounded:
            let f = Font.system(style, design: .rounded)
            return weight.map { f.weight($0) } ?? f
        default:
            let natural: Font.Weight = style == .headline ? .semibold : .regular
            return Font.custom(family ?? "", size: Self.size(style), relativeTo: style).weight(weight ?? natural)
        }
    }

    /// A sample line for the picker, drawn in this typeface.
    func sample(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch self {
        case .system: return .system(size: size, weight: weight)
        case .rounded: return .system(size: size, weight: weight, design: .rounded)
        default: return .custom(family ?? "", size: size).weight(weight)
        }
    }

    // MARK: Registration

    /// Make the bundled fonts available to this process. Call once at launch.
    static func registerBundled() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls {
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

    private init() {
        selected = Self.forced ?? InterfaceFont(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .system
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

    func body(content: Content) -> some View { content.font(interfaceFont.font(style, weight: weight)) }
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
            ForEach(InterfaceFont.allCases) { option in
                Button { store.selected = option } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Aa").font(option.sample(size: 26, weight: .semibold))
                        Text(option.title).font(option.sample(size: 13, weight: .semibold)).lineLimit(1)
                        Text(option.blurb).font(option.sample(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96, alignment: .topLeading)
                    .background(.quaternary.opacity(store.selected == option ? 0.9 : 0.4),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(store.selected == option ? Color.accentColor : .clear, lineWidth: 1.5)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityHint(option.blurb)
                .accessibilityAddTraits(store.selected == option ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}
