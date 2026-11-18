import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive navigation drawer: a column of full-width destinations, each an icon and a label on a pill (the chosen one on a
// secondary container pill), grouped into sections that each start with a small headline and are set apart by a divider. It takes the place of
// the rail from the expanded width up (`MaterialNavigationLayout`). Sizes, colours and rules are in RemapperCore (MaterialNavigationControls.swift).
//
// Keyboard, VoiceOver and Reduce Motion are the rail's (see MaterialNavigationRail.swift): one Tab stop, arrows move focus across every section
// without choosing, Return, Space or a click chooses, each item is a button that is selected or not with its badge as its value, a section's
// headline is a heading, and the indicator fades in instead of growing.

struct MaterialNavigationDrawer<ID: Hashable & Sendable>: View {
    let items: [NavigationItem<ID>]
    @Binding var selection: ID?
    var label = "Main navigation"
    /// The drawer's width: 360 by default (the official one), no less than 240 and no more than the room.
    var width: CGFloat = MaterialNavigationMetrics.drawerWidth
    var forcedStates: [ID: MaterialForcedState] = [:]
    /// See `MaterialNavigationList.onReselect`.
    var onReselect: ((ID) -> Void)?

    init(items: [NavigationItem<ID>], selection: Binding<ID?>, label: String = "Main navigation", width: CGFloat = MaterialNavigationMetrics.drawerWidth,
         forcedStates: [ID: MaterialForcedState] = [:], onReselect: ((ID) -> Void)? = nil) {
        self.items = items; _selection = selection; self.label = label; self.width = width; self.forcedStates = forcedStates; self.onReselect = onReselect
    }

    /// For a page that always has a destination chosen.
    init(items: [NavigationItem<ID>], selection: Binding<ID>, label: String = "Main navigation", width: CGFloat = MaterialNavigationMetrics.drawerWidth,
         forcedStates: [ID: MaterialForcedState] = [:]) {
        self.init(items: items, selection: Binding<ID?>(get: { selection.wrappedValue }, set: { new in if let new { selection.wrappedValue = new } }),
                  label: label, width: width, forcedStates: forcedStates)
    }

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        let drawerWidth = max(MaterialNavigationMetrics.drawerMinimumWidth, width)
        let indicator = MaterialNavigationMetrics.drawerIndicatorWidth(drawerWidth: drawerWidth)
        VStack(spacing: 0) {
            MaterialNavigationList(items: items, selection: $selection, label: label, spacing: 0, forcedStates: forcedStates,
                                   minimumHit: CGSize(width: indicator, height: MaterialNavigationMetrics.drawerItemHeight),
                                   sectionHeader: { section, index in AnyView(sectionHeader(section, index: index, indicator: indicator)) },
                                   onReselect: onReselect) { item, selected, state in
                MaterialDrawerItem(item: item, selected: selected, state: state, width: indicator)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, MaterialNavigationMetrics.drawerSectionGap * 2)
        .frame(width: drawerWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(material.color(MaterialNavigationMetrics.containerRole))
    }

    /// A divider between sections (not before the first) and the section's headline, if it has one.
    @ViewBuilder
    private func sectionHeader(_ section: NavigationSection<ID>, index: Int, indicator: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if index > 0 {
                Rectangle().fill(material.color(MaterialNavigationMetrics.dividerRole)).frame(height: MaterialNavigationMetrics.drawerDividerWidth)
                    .padding(.vertical, MaterialNavigationMetrics.drawerSectionGap)
                    .accessibilityHidden(true)
            }
            if let title = section.title {
                Text(title)
                    .font(interfaceFont.materialFont(MaterialNavigationMetrics.drawerHeadlineRole))
                    .foregroundStyle(material.color(MaterialNavigationMetrics.headlineRole))
                    .padding(.leading, MaterialNavigationMetrics.drawerLeadingSpace)
                    .frame(minHeight: MaterialNavigationMetrics.drawerHeadlineHeight, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .frame(width: indicator, alignment: .leading)
    }
}

/// One drawer item: the pill, with the icon, the label and the badge on it.
private struct MaterialDrawerItem<ID: Hashable & Sendable>: View {
    let item: NavigationItem<ID>
    let selected: Bool
    let state: MaterialControlState
    let width: CGFloat

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let colours = MaterialNavigationMetrics.drawerColours(selected: selected, interaction: state.interaction)
        let dim = MaterialNavigationMetrics.disabledPaint
        let shape = Capsule()
        HStack(spacing: MaterialNavigationMetrics.drawerIconLabelSpace) {
            Image(systemName: item.icon(selected: selected))
                .font(.system(size: MaterialNavigationMetrics.iconSize - 4, weight: selected ? .semibold : .regular))
                .foregroundStyle(state.disabled ? material.color(dim) : material.color(colours.icon))
                .frame(width: MaterialNavigationMetrics.iconSize, height: MaterialNavigationMetrics.iconSize)
            Text(item.title)
                .font(interfaceFont.materialFont(MaterialNavigationMetrics.drawerLabelRole))
                .foregroundStyle(state.disabled ? material.color(dim) : material.color(colours.label))
                .lineLimit(2)      // a long label wraps to a second line before it is cut; the row grows to hold it
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let badge = item.badge, badge.isVisible { MaterialNavigationBadge(badge: badge) }
        }
        .padding(.leading, MaterialNavigationMetrics.drawerLeadingSpace)
        .padding(.trailing, MaterialNavigationMetrics.drawerTrailingSpace)
        .padding(.vertical, 6)
        .frame(width: width, alignment: .leading)
        .frame(minHeight: MaterialNavigationMetrics.drawerItemHeight)
        .background {
            shape.fill(material.color(.secondaryContainer)).opacity(selected ? 1 : 0)
            shape.fill(material.color(colours.layer)).opacity(state.layerOpacity)
        }
        .overlay { if state.focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: MaterialNavigationMetrics.drawerItemHeight / 2 + MaterialControlMetrics.ringPad, style: .circular)) } }
        .animation(reduceMotion ? PerchMotion.reducedFade : PerchMotion.animation(.fastSpatial), value: selected)
        .materialEffects(.fastEffects, value: state.interaction)
    }
}
