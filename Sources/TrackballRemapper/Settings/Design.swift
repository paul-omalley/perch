import AppKit
import RemapperCore
import SwiftUI

/// The few shared pieces of Perch's look, so every page agrees: a card, a pill for status, buttons that answer the press with
/// Material state layers and a shape morph, solid floating surfaces, and the page header. They kept their names when the Mac moved to
/// Material 3 Expressive and now draw Material roles; which role each one uses is `PerchRoles` in RemapperCore (tested for contrast
/// in DesignSystemTests), and every colour resolves from the window's theme (`\.material`), so a seed, light or dark, or Increase
/// Contrast change reaches them.

// MARK: - Colour

extension Color {
    /// Secondary text: Material's on-surface-variant. At least 4.5 : 1 on every surface the helpers draw, in every scheme.
    static let perchSecondary = Color.material(PerchRoles.secondaryText)
    /// Tertiary text. The same role as secondary (Material has one quiet text colour; `outline` is for edges, not text): a line
    /// that should read quieter uses a smaller size or a lighter weight.
    static let perchTertiary = Color.material(PerchRoles.tertiaryText)
    /// A solid raised surface: Material's surface-container-high.
    static let perchSolidSurface = Color.material(PerchRoles.solidSurface)
}

extension ShapeStyle where Self == Color {
    static var perchSecondary: Color { Color.perchSecondary }
    static var perchTertiary: Color { Color.perchTertiary }
}

// MARK: - Surfaces

/// The corner a card's surface is drawn with. A pressed `perchPress` button sets it (the shape morph), so a card inside one changes
/// shape with the press; anywhere else it is nil and the card keeps the radius its caller gave.
private struct PerchSurfaceRadiusKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }

extension EnvironmentValues {
    var perchSurfaceRadius: CGFloat? {
        get { self[PerchSurfaceRadiusKey.self] }
        set { self[PerchSurfaceRadiusKey.self] = newValue }
    }
}

/// A card: Material's surface-container tier, which already stands apart from the window, so it has no edge. With Increase
/// Contrast on it gets a 1 point outline.
private struct CardSurface: ViewModifier {
    var radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.perchSurfaceRadius) private var pressedRadius

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: pressedRadius ?? radius, style: .continuous)
        content
            .background(.material(PerchRoles.card), in: shape)
            .overlay { if contrast == .increased { shape.strokeBorder(.material(PerchRoles.strongEdge), lineWidth: 1) } }
    }
}

/// A floating surface (a toast, the search palette, a value being typed): solid Material surface-container-high, never blurred or
/// translucent, with a quiet outline-variant edge so it stays apart from the page under it; with Increase Contrast on the edge is the
/// stronger outline. Reduce Transparency changes nothing, because there is nothing translucent to take away.
private struct PerchFloatingSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background { shape.fill(.material(PerchRoles.floating)) }
            .overlay {
                shape.strokeBorder(.material(contrast == .increased ? PerchRoles.strongEdge : PerchRoles.quietEdge),
                                   lineWidth: contrast == .increased ? 1.5 : 1)
            }
    }
}

extension View {
    /// The card background used across pages: surface-container with the large corner (16), no edge except with Increase Contrast
    /// on. The caller sets the padding.
    func perchCardSurface(radius: CGFloat = PerchRoles.cardCorner.radius(forHeight: 0)) -> some View { modifier(CardSurface(radius: radius)) }
    /// A padded card.
    func perchCard(radius: CGFloat = PerchRoles.cardCorner.radius(forHeight: 0)) -> some View { padding(16).perchCardSurface(radius: radius) }

    /// A floating surface in `shape` (see `PerchFloatingSurface`). The name and the arguments are the old translucent material's,
    /// kept so call sites read the same; `material` and `hairline` no longer change anything, because the surface is solid.
    func perchMaterial<S: InsettableShape>(_ material: Material = .regularMaterial, in shape: S, hairline: Double = 0.10) -> some View {
        modifier(PerchFloatingSurface(shape: shape))
    }

    /// A sheet's own background: Material's dialog container (surface-container-high), solid. It replaces the sheet's default.
    func perchSheetBackground() -> some View { presentationBackground(.material(PerchRoles.sheet)) }
}

// MARK: - Status chip

/// A small pill: a dot (or symbol) and a few words.
struct StatusChip: View {
    enum Tone { case neutral, good, warning, bad, info }
    let text: String
    var tone: Tone = .neutral
    var symbol: String?

    private var colour: Color {
        switch tone {
        case .neutral: return .perchSecondary
        case .good: return .green            // Material has no success or warning role; these stay until the chip is rebuilt
        case .warning: return .orange
        case .bad: return .material(PerchRoles.errorText)
        case .info: return .material(PerchRoles.accent)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).imageScale(.small) } else { Circle().fill(colour).frame(width: 6, height: 6) }
            Text(text)
        }
        .perchFont(.caption)
        .foregroundStyle(tone == .neutral ? Color.perchSecondary : colour)
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(colour.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Press, hover and focus

/// Feedback on everything tappable, in Material's terms. The press answers on the way down, not on release: a state layer of the
/// content colour washes over the control (8 percent on hover, 10 with keyboard focus, 10 while pressed; one at a time), the control
/// settles to 97 percent, and its shape goes one step squarer on the corner scale (`MaterialPressMorph`), springing back on release
/// with the fast spatial spring. Keyboard focus also draws Material's focus ring: 3 points of the secondary colour, 2 points outside
/// the control, following its corners. With Reduce Motion on there is no scale and no morph, only the state layer.
///
/// Turn the hover layer off (`hover: false`) for a control that draws its own, and the scale off for a wide row. The morph follows the
/// scale unless it is set: a row that does not scale does not change shape either. A card inside the label (`perchCardSurface`)
/// changes shape with the press; a label with its own fixed background keeps it, and only the state layer and ring follow the morph.
struct PerchPressStyle: ButtonStyle {
    var radius: CGFloat = 12
    var hover = true
    var scale = true
    var morph: Bool?

    func makeBody(configuration: Configuration) -> some View {
        PerchPressBody(configuration: configuration, radius: radius, hover: hover, scale: scale, morph: morph ?? scale)
    }
}

private struct PerchPressBody: View {
    let configuration: ButtonStyleConfiguration
    let radius: CGFloat
    let hover: Bool
    let scale: Bool
    let morph: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let pressed = configuration.isPressed && enabled
        let morphing = morph && pressed && !reduceMotion
        let corner = morphing ? MaterialPressMorph.pressedRadius(for: radius) : radius
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let layer = MaterialStateLayer.opacity(hovered: hover && hovering && enabled, focused: focused, pressed: pressed)
        let ring = MaterialStateLayer.focusRingOffset + MaterialStateLayer.focusRingThickness
        configuration.label
            .environment(\.perchSurfaceRadius, morph && !reduceMotion ? corner : nil)
            .overlay { shape.fill(.material(PerchRoles.primaryText)).opacity(layer).allowsHitTesting(false) }
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: corner + ring, style: .continuous)
                        .strokeBorder(.material(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                        .padding(-ring)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(pressed && scale && !reduceMotion ? 0.97 : 1)
            .contentShape(shape)
            .onHover { hovering = $0 }
            // Down is instant; the release springs back (the fast spatial spring for scale and shape), and the layer fades with the
            // fast effects spring. With Reduce Motion the layer still fades, but nothing moves.
            .animation(pressed ? nil : (reduceMotion ? PerchMotion.quick : PerchMotion.morph), value: pressed)
            .animation(PerchMotion.quick, value: hovering)
            .animation(PerchMotion.quick, value: focused)
    }
}

/// The old name, kept so existing call sites read the same: it is the new style with its defaults.
typealias PressableStyle = PerchPressStyle

extension View {
    /// `perchPress()`: press, hover and focus feedback for a button whose label is a custom surface (tile, row, chip). `radius` is the shape of
    /// the surface, so the state layer, the focus ring and the press morph follow its corners. `morph` defaults to `scale`.
    func perchPress(radius: CGFloat = 12, hover: Bool = true, scale: Bool = true, morph: Bool? = nil) -> some View {
        buttonStyle(PerchPressStyle(radius: radius, hover: hover, scale: scale, morph: morph)).focusEffectDisabled()
    }
}

// MARK: - A command that takes a moment

/// A button for something that takes noticeable time (Keep Awake starting, the camera starting, running a workspace, a backup, a sync, a
/// firmware read). The moment it is pressed its icon becomes a small spinner and it ignores a second press, and the spinner stays at least
/// a quarter of a second so a fast command does not flicker. VoiceOver hears "Working".
struct AsyncActionButton: View {
    let title: String
    var systemImage: String?
    var role: ButtonRole?
    let action: () async -> Void
    @State private var working = false

    init(_ title: String, systemImage: String? = nil, role: ButtonRole? = nil, action: @escaping () async -> Void) {
        self.title = title; self.systemImage = systemImage; self.role = role; self.action = action
    }

    var body: some View {
        Button(role: role) { run() } label: {
            HStack(spacing: 6) {
                if working { ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 16, height: 16) }
                else if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
        }
        .disabled(working)
        .accessibilityValue(working ? "Working" : "")
    }

    private func run() {
        guard !working else { return }
        working = true
        Task { @MainActor in
            let started = Date()
            await action()
            let left = PerchMotionTokens.minimumWorkingSeconds - Date().timeIntervalSince(started)
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
            working = false
        }
    }
}

// MARK: - The page header

/// The way back, named for where it goes: a chevron and the parent's name ("Home", "Presenting", "Shared settings").
struct PageBackButton: View {
    let title: String
    let action: () -> Void

    /// The page's own back: where the navigation says Back goes.
    init(nav: SettingsNavigation) { title = nav.backTitle; action = { nav.back() } }
    /// A step back inside a page (from an effect's settings to the list of effects).
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                Text(title).perchFont(.callout, .medium)
            }
            .foregroundStyle(.material(PerchRoles.accent))
            .padding(.horizontal, 8).padding(.vertical, 4)
        }
        .perchPress(radius: 8)
        .help("Back to \(title)   \u{2318}[")
        .accessibilityLabel("Back to \(title)")
    }
}

/// Where a page's back button goes when it is not the navigation's own Back (a step inside a page, such as from an effect's settings to the list).
struct PageBack {
    let title: String
    let action: () -> Void
}

/// The top of every page, and the only header there is: the back button (named for the parent), the title once as a large title, one line
/// on what the page is for, and any actions on the right. There is no second "Home" button and no wordmark. A device's workspace has its
/// back button at the top of its sidebar instead, built from the same `PageBackButton`.
struct PageHeader<Trailing: View>: View {
    let title: String
    var detail: String?
    @ObservedObject var nav: SettingsNavigation
    var back: PageBack?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, detail: String? = nil, nav: SettingsNavigation, back: PageBack? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.detail = detail; self.nav = nav; self.back = back; self.trailing = trailing()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let back { PageBackButton(back.title, action: back.action) } else { PageBackButton(nav: nav) }
            }
            .padding(.leading, -8)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).perchFont(.largeTitle, .bold).accessibilityAddTraits(.isHeader)
                    if let detail {
                        Text(detail).perchFont(.callout).foregroundStyle(Color.perchSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                trailing
            }
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, nav: SettingsNavigation, back: PageBack? = nil) {
        self.init(title, detail: detail, nav: nav, back: back) { EmptyView() }
    }
}

/// A page header pinned above scrolling content. Content scrolls under it and fades out along its lower edge, which appears only once
/// something has scrolled under (no hairline). `column` is the widest the page's content gets, and `side` its padding, so the header lines
/// up with the cards below it.
private struct PinnedPageHeader<Header: View>: ViewModifier {
    let header: Header
    let column: CGFloat
    let side: CGFloat
    @State private var scrolled = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, now in scrolled = now }
            .safeAreaInset(edge: .top, spacing: 0) {
                header
                    .padding(.horizontal, side).padding(.top, 10).padding(.bottom, 10)
                    .frame(maxWidth: column, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .background(.material(PerchRoles.window))
                    .overlay(alignment: .bottom) { ScrollEdgeFade(scrolled: scrolled).offset(y: 14) }
                    .zIndex(1)
            }
    }
}

extension View {
    /// Puts the page's one header (back button, large title, a line of purpose, actions) above it, pinned. See `PageHeader`.
    func pageHeader<Trailing: View>(_ title: String, detail: String? = nil, nav: SettingsNavigation, back: PageBack? = nil,
                                    column: CGFloat = 744, side: CGFloat = 20, @ViewBuilder trailing: () -> Trailing) -> some View {
        modifier(PinnedPageHeader(header: PageHeader(title, detail: detail, nav: nav, back: back, trailing: trailing), column: column, side: side))
    }

    func pageHeader(_ title: String, detail: String? = nil, nav: SettingsNavigation, back: PageBack? = nil, column: CGFloat = 744, side: CGFloat = 20) -> some View {
        modifier(PinnedPageHeader(header: PageHeader(title, detail: detail, nav: nav, back: back), column: column, side: side))
    }
}

// MARK: - The edge under a pinned header

/// Where a pinned header meets content scrolling beneath it, a short fade instead of a hairline, and only once something has scrolled under.
/// `scrolled` comes from `onScrollGeometryChange` on the scroll view.
struct ScrollEdgeFade: View {
    var scrolled: Bool
    var edge: VerticalEdge = .top
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            if contrast == .increased {
                Rectangle().fill(.material(PerchRoles.strongEdge)).frame(height: 1)       // a plain strong line for those who asked for contrast
            } else {
                // From the window's own surface, which is what the header is drawn on.
                LinearGradient(colors: [Color.material(PerchRoles.window).opacity(reduceTransparency ? 0.95 : 0.7), .clear],
                               startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
                    .frame(height: 14)
            }
        }
        .opacity(scrolled ? 1 : 0)
        .animation(reduceMotion ? nil : PerchMotion.quick, value: scrolled)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// How long ago, in the plainest words. "Just now", "4 minutes ago", "yesterday".
func plainAgo(_ date: Date, now: Date = Date()) -> String {
    let seconds = now.timeIntervalSince(date)
    if seconds < 45 { return "just now" }
    let f = RelativeDateTimeFormatter(); f.unitsStyle = .full; f.dateTimeStyle = .named
    return f.localizedString(for: date, relativeTo: now)
}

// MARK: - The vibrant sidebar

/// The device sidebar's backdrop. On macOS 26 the split view already draws its sidebar as floating Liquid Glass, which is the vibrant material;
/// putting an NSVisualEffectView behind the list as well made two translucent layers (tried, and photographed: square corners and a band
/// under the toolbar), so the system's material is used as it is. This only steps in for the people who asked for less: with Reduce
/// Transparency or Increase Contrast on, the sidebar becomes a solid surface in the same rounded shape.
struct VibrantSidebarBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if reduceTransparency || contrast == .increased {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.perchSolidSurface).padding(2)
        }
    }
}
