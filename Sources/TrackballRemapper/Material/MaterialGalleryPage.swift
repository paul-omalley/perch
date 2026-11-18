import RemapperCore
import SwiftUI

// The components gallery: one page that shows every Material component in every state under the current colour seed, palette style, light or dark
// look, contrast level, motion setting and text size. It is a hidden screen (see `NavScreen.gallery`): opened with the environment variable
// PERCH_GALLERY=1 or with Command-Option-Shift-G in the settings window, and in no menu or list. Nothing on it changes a setting or the engine.
//
// It is built from the three per-component galleries made while the components were (MaterialButtonGallery, MaterialInputGallery,
// MaterialContainerGallery), which now draw inside this page with `embedded: true`, plus what they lacked: the error and long-text cases for
// selection, fields and lists, a palette comparison (Vivid and Soft, light and dark, side by side) and a text size comparison. The older
// `--material-snapshot-buttons`, `-inputs` and `-containers` flags still draw those three galleries on their own.
//
// Every state is forced (`MaterialForcedState`) because hover, focus and press cannot be held on in a picture; the same views, with the same
// forced states, are what the offscreen pictures (`--material-snapshot-gallery`) draw. How to capture the matrix is in docs/material.md.
//
// COVERAGE. Each family shows default, hover, focus, pressed and disabled. Error is shown where Material has an error state: destructive
// buttons, the checkbox, the text field (the error line and the red container). Material has no error state for a switch, radio, chip, slider,
// list item or progress indicator, so those say so in their section. Long text is shown wrapping or truncating in each family.

/// How much wider than the default the gallery lays out its fixed-width columns, so a state table stays a table at a large text size. Set once
/// at the root from the text size step; 1 at the default.
private struct GalleryScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    var galleryScale: CGFloat {
        get { self[GalleryScaleKey.self] }
        set { self[GalleryScaleKey.self] = newValue }
    }
}

/// The screen in the settings window (the hidden one): the gallery in a scroll view, with a short header saying what it is showing.
struct MaterialGalleryPage: View {
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var seed = ColourSeedStore.shared
    @ObservedObject private var style = PaletteStyleStore.shared
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 28) {
                header
                MaterialGalleryContent(section: nil, seed: seed.selected)
            }
            .padding(24)
            .frame(minWidth: MaterialGalleryContent.layoutWidth(forTextSize: textSize), alignment: .topLeading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                MaterialIconButton(systemImage: "chevron.backward", label: "Back to \(nav.backTitle)") { nav.back() }
                Text("Components gallery").perchFont(.largeTitle).accessibilityAddTraits(.isHeader)
            }
            Text("Every component, in every state, under the colour theme (\(seed.selected.title)), palette style (\(style.selected.title)), light or dark look, "
                 + "contrast, motion setting and text size this window has now. Hover, focus and press are forced so they can be seen at once.")
                .perchFont(.callout).foregroundStyle(Color.perchSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The gallery's sections, one per component family.
struct MaterialGalleryContent: View {
    enum Section: String, CaseIterable, Identifiable {
        case palette, typography, buttons, selection, fields, lists, bars, navigation, overlays
        var id: String { rawValue }

        var title: String {
            switch self {
            case .palette: return "Palette: Vivid and Soft"
            case .typography: return "Text size"
            case .buttons: return "Buttons, button groups, icon buttons and the FAB"
            case .selection: return "Switch, checkbox, radio and chips"
            case .fields: return "Slider, stepper and text fields"
            case .lists: return "Lists and progress"
            case .bars: return "Top app bars and search"
            case .navigation: return "Navigation rail and drawer"
            case .overlays: return "Dialog, snackbar, menu, tooltip and sheet"
            }
        }

        /// What the section shows of the seven states, and where a state does not exist for the family.
        var coverage: String {
            switch self {
            case .palette: return "Every colour role under both palette styles, with the contrast of each text pair, and a few components drawn in each."
            case .typography: return "Perch's text styles at the default size, the largest size laid out and the largest requested, and the components at the largest size."
            case .buttons: return "default, hover, focus, pressed and disabled; error is the destructive style; long titles wrap."
            case .selection: return "default, hover, focus, pressed and disabled; error on the checkbox; long text in a list row. A switch, radio and chip have no error state in Material."
            case .fields: return "default, hover, focus, pressed and disabled; error on the text field (the error line and the red container); long labels and values. A slider and stepper have no error state."
            case .lists: return "default, hover, focus, pressed, selected and disabled; long headlines wrap. Lists and progress have no error state in Material."
            case .bars: return "scrolled and at rest, hover, focus, pressed and disabled; 40 character titles; Reduce Motion. A bar has no error state."
            case .navigation: return "chosen, hover, focus, pressed and disabled; 999+ badge; long labels. Navigation has no error state."
            case .overlays: return "focus on each action, hover, pressed, disabled; a destructive dialog (the error colour); long titles and messages."
            }
        }
    }

    /// Only this section, or all of them.
    let section: Section?
    let seed: ColourSeed
    @Environment(\.dynamicTypeSize) private var textSize

    /// The width the gallery lays out at: wide enough for the widest state table (about 1000 points at the default text size), grown with the
    /// text size so the tables stay tables.
    static func layoutWidth(forTextSize size: DynamicTypeSize) -> CGFloat {
        1100 * CGFloat(PerchTypeScale.multiplier(for: PerchTextStep(size)))
    }

    private var scale: CGFloat { CGFloat(PerchTypeScale.multiplier(for: PerchTextStep(textSize))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            ForEach(Section.allCases.filter { section == nil || $0 == section }) { s in
                VStack(alignment: .leading, spacing: 14) {
                    Text(s.title).perchFont(.title2).accessibilityAddTraits(.isHeader)
                    Text(s.coverage).perchFont(.callout).foregroundStyle(Color.perchSecondary).fixedSize(horizontal: false, vertical: true)
                    body(of: s)
                }
            }
        }
        .environment(\.galleryScale, scale)
    }

    @ViewBuilder private func body(of section: Section) -> some View {
        switch section {
        case .palette: PaletteComparison(seed: seed)
        case .typography: TextSizeComparison()
        case .buttons:
            ForEach(MaterialButtonGallery.Page.allCases, id: \.self) { MaterialButtonGallery(page: $0, embedded: true) }
        case .selection:
            MaterialInputGallery(page: .selection, embedded: true)
            SelectionExtras()
        case .fields:
            MaterialInputGallery(page: .fields, embedded: true)
            FieldExtras()
        case .lists:
            MaterialInputGallery(page: .listProgress, embedded: true)
            ListExtras()
        case .bars: MaterialContainerGallery(page: .bars, embedded: true)
        case .navigation: MaterialContainerGallery(page: .navigation, embedded: true)
        case .overlays: MaterialContainerGallery(page: .overlays, embedded: true)
        }
    }
}

// MARK: - Palette comparison

/// Vivid and Soft, light and dark, side by side: every role as a swatch (with the contrast of its text pair), and a few components in each.
private struct PaletteComparison: View {
    let seed: ColourSeed
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.galleryScale) private var galleryScale

    var body: some View {
        let high = contrast == .increased
        VStack(alignment: .leading, spacing: 18) {
            Text("The same colour theme (\(seed.title)) under each palette style, at \(high ? "Increase Contrast" : "standard contrast"). The left column is Vivid, the right Soft.")
                .perchFont(.callout).foregroundStyle(Color.perchSecondary)
            ForEach([false, true], id: \.self) { dark in
                HStack(alignment: .top, spacing: 20) {
                    ForEach(PaletteStyle.allCases, id: \.self) { style in
                        PalettePanel(title: "\(style.title), \(dark ? "dark" : "light")",
                                     scheme: MaterialScheme.make(seed: seed, systemAccent: DesignColour(hex: 0x007AFF), dark: dark, increaseContrast: high, style: style),
                                     dark: dark)
                    }
                }
            }
        }
    }
}

private struct PalettePanel: View {
    let title: String
    let scheme: MaterialScheme
    let dark: Bool
    @Environment(\.galleryScale) private var galleryScale

    private static let pairs: [(MaterialRole, MaterialRole)] = [
        (.primary, .onPrimary), (.primaryContainer, .onPrimaryContainer),
        (.secondary, .onSecondary), (.secondaryContainer, .onSecondaryContainer),
        (.tertiary, .onTertiary), (.tertiaryContainer, .onTertiaryContainer),
        (.error, .onError), (.errorContainer, .onErrorContainer),
        (.surfaceContainerLowest, .onSurface), (.surfaceContainerLow, .onSurface),
        (.surfaceContainer, .onSurface), (.surfaceContainerHigh, .onSurface),
        (.surfaceContainerHighest, .onSurface), (.surface, .onSurfaceVariant),
        (.inverseSurface, .inverseOnSurface), (.surfaceVariant, .onSurfaceVariant),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).perchFont(.headline).foregroundStyle(.material(.onSurface)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Self.pairs, id: \.0) { fill, on in
                    swatch(fill, on)
                }
            }
            HStack(spacing: 10) {
                swatchEdge(.outline)
                swatchEdge(.outlineVariant)
            }
            sample
        }
        .padding(16)
        .frame(width: 500 * galleryScale, alignment: .leading)
        .background(.material(.surface), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.material(.outlineVariant), lineWidth: 1))
        .environment(\.material, scheme)
        .environment(\.colorScheme, dark ? .dark : .light)
    }

    private func swatch(_ fill: MaterialRole, _ on: MaterialRole) -> some View {
        let ratio = Contrast.ratio(scheme[on], on: scheme[fill])
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(fill)").perchFont(.caption, .medium).lineLimit(1)
            Text("\(on) \(String(format: "%.1f", ratio)) : 1").perchFont(.caption).lineLimit(1)
        }
        .foregroundStyle(.material(on))
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.material(fill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.material(.outlineVariant), lineWidth: fill == .surface ? 1 : 0))
    }

    private func swatchEdge(_ role: MaterialRole) -> some View {
        let ratio = Contrast.ratio(scheme[role], on: scheme[.surface])
        return Text("\(role) \(String(format: "%.1f", ratio)) : 1 on surface").perchFont(.caption).foregroundStyle(.material(.onSurfaceVariant)).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.material(role), lineWidth: 2))
    }

    @State private var on = true
    @State private var text = "Citadel"
    private var sample: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                MaterialButton(title: "Save", style: .filled) {}.allowsHitTesting(false)
                MaterialButton(title: "Tonal", style: .tonal) {}.allowsHitTesting(false)
                MaterialButton(title: "Outlined", style: .outlined) {}.allowsHitTesting(false)
                MaterialButton(title: "Delete", style: .text, isDestructive: true) {}.allowsHitTesting(false)
            }
            HStack(spacing: 14) {
                MaterialSwitch(isOn: $on, label: "Sample switch").allowsHitTesting(false)
                MaterialChip(kind: .filter, label: "Filter", isSelected: true) {}.allowsHitTesting(false)
                MaterialChip(kind: .assist, label: "Assist", systemImage: "sparkles") {}.allowsHitTesting(false)
            }
            MaterialTextField(text: $text, label: "Hostname", supporting: "Letters and digits", style: .filled).allowsHitTesting(false)
            MaterialListSection {
                MaterialListItem(headline: "Keep Awake", supporting: "Stops the Mac sleeping", isSelected: true, leading: { MaterialListIcon(systemImage: "cup.and.saucer") })
                MaterialListItem(headline: "Mirror", supporting: "Show the camera", leading: { MaterialListIcon(systemImage: "person.crop.circle") })
            }
        }
    }
}

// MARK: - Text size comparison

/// Perch's text styles at the default text size and at the largest requested, which Perch holds to the largest size it lays out, with the sizes
/// `PerchTypeScale` gives, and the components at that largest size.
private struct TextSizeComparison: View {
    private static let styles: [(String, Font.TextStyle, Font.Weight?)] = [
        ("largeTitle", .largeTitle, nil), ("title", .title, nil), ("title2", .title2, nil), ("title3", .title3, nil),
        ("headline", .headline, nil), ("body", .body, nil), ("callout", .callout, nil), ("caption", .caption, nil),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Left: the default size (large). Right: the largest size requested (accessibility 5), which Perch holds to \(PerchTextStep.largestLaidOut.name) "
                 + "so nothing is clipped. Nothing is ever drawn under 12 points.")
                .perchFont(.callout).foregroundStyle(Color.perchSecondary)
            HStack(alignment: .top, spacing: 36) {
                column(step: .large)
                column(step: .accessibility5)
            }
            Text("The step table: the multiplier each Dynamic Type step gives body text (14 points), with larger text growing less.").perchFont(.callout).foregroundStyle(Color.perchSecondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 6), alignment: .leading, spacing: 6) {
                ForEach(PerchTextStep.allCases, id: \.self) { step in
                    Text("\(step.name): \(String(format: "%.1f", PerchTypeScale.size(base: 14, step: step))) pt\(step > PerchTextStep.largestLaidOut ? " (held)" : "")")
                        .perchFont(.caption).foregroundStyle(Color.perchSecondary).lineLimit(1)
                }
            }
        }
    }

    private func column(step: PerchTextStep) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(step == .large ? "Default (large)" : "Largest requested (accessibility 5)").perchFont(.headline)
            ForEach(Self.styles, id: \.0) { name, style, weight in
                Text("\(name): Pointer speed").perchFont(style, weight).lineLimit(2)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    MaterialButton(title: "Keep Awake", systemImage: "cup.and.saucer", style: .filled, size: .medium) {}.allowsHitTesting(false)
                    MaterialChip(kind: .filter, label: "Filter", isSelected: true) {}.allowsHitTesting(false)
                }
                MaterialTextField(text: .constant("Citadel"), label: "Hostname", supporting: "Letters and digits", style: .outlined).allowsHitTesting(false)
                MaterialListSection {
                    MaterialListItem(headline: "Keep Awake", supporting: "Stops the Mac sleeping", leading: { MaterialListIcon(systemImage: "cup.and.saucer") },
                                     trailing: { MaterialSwitch(isOn: .constant(true), label: "Keep Awake").allowsHitTesting(false) })
                }
            }
        }
        .dynamicTypeSize(step.dynamicTypeSize)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: - Error and long-text extras

private let longHeadline = "Keyboard shortcuts, automation macros and the workspaces that open with them"
private let longSupporting = "A supporting line that is long enough to wrap onto a second and a third line at the width of this list, so its wrapping can be checked."

/// What the selection controls need beyond the state tables: long text, and the error state where there is one.
private struct SelectionExtras: View {
    @Environment(\.galleryScale) private var galleryScale
    @State private var radio: Int? = 1
    @State private var check = MaterialCheckState.on
    @State private var error = MaterialCheckState.off

    private static let longRadios = [MaterialRadioItem(id: 0, title: "A pointer speed named for its feel rather than its number, so it wraps"),
                                     MaterialRadioItem(id: 1, title: "Medium"),
                                     MaterialRadioItem(id: 2, title: "Keyboard shortcuts and automation macros", isEnabled: false)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Long text and error").perchFont(.headline)
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("radio, long labels wrap (the last disabled)").perchFont(.caption).foregroundStyle(Color.perchSecondary)
                    MaterialRadioGroup(label: "Pointer speed", items: Self.longRadios, selection: $radio).frame(width: 320 * galleryScale, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("rows with a long headline and supporting text; the control stays put").perchFont(.caption).foregroundStyle(Color.perchSecondary)
                    MaterialListSection {
                        MaterialListItem(headline: longHeadline, supporting: longSupporting, leading: { MaterialCheckbox(state: $check, label: "Include shortcuts").allowsHitTesting(false) },
                                         trailing: { MaterialSwitch(isOn: .constant(true), label: "Long headline switch").allowsHitTesting(false) })
                        MaterialListItem(headline: "Needs attention", supporting: "A checkbox in its error state, with a long supporting line beside it so it wraps.",
                                         leading: { MaterialCheckbox(state: $error, label: "Needs attention", isError: true).allowsHitTesting(false) })
                    }
                    .frame(width: 420 * galleryScale)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                Text("chips, long labels").perchFont(.caption).foregroundStyle(Color.perchSecondary).frame(width: 110 * galleryScale, alignment: .leading)
                VStack(alignment: .leading, spacing: 8) {
                    MaterialChip(kind: .filter, label: longHeadline, isSelected: true) {}.allowsHitTesting(false)
                    MaterialChip(kind: .input, label: "A very long tag name that goes on and on", onRemove: {}) {}.allowsHitTesting(false)
                    MaterialChip(kind: .assist, label: "Assist", systemImage: "sparkles") {}.disabled(true)
                }
                .frame(width: 360 * galleryScale, alignment: .leading)
            }
        }
    }
}

/// Long labels, values and supporting text, and every combination of error and a long error line, in both text field styles.
private struct FieldExtras: View {
    @Environment(\.galleryScale) private var galleryScale
    @State private var text = "A host name that is a good deal longer than the field it sits in, so the value has to scroll or be cut"
    @State private var empty = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Long text and error").perchFont(.headline)
            HStack(alignment: .top, spacing: 14) {
                ForEach([MaterialTextFieldStyle.filled, .outlined], id: \.self) { style in
                    VStack(alignment: .leading, spacing: 14) {
                        MaterialTextField(text: $text, label: "A label that is too long for the field it floats above", supporting: longSupporting, style: style)
                        MaterialTextField(text: $text, label: "Hostname", error: "That host name has letters Perch cannot use, and the error line is long enough to wrap", style: style)
                        MaterialTextField(text: $empty, label: "Hostname", error: "Cannot be empty", style: style, forcedState: .hover)
                        MaterialTextField(text: $text, label: "Hostname", supporting: "Read only, long value", style: style).disabled(true)
                    }
                    .frame(width: 330 * galleryScale)
                }
            }
            Text("slider with a long label on its handle (held), stepper with a long label").perchFont(.caption).foregroundStyle(Color.perchSecondary)
            HStack(alignment: .top, spacing: 28) {
                MaterialSlider(value: .constant(40), in: 0...100, step: 10, label: "Pointer speed",
                               valueLabel: { "\(Int($0)) percent of the maximum speed" }, forcedState: .press)
                    .frame(width: 320 * galleryScale).padding(.top, 40)
                MaterialStepper(value: .constant(4), in: 0...10, label: "Number of copies to print", valueLabel: { "\(Int($0)) of the 10 allowed copies" })
            }
        }
    }
}

/// Lists with long text in every position.
private struct ListExtras: View {
    @Environment(\.galleryScale) private var galleryScale

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Long text").perchFont(.headline)
            HStack(alignment: .top, spacing: 20) {
                ForEach(MaterialListTier.allCases, id: \.self) { tier in
                    MaterialListSection(title: "\(tier)", tier: tier) {
                        MaterialListItem(headline: longHeadline, supporting: longSupporting, action: {}, leading: { MaterialListIcon(systemImage: "keyboard") },
                                         trailing: { MaterialListIcon(systemImage: "chevron.right") })
                        MaterialListItem(headline: longHeadline, action: {}, forcedState: .focus)
                        MaterialListItem(headline: "Selected, long supporting text", supporting: longSupporting, isSelected: true, action: {})
                    }
                    .frame(width: 330 * galleryScale)
                }
            }
        }
    }
}

/// The hidden way to the gallery: a button nobody sees, focuses or hears, whose shortcut (Command-Option-Shift-G) is live. It is its own view so
/// the accessibility check (`MaterialGalleryAccessibilityCheck`) holds exactly this to "no Tab stop and nothing for VoiceOver".
struct MaterialGalleryShortcut: View {
    let open: () -> Void

    var body: some View {
        // `.focusable(false)` has to come straight after the button: put after `.opacity` and `.frame` it leaves a Tab stop (found by the check).
        Button("Components gallery", action: open)
            .focusable(false)
            .keyboardShortcut("g", modifiers: [.command, .option, .shift])
            .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true).allowsHitTesting(false)
    }
}
