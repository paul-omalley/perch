import AppKit
import RemapperCore
import SwiftUI

/// The few shared pieces of Perch's look, so every page agrees: a quiet card with a hairline edge, a pill for status, buttons that answer
/// the press, materials that know about accessibility, and the page header. The values are written down in docs/design-system.md.

// MARK: - Colour

extension Color {
    private static func dynamic(_ light: DesignColour, _ dark: DesignColour) -> Color {
        func ns(_ c: DesignColour) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a) }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light)
        })
    }

    /// Secondary text. At least 4.5 : 1 on the window and on a card in light and dark (the system's own is about 3.7 : 1 in light).
    static let perchSecondary = dynamic(PerchPalette.secondary(.light), PerchPalette.secondary(.dark))
    /// The quietest text that is still meant to be read.
    static let perchTertiary = dynamic(PerchPalette.tertiary(.light), PerchPalette.tertiary(.dark))
    /// What a material becomes when Reduce Transparency is on.
    static let perchSolidSurface = dynamic(PerchPalette.solidSurface(.light), PerchPalette.solidSurface(.dark))
}

extension ShapeStyle where Self == Color {
    static var perchSecondary: Color { Color.perchSecondary }
    static var perchTertiary: Color { Color.perchTertiary }
}

// MARK: - Surfaces

private struct CardSurface: ViewModifier {
    var radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.primary.opacity(contrast == .increased ? 0.35 : 0.07), lineWidth: 1))
    }
}

/// A material that knows about accessibility: with Reduce Transparency on it becomes a solid surface, and with Increase Contrast on its
/// hairline gets much stronger. Use this instead of `.background(.regularMaterial)` so a person who needs either gets it everywhere.
/// Never lay one translucent layer over another: a material sits over solid content, not over a second material.
private struct PerchMaterial<S: InsettableShape>: ViewModifier {
    let material: Material
    let shape: S
    var hairline: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background { if reduceTransparency { shape.fill(Color.perchSolidSurface) } else { shape.fill(material) } }
            .overlay { shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : hairline), lineWidth: contrast == .increased ? 1.5 : 1) }
    }
}

extension View {
    /// The card background used across pages: a soft tone with a hairline edge. The caller sets the padding.
    func perchCardSurface(radius: CGFloat = 16) -> some View { modifier(CardSurface(radius: radius)) }
    /// A padded card.
    func perchCard(radius: CGFloat = 16) -> some View { padding(16).perchCardSurface(radius: radius) }

    /// `.background(material, in: shape)` with the Reduce Transparency and Increase Contrast fallbacks.
    func perchMaterial<S: InsettableShape>(_ material: Material = .regularMaterial, in shape: S, hairline: Double = 0.10) -> some View {
        modifier(PerchMaterial(material: material, shape: shape, hairline: hairline))
    }

    /// A sheet's own background: a material normally, a solid surface with Reduce Transparency on. It replaces the sheet's default, so
    /// no two translucent layers sit on top of each other.
    func perchSheetBackground() -> some View { presentationBackground { PerchSheetFill() } }
}

private struct PerchSheetFill: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        if reduceTransparency { Rectangle().fill(Color.perchSolidSurface) } else { Rectangle().fill(.regularMaterial) }
    }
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
        case .neutral: return .secondary
        case .good: return .green
        case .warning: return .orange
        case .bad: return .red
        case .info: return .accentColor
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

/// Feedback on everything tappable. The press answers on the way down, not on release: it settles to 97 percent and dims at once, then lets
/// go with the `quick` ease out. A hover adds a faint fill, and keyboard focus draws a ring in the same shape as the control. With Reduce
/// Motion on it only dims. Turn the hover fill off (`hover: false`) for a control that draws its own, and the scale off for a wide row.
struct PerchPressStyle: ButtonStyle {
    var radius: CGFloat = 12
    var hover = true
    var scale = true

    func makeBody(configuration: Configuration) -> some View {
        PerchPressBody(configuration: configuration, radius: radius, hover: hover, scale: scale)
    }
}

private struct PerchPressBody: View {
    let configuration: ButtonStyleConfiguration
    let radius: CGFloat
    let hover: Bool
    let scale: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .scaleEffect(pressed && scale && !reduceMotion ? 0.97 : 1)
            .opacity(pressed ? 0.7 : 1)
            .overlay { if hover && hovering && enabled && !pressed { shape.fill(Color.primary.opacity(0.05)).allowsHitTesting(false) } }
            .overlay { if focused { shape.strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false) } }
            .contentShape(shape)
            .onHover { hovering = $0 }
            // Down is instant; up and hover use the quick ease out.
            .animation(reduceMotion || pressed ? nil : PerchMotion.quick, value: pressed)
            .animation(reduceMotion ? nil : PerchMotion.quick, value: hovering)
    }
}

/// The old name, kept so existing call sites read the same: it is the new style with its defaults.
typealias PressableStyle = PerchPressStyle

extension View {
    /// `perchPress()`: press, hover and focus feedback for a button whose label is a custom surface (tile, row, chip). `radius` is the shape of
    /// the surface, so the hover fill and the focus ring follow its corners.
    func perchPress(radius: CGFloat = 12, hover: Bool = true, scale: Bool = true) -> some View {
        buttonStyle(PerchPressStyle(radius: radius, hover: hover, scale: scale)).focusEffectDisabled()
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
            .foregroundStyle(Color.accentColor)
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
                    .background(.background)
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
                Rectangle().fill(Color.primary.opacity(0.5)).frame(height: 1)       // a plain strong line for those who asked for contrast
            } else {
                LinearGradient(colors: [Color.perchSolidSurface.opacity(reduceTransparency ? 0.95 : 0.7), .clear],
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
