import AppKit
import Combine
import RemapperCore
import SwiftUI

/// The Material colour scheme the app draws with, kept current as the things it depends on change: the colour seed
/// setting, the palette style (Vivid or Soft), the light or dark look of the app (the system's, or the one Perch's own Appearance setting forces), the
/// Mac's accent colour, and Increase Contrast. `scheme` is the answer; views read it from the environment
/// (`@Environment(\.material)`) once a window installs the theme with `.materialTheme(_:)`.
///
/// HOW TO READ A COLOUR (read this before adding one to a view). Always go through the environment, never through
/// `MaterialTheme.shared`: SwiftUI only re-evaluates a view when something it read changes, and a bare read of the shared
/// theme's `scheme` is not tracked, so the view keeps its old colours after a switch to dark, a new seed or Increase
/// Contrast. The safe ways, all of which redraw by themselves:
///   - `.foregroundStyle(.material(.primary))`, `.background(.material(.surface))`, `.fill(.material(.error))`: a
///     `ShapeStyle` (`MaterialColorStyle`) that SwiftUI resolves against the view's own environment;
///   - `@Environment(\.material) private var material` in the view, then `material.color(.primary)`;
///   - `Color.material(.primary)`: a `Color` that resolves the role in the environment it is drawn in, for code that must have a
///     `Color` (a ternary with another `Color`, `Color.perchSecondary` and the other legacy names, `LinearGradient(colors:)`).
/// APIs that take a concrete `Color` rather than a `ShapeStyle` (for example `.shadow(color:)` and `.tint(_:)` as the window root
/// uses it for native controls) cannot take `.material(role)`; give them `material.color(_:)` from `@Environment(\.material)`, or
/// `Color.material(_:)`.
/// There is deliberately no helper that reads the shared theme directly. Every SwiftUI hosting site Perch creates installs the theme
/// at its root with `.perchWindowRoot()` (which includes `.materialTheme()`); sheets and popovers inherit it from their presenter.
@MainActor
final class MaterialTheme: ObservableObject {
    /// The theme every window shares.
    static let shared = MaterialTheme()

    /// Only the theme works it out (from the inputs below); views read it from the environment.
    @Published private(set) var scheme: MaterialScheme

    private var seed: ColourSeed
    private var systemAccent: DesignColour?
    private var dark: Bool
    private var increaseContrast: Bool
    private var style: PaletteStyle
    private var cancellables = Set<AnyCancellable>()
    /// Hears the accent change other processes announce (see `init`).
    private var accentRelay: AccentRelay?

    init(seedStore: ColourSeedStore? = nil, styleStore: PaletteStyleStore? = nil) {
        let seedStore = seedStore ?? ColourSeedStore.shared
        let styleStore = styleStore ?? PaletteStyleStore.shared
        let app = NSApplication.shared
        style = styleStore.selected
        seed = seedStore.selected
        systemAccent = Self.currentAccent(in: app.effectiveAppearance)
        dark = Self.isDark(app.effectiveAppearance)
        increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        scheme = MaterialScheme.make(seed: seed, systemAccent: systemAccent, dark: dark, increaseContrast: increaseContrast, style: style)

        // `@Published` tells its subscribers before it stores the new value, so each sink uses the value it is handed.
        seedStore.$selected.dropFirst().removeDuplicates().sink { [weak self] new in
            MainActor.assumeIsolated { self?.seed = new; self?.refresh() }
        }.store(in: &cancellables)

        // The palette style changes the whole scheme at once, with no restart: every window reads the scheme from the environment.
        styleStore.$selected.dropFirst().removeDuplicates().sink { [weak self] new in
            MainActor.assumeIsolated { self?.style = new; self?.refresh() }
        }.store(in: &cancellables)

        // The effective appearance changes with the system's light and dark switch and with Perch's own Appearance setting.
        app.publisher(for: \.effectiveAppearance).dropFirst().receive(on: DispatchQueue.main).sink { [weak self] appearance in
            MainActor.assumeIsolated { self?.dark = Self.isDark(appearance); self?.systemAccent = Self.currentAccent(in: appearance); self?.refresh() }
        }.store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSColor.systemColorsDidChangeNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.accentMayHaveChanged() }
        }.store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                self?.refresh()
            }
        }.store(in: &cancellables)

        // Changing the accent colour in System Settings is announced to other processes, and is the one reliable signal for it. It is delivered at once
        // even while Perch is not the active app (a menu bar app is inactive most of the time; the default holds the notification until Perch is
        // activated, so the menu bar panel, which opens without activating Perch, drew the old accent). The block form of `addObserver` has no
        // suspension behaviour, so a small object takes it.
        let relay = AccentRelay { [weak self] in self?.accentMayHaveChanged() }
        DistributedNotificationCenter.default().addObserver(relay, selector: #selector(AccentRelay.changed(_:)), name: Notification.Name("AppleColorPreferencesChangedNotification"),
                                                            object: nil, suspensionBehavior: .deliverImmediately)
        accentRelay = relay
    }

    deinit {
        if let accentRelay { DistributedNotificationCenter.default().removeObserver(accentRelay) }
    }

    /// Reads the Mac's accent colour again (the menu bar panel calls this as it opens, so "System accent" is never stale there).
    func accentMayHaveChanged() {
        systemAccent = Self.currentAccent(in: NSApplication.shared.effectiveAppearance)
        refresh()
    }

    private func refresh() {
        let next = MaterialScheme.make(seed: seed, systemAccent: systemAccent, dark: dark, increaseContrast: increaseContrast, style: style)
        if next != scheme { scheme = next }
    }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// The Mac's accent colour as the app sees it in this appearance, or nil when it cannot be read as sRGB.
    private static func currentAccent(in appearance: NSAppearance) -> DesignColour? {
        var result: DesignColour?
        appearance.performAsCurrentDrawingAppearance {
            guard let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return }
            result = DesignColour(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
        }
        return result
    }
}

/// The target of the distributed accent notification (`addObserver(_:selector:name:object:suspensionBehavior:)` needs an Objective-C object). It is
/// delivered on the main thread, where the theme registered it.
private final class AccentRelay: NSObject {
    private let fire: @MainActor () -> Void
    init(_ fire: @escaping @MainActor () -> Void) { self.fire = fire }
    @objc func changed(_ note: Notification) { MainActor.assumeIsolated { fire() } }
}

// MARK: - Reading the scheme from views

private struct MaterialSchemeKey: EnvironmentKey {
    /// What a view sees when no window has installed the theme: the full Perch green scheme in light at standard contrast, so a
    /// preview, or a hosting site that forgot `.perchWindowRoot()`, still draws every role readably (only dark and the seed are lost).
    static let defaultValue = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
}

extension EnvironmentValues {
    /// The current Material colour scheme. Install it at the root of a window with `.materialTheme(_:)`.
    var material: MaterialScheme {
        get { self[MaterialSchemeKey.self] }
        set { self[MaterialSchemeKey.self] = newValue }
    }
}

extension MaterialScheme {
    /// A role as a SwiftUI colour.
    func color(_ role: MaterialRole) -> Color {
        let c = self[role]
        return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }
}

/// Hands the theme's scheme to everything below, and updates them all when the theme changes.
private struct MaterialThemeRoot: ViewModifier {
    @ObservedObject var theme: MaterialTheme

    func body(content: Content) -> some View {
        content.environment(\.material, theme.scheme)
    }
}

extension View {
    /// Put at the root of a window: every view below reads the scheme with `@Environment(\.material)`.
    func materialTheme(_ theme: MaterialTheme) -> some View { modifier(MaterialThemeRoot(theme: theme)) }

    /// The same, with the theme every window shares.
    @MainActor func materialTheme() -> some View { modifier(MaterialThemeRoot(theme: MaterialTheme.shared)) }
}

/// A Material colour role as a `ShapeStyle`. It reads the scheme from the environment of the view it is drawn in
/// (`\.material`), so a view that uses it redraws on its own when the theme's scheme changes, with no
/// `@Environment` property of its own: `.foregroundStyle(.material(.primary))`, `.background(.material(.surface))`.
struct MaterialColorStyle: ShapeStyle {
    let role: MaterialRole

    init(_ role: MaterialRole) { self.role = role }

    /// The colour this role has in a given environment. The one step `resolve(in:)` does, kept apart so it can be checked.
    func colour(in environment: EnvironmentValues) -> Color { environment.material.color(role) }

    func resolve(in environment: EnvironmentValues) -> Color { colour(in: environment) }
}

extension ShapeStyle where Self == MaterialColorStyle {
    /// A Material colour role, resolved in the environment of the view that draws it.
    static func material(_ role: MaterialRole) -> MaterialColorStyle { MaterialColorStyle(role) }
}

/// A Material colour role as a `Color`. Like `MaterialColorStyle` it is resolved in the environment of the view that draws it, so it
/// follows the theme; it exists for the places that need a `Color` rather than any `ShapeStyle` (see the header). Hashable so SwiftUI
/// can tell two of them apart.
struct MaterialRoleColour: ShapeStyle, Hashable {
    let role: MaterialRole

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        environment.material.color(role).resolve(in: environment)
    }
}

extension Color {
    /// A Material colour role as a `Color`, resolved in the environment of the view that draws it.
    static func material(_ role: MaterialRole) -> Color { Color(MaterialRoleColour(role: role)) }
}

// MARK: - The root of every window

/// `.materialTheme()` with the shared theme, as a modifier that picks the theme up itself (the way `InterfaceFontRoot` picks up the
/// font store), so a hosting site that is not on the main actor's static isolation can still install it.
private struct SharedMaterialThemeRoot: ViewModifier {
    @ObservedObject private var theme = MaterialTheme.shared

    func body(content: Content) -> some View { content.environment(\.material, theme.scheme) }
}

/// What every Perch window's SwiftUI root gets from the theme: the accent of native controls (toggles, sliders, pickers, the focus
/// of text fields) becomes Material's primary, and, where `fillsSurface`, the window behind the page is
/// Material's surface (native forms and lists stop drawing their own grey behind it). Text keeps the system's label colours: a
/// root foreground style would flatten the hierarchy native forms give their headers and footers (tried: footers turned
/// primary), and the label colours are at least as strong as on-surface on every surface here.
private struct PerchWindowStyle: ViewModifier {
    let fillsSurface: Bool
    @Environment(\.material) private var material

    func body(content: Content) -> some View {
        content
            .tint(material.color(PerchRoles.accent))
            .scrollContentBackground(fillsSurface ? .hidden : .automatic)
            .background { if fillsSurface { Rectangle().fill(.material(PerchRoles.window)).ignoresSafeArea() } }
    }
}

extension View {
    /// Put at the root of every SwiftUI hosting site Perch creates (an `NSHostingController` or `NSHostingView`): the Material
    /// theme, the window style above and the interface font. A hosting view does not inherit a SwiftUI environment from anything,
    /// so a root without this draws in the default scheme. `fillsSurface` is off for panes macOS draws as glass itself (the
    /// sidebar and inspector) and for content that brings its own backdrop.
    func perchWindowRoot(fillsSurface: Bool = true) -> some View {
        modifier(PerchWindowStyle(fillsSurface: fillsSurface)).modifier(SharedMaterialThemeRoot()).interfaceFontRoot()
    }

    /// The same root with a given scheme in place of the shared theme, for pictures of the look (`MaterialSnapshot`).
    func perchWindowRoot(scheme: MaterialScheme, fillsSurface: Bool = true) -> some View {
        modifier(PerchWindowStyle(fillsSurface: fillsSurface)).environment(\.material, scheme).interfaceFontRoot()
    }
}
