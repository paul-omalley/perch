import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive list: a section (`MaterialListSection`) of separate items 2 points apart, each on a surface container tier, with large
// corners at the two outer ends of the section and small ones where items meet, and a selected item that goes secondary container with large
// corners all round. An item (`MaterialListItem`) has a headline, optional supporting text, and optional leading and trailing content (an icon,
// a switch, a value). Sizes, spacing, corners and colours are in RemapperCore (MaterialInputControls.swift).
//
// An item with an `action` is a button: it takes focus, Space or Return activates it, it has hover, focus and press washes, and VoiceOver says
// its headline (and supporting text as its value) and that it is a button, and whether it is selected. An item with no action is just a row:
// it is not focusable, and anything in its leading or trailing content (a switch, say) is reached on its own. A section is a labelled group and
// its title is a heading.

/// Where an item sits in its section, so it can pick its corners.
struct MaterialListPosition: Equatable {
    var index = 0
    var count = 1
    var tier: MaterialListTier = .standard
}

private struct MaterialListPositionKey: EnvironmentKey {
    static let defaultValue = MaterialListPosition()
}

extension EnvironmentValues {
    var materialListPosition: MaterialListPosition {
        get { self[MaterialListPositionKey.self] }
        set { self[MaterialListPositionKey.self] = newValue }
    }
}

/// A section of list items under an optional title. The items are the content, in order.
struct MaterialListSection<Content: View>: View {
    let title: String?
    var tier: MaterialListTier = .standard
    let content: Content

    init(title: String? = nil, tier: MaterialListTier = .standard, @ViewBuilder content: () -> Content) {
        self.title = title; self.tier = tier; self.content = content()
    }

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(interfaceFont.materialFont(MaterialListMetrics.sectionTitleRole))
                    .foregroundStyle(material.color(.onSurfaceVariant))
                    .padding(.horizontal, MaterialListMetrics.leadingSpace)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
            }
            // An environment value set on a resolved subview (`Group(subviews:)`) never reaches the view inside it, so the items cannot be told their
            // own index (every item read the default, one item alone, and no section was segmented; found in Task 13 part 2). Instead every item is
            // told it sits inside a section (a value set on the content before it is split does reach each item), draws the small inner corners
            // (or large all round when selected), and the section rounds the two outer ends by clipping the first and the last item.
            VStack(spacing: MaterialListMetrics.segmentedGap) {
                Group(subviews: content.environment(\.materialListPosition, MaterialListPosition(index: 1, count: 3, tier: tier))) { subviews in
                    ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                        let outer = MaterialCorner.large.radius(forHeight: MaterialListMetrics.minimumHeight(lines: 1))
                        let top = index == 0 ? outer : 0, bottom = index == subviews.count - 1 ? outer : 0
                        subview.clipShape(UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top),
                                                                  style: .circular))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title ?? "")
    }
}

struct MaterialListItem<Leading: View, Trailing: View>: View {
    let headline: String
    var supporting: String?
    var isSelected = false
    /// Makes the item a button.
    var action: (() -> Void)?
    /// For pictures only (see `MaterialForcedState`).
    var forcedState: MaterialForcedState?
    let leading: Leading
    let trailing: Trailing

    init(headline: String, supporting: String? = nil, isSelected: Bool = false, action: (() -> Void)? = nil, forcedState: MaterialForcedState? = nil,
         @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.headline = headline; self.supporting = supporting; self.isSelected = isSelected; self.action = action
        self.forcedState = forcedState; self.leading = leading(); self.trailing = trailing()
    }

    @Environment(\.materialListPosition) private var position
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        if let action {
            Button(action: action) { Color.clear.frame(height: MaterialListMetrics.minimumHeight(lines: 1)) }
                .buttonStyle(MaterialStatefulButtonStyle(forced: forcedState, minimumHit: CGSize(width: 40, height: MaterialListMetrics.minimumHeight(lines: 1))) { state in
                    MaterialListRow(headline: headline, supporting: supporting, selected: isSelected, position: position, state: state,
                                    leading: leading, trailing: trailing)
                })
                .materialKeyboardActivation(action: action)
                .materialAccessibility(.groupMember(label: headline, selected: isSelected, mode: .single, enabled: enabled))
                .modifier(SupportingValue(supporting: supporting))
        } else {
            MaterialListRow(headline: headline, supporting: supporting, selected: isSelected, position: position,
                            state: MaterialControlState(interaction: .rest, disabled: !enabled), leading: leading, trailing: trailing)
                .accessibilityElement(children: .contain)
        }
    }

    private struct SupportingValue: ViewModifier {
        let supporting: String?
        func body(content: Content) -> some View {
            if let supporting { content.accessibilityValue(supporting) } else { content }
        }
    }
}

extension MaterialListItem where Leading == EmptyView, Trailing == EmptyView {
    init(headline: String, supporting: String? = nil, isSelected: Bool = false, action: (() -> Void)? = nil, forcedState: MaterialForcedState? = nil) {
        self.init(headline: headline, supporting: supporting, isSelected: isSelected, action: action, forcedState: forcedState,
                  leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

extension MaterialListItem where Trailing == EmptyView {
    init(headline: String, supporting: String? = nil, isSelected: Bool = false, action: (() -> Void)? = nil, forcedState: MaterialForcedState? = nil,
         @ViewBuilder leading: () -> Leading) {
        self.init(headline: headline, supporting: supporting, isSelected: isSelected, action: action, forcedState: forcedState,
                  leading: leading, trailing: { EmptyView() })
    }
}

extension MaterialListItem where Leading == EmptyView {
    init(headline: String, supporting: String? = nil, isSelected: Bool = false, action: (() -> Void)? = nil, forcedState: MaterialForcedState? = nil,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(headline: headline, supporting: supporting, isSelected: isSelected, action: action, forcedState: forcedState,
                  leading: { EmptyView() }, trailing: trailing)
    }
}

/// A 24 point icon for an item's leading or trailing slot, in the item's own icon colour.
struct MaterialListIcon: View {
    let systemImage: String
    var body: some View {
        Image(systemName: systemImage).font(.system(size: 20)).frame(width: MaterialListMetrics.iconSize, height: MaterialListMetrics.iconSize)
    }
}

private struct MaterialListRow<Leading: View, Trailing: View>: View {
    let headline: String
    let supporting: String?
    let selected: Bool
    let position: MaterialListPosition
    let state: MaterialControlState
    let leading: Leading
    let trailing: Trailing

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let colours = MaterialListMetrics.colours(tier: position.tier, selected: selected, disabled: state.disabled)
        let corners = MaterialListMetrics.corners(index: position.index, count: position.count, selected: selected)
        let height = MaterialListMetrics.minimumHeight(lines: supporting == nil ? 1 : 2)
        let top = corners.top.radius(forHeight: height), bottom = corners.bottom.radius(forHeight: height)
        let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top), style: .circular)
        let layer = state.disabled ? colours.disabledLayerOpacity : state.layerOpacity

        HStack(spacing: MaterialListMetrics.betweenSpace) {
            // A control inside an item (a switch in the trailing slot) is not what the item's focus belongs to.
            leading.foregroundStyle(material.color(colours.leadingIcon)).environment(\.materialFocused, false)
            VStack(alignment: .leading, spacing: 0) {
                Text(headline).font(interfaceFont.materialFont(MaterialListMetrics.headlineRole)).foregroundStyle(material.color(colours.headline))
                if let supporting {
                    Text(supporting).font(interfaceFont.materialFont(MaterialListMetrics.supportingRole)).foregroundStyle(material.color(colours.supporting))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            trailing.foregroundStyle(material.color(colours.trailingIcon)).environment(\.materialFocused, false)
        }
        .padding(.leading, MaterialListMetrics.leadingSpace)
        .padding(.trailing, MaterialListMetrics.trailingSpace)
        .padding(.vertical, MaterialListMetrics.verticalSpace)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .background(shape.fill(material.color(colours.container)))
        .overlay { shape.fill(material.color(colours.layer)).opacity(layer).allowsHitTesting(false) }
        .overlay {
            // The focus ring of a list item is drawn inside it (Material's inner offset), so it does not run into the next item.
            if state.focused {
                shape.inset(by: MaterialStateLayer.focusRingOffset)
                    .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: selected)
        .materialEffects(.fastEffects, value: state.interaction)
        .materialEffects(value: selected)
    }
}
