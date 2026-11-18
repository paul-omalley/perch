import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive search bar and search view.
//
// MaterialSearchBar: a 56 point pill on surface container high with a search icon, the text (or the placeholder) and optional trailing icon actions.
// It is either a FIELD (you type in it; the native text field underneath, so typing, selection, undo, input methods and VoiceOver text behaviour are
// the system's) or, given `onActivate`, a BUTTON that opens something else (the Command-K search view): then it shows the placeholder and the
// shortcut hint, and Space or Return or a click activates it.
//
// MaterialSearchView: the docked search panel (surface container high, extra large corners, a 56 point header with the field, a divider, and the
// results under it). It hosts whatever the caller puts in `results` and `footer`: the Command-K palette's rows, empty state and key-hint footer go
// there unchanged (SearchPalette.swift builds those and is not touched here). Its field hands the keys the palette needs to the caller: Up and Down
// (`onMoveUp`, `onMoveDown`), Return (`onSubmit`) and Escape (`onCancel`), exactly as the palette's own AppKit field does, so the results can be
// driven without leaving the keyboard. The field is an AppKit text field for that reason (SwiftUI's does not give those keys up reliably).
// The view is a container, not a presenter: the caller overlays it (and a scrim, if it wants one) the way the palette is shown today, or inside
// `materialModal`.
//
// Colours: input text on-surface, placeholder on-surface-variant, icons on-surface (leading) and on-surface-variant (trailing).

// MARK: - The bar

struct MaterialSearchBar: View {
    @Binding var text: String
    var placeholder = "Search"
    /// What VoiceOver calls it.
    var label = "Search"
    /// Shown at the trailing edge of a bar that is a button ("\u{2318}K").
    var shortcutHint: String?
    var trailing: [MaterialAppBarAction] = []
    /// Makes the bar a button that does this, in place of a field.
    var onActivate: (() -> Void)?
    /// For pictures only (see `MaterialForcedState`).
    var forcedState: MaterialForcedState?

    init(text: Binding<String>, placeholder: String = "Search", label: String = "Search", shortcutHint: String? = nil, trailing: [MaterialAppBarAction] = [],
         onActivate: (() -> Void)? = nil, forcedState: MaterialForcedState? = nil) {
        _text = text; self.placeholder = placeholder; self.label = label; self.shortcutHint = shortcutHint; self.trailing = trailing
        self.onActivate = onActivate; self.forcedState = forcedState
    }

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    @FocusState private var fieldFocused: Bool
    @State private var hovering = false

    var body: some View {
        if let onActivate {
            Button(action: onActivate) { Color.clear.frame(height: MaterialSearchMetrics.barHeight) }
                .buttonStyle(MaterialStatefulButtonStyle(forced: forcedState, minimumHit: CGSize(width: 40, height: MaterialSearchMetrics.barHeight)) { state in
                    bar(state: state, editable: false)
                })
                .materialKeyboardActivation(action: onActivate)
                .materialAccessibility(.button(label: label, enabled: enabled))
                .accessibilityValue(shortcutHint.map { "\(placeholder), shortcut \($0)" } ?? placeholder)
        } else {
            let focused = forcedState?.focused ?? fieldFocused
            let state = MaterialControlState(interaction: .resolve(hovered: (forcedState?.hovered ?? hovering) && enabled, focused: focused && enabled,
                                                                   pressed: forcedState?.pressed ?? false), disabled: !enabled)
            bar(state: state, editable: true)
                .onHover { hovering = $0 }
        }
    }

    private func bar(state: MaterialControlState, editable: Bool) -> some View {
        let shape = Capsule()
        let dim = MaterialPaint.disabledContent
        return HStack(spacing: MaterialSearchMetrics.iconTextSpace) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: MaterialSearchMetrics.iconSize - 6))
                .foregroundStyle(material.color(MaterialSearchMetrics.leadingIcon).opacity(state.disabled ? dim : 1))
                .frame(width: MaterialSearchMetrics.iconSize, height: MaterialSearchMetrics.iconSize)
                .accessibilityHidden(true)
            if editable {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(material.color(MaterialSearchMetrics.supporting)))
                    .textFieldStyle(.plain)
                    .font(interfaceFont.materialFont(MaterialSearchMetrics.textRole))
                    .foregroundStyle(material.color(MaterialSearchMetrics.input))
                    .focused($fieldFocused)
                    .accessibilityLabel(label)
                if !text.isEmpty {
                    MaterialIconButton(systemImage: "xmark", label: "Clear \(label.lowercased())", style: .standard, size: .small) { text = "" }
                }
            } else {
                Text(placeholder)
                    .font(interfaceFont.materialFont(MaterialSearchMetrics.textRole))
                    .foregroundStyle(material.color(MaterialSearchMetrics.supporting).opacity(state.disabled ? dim : 1))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let shortcutHint {
                    Text(shortcutHint)
                        .font(interfaceFont.materialFont(.labelMedium))
                        .foregroundStyle(material.color(MaterialSearchMetrics.supporting).opacity(state.disabled ? dim : 1))
                        .accessibilityHidden(true)
                }
            }
            ForEach(trailing) { action in
                MaterialIconButton(systemImage: action.systemImage, label: action.label, style: .standard, size: .small, action: action.action)
                    .disabled(!action.isEnabled)
            }
        }
        .padding(.leading, MaterialSearchMetrics.leadingSpace)
        .padding(.trailing, trailing.isEmpty ? MaterialSearchMetrics.trailingSpace : 8)
        .frame(height: MaterialSearchMetrics.barHeight)
        .background(shape.fill(material.color(MaterialSearchMetrics.barContainer)))
        .overlay { shape.fill(material.color(MaterialSearchMetrics.layer)).opacity(state.layerOpacity).allowsHitTesting(false) }
        .overlay { if contrast == .increased { RoundedRectangle(cornerRadius: MaterialSearchMetrics.barHeight / 2, style: .circular).strokeBorder(material.color(PerchRoles.strongEdge), lineWidth: 1.5) } }
        .overlay { if state.focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: MaterialSearchMetrics.barHeight / 2 + MaterialControlMetrics.ringPad, style: .circular)) } }
        .materialElevation(MaterialSearchMetrics.barElevation)
        .materialEffects(.fastEffects, value: state.interaction)
    }
}

// MARK: - The view

struct MaterialSearchView<Results: View, Footer: View>: View {
    @Binding var query: String
    var placeholder = "Search"
    var label = "Search"
    /// The most height the results take before they scroll.
    var resultsMaxHeight: CGFloat = 352
    var onMoveUp: () -> Void = {}
    var onMoveDown: () -> Void = {}
    var onSubmit: () -> Void = {}
    var onCancel: () -> Void = {}
    /// For pictures only: the field takes no focus.
    var takesFocus = true
    /// See `MaterialSearchField.trapsTab`.
    var trapsTab = false
    /// The id of a result to keep in view (the one the arrow keys have reached); the results scroll to it when it changes.
    var scrollTarget: AnyHashable?
    @ViewBuilder let results: () -> Results
    @ViewBuilder let footer: () -> Footer

    @Environment(\.material) private var material
    @Environment(\.colorSchemeContrast) private var contrast
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MaterialSearchMetrics.viewCorner.radius(forHeight: 0), style: .circular)
        VStack(spacing: 0) {
            HStack(spacing: MaterialSearchMetrics.iconTextSpace) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: MaterialSearchMetrics.iconSize - 6))
                    .foregroundStyle(material.color(MaterialSearchMetrics.leadingIcon))
                    .frame(width: MaterialSearchMetrics.iconSize, height: MaterialSearchMetrics.iconSize)
                    .accessibilityHidden(true)
                MaterialSearchField(text: $query, placeholder: placeholder, label: label, takesFocus: takesFocus, trapsTab: trapsTab,
                                    inputColour: material.color(MaterialSearchMetrics.input), placeholderColour: material.color(MaterialSearchMetrics.supporting),
                                    up: onMoveUp, down: onMoveDown, enter: onSubmit, escape: onCancel)
                    .frame(height: 24)
                if !query.isEmpty {
                    MaterialIconButton(systemImage: "xmark", label: "Clear \(label.lowercased())", style: .standard, size: .small) { query = "" }
                }
            }
            .padding(.leading, MaterialSearchMetrics.leadingSpace)
            .padding(.trailing, query.isEmpty ? MaterialSearchMetrics.trailingSpace : 8)
            .frame(height: MaterialSearchMetrics.viewHeaderHeight)

            Rectangle().fill(material.color(MaterialSearchMetrics.divider)).frame(height: MaterialSearchMetrics.viewDividerWidth).accessibilityHidden(true)

            ScrollViewReader { proxy in
                ScrollView { results() }
                    .frame(maxHeight: resultsMaxHeight)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: scrollTarget) { _, target in
                        guard let target else { return }
                        withAnimation(reduceMotion ? nil : PerchMotion.quick) { proxy.scrollTo(target) }
                    }
            }

            footer()
        }
        .background(shape.fill(material.color(MaterialSearchMetrics.viewContainer)))
        .clipShape(shape)
        .overlay { if contrast == .increased { shape.strokeBorder(material.color(PerchRoles.strongEdge), lineWidth: 1.5) } }
        .materialElevation(MaterialSearchMetrics.viewElevation)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

extension MaterialSearchView where Footer == EmptyView {
    init(query: Binding<String>, placeholder: String = "Search", label: String = "Search", resultsMaxHeight: CGFloat = 352, onMoveUp: @escaping () -> Void = {},
         onMoveDown: @escaping () -> Void = {}, onSubmit: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {}, takesFocus: Bool = true,
         @ViewBuilder results: @escaping () -> Results) {
        self.init(query: query, placeholder: placeholder, label: label, resultsMaxHeight: resultsMaxHeight, onMoveUp: onMoveUp, onMoveDown: onMoveDown,
                  onSubmit: onSubmit, onCancel: onCancel, takesFocus: takesFocus, results: results, footer: { EmptyView() })
    }
}

/// A text field that hands the arrow keys, Return and Escape to its owner instead of acting on them, so a list can be driven without leaving the
/// keyboard. It is the same idea as the Command-K palette's own field (SwiftUI's field does not give those keys up reliably, so this is AppKit's).
/// Typing, selection, undo, input methods and VoiceOver's text behaviour are the system's.
struct MaterialSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let label: String
    var takesFocus = true
    /// Keeps Tab and Shift-Tab in the field: the Command-K search view is an overlay in a window that holds the rest of the shell, and nothing behind
    /// it may take focus while it is open (the field is its only stop; Escape closes it).
    var trapsTab = false
    let inputColour: Color
    let placeholderColour: Color
    let up: () -> Void
    let down: () -> Void
    let enter: () -> Void
    let escape: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: MaterialTextStyle.style(MaterialSearchMetrics.textRole).size)
        field.cell?.sendsActionOnEndEditing = false
        field.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        field.setAccessibilityLabel(label)
        if takesFocus { DispatchQueue.main.async { field.window?.makeFirstResponder(field) } }       // type straight away
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.textColor = NSColor(inputColour)
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor(placeholderColour), .font: field.font ?? NSFont.systemFont(ofSize: 16)])
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MaterialSearchField
        init(_ parent: MaterialSearchField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.up(); return true
            case #selector(NSResponder.moveDown(_:)): parent.down(); return true
            case #selector(NSResponder.insertNewline(_:)): parent.enter(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.escape(); return true
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): return parent.trapsTab
            default: return false
            }
        }
    }
}
