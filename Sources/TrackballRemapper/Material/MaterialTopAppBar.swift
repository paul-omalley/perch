import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive top app bar: a navigation icon, a title (and an optional subtitle) and icon actions. A small bar is always 64 tall; a
// medium or large one shows its title big under the icons and collapses toward 64 as the page scrolls, the big title fading out as the small
// one fades in, while the container turns from the surface to a raised container. The collapse fraction, heights, fades and colours are in
// RemapperCore (MaterialTopAppBar.swift); this draws them from a scroll offset the page hands in (`scrollOffset`: how far the content has
// moved up, 0 at rest; `materialTracksScrollOffset` reads it from a ScrollView).
//
// Reduce Motion: the bar does not interpolate. It is expanded or collapsed, switching half way through the distance, and the two titles swap
// instead of cross-fading.
// VoiceOver: each title is a heading; while the bar is more than half collapsed the small title is the one in the accessibility tree, and
// before that the big one, so a heading is never read twice. Every icon is a button with a label.
// Keyboard: the icons are ordinary Material icon buttons: Tab, then Space or Return.

struct MaterialTopAppBar: View {
    let title: String
    var subtitle: String?
    var navigationIcon: MaterialAppBarAction?
    var actions: [MaterialAppBarAction] = []
    var style: MaterialTopAppBarStyle = .small
    /// How far the page content has scrolled up under the bar (0 at rest).
    var scrollOffset: CGFloat = 0
    /// For pictures and the checks only: Reduce Motion forced on or off in place of the system's.
    var forcedReduceMotion: Bool?
    /// Controls that are not icon buttons (a menu with a text label, such as the Buttons page's app picker), drawn before the icon actions.
    var trailingContent: AnyView?

    init(title: String, subtitle: String? = nil, navigationIcon: MaterialAppBarAction? = nil, actions: [MaterialAppBarAction] = [],
         style: MaterialTopAppBarStyle = .small, scrollOffset: CGFloat = 0, forcedReduceMotion: Bool? = nil, trailingContent: AnyView? = nil) {
        self.title = title; self.subtitle = subtitle; self.navigationIcon = navigationIcon; self.actions = actions
        self.style = style; self.scrollOffset = scrollOffset; self.forcedReduceMotion = forcedReduceMotion; self.trailingContent = trailingContent
    }

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let reduceMotion = forcedReduceMotion ?? systemReduceMotion
        let step = PerchTextStep(textSize)
        let rowHeight = MaterialTopAppBarMetrics.collapsedHeight(style: style, hasSubtitle: subtitle != nil, step: step)
        let hasSubtitle = subtitle != nil
        let raw = MaterialTopAppBarLogic.collapsedFraction(scrollOffset: scrollOffset, style: style, hasSubtitle: hasSubtitle, step: step)
        let fraction = MaterialTopAppBarLogic.displayedFraction(raw, reduceMotion: reduceMotion)
        let height = MaterialTopAppBarLogic.height(style: style, hasSubtitle: hasSubtitle, fraction: fraction, step: step)
        let container = MaterialTopAppBarLogic.containerColour(in: material, fraction: fraction)
        let collapsing = style != .small
        let collapsedOpacity = collapsing ? MaterialTopAppBarLogic.collapsedTitleOpacity(fraction: fraction) : 1
        let expandedOpacity = MaterialTopAppBarLogic.expandedTitleOpacity(fraction: fraction)
        let collapsedAccessible = !collapsing || MaterialTopAppBarLogic.collapsedTitleIsAccessible(fraction: fraction)

        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color(.sRGB, red: container.r, green: container.g, blue: container.b, opacity: container.a))
                .materialElevation(MaterialTopAppBarLogic.elevation(fraction: fraction))
            if collapsing {
                expandedTitle(role: MaterialTopAppBarMetrics.titleRole(style: style, expanded: true), opacity: expandedOpacity, height: height, iconsBottom: MaterialTopAppBarMetrics.iconsBottom(collapsed: MaterialTopAppBarMetrics.collapsedHeight(style: style, hasSubtitle: false, step: step)))
                    .accessibilityHidden(collapsedAccessible)
            }
            topRow(opacity: collapsedOpacity, titleAccessible: collapsedAccessible, height: rowHeight)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityElement(children: .contain)
    }

    // The 64 point row: navigation icon, the small title and its subtitle, the actions.
    private func topRow(opacity: Double, titleAccessible: Bool, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            if let navigationIcon {
                MaterialIconButton(systemImage: navigationIcon.systemImage, label: navigationIcon.label, style: .standard, size: .small, action: navigationIcon.action)
                    .disabled(!navigationIcon.isEnabled)
                    .padding(.leading, MaterialTopAppBarMetrics.horizontalPadding)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(interfaceFont.materialFont(.titleLarge))
                    .foregroundStyle(material.color(MaterialTopAppBarMetrics.titleRole))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if style == .small, let subtitle {
                    Text(subtitle)
                        .font(interfaceFont.materialFont(.labelMedium))
                        .foregroundStyle(material.color(MaterialTopAppBarMetrics.subtitleRole))
                        .lineLimit(1)
                }
            }
            .padding(.leading, navigationIcon == nil ? MaterialTopAppBarMetrics.titleInset + MaterialTopAppBarMetrics.horizontalPadding : 12)
            .opacity(opacity)
            .accessibilityHidden(!titleAccessible)
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                if let trailingContent { trailingContent.padding(.trailing, actions.isEmpty ? 8 : 4) }
                ForEach(actions) { action in
                    MaterialIconButton(systemImage: action.systemImage, label: action.label, style: .standard, size: .small, focus: action.focus, action: action.action)
                        .disabled(!action.isEnabled)
                }
            }
            .padding(.trailing, MaterialTopAppBarMetrics.horizontalPadding)
        }
        .frame(height: height)
    }

    // The big title, pinned to the bottom of the bar, under the icons.
    private func expandedTitle(role: MaterialTypeRole, opacity: Double, height: CGFloat, iconsBottom: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            Text(title)
                .font(interfaceFont.materialFont(role))
                .foregroundStyle(material.color(MaterialTopAppBarMetrics.titleRole))
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(interfaceFont.materialFont(MaterialTopAppBarMetrics.subtitleRole(style: style, expanded: true)))
                    .foregroundStyle(material.color(MaterialTopAppBarMetrics.subtitleRole))
                    .lineLimit(1)
            }
        }
        .padding(.leading, MaterialTopAppBarMetrics.titleInset + MaterialTopAppBarMetrics.horizontalPadding)
        .padding(.trailing, MaterialTopAppBarMetrics.horizontalPadding + 12)
        .padding(.bottom, MaterialTopAppBarMetrics.titleBottomPadding(style: style))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        // Clipped above the icons' bottom edge: as the bar collapses the title rises, and must not ride over the navigation icon or the small title.
        .mask { VStack(spacing: 0) { Color.clear.frame(height: iconsBottom); Rectangle() } }
        .opacity(opacity)
    }
}

extension View {
    /// Feeds a top app bar: keeps `offset` at how far this scroll view's content has moved up (0 at rest, never negative).
    func materialTracksScrollOffset(_ offset: Binding<CGFloat>) -> some View {
        onScrollGeometryChange(for: CGFloat.self) { geometry in max(0, geometry.contentOffset.y + geometry.contentInsets.top) } action: { _, new in
            if offset.wrappedValue != new { offset.wrappedValue = new }
        }
    }
}
