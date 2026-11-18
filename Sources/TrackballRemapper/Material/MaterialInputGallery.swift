import RemapperCore
import SwiftUI

/// Pages of every selection, input, list and progress component in every state, drawn by `MaterialSnapshot.runInputs` into pictures for
/// checking. A throwaway view for looking at the components offscreen (the real Components page is Task 9); nothing in the app shows it.
/// Hover, focus and press cannot happen in a window that is never shown, so each cell forces its state (`MaterialForcedState`).
struct MaterialInputGallery: View {
    enum Page: String, CaseIterable {
        case selection = "inputs-selection", fields = "inputs-fields", listProgress = "inputs-list-progress"

        var height: CGFloat {
            switch self {
            case .selection: return 1560
            case .fields: return 1760
            case .listProgress: return 1420
            }
        }
    }

    let page: Page
    /// Drawn inside the components gallery page (sized by its content, no padding of its own).
    var embedded = false
    @Environment(\.galleryScale) private var galleryScale

    private struct Cell { let name: String; let forced: MaterialForcedState?; let disabled: Bool }
    private static let cells: [Cell] = [
        Cell(name: "default", forced: nil, disabled: false),
        Cell(name: "hover", forced: .hover, disabled: false),
        Cell(name: "focus", forced: .focus, disabled: false),
        Cell(name: "pressed", forced: .press, disabled: false),
        Cell(name: "disabled", forced: nil, disabled: true),
    ]

    @State private var on = true
    @State private var off = false
    @State private var check = MaterialCheckState.on
    @State private var uncheck = MaterialCheckState.off
    @State private var mixed = MaterialCheckState.mixed
    @State private var radio: Int? = 1
    @State private var radioNone: Int?
    @State private var slider = 40.0
    @State private var sliderLow = 0.0
    @State private var sliderHigh = 100.0
    @State private var stepper = 4.0
    @State private var stepperTop = 10.0
    @State private var typed = "Citadel"
    @State private var empty = ""
    @State private var selectedRow = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch page {
            case .selection: selection
            case .fields: fields
            case .listProgress: listProgress
            }
        }
        .padding(embedded ? 0 : 24)
        .frame(maxWidth: .infinity, maxHeight: embedded ? nil : .infinity, alignment: .topLeading)
    }

    private func title(_ text: String) -> some View { Text(text).perchFont(.headline).padding(.top, 2) }

    private func rowLabel(_ text: String) -> some View {
        Text(text).perchFont(.caption).foregroundStyle(Color.perchSecondary).frame(width: 74 * galleryScale, alignment: .leading)
    }

    private func header() -> some View {
        HStack(spacing: 14) {
            rowLabel("")
            ForEach(Self.cells, id: \.name) { Text($0.name).perchFont(.caption).foregroundStyle(Color.perchSecondary).frame(width: 150 * galleryScale, alignment: .leading) }
        }
    }

    /// One row of a control across the five states.
    private func states<Content: View>(_ name: String, width: CGFloat? = nil, @ViewBuilder _ content: @escaping (MaterialForcedState?) -> Content) -> some View {
        HStack(spacing: 14) {
            rowLabel(name)
            ForEach(Self.cells, id: \.name) { cell in
                content(cell.forced).disabled(cell.disabled).frame(width: width ?? 150 * galleryScale, alignment: .leading)
            }
        }
    }

    // MARK: Selection

    @ViewBuilder private var selection: some View {
        title("Switch: off, on, and with icons, in every state")
        header()
        states("off") { f in MaterialSwitch(isOn: $off, label: "Off switch", forcedState: f).allowsHitTesting(false) }
        states("on") { f in MaterialSwitch(isOn: $on, label: "On switch", forcedState: f).allowsHitTesting(false) }
        states("off, icons") { f in MaterialSwitch(isOn: $off, label: "Off switch with icons", icons: .checkmark, forcedState: f).allowsHitTesting(false) }
        states("on, icons") { f in MaterialSwitch(isOn: $on, label: "On switch with icons", icons: .checkmark, forcedState: f).allowsHitTesting(false) }

        title("Checkbox: off, on, mixed, and error")
        header()
        states("off") { f in MaterialCheckbox(state: $uncheck, label: "Off", forcedState: f).allowsHitTesting(false) }
        states("on") { f in MaterialCheckbox(state: $check, label: "On", forcedState: f).allowsHitTesting(false) }
        states("mixed") { f in MaterialCheckbox(state: $mixed, label: "Mixed", forcedState: f).allowsHitTesting(false) }
        states("error off") { f in MaterialCheckbox(state: $uncheck, label: "Error off", isError: true, forcedState: f).allowsHitTesting(false) }
        states("error on") { f in MaterialCheckbox(state: $check, label: "Error on", isError: true, forcedState: f).allowsHitTesting(false) }

        title("Radio group: one chosen, none chosen; focus on the second, press on the third, the last disabled")
        HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 0) {
                MaterialRadioGroup(label: "Pointer", items: Self.radioItems, selection: $radio, forcedStates: [1: .focus, 2: .press])
                Text("one chosen").perchFont(.caption).foregroundStyle(Color.perchSecondary).padding(.leading, 16)
            }
            VStack(alignment: .leading, spacing: 0) {
                MaterialRadioGroup(label: "Pointer", items: Self.radioItems, selection: $radioNone, forcedStates: [0: .hover])
                Text("none chosen, hover on the first").perchFont(.caption).foregroundStyle(Color.perchSecondary).padding(.leading, 16)
            }
            VStack(alignment: .leading, spacing: 0) {
                MaterialRadioGroup(label: "Pointer", items: Self.radioItems, selection: $radio).disabled(true)
                Text("whole group disabled").perchFont(.caption).foregroundStyle(Color.perchSecondary).padding(.leading, 16)
            }
        }

        title("Chips: assist, filter, input, suggestion (flat and elevated), selected and not, in every state")
        header()
        ForEach(MaterialChipKind.allCases, id: \.self) { kind in
            states("\(kind)") { f in
                MaterialChip(kind: kind, label: kind == .input ? "Pi 5" : "Filter", systemImage: kind == .assist || kind == .suggestion ? "sparkles" : nil,
                             onRemove: kind == .input ? {} : nil, forcedState: f).allowsHitTesting(false)
            }
            if kind.canBeSelected {
                states("\(kind) on") { f in
                    MaterialChip(kind: kind, label: kind == .input ? "Pi 5" : "Filter", isSelected: true, onRemove: kind == .input ? {} : nil, forcedState: f)
                        .allowsHitTesting(false)
                }
            }
            if kind != .input {
                states("\(kind) elev.") { f in
                    MaterialChip(kind: kind, label: kind == .filter ? "Filter" : "Raised", isElevated: true, forcedState: f).allowsHitTesting(false)
                }
            }
        }
    }

    private static let radioItems = [MaterialRadioItem(id: 0, title: "Slow"), MaterialRadioItem(id: 1, title: "Medium"),
                                     MaterialRadioItem(id: 2, title: "Fast"), MaterialRadioItem(id: 3, title: "Turbo", isEnabled: false)]

    // MARK: Fields

    @ViewBuilder private var fields: some View {
        title("Slider: every state (the label shows while held or focused), discrete with tick marks, and the five sizes")
        header()
        states("slider") { f in
            MaterialSlider(value: $slider, in: 0...100, step: 5, label: "Volume", valueLabel: { "\(Int($0))%" }, forcedState: f)
                .padding(.top, 40).allowsHitTesting(false)
        }
        HStack(spacing: 14) {
            rowLabel("ends")
            MaterialSlider(value: $sliderLow, in: 0...100, label: "Low", valueLabel: { "\(Int($0))" }).frame(width: 150 * galleryScale)
            MaterialSlider(value: $sliderHigh, in: 0...100, label: "High", valueLabel: { "\(Int($0))" }).frame(width: 150 * galleryScale)
            MaterialSlider(value: $slider, in: 0...100, step: 20, label: "Discrete").frame(width: 150 * galleryScale)
            MaterialSlider(value: $slider, in: 0...100, step: 10, label: "Discrete, held", forcedState: .press).frame(width: 150 * galleryScale).padding(.top, 36)
        }
        ForEach([MaterialSliderSize.small, .medium, .large, .extraLarge], id: \.self) { size in
            HStack(spacing: 14) {
                rowLabel("\(size)")
                MaterialSlider(value: $slider, in: 0...100, label: "Size", size: size).frame(width: 300 * galleryScale)
                MaterialSlider(value: $slider, in: 0...100, label: "Size held", size: size, forcedState: .press).frame(width: 300 * galleryScale).padding(.top, 34)
            }
        }

        title("Stepper: in the middle, at the top (plus disabled), with a value, disabled, and focused")
        HStack(spacing: 24) {
            MaterialStepper(value: $stepper, in: 0...10, label: "Copies")
            MaterialStepper(value: $stepperTop, in: 0...10, label: "Copies at top")
            MaterialStepper(value: $stepper, in: 0...10, label: "Copies", valueLabel: { "\(Int($0))" })
            MaterialStepper(value: $stepper, in: 0...10, label: "Copies disabled").disabled(true)
            MaterialStepper(value: $stepper, in: 0...10, label: "Copies focused", forcedState: .focus)
        }

        title("Text field, filled: every state, then an error, a supporting line, icons, and a value")
        header()
        states("filled") { f in
            MaterialTextField(text: $empty, label: "Name", style: .filled, forcedState: f)
        }
        HStack(alignment: .top, spacing: 14) {
            rowLabel("filled")
            MaterialTextField(text: $typed, label: "Hostname", supporting: "Letters and digits", style: .filled).frame(width: 150 * galleryScale)
            MaterialTextField(text: $typed, label: "Hostname", supporting: "Letters and digits", error: "Cannot be empty", style: .filled).frame(width: 150 * galleryScale)
            MaterialTextField(text: $typed, label: "Hostname", error: "Cannot be empty", style: .filled, forcedState: .focus).frame(width: 150 * galleryScale)
            MaterialTextField(text: $typed, label: "Hostname", supporting: "Read only", style: .filled).disabled(true).frame(width: 150 * galleryScale)
            MaterialTextField(text: $empty, label: "Search", style: .filled, leadingSystemImage: "magnifyingglass", trailingSystemImage: "xmark.circle.fill").frame(width: 150 * galleryScale)
        }
        title("Text field, outlined")
        header()
        states("outlined") { f in
            MaterialTextField(text: $empty, label: "Name", style: .outlined, forcedState: f)
        }
        HStack(alignment: .top, spacing: 14) {
            rowLabel("outlined")
            MaterialTextField(text: $typed, label: "Hostname", supporting: "Letters and digits", style: .outlined).frame(width: 150 * galleryScale)
            MaterialTextField(text: $typed, label: "Hostname", supporting: "Letters and digits", error: "Cannot be empty", style: .outlined).frame(width: 150 * galleryScale)
            MaterialTextField(text: $typed, label: "Hostname", error: "Cannot be empty", style: .outlined, forcedState: .focus).frame(width: 150 * galleryScale)
            MaterialTextField(text: $typed, label: "Hostname", supporting: "Read only", style: .outlined).disabled(true).frame(width: 150 * galleryScale)
            MaterialTextField(text: $empty, label: "Search", style: .outlined, leadingSystemImage: "magnifyingglass").frame(width: 150 * galleryScale)
        }
    }

    // MARK: List and progress

    @ViewBuilder private var listProgress: some View {
        title("Lists on the three surface tiers (low, standard, high), one item selected, one disabled")
        HStack(alignment: .top, spacing: 20) {
            ForEach(MaterialListTier.allCases, id: \.self) { tier in
                MaterialListSection(title: "\(tier)", tier: tier) {
                    MaterialListItem(headline: "Keep Awake", supporting: "Stops the Mac sleeping", action: { selectedRow = 0 }, leading: { MaterialListIcon(systemImage: "cup.and.saucer") },
                                     trailing: { MaterialSwitch(isOn: $on, label: "Keep Awake") })
                    MaterialListItem(headline: "Mirror", supporting: "Camera in a floating window", isSelected: true, action: { selectedRow = 1 },
                                     leading: { MaterialListIcon(systemImage: "person.crop.circle") }, trailing: { MaterialListIcon(systemImage: "checkmark") })
                    MaterialListItem(headline: "Focus Dim", action: { selectedRow = 2 }, leading: { MaterialListIcon(systemImage: "moon") })
                    MaterialListItem(headline: "Hide Desktop", supporting: "Not available here", action: {}, leading: { MaterialListIcon(systemImage: "rectangle.on.rectangle") }).disabled(true)
                }
                .frame(width: 300 * galleryScale)
            }
        }
        title("List item states: default, hover, focus, pressed")
        HStack(alignment: .top, spacing: 20) {
            ForEach(Self.cells.prefix(4), id: \.name) { cell in
                MaterialListSection {
                    MaterialListItem(headline: cell.name, supporting: "Supporting text", action: {}, forcedState: cell.forced, leading: { MaterialListIcon(systemImage: "gearshape") })
                    MaterialListItem(headline: cell.name, action: {}, forcedState: cell.forced)
                }
                .frame(width: 215 * galleryScale)
            }
        }

        title("Linear progress: determinate (0, 25, 60, 100 percent), thick, wavy, indeterminate (three moments)")
        VStack(alignment: .leading, spacing: 14) {
            ForEach([0.0, 0.25, 0.6, 1.0], id: \.self) { v in
                HStack(spacing: 20) {
                    rowLabel("\(Int(v * 100))%")
                    MaterialLinearProgress(value: v).frame(width: 220 * galleryScale)
                    MaterialLinearProgress(value: v, thickness: .thick).frame(width: 220 * galleryScale)
                    MaterialLinearProgress(value: v, wavy: true, fixedMilliseconds: 0).frame(width: 220 * galleryScale)
                    MaterialLinearProgress(value: v, wavy: true, thickness: .thick, fixedMilliseconds: 130).frame(width: 220 * galleryScale)
                }
            }
            ForEach([0.0, 450.0, 1100.0], id: \.self) { ms in
                HStack(spacing: 20) {
                    rowLabel("\(Int(ms)) ms")
                    MaterialLinearProgress(value: nil, fixedMilliseconds: ms).frame(width: 220 * galleryScale)
                    MaterialLinearProgress(value: nil, thickness: .thick, fixedMilliseconds: ms).frame(width: 220 * galleryScale)
                    MaterialLinearProgress(value: nil, wavy: true, fixedMilliseconds: ms).frame(width: 220 * galleryScale)
                    MaterialLinearProgress(value: 0.5).disabled(true).frame(width: 220 * galleryScale)
                }
            }
        }

        title("Circular progress: determinate, thick, wavy, indeterminate (three moments)")
        VStack(alignment: .leading, spacing: 12) {
            ForEach([0.02, 0.25, 0.6, 1.0], id: \.self) { v in
                HStack(spacing: 28) {
                    rowLabel("\(Int(v * 100))%")
                    MaterialCircularProgress(value: v)
                    MaterialCircularProgress(value: v, thickness: .thick)
                    MaterialCircularProgress(value: v, wavy: true, fixedMilliseconds: 0)
                    MaterialCircularProgress(value: v, wavy: true, fixedMilliseconds: 300)
                }
            }
            HStack(spacing: 28) {
                rowLabel("moving")
                MaterialCircularProgress(value: nil, fixedMilliseconds: 0)
                MaterialCircularProgress(value: nil, fixedMilliseconds: 1500)
                MaterialCircularProgress(value: nil, thickness: .thick, fixedMilliseconds: 3000)
                MaterialCircularProgress(value: nil, wavy: true, fixedMilliseconds: 4500)
            }
        }

        title("Loading indicator: the seven shapes (one every 650 ms), plain and contained")
        HStack(spacing: 14) {
            rowLabel("plain")
            ForEach(0..<7, id: \.self) { i in MaterialLoadingIndicator(fixedMilliseconds: Double(i) * 650 + 640) }
        }
        HStack(spacing: 14) {
            rowLabel("contained")
            ForEach(0..<7, id: \.self) { i in MaterialLoadingIndicator(contained: true, fixedMilliseconds: Double(i) * 650 + 640) }
        }
        HStack(spacing: 14) {
            rowLabel("mid morph")
            ForEach(0..<7, id: \.self) { i in MaterialLoadingIndicator(contained: i % 2 == 0, fixedMilliseconds: Double(i) * 650 + 200) }
        }
    }
}
