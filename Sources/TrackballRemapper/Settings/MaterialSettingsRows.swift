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
            SectionColumns(spacing: 28) { content }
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
        .layoutValue(key: IsSettingsSection.self, value: true)
    }
}

/// Marks a view `SectionColumns` may set beside another.
private struct IsSettingsSection: LayoutValueKey { static let defaultValue = false }

/// A page's column: everything spans it, except that a run of sections is set side by side when there is room, each going to the shortest column so far.
private struct SectionColumns: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: ShellLayout.sectionColumnMinimum, height: 0)).width
        return CGSize(width: width, height: place(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, frame) in place(width: bounds.width, subviews: subviews).frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                                  proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func place(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = []
        var y: CGFloat = 0
        var i = 0
        while i < subviews.count {
            var end = i + 1
            if subviews[i][IsSettingsSection.self] {
                while end < subviews.count && subviews[end][IsSettingsSection.self] { end += 1 }
            }
            let columns = max(1, min(ShellLayout.sectionColumns(forWidth: width, spacing: spacing), end - i))
            let column = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
            var bottoms = [CGFloat](repeating: y, count: columns)
            for j in i..<end {
                let height = subviews[j].sizeThatFits(ProposedViewSize(width: column, height: nil)).height
                let at = bottoms.indices.min { bottoms[$0] < bottoms[$1] } ?? 0
                frames.append(CGRect(x: CGFloat(at) * (column + spacing), y: bottoms[at], width: column, height: height))
                bottoms[at] += height + spacing
            }
            y = bottoms.max() ?? y
            i = end
        }
        return (frames, max(0, y - spacing))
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
        let h = MaterialListMetrics.minimumHeight(lines: 1)
        VStack(alignment: .leading, spacing: spacing) { content }
            .font(interfaceFont.materialFont(MaterialListMetrics.headlineRole))
            .foregroundStyle(material.color(colours.headline))
            .padding(.horizontal, MaterialListMetrics.leadingSpace)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: h, alignment: .leading)
            .materialListChrome(MaterialListChrome(container: colours.container), position: position, height: h, material: material)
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
    /// Named values (the cursor ring's sizes, weights, glows, zooms): a Presets menu beside the value, as the native row had.
    var presets: [(name: String, value: Double)] = []

    var body: some View {
        MaterialListBlock(spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                Spacer()
                TypeableValue(title: title, value: value, range: range, step: step, format: format, unit: unit) { value = $0 }
                if !presets.isEmpty {
                    MaterialPresetMenuButton(title: "Presets", label: "\(title) presets",
                                             choices: presets.map { (name: $0.name, checked: abs($0.value - value) < step / 2) }) { value = presets[$0].value }
                }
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
    /// Words for the value in place of the typeable number (the haptic strength's named levels: "Low (45%)"), and what VoiceOver reads ("Low, 45%"; the
    /// words when nil). With words the item is ONE Tab stop, the slider, and the words always say the stored value as it is: a value between the
    /// choices (the 40 an MX Master 4 starts on) is shown and read as 40%, and only moving the slider puts it on a choice.
    var label: ((Int) -> String)?
    var spoken: ((Int) -> String)?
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
                if let label {
                    Text(label(value)).monospacedDigit().foregroundStyle(.material(.onSurfaceVariant)).accessibilityHidden(true)
                } else {
                    TypeableValue(title: title, value: Double(shown), range: Double(choices.first ?? 0)...Double(choices.last ?? 1), step: 1,
                                  format: format.replacingOccurrences(of: "%d", with: "%.0f")) { typed in
                        let wanted = Int(typed.rounded())
                        let near = DPIList.nearest(to: wanted, in: choices) ?? wanted
                        snappedNote = near == wanted ? nil : "This mouse has no \(wanted). Set to the nearest it has, \(String(format: format, near))."
                        value = near
                    }
                }
            }
            MaterialSlider(value: index, in: 0...Double(max(choices.count - 1, 1)), step: choices.count > 30 ? nil : 1, label: title,
                           valueLabel: { i in
                               let choice = choices.indices.contains(Int(i.rounded())) ? choices[Int(i.rounded())] : shown
                               guard let label else { return String(format: format, choice) }
                               let said = choice == shown ? value : choice          // the slider sits on the nearest choice; the words say what is stored
                               return (spoken ?? label)(said)
                           })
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

/// A row that shows or hides the items after it ("Advanced", "Timing and sensitivity"), in place of a native disclosure group: a list item that is a
/// button, its chevron turning as it opens. VoiceOver hears it as a button whose value says whether it is open.
struct MaterialDisclosureItem: View {
    let title: String
    var supporting: String?
    @Binding var isExpanded: Bool
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        MaterialListItem(headline: title, supporting: supporting, action: {
            if reduceMotion { isExpanded.toggle() } else { withAnimation(PerchMotion.animation(.fastSpatial)) { isExpanded.toggle() } }
        }, trailing: {
            Image(systemName: "chevron.down")
                .font(.system(size: 14, weight: .semibold))
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                .accessibilityHidden(true)
        })
        .accessibilityValue(isExpanded ? "Shown" : "Hidden")
        .accessibilityHint(isExpanded ? "Hides the settings under it" : "Shows the settings under it")
    }
}

/// Words on their own as an item of a section (what a native form's caption row was): the supporting colour, on the item surface.
struct MaterialNoteItem: View {
    let text: String
    var warning = false
    var body: some View { MaterialListBlock { MaterialRowNote(text: text, warning: warning) } }
}

/// One choice of a few with long titles, as a Material radio group under the headline (what a native radio group picker was): one Tab stop, the arrows choose.
struct MaterialRadioChoiceItem<ID: Hashable>: View {
    let title: String
    let choices: [(id: ID, title: String)]
    @Binding var selection: ID
    var note: String?

    var body: some View {
        MaterialListBlock(spacing: 4) {
            Text(title).accessibilityHidden(true)
            MaterialRadioGroup(label: title, items: choices.map { MaterialRadioItem(id: $0.id, title: $0.title) },
                               selection: Binding(get: { selection }, set: { if let s = $0 { selection = s } }))
            if let note { MaterialRowNote(text: note) }
        }
    }
}

/// A colour item: the headline and the system colour well at the end (Material has no colour picker; the well opens the system's colour panel), named by
/// the headline.
struct MaterialColourItem: View {
    let title: String
    @Binding var colour: Color

    var body: some View {
        MaterialListItem(headline: title, trailing: {
            ColorPicker(title, selection: $colour, supportsOpacity: false)
                .labelsHidden()
        })
    }
}

/// A small tonal button that opens a menu of choices (a slider's presets, the running apps to add): the system's menu, so it reads and works as one,
/// with a check beside the choice that is the current value. `choose` gets the index of the choice.
struct MaterialPresetMenuButton: View {
    let title: String
    /// What VoiceOver calls the button when the title alone does not say what for ("Size presets").
    var label: String?
    var systemImage: String = "chevron.down"
    let choices: [(name: String, checked: Bool)]
    let choose: (Int) -> Void
    @State private var anchor = MaterialViewBox()

    var body: some View {
        MaterialButton(title: title, systemImage: systemImage, style: .tonal, size: .extraSmall) { popUp() }
            .background(MaterialViewReader(box: anchor).allowsHitTesting(false))
            .accessibilityLabel(label ?? title)
            .accessibilityHint("Opens a menu")
            .disabled(choices.isEmpty)
            .fixedSize()
    }

    private func popUp() {
        guard let view = anchor.view else { return }
        let menu = NSMenu()
        for (i, choice) in choices.enumerated() {
            let item = ClosureMenuItem(title: choice.name) { choose(i) }
            item.state = choice.checked ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
    }
}

/// An AppKit menu item that runs a closure.
private final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, action: @escaping () -> Void) {
        run = action
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}
