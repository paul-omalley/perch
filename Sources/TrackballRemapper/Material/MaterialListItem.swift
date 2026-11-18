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

/// Where an item sits. On its own (the default) an item draws its whole surface, corners and focus ring itself; inside a section it is told only that
/// (`insideSection`), because an environment value set on a resolved subview never reaches the view inside it (`Group(subviews:)` and the variadic
/// tree alike, checked on macOS 26), so it cannot be told its index. Inside a section the item draws only its content and publishes its surface
/// (`MaterialListChrome`) as a preference, which does flow up out of a subview; the section, which knows each subview's index, draws the surface,
/// the state layer and the focus ring with the right corners (Task 13 part 2 fix I1: clipping the item to its outer corners cut the ring and turned
/// some symbols white in pictures).
struct MaterialListPosition: Equatable {
    var index = 0
    var count = 1
    var tier: MaterialListTier = .standard
    var insideSection = false

    static func insideSection(tier: MaterialListTier) -> MaterialListPosition { MaterialListPosition(tier: tier, insideSection: true) }
}

/// What an item inside a section asks the section to draw under and over it.
struct MaterialListChrome: Equatable {
    var container: MaterialPaint
    var layer: MaterialRole = .onSurface
    var layerOpacity: Double = 0
    var focused = false
    var selected = false
}

struct MaterialListChromeKey: PreferenceKey {
    static let defaultValue: MaterialListChrome? = nil
    static func reduce(value: inout MaterialListChrome?, nextValue: () -> MaterialListChrome?) { value = value ?? nextValue() }
}

extension View {
    /// An item's surface: drawn here when the item stands alone, published to its section when it is inside one.
    @ViewBuilder func materialListChrome(_ chrome: MaterialListChrome, position: MaterialListPosition, height: CGFloat, material: MaterialScheme) -> some View {
        if position.insideSection {
            preference(key: MaterialListChromeKey.self, value: chrome)
        } else {
            let corners = MaterialListMetrics.corners(index: position.index, count: position.count, selected: chrome.selected)
            modifier(MaterialListChromeDrawing(chrome: chrome, top: corners.top.radius(forHeight: height), bottom: corners.bottom.radius(forHeight: height), material: material))
        }
    }
}

/// Draws an item's surface, state layer and focus ring (the ring inside the item, Material's inner offset, so it does not run into the next item).
struct MaterialListChromeDrawing: ViewModifier {
    let chrome: MaterialListChrome
    let top: CGFloat
    let bottom: CGFloat
    let material: MaterialScheme

    func body(content: Content) -> some View {
        let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top), style: .circular)
        content
            .background(shape.fill(material.color(chrome.container)))
            .overlay { shape.fill(material.color(chrome.layer)).opacity(chrome.layerOpacity).allowsHitTesting(false) }
            .overlay {
                if chrome.focused {
                    shape.inset(by: MaterialStateLayer.focusRingOffset)
                        .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                        .allowsHitTesting(false)
                }
            }
    }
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
            // Each item is told it is inside a section, and publishes its surface; the section draws it with the corners for the item's place
            // (see `MaterialListPosition`).
            VStack(spacing: MaterialListMetrics.segmentedGap) {
                Group(subviews: content.environment(\.materialListPosition, .insideSection(tier: tier))) { subviews in
                    ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                        subview
                            .backgroundPreferenceValue(MaterialListChromeKey.self) { chrome in
                                if let chrome { surface(chrome, index: index, count: subviews.count) }
                            }
                            .overlayPreferenceValue(MaterialListChromeKey.self) { chrome in
                                if let chrome, chrome.focused { ring(chrome, index: index, count: subviews.count) }
                            }
                            .transformPreference(MaterialListChromeKey.self) { $0 = nil }      // this section's items are drawn; nothing goes further up
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title ?? "")
    }

    @MaterialReduceMotion private var reduceMotion

    private func shape(_ chrome: MaterialListChrome, index: Int, count: Int, inset: CGFloat = 0) -> some InsettableShape {
        let corners = MaterialListMetrics.corners(index: index, count: count, selected: chrome.selected)
        let h = MaterialListMetrics.minimumHeight(lines: 1)
        let top = corners.top.radius(forHeight: h), bottom = corners.bottom.radius(forHeight: h)
        return UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top), style: .circular)
    }

    private func surface(_ chrome: MaterialListChrome, index: Int, count: Int) -> some View {
        let s = shape(chrome, index: index, count: count)
        return ZStack {
            s.fill(material.color(chrome.container))
            s.fill(material.color(chrome.layer)).opacity(chrome.layerOpacity)
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: chrome.selected)
    }

    /// The focus ring for the item at `index`: the item's own corners for its place, inset by Material's inner offset, so it is whole at every corner.
    private func ring(_ chrome: MaterialListChrome, index: Int, count: Int) -> some View {
        shape(chrome, index: index, count: count).inset(by: MaterialStateLayer.focusRingOffset)
            .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
            .allowsHitTesting(false)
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
    /// What VoiceOver reads as the item's value, when it is more than the supporting text (a chip at the end that says how many things differ). Nil: the
    /// supporting text. Added by Task 13 part 3 for the History page, whose entries carry that chip.
    var spoken: String?
    /// For a list that is ONE Tab stop with its own arrow keys (the History page's snapshots): whether this item takes a Tab stop, and the focus state its
    /// parent reads and sets. The item keeps drawing its own focus ring from it (an environment value set outside would be shadowed by the item's own).
    var externalFocus: FocusState<Bool>.Binding?
    var isFocusStop = true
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
                .materialKeyboardActivation(action: action, isFocusable: isFocusStop, focus: externalFocus)
                .materialAccessibility(.groupMember(label: headline, selected: isSelected, mode: .single, enabled: enabled))
                .modifier(SupportingValue(supporting: spoken ?? supporting))
        } else {
            MaterialListRow(headline: headline, supporting: supporting, selected: isSelected, position: position,
                            state: MaterialControlState(interaction: .rest, disabled: !enabled), leading: leading, trailing: trailing)
                .accessibilityElement(children: .contain)
        }
    }

    /// The same item, told what to read as its value.
    func spokenValue(_ value: String?) -> Self { var copy = self; copy.spoken = value; return copy }

    /// The same item as one member of a roving list: only the member that is `isStop` is a Tab stop, and `focus` is its focus state.
    func rovingFocus(_ focus: FocusState<Bool>.Binding, isStop: Bool) -> Self { var copy = self; copy.externalFocus = focus; copy.isFocusStop = isStop; return copy }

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
        Image(systemName: systemImage).font(.system(size: 20))
            .frame(width: MaterialListMetrics.iconSize, height: MaterialListMetrics.iconSize)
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
        let height = MaterialListMetrics.minimumHeight(lines: supporting == nil ? 1 : 2)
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
        .materialListChrome(MaterialListChrome(container: colours.container, layer: colours.layer, layerOpacity: layer, focused: state.focused, selected: selected),
                            position: position, height: height, material: material)
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: selected)
        .materialEffects(.fastEffects, value: state.interaction)
        .materialEffects(value: selected)
    }
}
