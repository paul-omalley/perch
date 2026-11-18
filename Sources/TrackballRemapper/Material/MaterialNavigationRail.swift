import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive navigation rail: a narrow column of destinations, each an icon in a pill (the active one on a secondary container
// pill) with its label under it, and an optional header (a menu button or a FAB) above. At compact and medium widths this is the main navigation
// (`MaterialNavigationLayout`); from the expanded width up the drawer takes over. Sizes, colours and rules are in RemapperCore
// (MaterialNavigationControls.swift).
//
// Keyboard (roving focus, like the radio group): the rail is ONE Tab stop. Tab lands on the chosen item, or the first enabled one. Down and Up
// (and Right and Left, for a rail laid out the other way) move focus to the next or previous enabled item, wrapping and skipping disabled ones;
// Home and End go to the ends. The arrow keys move focus but do not choose, because choosing changes the page: Return, Space or a click does.
// VoiceOver: the rail is a labelled group; each item is a button that says whether it is selected (VoiceOver says "selected"), with its badge
// as its value. Reduce Motion: the indicator appears with a fade, without growing from the middle.

/// One list of navigation items with the roving keyboard, the accessibility and the selection rules, drawn by `visual`. The rail and the drawer
/// are this with different pictures.
struct MaterialNavigationList<ID: Hashable & Sendable, Visual: View>: View {
    let items: [NavigationItem<ID>]
    @Binding var selection: ID?
    /// What VoiceOver calls the list ("Main navigation").
    let label: String
    var spacing: CGFloat = 0
    /// For pictures only: states forced on items (see `MaterialForcedState`).
    var forcedStates: [ID: MaterialForcedState] = [:]
    let minimumHit: CGSize
    /// What stands before each run of items from one section (the drawer's headline and divider); nil draws none.
    var sectionHeader: ((NavigationSection<ID>, Int) -> AnyView)?
    /// Called when the item already chosen is chosen again (a click, Return or Space on it): the shell uses it to go back to the top of that
    /// destination, as a reselected navigation item does in Material. nil does nothing, the rule `NavigationSelection.choose` gives.
    var onReselect: ((ID) -> Void)?
    let visual: (NavigationItem<ID>, Bool, MaterialControlState) -> Visual

    @FocusState private var focusedID: ID?
    /// The item that last had focus: the roving Tab stop follows it, so arrow keys can move focus without choosing.
    @State private var rovingStop: ID?
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let chosenStop = NavigationSelection.tabStop(selection: selection, in: items)
        let tabStop = rovingStop.flatMap { id in items.contains { $0.id == id && $0.isEnabled } ? id : nil } ?? chosenStop
        let sections = NavigationSelection.sections(of: items)
        VStack(spacing: spacing) {
            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                if let sectionHeader { sectionHeader(section, index) }
                ForEach(section.items) { item in row(item, tabStop: tabStop) }
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .home, .end]) { press in
            guard let step = step(for: press.key),
                  let target = NavigationSelection.move(from: focusedID ?? selection, step: step, in: items) else { return .ignored }
            rovingStop = target
            DispatchQueue.main.async { focusedID = target }
            return .handled
        }
        .onChange(of: selection) { _, _ in rovingStop = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func row(_ item: NavigationItem<ID>, tabStop: ID?) -> some View {
        let selected = item.id == selection
        let choose = {
            if let chosen = NavigationSelection.choose(item.id, selection: selection, in: items) { selection = chosen }
            else if item.id == selection, item.isEnabled { onReselect?(item.id) }
        }
        return Button(action: choose) { Color.clear.frame(width: minimumHit.width, height: minimumHit.height) }
            .buttonStyle(MaterialStatefulButtonStyle(forced: forcedStates[item.id], minimumHit: minimumHit) { state in
                visual(item, selected, state)
            })
            .disabled(!item.isEnabled)
            // The Button is not a Tab stop of its own (with Full Keyboard Access on it would be a second one beside this); this view is.
            .focusable(false)
            .focusable(item.id == tabStop)
            .focused($focusedID, equals: item.id)
            .environment(\.materialFocused, focusedID == item.id)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in
                guard press.key == .space || press.key == .return else { return .ignored }
                choose()
                return .handled
            }
            .materialAccessibility(.groupMember(label: item.title, selected: selected, mode: .single, enabled: item.isEnabled))
            .modifier(NavigationBadgeValue(spoken: NavigationSelection.spokenValue(of: item)))
    }

    /// Up and Left go back, Down and Right go forward (Left and Right swap in a right to left layout), Home and End go to the ends.
    private func step(for key: KeyEquivalent) -> MaterialButtonGroupLogic.Step? {
        let rtl = layoutDirection == .rightToLeft
        switch key {
        case .upArrow: return .previous
        case .downArrow: return .next
        case .leftArrow: return rtl ? .next : .previous
        case .rightArrow: return rtl ? .previous : .next
        case .home: return .first
        case .end: return .last
        default: return nil
        }
    }
}

private struct NavigationBadgeValue: ViewModifier {
    let spoken: String?
    func body(content: Content) -> some View {
        if let spoken { content.accessibilityValue(spoken) } else { content }
    }
}

/// A badge: a 6 point dot, or a 16 point pill with a count.
struct MaterialNavigationBadge: View {
    let badge: NavigationBadge
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        if let text = badge.text {
            Text(text)
                .font(interfaceFont.materialFont(MaterialNavigationMetrics.largeBadgeRole))
                .foregroundStyle(material.color(MaterialNavigationMetrics.badgeLabel))
                .padding(.horizontal, 4)
                .frame(minWidth: MaterialNavigationMetrics.largeBadgeSize, minHeight: MaterialNavigationMetrics.largeBadgeSize)
                .fixedSize()      // a count is never cut to "9...", whatever the text size
                .background(Capsule().fill(material.color(MaterialNavigationMetrics.badgeContainer)))
                .accessibilityHidden(true)
        } else if badge.isVisible {
            Circle().fill(material.color(MaterialNavigationMetrics.badgeContainer))
                .frame(width: MaterialNavigationMetrics.smallBadgeSize, height: MaterialNavigationMetrics.smallBadgeSize)
                .accessibilityHidden(true)
        }
    }
}

struct MaterialNavigationRail<ID: Hashable & Sendable, Header: View>: View {
    let items: [NavigationItem<ID>]
    @Binding var selection: ID?
    var label = "Main navigation"
    var forcedStates: [ID: MaterialForcedState] = [:]
    /// See `MaterialNavigationList.onReselect`.
    var onReselect: ((ID) -> Void)?
    let header: Header

    init(items: [NavigationItem<ID>], selection: Binding<ID?>, label: String = "Main navigation", forcedStates: [ID: MaterialForcedState] = [:],
         onReselect: ((ID) -> Void)? = nil, @ViewBuilder header: () -> Header) {
        self.items = items; _selection = selection; self.label = label; self.forcedStates = forcedStates; self.onReselect = onReselect; self.header = header()
    }

    @Environment(\.material) private var material
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let scale = PerchTypeScale.multiplier(for: PerchTextStep(textSize))
        let width = MaterialNavigationMetrics.railWidth(textScale: scale)
        let itemHeight = MaterialNavigationMetrics.railItemHeight(textScale: scale)
        VStack(spacing: 0) {
            header.padding(.bottom, 16)
            MaterialNavigationList(items: items, selection: $selection, label: label, spacing: MaterialNavigationMetrics.railItemGap, forcedStates: forcedStates,
                                   minimumHit: CGSize(width: width, height: itemHeight),
                                   sectionHeader: nil, onReselect: onReselect) { item, selected, state in
                MaterialRailItem(item: item, selected: selected, state: state, width: width, height: itemHeight)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, MaterialNavigationMetrics.railTopSpace)
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(material.color(MaterialNavigationMetrics.containerRole))
    }
}

extension MaterialNavigationRail where Header == EmptyView {
    init(items: [NavigationItem<ID>], selection: Binding<ID?>, label: String = "Main navigation", forcedStates: [ID: MaterialForcedState] = [:]) {
        self.init(items: items, selection: selection, label: label, forcedStates: forcedStates) { EmptyView() }
    }

    /// For a page that always has a destination chosen.
    init(items: [NavigationItem<ID>], selection: Binding<ID>, label: String = "Main navigation", forcedStates: [ID: MaterialForcedState] = [:]) {
        self.init(items: items, selection: Binding<ID?>(get: { selection.wrappedValue }, set: { new in if let new { selection.wrappedValue = new } }),
                  label: label, forcedStates: forcedStates) { EmptyView() }
    }
}

/// One rail item: the icon in its pill, the label under it.
private struct MaterialRailItem<ID: Hashable & Sendable>: View {
    let item: NavigationItem<ID>
    let selected: Bool
    let state: MaterialControlState
    /// The rail's width and an item's height at the current text size (see `MaterialNavigationMetrics.railWidth(textScale:)`).
    let width: CGFloat
    let height: CGFloat

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let colours = MaterialNavigationMetrics.railColours(selected: selected, interaction: state.interaction)
        let dim = MaterialNavigationMetrics.disabledPaint
        let indicatorWidth = MaterialNavigationMetrics.railIndicatorWidth, indicatorHeight = MaterialNavigationMetrics.railIndicatorHeight
        VStack(spacing: MaterialNavigationMetrics.railIconLabelSpace) {
            ZStack {
                // The pill: the chosen item's indicator, and the state layer (which is drawn over the pill's shape for every item).
                Capsule().fill(material.color(.secondaryContainer))
                    .opacity(selected ? 1 : 0)
                    .scaleEffect(x: selected || reduceMotion ? 1 : 0.4, y: 1)
                Capsule().fill(material.color(colours.layer)).opacity(state.layerOpacity)
                Image(systemName: item.icon(selected: selected))
                    .font(.system(size: MaterialNavigationMetrics.iconSize - 4, weight: selected ? .semibold : .regular))
                    .foregroundStyle(state.disabled ? material.color(dim) : material.color(colours.icon))
                    .frame(width: MaterialNavigationMetrics.iconSize, height: MaterialNavigationMetrics.iconSize)
                if let badge = item.badge, badge.isVisible {
                    MaterialNavigationBadge(badge: badge)
                        .offset(x: badge.text == nil ? 10 : 14, y: badge.text == nil ? -9 : -10)
                }
                if state.focused {
                    MaterialFocusRing(shape: RoundedRectangle(cornerRadius: indicatorHeight / 2 + MaterialControlMetrics.ringPad, style: .circular))
                }
            }
            .frame(width: indicatorWidth, height: indicatorHeight)
            Text(item.title)
                .font(interfaceFont.materialFont(MaterialNavigationMetrics.railLabelRole, emphasised: selected))
                .foregroundStyle(state.disabled ? material.color(dim) : material.color(colours.label))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: width - 8)
        }
        .frame(width: width, height: height)
        .animation(reduceMotion ? PerchMotion.reducedFade : PerchMotion.animation(.fastSpatial), value: selected)
        .materialEffects(.fastEffects, value: state.interaction)
    }
}
