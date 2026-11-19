import AppKit
import RemapperCore
import SwiftUI

/// The few shared pieces of Perch's look, so every page agrees: a card, buttons that answer the press with Material state layers
/// and a shape morph, solid floating surfaces, and the page header. They kept their names when the Mac moved to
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

    /// A floating surface in `shape` (see `PerchFloatingSurface`).
    func perchFloatingSurface<S: InsettableShape>(in shape: S) -> some View { modifier(PerchFloatingSurface(shape: shape)) }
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

extension View {
    /// `perchPress()`: press, hover and focus feedback for a button whose label is a custom surface (tile, row, chip). `radius` is the shape of
    /// the surface, so the state layer, the focus ring and the press morph follow its corners. `morph` defaults to `scale`.
    func perchPress(radius: CGFloat = 12, hover: Bool = true, scale: Bool = true, morph: Bool? = nil) -> some View {
        buttonStyle(PerchPressStyle(radius: radius, hover: hover, scale: scale, morph: morph)).focusEffectDisabled()
    }
}

// MARK: - The page header

/// Where a page's back button goes when it is not the navigation's own Back (a step inside a page, such as from an effect's settings to the list).
struct PageBack {
    let title: String
    let action: () -> Void
}

/// The top of every page, and the only header there is: a Material 3 Expressive medium flexible top app bar. A 64 point row holds the back
/// button (an arrow, named for where it goes: "Back to Home"), the small title once the bar has collapsed, and the page's actions; under it the
/// title is large, with one line on what the page is for (wrapping, never cut), and both fold up into the row as the page scrolls. A device's
/// workspace pages have the small bar the shell draws instead (`DeviceTopBar`), built from the same icon button.
///
/// How it collapses without moving the page twice: the bar sits in a top inset of the page's scroll view that is always as tall as the expanded bar
/// (`PinnedPageHeader`), so the scroll offset never feeds back into the inset. The bar itself is drawn shorter as the content scrolls (by exactly
/// the distance scrolled, up to its expanded part), and what scrolls under the empty part of the inset shows through, so the content's top edge and
/// the bar's bottom edge move together until the bar is collapsed; after that the content goes under the 64 point row. The fractions, fades, colours
/// and Reduce Motion rule are Material's (`MaterialTopAppBarLogic`, RemapperCore): with Reduce Motion on the bar is expanded or collapsed, switching
/// half way, and the two titles swap instead of cross-fading. VoiceOver reads one title as the heading (the big one, then the small one past half way).
struct PageHeader<Trailing: View>: View {
    let title: String
    var detail: String?
    @ObservedObject var nav: SettingsNavigation
    var back: PageBack?
    @ViewBuilder var trailing: Trailing
    /// How far the page has scrolled up (0 at rest).
    var scrollOffset: CGFloat = 0
    /// The widest the bar's rows get, and their side padding, so the titles line up with the page's column under them.
    var column: CGFloat = ShellLayout.headerColumn(for: .form, side: 20)
    var side: CGFloat = 20
    /// The height of the part that folds away (the large title, the detail and the space under them), measured at this width.
    @Binding var expandedPart: CGFloat
    /// For pictures and the checks only: Reduce Motion forced on or off in place of the system's.
    var forcedReduceMotion: Bool?

    init(_ title: String, detail: String? = nil, nav: SettingsNavigation, back: PageBack? = nil, scrollOffset: CGFloat = 0,
         column: CGFloat = ShellLayout.headerColumn(for: .form, side: 20), side: CGFloat = 20, expandedPart: Binding<CGFloat> = .constant(0),
         forcedReduceMotion: Bool? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.detail = detail; self.nav = nav; self.back = back; self.scrollOffset = scrollOffset
        self.column = column; self.side = side; _expandedPart = expandedPart; self.forcedReduceMotion = forcedReduceMotion; self.trailing = trailing()
    }

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var systemReduceMotion

    private var backTitle: String { back?.title ?? nav.backTitle }
    private func goBack() { if let back { back.action() } else { nav.back() } }

    var body: some View {
        let reduceMotion = forcedReduceMotion ?? systemReduceMotion
        let range = max(expandedPart, 1)
        let raw = scrollOffset.isFinite && scrollOffset > 0 ? min(1, Double(scrollOffset / range)) : 0
        let fraction = MaterialTopAppBarLogic.displayedFraction(raw, reduceMotion: reduceMotion)
        let shown = expandedPart * CGFloat(1 - fraction)
        let container = MaterialTopAppBarLogic.containerColour(in: material, fraction: fraction)
        let collapsedAccessible = MaterialTopAppBarLogic.collapsedTitleIsAccessible(fraction: fraction)
        VStack(alignment: .leading, spacing: 0) {
            topRow(titleOpacity: MaterialTopAppBarLogic.collapsedTitleOpacity(fraction: fraction), titleAccessible: collapsedAccessible)
            expandedBlock
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if abs(expandedPart - $0) > 0.5 { expandedPart = $0 } }
                .frame(height: shown, alignment: .bottom)
                .clipped()
                .opacity(MaterialTopAppBarLogic.expandedTitleOpacity(fraction: fraction))
                .accessibilityHidden(collapsedAccessible)
        }
        .padding(.horizontal, max(0, side - 16))
        .frame(maxWidth: column, alignment: .leading)
        .frame(maxWidth: .infinity)
        .background {
            Rectangle()
                .fill(Color(.sRGB, red: container.r, green: container.g, blue: container.b, opacity: container.a))
                .materialElevation(MaterialTopAppBarLogic.elevation(fraction: fraction))
                .ignoresSafeArea(edges: .top)
        }
        .animation(nil, value: fraction)
        .accessibilityElement(children: .contain)
    }

    /// The 64 point row: the back button, the small title, the page's actions.
    private func topRow(titleOpacity: Double, titleAccessible: Bool) -> some View {
        HStack(spacing: 4) {
            MaterialIconButton(systemImage: "arrow.left", label: "Back to \(backTitle)", style: .standard, size: .small, action: goBack)
                .help("Back to \(backTitle)   \u{2318}[")
            Text(title)
                .font(interfaceFont.materialFont(MaterialTopAppBarMetrics.titleRole(style: .medium, expanded: false)))
                .foregroundStyle(.material(MaterialTopAppBarMetrics.titleRole))
                .lineLimit(1)
                .padding(.leading, 8)
                .opacity(titleOpacity)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHidden(!titleAccessible)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.trailing, 12)
        .frame(height: MaterialTopAppBarMetrics.collapsedHeight)
    }

    /// The large title and the line on what the page is for, at the bottom of the bar.
    private var expandedBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(interfaceFont.materialFont(MaterialTopAppBarMetrics.titleRole(style: .medium, expanded: true)))
                .foregroundStyle(.material(MaterialTopAppBarMetrics.titleRole))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(interfaceFont.materialFont(MaterialTopAppBarMetrics.subtitleRole(style: .medium, expanded: true)))
                    .foregroundStyle(.material(MaterialTopAppBarMetrics.subtitleRole))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 16)
        .padding(.top, 4)
        .padding(.bottom, MaterialTopAppBarMetrics.mediumTitleBottomPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, nav: SettingsNavigation, back: PageBack? = nil, scrollOffset: CGFloat = 0,
         column: CGFloat = ShellLayout.headerColumn(for: .form, side: 20), side: CGFloat = 20, expandedPart: Binding<CGFloat> = .constant(0),
         forcedReduceMotion: Bool? = nil) {
        self.init(title, detail: detail, nav: nav, back: back, scrollOffset: scrollOffset, column: column, side: side, expandedPart: expandedPart,
                  forcedReduceMotion: forcedReduceMotion) { EmptyView() }
    }
}

/// A page header pinned above scrolling content (see `PageHeader` for how it collapses). `column` is the widest the page's content gets, and `side`
/// its padding, so the header lines up with the cards below it.
private struct PinnedPageHeader<Trailing: View>: ViewModifier {
    let title: String
    let detail: String?
    @ObservedObject var nav: SettingsNavigation
    let back: PageBack?
    let column: CGFloat
    let side: CGFloat
    let trailing: Trailing
    @State private var offset: CGFloat = 0
    /// Measured by the header; a first guess for one line of detail until it is.
    @State private var expandedPart: CGFloat = 92

    func body(content: Content) -> some View {
        content
            .materialTracksScrollOffset($offset)
            .safeAreaInset(edge: .top, spacing: 0) {
                // Always as tall as the expanded bar (see `PageHeader`); the bar inside is drawn shorter as the page scrolls, and only the bar takes clicks.
                PageHeader(title, detail: detail, nav: nav, back: back, scrollOffset: offset, column: column, side: side, expandedPart: $expandedPart) { trailing }
                    .frame(height: MaterialTopAppBarMetrics.collapsedHeight + expandedPart, alignment: .top)
                    .zIndex(1)
            }
    }
}

extension View {
    /// Puts the page's one header (back button, large title, a line of purpose, actions) above it, pinned, as a collapsing top app bar. See `PageHeader`.
    func pageHeader<Trailing: View>(_ title: String, detail: String? = nil, nav: SettingsNavigation, back: PageBack? = nil,
                                    column: CGFloat = ShellLayout.headerColumn(for: .form, side: 20), side: CGFloat = 20, @ViewBuilder trailing: () -> Trailing) -> some View {
        modifier(PinnedPageHeader(title: title, detail: detail, nav: nav, back: back, column: column, side: side, trailing: trailing()))
    }

    func pageHeader(_ title: String, detail: String? = nil, nav: SettingsNavigation, back: PageBack? = nil,
                    column: CGFloat = ShellLayout.headerColumn(for: .form, side: 20), side: CGFloat = 20) -> some View {
        modifier(PinnedPageHeader(title: title, detail: detail, nav: nav, back: back, column: column, side: side, trailing: EmptyView()))
    }
}

/// How long ago, in the plainest words. "Just now", "4 minutes ago", "yesterday".
func plainAgo(_ date: Date, now: Date = Date()) -> String {
    let seconds = now.timeIntervalSince(date)
    if seconds < 45 { return "just now" }
    let f = RelativeDateTimeFormatter(); f.unitsStyle = .full; f.dateTimeStyle = .named
    return f.localizedString(for: date, relativeTo: now)
}
