import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive radio group: a column (or row) of 20 point rings with a 12 point dot in the chosen one, each with its title, and
// a 40 point state layer. Sizes, colours and states are in RemapperCore (MaterialSelectionControls.swift).
//
// Keyboard (roving focus, the WAI-ARIA radio group, which is also what the system's radio group does): the group is ONE Tab stop. Tab lands on the
// selected member, or the first enabled one if none is chosen. Down and Right (Up and Left) select the next (previous) enabled member and move
// focus to it, wrapping at the ends and skipping disabled ones; Home and End go to the first and last. Space or Return selects the focused
// member. In a right to left layout Left and Right swap.
//
// VoiceOver: the group stands in for the system's own radio group (`accessibilityRepresentation` with a `Picker` in the radio group style), so it
// is announced as a radio group with the label, each member is a radio button saying whether it is selected, and VoiceOver can press them.
// Reduce Motion: the dot appears without growing.

struct MaterialRadioItem<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    var isEnabled = true

    init(id: ID, title: String, isEnabled: Bool = true) { self.id = id; self.title = title; self.isEnabled = isEnabled }
}

struct MaterialRadioGroup<ID: Hashable>: View {
    /// What VoiceOver calls the group ("Appearance", "Pointer speed").
    let label: String
    let items: [MaterialRadioItem<ID>]
    @Binding var selection: ID?
    var axis: Axis = .vertical
    /// For pictures only: states forced on members by index (see `MaterialForcedState`).
    var forcedStates: [Int: MaterialForcedState] = [:]

    init(label: String, items: [MaterialRadioItem<ID>], selection: Binding<ID?>, axis: Axis = .vertical, forcedStates: [Int: MaterialForcedState] = [:]) {
        self.label = label; self.items = items; _selection = selection; self.axis = axis; self.forcedStates = forcedStates
    }

    @FocusState private var focusedIndex: Int?
    @Environment(\.layoutDirection) private var layoutDirection

    private var enabledFlags: [Bool] { items.map(\.isEnabled) }
    private var selectedIndex: Int? { items.firstIndex { $0.id == selection } }

    var body: some View {
        let tabStop = MaterialRadioLogic.tabStop(selected: selectedIndex, enabled: enabledFlags)
        let rows = ForEach(items.indices, id: \.self) { member(at: $0, tabStop: tabStop) }
        Group {
            if axis == .vertical { VStack(alignment: .leading, spacing: 0) { rows } } else { HStack(alignment: .center, spacing: 12) { rows } }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
            guard let step = step(for: press.key) else { return .ignored }
            guard let target = MaterialRadioLogic.arrow(from: focusedIndex ?? selectedIndex, step: step, enabled: enabledFlags) else { return .ignored }
            select(target)
            DispatchQueue.main.async { focusedIndex = target }
            return .handled
        }
        .accessibilityRepresentation {
            Picker(label, selection: $selection) {
                ForEach(items) { item in Text(item.title).tag(Optional(item.id)).selectionDisabled(!item.isEnabled) }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        }
    }

    private func member(at index: Int, tabStop: Int?) -> some View {
        let item = items[index]
        let isSelected = index == selectedIndex
        return Button { select(index) } label: { Color.clear.frame(height: MaterialButtonMetrics.minimumHitTarget) }
            .buttonStyle(MaterialStatefulButtonStyle(forced: forcedStates[index],
                                                     minimumHit: CGSize(width: MaterialRadioMetrics.hitSize, height: MaterialRadioMetrics.hitSize)) { control in
                MaterialRadioRow(title: item.title, selected: isSelected, control: control)
            })
            .disabled(!item.isEnabled)
            // The Button is not a Tab stop of its own (with Full Keyboard Access on it would be a second one beside this); this view is.
            .focusable(false)
            .focusable(index == tabStop)
            .focused($focusedIndex, equals: index)
            .environment(\.materialFocused, focusedIndex == index)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in
                guard press.key == .space || press.key == .return else { return .ignored }
                select(index)
                return .handled
            }
    }

    private func select(_ index: Int) {
        guard items.indices.contains(index), items[index].isEnabled else { return }
        if selection != items[index].id { selection = items[index].id }
    }

    private func step(for key: KeyEquivalent) -> MaterialButtonGroupLogic.Step? {
        let rtl = layoutDirection == .rightToLeft
        switch key {
        case .leftArrow: return rtl ? .next : .previous
        case .rightArrow: return rtl ? .previous : .next
        case .upArrow: return .previous
        case .downArrow: return .next
        case .home: return .first
        case .end: return .last
        default: return nil
        }
    }
}

/// One radio button with its title.
private struct MaterialRadioRow: View {
    let title: String
    let selected: Bool
    let control: MaterialControlState

    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let colours = MaterialRadioMetrics.colours(selected: selected, interaction: control.interaction, disabled: control.disabled)
        let icon = MaterialRadioMetrics.iconSize
        let layer = MaterialRadioMetrics.stateLayerSize
        HStack(spacing: 0) {
            ZStack {
                Circle().fill(material.color(colours.layer)).opacity(control.layerOpacity).frame(width: layer, height: layer)
                Circle().strokeBorder(material.color(colours.ring), lineWidth: MaterialRadioMetrics.ringWidth).frame(width: icon, height: icon)
                Circle().fill(material.color(colours.dot))
                    .frame(width: MaterialRadioMetrics.dotSize, height: MaterialRadioMetrics.dotSize)
                    .scaleEffect(selected ? 1 : 0.001)
                    .opacity(selected ? 1 : 0)
                if control.focused {
                    MaterialFocusRing(shape: Circle()).frame(width: icon, height: icon)
                }
            }
            .frame(width: layer, height: layer)
            Text(title)
                .font(interfaceFont.materialFont(.bodyLarge))
                .foregroundStyle(control.disabled ? material.color(.onSurface).opacity(MaterialPaint.disabledContent) : material.color(.onSurface))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, 12)
        }
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: selected)
        .materialEffects(.fastEffects, value: control.interaction)
    }
}
