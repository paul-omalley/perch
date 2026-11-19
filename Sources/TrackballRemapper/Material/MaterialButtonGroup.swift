import AppKit
import RemapperCore
import SwiftUI

// A row of related buttons (Material 3 Expressive button group), standard (spaced apart) or connected (joined, 2 points between, pills
// at the two ends and squarer where they meet), where members can be selected: one at a time, any number, or none (they are plain
// buttons). Spacing, corners and selection rules are in RemapperCore (MaterialButtonGroup.swift) with their sources.
//
// Not done: the official standard group makes the pressed member 15 percent wider and its neighbours give way
// (`pressed-item-width-multiplier`). That needs each member's width before it is pressed, which a plain `HStack` does not give; the
// pressed shape morph, which carries most of the feel, is done.
//
// Keyboard (roving focus): the group is one Tab stop. Tab lands on the member that last had focus, else the selected one, else the first
// enabled one. Left and Right (Up and Down too) move focus to the previous and next enabled member, wrapping at the ends; Home and End go to
// the first and last. Space or Return activates the focused member. In a right to left layout Left and Right swap, so Right still goes
// the way the row reads backwards.
//
// VoiceOver: the group is a container with its own label, and each member keeps its own label. In a single-select group a member is a
// button that is selected or not; in a multi-select group it is a toggle button that says on or off.

struct MaterialButtonGroupItem<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    var systemImage: String?
    var isEnabled = true

    init(id: ID, title: String, systemImage: String? = nil, isEnabled: Bool = true) {
        self.id = id; self.title = title; self.systemImage = systemImage; self.isEnabled = isEnabled
    }
}

struct MaterialButtonGroup<ID: Hashable>: View {
    /// What VoiceOver calls the group ("View", "Days").
    let label: String
    let items: [MaterialButtonGroupItem<ID>]
    @Binding var selection: Set<ID>
    var mode: MaterialButtonGroupMode
    var variant: MaterialButtonGroupVariant
    var style: MaterialToggleStyle
    var size: MaterialButtonSize
    /// Called when a member is activated, for a group with no selection (`.none`) and also for the others.
    var onActivate: ((ID) -> Void)?
    /// For pictures only: states forced on members by index (see `MaterialForcedState`).
    var forcedStates: [Int: MaterialForcedState]

    init(label: String, items: [MaterialButtonGroupItem<ID>], selection: Binding<Set<ID>>, mode: MaterialButtonGroupMode = .single,
         variant: MaterialButtonGroupVariant = .connected, style: MaterialToggleStyle = .tonal, size: MaterialButtonSize = .small,
         forcedStates: [Int: MaterialForcedState] = [:], onActivate: ((ID) -> Void)? = nil) {
        self.label = label; self.items = items; _selection = selection; self.mode = mode; self.variant = variant
        self.style = style; self.size = size; self.forcedStates = forcedStates; self.onActivate = onActivate
    }

    /// A group where one member is chosen, or none yet.
    init(label: String, items: [MaterialButtonGroupItem<ID>], selected: Binding<ID?>, variant: MaterialButtonGroupVariant = .connected,
         style: MaterialToggleStyle = .tonal, size: MaterialButtonSize = .small, forcedStates: [Int: MaterialForcedState] = [:]) {
        self.init(label: label, items: items,
                  selection: Binding(get: { selected.wrappedValue.map { [$0] } ?? [] }, set: { selected.wrappedValue = $0.first }),
                  mode: .single, variant: variant, style: style, size: size, forcedStates: forcedStates)
    }

    @FocusState private var focusedIndex: Int?
    @State private var rovingIndex: Int?
    @Environment(\.layoutDirection) private var layoutDirection

    private var enabledFlags: [Bool] { items.map(\.isEnabled) }
    private var selectedIndices: Set<Int> { Set(items.indices.filter { selection.contains(items[$0].id) }) }

    var body: some View {
        let tabStop = MaterialButtonGroupLogic.tabStop(lastFocused: rovingIndex, selection: selectedIndices, enabled: enabledFlags)
        HStack(spacing: variant == .standard ? MaterialButtonGroupLogic.standardSpacing(for: size) : MaterialButtonGroupLogic.connectedSpacing) {
            ForEach(items.indices, id: \.self) { index in
                member(at: index, tabStop: tabStop)
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
            guard let step = step(for: press.key) else { return .ignored }
            guard let target = MaterialButtonGroupLogic.focus(from: focusedIndex ?? rovingIndex, step: step, enabled: enabledFlags) else { return .ignored }
            moveFocus(to: target)
            return .handled
        }
        .onChange(of: focusedIndex) { _, now in if let now { rovingIndex = now } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func member(at index: Int, tabStop: Int?) -> some View {
        let item = items[index]
        let isSelected = selectedIndices.contains(index)
        let toggles = mode != .none
        return Button {
            activate(index)
        } label: {
            MaterialButtonLabel(title: item.title, systemImage: item.systemImage, size: size)
        }
        .buttonStyle(MaterialButtonChrome(style: style.buttonStyle, size: size, shape: .round, destructive: false,
                                          selected: toggles ? isSelected : nil, forced: forcedStates[index],
                                          connected: variant == .connected ? (index, items.count) : nil))
        .disabled(!item.isEnabled)
        // The Button is not a Tab stop of its own (with Full Keyboard Access on it would be a second one beside this); this view is.
        .focusable(false)
        .focusable(index == tabStop)
        .focused($focusedIndex, equals: index)
        .environment(\.materialFocused, focusedIndex == index)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in
            guard press.key == .space || press.key == .return else { return .ignored }
            activate(index)
            return .handled
        }
        .materialAccessibility(.groupMember(label: item.title, selected: isSelected, mode: mode, enabled: item.isEnabled))
        // The shown words, as `MaterialButton` gives them, so the Label in Name checks can compare a member's name with what it shows.
        .accessibilityIdentifier(item.title)
        // The focus ring is drawn outside the member, so the focused (or pressed) one is drawn on top of its neighbours.
        .zIndex(focusedIndex == index || forcedStates[index] != nil ? 1 : 0)
    }

    private func activate(_ index: Int) {
        rovingIndex = index
        let next = MaterialButtonGroupLogic.activate(index: index, selection: selectedIndices, mode: mode, enabled: enabledFlags)
        if next != selectedIndices { selection = Set(next.map { items[$0].id }) }
        if items.indices.contains(index), items[index].isEnabled { onActivate?(items[index].id) }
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

    /// Moves the tab stop to `target` first (only the tab stop is focusable), then focus follows on the next turn, once SwiftUI has made it so.
    private func moveFocus(to target: Int) {
        rovingIndex = target
        DispatchQueue.main.async { focusedIndex = target }
    }
}
