import AppKit
import RemapperCore
import SwiftUI

// The four Material 3 Expressive chips: assist (an action, with an optional icon), filter (a toggle that shows a tick when on), input (something
// the person entered, with a remove button) and suggestion (a proposed choice). 32 points tall, an 8 point corner, an outline, or elevated by one
// level. Sizes, colours and states are in RemapperCore (MaterialSelectionControls.swift).
//
// A chip is drawn 32 tall and hit 40 tall (the area above and below the chip takes a click too).
// Keyboard: a chip takes focus, and Space or Return activates it. An input chip also removes itself on Delete or Forward Delete; its remove
// button is for the pointer and is not a separate Tab stop (the key does the same job).
// VoiceOver: assist, input and suggestion chips are buttons, a filter chip is a toggle that says "on" or "off", and an input chip has a "Remove"
// action. Reduce Motion: a filter chip's tick appears without sliding in; the chip does not change width with a spring.

struct MaterialChip: View {
    let kind: MaterialChipKind
    let label: String
    var systemImage: String?
    /// A filter or input chip that is chosen. Ignored by assist and suggestion chips.
    var isSelected = false
    var isElevated = false
    /// An input chip's remove button: shown when this is given.
    var onRemove: (() -> Void)?
    let action: () -> Void
    /// For pictures only (see `MaterialForcedState`).
    var forcedState: MaterialForcedState?

    init(kind: MaterialChipKind, label: String, systemImage: String? = nil, isSelected: Bool = false, isElevated: Bool = false,
         onRemove: (() -> Void)? = nil, forcedState: MaterialForcedState? = nil, action: @escaping () -> Void = {}) {
        self.kind = kind; self.label = label; self.systemImage = systemImage; self.isSelected = isSelected; self.isElevated = isElevated
        self.onRemove = onRemove; self.forcedState = forcedState; self.action = action
    }

    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let selected = isSelected && kind.canBeSelected
        let removable = kind == .input ? onRemove : nil
        Button(action: action) { Color.clear.frame(width: 1, height: MaterialChipMetrics.height) }
            .buttonStyle(MaterialStatefulButtonStyle(forced: forcedState, minimumHit: CGSize(width: 40, height: MaterialChipMetrics.hitHeight)) { state in
                MaterialChipVisual(kind: kind, label: label, systemImage: systemImage, selected: selected, elevated: isElevated,
                                   onRemove: removable, state: state)
            })
            .materialKeyboardActivation(action: action)
            .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                guard enabled, let removable else { return .ignored }
                removable()
                return .handled
            }
            .materialAccessibility(accessibilityModel(selected: selected))
            .modifier(RemoveAction(onRemove: removable))
    }

    private func accessibilityModel(selected: Bool) -> MaterialAccessibilityModel {
        switch kind {
        case .filter: return .toggle(label: label, isOn: selected, enabled: enabled)
        case .input where selected: return .groupMember(label: label, selected: true, mode: .single, enabled: enabled)
        default: return .button(label: label, enabled: enabled)
        }
    }

    /// The input chip's remove button, as an action VoiceOver lists.
    private struct RemoveAction: ViewModifier {
        let onRemove: (() -> Void)?
        func body(content: Content) -> some View {
            if let onRemove { content.accessibilityAction(named: "Remove", onRemove) } else { content }
        }
    }
}

private struct MaterialChipVisual: View {
    let kind: MaterialChipKind
    let label: String
    let systemImage: String?
    let selected: Bool
    let elevated: Bool
    let onRemove: (() -> Void)?
    let state: MaterialControlState

    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let colours = MaterialChipMetrics.colours(kind: kind, selected: selected, elevated: elevated, disabled: state.disabled,
                                                  increasedContrast: contrast == .increased)
        let radius = MaterialChipMetrics.corner.radius(forHeight: MaterialChipMetrics.height)
        let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
        let elevation = MaterialChipMetrics.elevation(elevated: elevated, selected: selected, disabled: state.disabled)
        // A filter chip shows a tick in place of its icon when it is on.
        let leading: String? = (kind == .filter && selected) ? "checkmark" : systemImage
        let iconSize = MaterialChipMetrics.iconSize
        let hasLeading = leading != nil, hasTrailing = onRemove != nil

        HStack(spacing: MaterialChipMetrics.iconLabelSpace) {
            if let leading {
                Image(systemName: leading).font(.system(size: iconSize - 3, weight: kind == .filter && selected ? .bold : .regular))
                    .foregroundStyle(material.color(colours.leadingIcon)).frame(width: iconSize, height: iconSize)
                    .transition(reduceMotion ? .identity : .scale(scale: 0.4).combined(with: .opacity))
            }
            Text(label)
                .font(interfaceFont.materialFont(MaterialChipMetrics.labelRole))
                .foregroundStyle(material.color(colours.label))
                .lineLimit(1)
            if let onRemove {
                // The remove button: a cross, hit 40 square (it overlaps the chip's own area, which takes the click everywhere else).
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.system(size: iconSize - 5, weight: .semibold))
                        .foregroundStyle(material.color(colours.trailingIcon)).frame(width: iconSize, height: iconSize)
                        .frame(width: 40, height: MaterialChipMetrics.hitHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityHidden(true)
                .padding(.horizontal, -(40 - iconSize) / 2 + 0)
            }
        }
        .padding(.leading, hasLeading ? MaterialChipMetrics.sideSpaceWithIcon : MaterialChipMetrics.sideSpace)
        .padding(.trailing, hasTrailing ? MaterialChipMetrics.sideSpaceWithIcon : MaterialChipMetrics.sideSpace)
        .frame(height: MaterialChipMetrics.height)
        .background {
            if let container = colours.container { shape.fill(material.color(container)) }
        }
        .overlay {
            if let outline = colours.outline { shape.strokeBorder(material.color(outline), lineWidth: MaterialChipMetrics.outlineWidth) }
        }
        .overlay { shape.fill(material.color(colours.layer)).opacity(state.layerOpacity).allowsHitTesting(false) }
        .compositingGroup()
        .shadow(color: material.color(.shadow).opacity(elevation > 0 ? 0.28 : 0), radius: elevation, y: elevation * 0.5)
        .overlay {
            if state.focused {
                MaterialFocusRing(shape: RoundedRectangle(cornerRadius: radius + MaterialControlMetrics.ringPad, style: .circular))
            }
        }
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: selected)
        .materialEffects(.fastEffects, value: state.interaction)
        .materialEffects(value: selected)
    }
}
