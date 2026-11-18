import AppKit
import RemapperCore
import SwiftUI

// The settings rows a Material page is built from (Task 13, the first pages off native `Form`): a scrolling page of `MaterialSettingsSection`s, each a
// `MaterialListSection` (segmented items 2 points apart, large outer corners) with an optional footer, and the items that hold the usual controls:
// a switch, a slider with its typeable value, a choice slider, a button group, a menu, a value, and a free block for anything else. They keep what the
// native rows did: `searchAnchor`, the typeable numbers, VoiceOver names (each control is named by its row's headline), one Tab stop per control.
// Routine settings stay calm: surface tiers, on-surface text; colour is for the page's primary action and for selected states.

/// A settings page: the sections in a column (`ShellLayout.contentMaxWidth`), scrolling, with search results able to scroll to a row.
struct MaterialSettingsPage<Content: View>: View {
    var column: ShellLayout.Column = .form
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { content }
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .padding(.bottom, 32)
                .frame(maxWidth: ShellLayout.contentMaxWidth(for: column), alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .searchScroll()
    }
}

/// A section: its title, its items as a segmented list, and the words under it.
struct MaterialSettingsSection<Content: View>: View {
    let title: String?
    var footer: String?
    var tier: MaterialListTier = .standard
    @ViewBuilder var content: Content
    @PerchTypeface private var interfaceFont

    init(_ title: String?, footer: String? = nil, tier: MaterialListTier = .standard, @ViewBuilder content: () -> Content) {
        self.title = title; self.footer = footer; self.tier = tier; self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MaterialListSection(title: title, tier: tier) { content }
            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(interfaceFont.materialFont(.bodySmall))
                    .foregroundStyle(.material(.onSurfaceVariant))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, MaterialListMetrics.leadingSpace)
            }
        }
    }
}

/// An item of a section that holds anything (a slider with its words, a row of buttons, a native control there is no Material one for), drawn on the
/// same surface and corners as a list item.
struct MaterialListBlock<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    @Environment(\.materialListPosition) private var position
    @Environment(\.isEnabled) private var enabled
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    init(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) { self.spacing = spacing; self.content = content() }

    var body: some View {
        let colours = MaterialListMetrics.colours(tier: position.tier, selected: false, disabled: !enabled)
        let corners = MaterialListMetrics.corners(index: position.index, count: position.count, selected: false)
        let h = MaterialListMetrics.minimumHeight(lines: 1)
        let top = corners.top.radius(forHeight: h), bottom = corners.bottom.radius(forHeight: h)
        VStack(alignment: .leading, spacing: spacing) { content }
            .font(interfaceFont.materialFont(MaterialListMetrics.headlineRole))
            .foregroundStyle(material.color(colours.headline))
            .padding(.horizontal, MaterialListMetrics.leadingSpace)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: h, alignment: .leading)
            .background(UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top))
                .fill(material.color(colours.container)))
            .accessibilityElement(children: .contain)
    }
}

/// Small words inside a block (a slider's help, a status line), in the supporting colour; `warning` draws them in the error colour with a symbol.
struct MaterialRowNote: View {
    let text: String
    var warning = false
    @PerchTypeface private var interfaceFont

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if warning { Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true) }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(interfaceFont.materialFont(MaterialListMetrics.supportingRole))
        .foregroundStyle(.material(warning ? DeviceMaterialMetrics.warningText : .onSurfaceVariant))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A switch item: the headline (and supporting words), the switch at the end, named by the headline.
struct MaterialSwitchItem: View {
    let title: String
    var supporting: String?
    @Binding var isOn: Bool
    var anchor: String?

    init(_ title: String, supporting: String? = nil, isOn: Binding<Bool>, anchor: String? = nil) {
        self.title = title; self.supporting = supporting; _isOn = isOn; self.anchor = anchor
    }

    var body: some View {
        MaterialListItem(headline: title, supporting: supporting, leading: { EmptyView() }, trailing: {
            MaterialSwitch(isOn: $isOn, label: title)
        })
        .searchAnchor(anchor)
    }
}

/// A value item: the headline and the value at the end (what the device reports, what Perch read from USB).
struct MaterialValueItem: View {
    let title: String
    let value: String
    var systemImage: String?
    @PerchTypeface private var interfaceFont

    var body: some View {
        MaterialListItem(headline: title, leading: {
            if let systemImage { MaterialListIcon(systemImage: systemImage) }
        }, trailing: {
            Text(value).font(interfaceFont.materialFont(.bodyMedium)).monospacedDigit().textSelection(.enabled)
        })
        .accessibilityElement(children: .combine)
    }
}

/// A slider item: the headline and its typeable value on one line, the Material slider under it, the help under that. Same behaviour as `SliderRow`: the
/// value can be clicked and typed (`TypeableValue`), a long range (over 100 steps) slides smoothly and snaps to its step, and, when `defaultValue` is given,
/// arriving at it gives one light tap on a Force Touch trackpad (`HapticRules.sliderArrivedAtDefault`, the rule `SliderRow` uses; never on every tick).
struct MaterialSliderItem: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var format = "%.0f"
    var unit: String?
    var help: String?
    var anchor: String?
    /// What the value is when nothing has been changed (see `SliderRow.defaultValue`).
    var defaultValue: Double?

    var body: some View {
        MaterialListBlock(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                TypeableValue(title: title, value: value, range: range, step: step, format: format, unit: unit) { value = $0 }
            }
            MaterialSlider(value: Binding(get: { value }, set: { value = (($0 - range.lowerBound) / step).rounded() * step + range.lowerBound }),
                           in: range, step: (range.upperBound - range.lowerBound) / step > 100 ? nil : step, label: title,
                           valueLabel: { String(format: format, $0) })
            if let help { MaterialRowNote(text: help) }
        }
        .onChange(of: value) { old, new in
            if HapticRules.sliderArrivedAtDefault(old: old, new: new, default: defaultValue, step: step) { Haptics.fire(.snapToDefault) }
        }
        .searchAnchor(anchor)
    }
}

/// A slider through a device's own list of values (resolution stages): the slider moves one allowed value at a time, and the typed number snaps to the
/// nearest the device really has, with a note when it moved it (as `ChoiceSliderRow`).
struct MaterialChoiceSliderItem: View {
    let title: String
    let choices: [Int]
    @Binding var value: Int
    var format = "%d"
    var help: String?
    var anchor: String?
    @State private var snappedNote: String?

    private var shown: Int { DPIList.nearest(to: value, in: choices) ?? value }
    private var index: Binding<Double> {
        Binding(get: { Double(choices.firstIndex(of: shown) ?? 0) },
                set: { i in let n = min(max(Int(i.rounded()), 0), choices.count - 1); if choices.indices.contains(n), choices[n] != value { value = choices[n]; snappedNote = nil } })
    }

    var body: some View {
        MaterialListBlock(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                TypeableValue(title: title, value: Double(shown), range: Double(choices.first ?? 0)...Double(choices.last ?? 1), step: 1,
                              format: format.replacingOccurrences(of: "%d", with: "%.0f")) { typed in
                    let wanted = Int(typed.rounded())
                    let near = DPIList.nearest(to: wanted, in: choices) ?? wanted
                    snappedNote = near == wanted ? nil : "This mouse has no \(wanted). Set to the nearest it has, \(String(format: format, near))."
                    value = near
                }
            }
            MaterialSlider(value: index, in: 0...Double(max(choices.count - 1, 1)), step: choices.count > 30 ? nil : 1, label: title,
                           valueLabel: { i in String(format: format, choices.indices.contains(Int(i.rounded())) ? choices[Int(i.rounded())] : shown) })
            if let snappedNote { MaterialRowNote(text: snappedNote, warning: true) }
            if let help { MaterialRowNote(text: help) }
        }
        .searchAnchor(anchor)
    }
}

/// One choice of a few, as a connected button group under the headline (what a segmented picker was): one Tab stop, the arrows move, Space chooses.
struct MaterialChoiceItem<ID: Hashable>: View {
    let title: String
    let choices: [(id: ID, title: String)]
    @Binding var selection: ID
    var note: String?
    var anchor: String?

    var body: some View {
        MaterialListBlock(spacing: 10) {
            Text(title).accessibilityHidden(true)
            MaterialButtonGroup(label: title, items: choices.map { MaterialButtonGroupItem(id: $0.id, title: $0.title) },
                                selected: Binding(get: { selection }, set: { if let s = $0 { selection = s } }))
            if let note { MaterialRowNote(text: note) }
        }
        .searchAnchor(anchor)
    }
}

/// One choice of many, as a Material menu at the end of the item.
struct MaterialMenuChoiceItem<ID: Hashable & Sendable>: View {
    let title: String
    let choices: [(id: ID, title: String)]
    @Binding var selection: ID

    var body: some View {
        MaterialListItem(headline: title, leading: { EmptyView() }, trailing: {
            MaterialMenu(label: title, items: choices.map { MaterialMenuItem(id: $0.id, title: $0.title) }, selection: $selection)
        })
    }
}

/// A row of buttons at the end of a section (its actions), laid out from the leading edge and wrapping when narrow.
struct MaterialActionsBlock<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        MaterialListBlock {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { content }
                VStack(alignment: .leading, spacing: 8) { content }
            }
        }
    }
}

/// A warning about other software that also runs a device (Options+, G HUB, Mouse Assistant): Home's tonal attention card, the conflict tone, with
/// its fix (Quit) as the card's own button when there is one.
struct ConflictCard: View {
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        AttentionCard(symbol: "exclamationmark.triangle.fill", tone: .conflict, text: text, actionTitle: actionTitle, action: action)
    }
}

/// Bridges the four wheel sections (scroll direction, smooth scrolling, inertia and ball scroll), which belong with the shared Wheel page and move to Material
/// with it (Task 13 part 2), onto a Material page until then: a native grouped form, its own background hidden, as tall as its rows (it does not scroll by
/// itself; the page does). Remove it when those sections are Material.
struct NativeFormIsland<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 200

    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.height }) { _, new in if new > 0, abs(new - height) > 0.5 { height = new } }
            .frame(height: height)
            .padding(.horizontal, -20)      // the grouped form's own inset, so its cards line up with the Material sections
    }
}
