import RemapperCore
import SwiftUI

/// Pages of every button variant in every state, drawn by `MaterialSnapshot.runButtons` into pictures for checking. This is a throwaway
/// view for looking at the buttons offscreen (the real Components page is Task 9); nothing in the app shows it. Hover, focus and press
/// cannot happen in a window that is never shown, so each cell forces its state (`MaterialForcedState`).
struct MaterialButtonGallery: View {
    enum Page: String, CaseIterable {
        case states = "buttons-states", sizes = "buttons-sizes", toggles = "buttons-toggles-groups", iconsAndFAB = "buttons-icons-fab"

        var height: CGFloat {
            switch self {
            case .states: return 1260
            case .sizes: return 1560
            case .toggles: return 1290
            case .iconsAndFAB: return 1500
            }
        }
    }

    let page: Page
    /// Drawn inside the components gallery page (no scroll view of its own, sized by its content).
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
    @State private var single: Int? = 1
    @State private var many: Set<Int> = [0, 2]
    @State private var none: Set<Int> = []

    var body: some View {
        if embedded {
            content
        } else {
            ScrollView { content }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            switch page {
            case .states: states
            case .sizes: sizes
            case .toggles: toggles
            case .iconsAndFAB: iconsAndFAB
            }
        }
        .padding(embedded ? 0 : 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(_ text: String) -> some View {
        Text(text).perchFont(.headline).padding(.top, 4)
    }

    private func rowLabel(_ text: String) -> some View {
        Text(text).perchFont(.caption).foregroundStyle(Color.perchSecondary).frame(width: 66 * galleryScale, alignment: .leading)
    }

    // MARK: States

    @ViewBuilder private var states: some View {
        title("Round, medium: every style in every state")
        stateGrid(size: .medium, shape: .round)
        title("Square, small: every style in every state")
        stateGrid(size: .small, shape: .square)
        title("Destructive, medium")
        ForEach(Self.cells, id: \.name) { cell in
            HStack(spacing: 14) {
                rowLabel(cell.name)
                ForEach([MaterialButtonStyle.filled, .tonal, .outlined, .text, .elevated], id: \.self) { style in
                    MaterialButton(title: "Delete", systemImage: "trash", style: style, size: .medium, isDestructive: true,
                                   forcedState: cell.forced) {}
                        .disabled(cell.disabled)
                }
            }
        }
    }

    private func stateGrid(size: MaterialButtonSize, shape: MaterialButtonShape) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                rowLabel("")
                ForEach(MaterialButtonStyle.allCases, id: \.self) { Text("\($0)".capitalized).perchFont(.caption).frame(width: 150 * galleryScale, alignment: .leading) }
            }
            ForEach(Self.cells, id: \.name) { cell in
                HStack(spacing: 14) {
                    rowLabel(cell.name)
                    ForEach(MaterialButtonStyle.allCases, id: \.self) { style in
                        MaterialButton(title: "Save", systemImage: "square.and.arrow.down", style: style, size: size, shape: shape,
                                       forcedState: cell.forced) {}
                            .disabled(cell.disabled)
                            .frame(width: 150 * galleryScale, alignment: .leading)
                    }
                }
            }
        }
    }

    // MARK: Sizes

    @ViewBuilder private var sizes: some View {
        title("Five sizes, round (extra small to extra large)")
        ForEach(MaterialButtonStyle.allCases, id: \.self) { style in
            HStack(alignment: .center, spacing: 14) {
                rowLabel("\(style)")
                ForEach(MaterialButtonSize.allCases, id: \.self) { size in
                    MaterialButton(title: "Start", systemImage: "play.fill", style: style, size: size) {}
                }
            }
        }
        title("Large and extra large, square")
        HStack(alignment: .center, spacing: 14) {
            rowLabel("square")
            MaterialButton(title: "Keep Awake", systemImage: "cup.and.saucer", style: .filled, size: .large, shape: .square) {}
            MaterialButton(title: "Mirror", systemImage: "person.crop.circle", style: .tonal, size: .extraLarge, shape: .square) {}
        }
        title("Long titles wrap (narrow column: 300 points) and are never clipped")
        HStack(alignment: .top, spacing: 14) {
            rowLabel("long")
            VStack(alignment: .leading, spacing: 10) {
                MaterialButton(title: "Delete all of the saved workspaces and start again", systemImage: "trash", style: .filled, size: .small) {}
                MaterialButton(title: "Delete all of the saved workspaces and start again", systemImage: "trash", style: .tonal, size: .medium) {}
                MaterialButton(title: "Bringen Sie alle gespeicherten Arbeitsbereiche zurück", style: .outlined, size: .large) {}
            }
            .frame(width: 300 * galleryScale, alignment: .leading)
        }
        title("Destructive")
        HStack(spacing: 14) {
            rowLabel("error")
            ForEach([MaterialButtonStyle.filled, .tonal, .outlined, .text, .elevated], id: \.self) { style in
                MaterialButton(title: "Delete", systemImage: "trash", style: style, size: .small, isDestructive: true) {}
            }
        }
    }

    // MARK: Toggles and groups

    private static let days = [MaterialButtonGroupItem(id: 0, title: "Day"), MaterialButtonGroupItem(id: 1, title: "Week"),
                               MaterialButtonGroupItem(id: 2, title: "Month"), MaterialButtonGroupItem(id: 3, title: "Year", isEnabled: false)]

    @ViewBuilder private var toggles: some View {
        title("Toggle buttons: off and on, round and square (the shape swaps when on)")
        ForEach(MaterialToggleStyle.allCases, id: \.self) { style in
            HStack(spacing: 14) {
                rowLabel("\(style)")
                MaterialToggleButton(isOn: $off, title: "Bold", systemImage: "bold", style: style, size: .medium) .allowsHitTesting(false)
                MaterialToggleButton(isOn: $on, title: "Bold", systemImage: "bold", style: style, size: .medium).allowsHitTesting(false)
                MaterialToggleButton(isOn: $off, title: "Bold", systemImage: "bold", style: style, size: .medium, shape: .square).allowsHitTesting(false)
                MaterialToggleButton(isOn: $on, title: "Bold", systemImage: "bold", style: style, size: .medium, shape: .square).allowsHitTesting(false)
            }
        }
        title("A toggle on, in every state")
        HStack(spacing: 14) {
            ForEach(Self.cells, id: \.name) { cell in
                VStack(spacing: 4) {
                    MaterialToggleButton(isOn: $on, title: "Mirror", systemImage: "person.crop.circle", style: .tonal, size: .medium, forcedState: cell.forced)
                        .disabled(cell.disabled)
                    Text(cell.name).perchFont(.caption).foregroundStyle(Color.perchSecondary)
                }
            }
        }
        title("Connected groups: single select, multi select, a disabled member, and none")
        VStack(alignment: .leading, spacing: 14) {
            MaterialButtonGroup(label: "Range", items: Self.days, selected: $single, variant: .connected, size: .small)
            MaterialButtonGroup(label: "Days", items: Self.days, selection: .init(get: { many }, set: { many = $0 }), mode: .multiple, variant: .connected, style: .filled, size: .medium)
            MaterialButtonGroup(label: "Range", items: Self.days, selected: $single, variant: .connected, size: .large)
            MaterialButtonGroup(label: "Actions", items: Self.days, selection: $none, mode: .none, variant: .connected, style: .outlined, size: .small)
        }
        title("Standard groups: spaced apart")
        VStack(alignment: .leading, spacing: 14) {
            MaterialButtonGroup(label: "Range", items: Self.days, selected: $single, variant: .standard, size: .small)
            MaterialButtonGroup(label: "Days", items: Self.days, selection: .init(get: { many }, set: { many = $0 }), mode: .multiple, variant: .standard, style: .filled, size: .medium)
        }
        title("Group states: focus on Week, press on Month (forced)")
        VStack(alignment: .leading, spacing: 14) {
            MaterialButtonGroup(label: "Range", items: Self.days, selected: $single, variant: .connected, size: .medium, forcedStates: [1: .focus, 2: .press])
            MaterialButtonGroup(label: "Range", items: Self.days, selected: $single, variant: .standard, size: .medium, forcedStates: [1: .focus, 2: .press])
        }
    }

    // MARK: Icon buttons and FAB

    @ViewBuilder private var iconsAndFAB: some View {
        title("Icon buttons: four styles, five sizes")
        ForEach(MaterialIconButtonStyle.allCases, id: \.self) { style in
            HStack(spacing: 14) {
                rowLabel("\(style)")
                ForEach(MaterialButtonSize.allCases, id: \.self) { size in
                    MaterialIconButton(systemImage: "heart.fill", label: "Favourite", style: style, size: size) {}
                }
            }
        }
        title("Icon buttons: states (tonal and standard, small)")
        ForEach([MaterialIconButtonStyle.tonal, .standard, .outlined], id: \.self) { style in
            HStack(spacing: 14) {
                rowLabel("\(style)")
                ForEach(Self.cells, id: \.name) { cell in
                    MaterialIconButton(systemImage: "gearshape", label: "Settings", style: style, forcedState: cell.forced) {}
                        .disabled(cell.disabled)
                }
            }
        }
        title("Icon buttons: narrow, standard and wide; round and square")
        HStack(spacing: 14) {
            rowLabel("widths")
            ForEach(MaterialIconButtonMetrics.Width.allCases, id: \.self) { w in
                MaterialIconButton(systemImage: "plus", label: "Add", style: .filled, size: .medium, width: w) {}
            }
            MaterialIconButton(systemImage: "plus", label: "Add", style: .filled, size: .medium, shape: .square) {}
            MaterialIconButton(systemImage: "plus", label: "Add", style: .tonal, size: .medium, shape: .square, forcedState: .press) {}
        }
        title("Floating action buttons")
        HStack(spacing: 14) {
            rowLabel("sizes")
            ForEach(MaterialFABMetrics.Size.allCases, id: \.self) { MaterialFAB(systemImage: "plus", label: "New workspace", size: $0) {} }
        }
        HStack(spacing: 14) {
            rowLabel("extended")
            ForEach([MaterialFABMetrics.Size.standard, .medium, .large], id: \.self) { MaterialFAB(systemImage: "plus", label: "New workspace", extended: true, size: $0) {} }
        }
        HStack(spacing: 14) {
            rowLabel("states")
            ForEach(Self.cells, id: \.name) { cell in
                MaterialFAB(systemImage: "plus", label: "New workspace", forcedState: cell.forced) {}.disabled(cell.disabled)
            }
        }
    }
}
