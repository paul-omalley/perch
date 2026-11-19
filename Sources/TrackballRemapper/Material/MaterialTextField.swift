import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive text field, filled (a tinted container with an underline) or outlined (a 1 point outline that becomes 3 points and
// primary when focused), with a label that sits inside the field until there is focus or text and then floats to the top, supporting text
// underneath, an error form, and optional icons. Sizes, colours and state precedence are in RemapperCore (MaterialInputControls.swift).
//
// This wraps the SYSTEM text field (SwiftUI's `TextField` in the plain style) and draws the Material container, label and lines around it, so
// typing, selection, the Edit menu, undo, spelling, input methods, Tab and Shift-Tab, and the whole of VoiceOver's text field behaviour
// are the system's own and nothing is reimplemented. The label and supporting text are hidden from VoiceOver (it reads the field, with the
// label as its name and the error, or else the supporting text, as its hint, so nothing is spoken twice).
//
// State precedence (`MaterialTextFieldLogic.visual`): disabled beats error, error beats focus, focus beats hover. An error keeps its focus form
// (a thicker line) and replaces the supporting text; a disabled field shows no error.
// Reduce Motion: the label jumps to its place instead of springing there.

struct MaterialTextField: View {
    @Binding var text: String
    let label: String
    var supporting: String?
    /// The error message. A message with something in it puts the field in its error state and replaces the supporting text.
    var error: String?
    var style: MaterialTextFieldStyle = .filled
    var leadingSystemImage: String?
    var trailingSystemImage: String?
    /// Hint text shown inside the field while it is focused and empty.
    var placeholder: String?
    /// For pictures only (see `MaterialForcedState`): hover and focus.
    var forcedState: MaterialForcedState?
    /// Told when the field gains or loses keyboard focus (a name that is kept when you click away). Added by Task 14 (additive: nil does nothing).
    var focusChanged: ((Bool) -> Void)?
    /// Whether the field takes keyboard focus as it appears (a name being edited). Added by Task 14 (additive: false does nothing).
    var autofocus = false
    /// Whether what is typed is hidden (a password or a passphrase): the system's secure field, which keeps it out of the Edit menu's Copy, the undo
    /// history and VoiceOver's reading. Added by Task 15b (additive: false does nothing).
    var isSecure = false

    /// The same field, told when it gains or loses focus.
    func onFocusChange(_ change: @escaping (Bool) -> Void) -> Self { var copy = self; copy.focusChanged = change; return copy }
    /// The same field, taking keyboard focus as it appears.
    func autofocused(_ on: Bool = true) -> Self { var copy = self; copy.autofocus = on; return copy }
    /// The same field, hiding what is typed (see `isSecure`).
    func secure(_ on: Bool = true) -> Self { var copy = self; copy.isSecure = on; return copy }

    init(text: Binding<String>, label: String, supporting: String? = nil, error: String? = nil, style: MaterialTextFieldStyle = .filled,
         leadingSystemImage: String? = nil, trailingSystemImage: String? = nil, placeholder: String? = nil, forcedState: MaterialForcedState? = nil) {
        _text = text; self.label = label; self.supporting = supporting; self.error = error; self.style = style
        self.leadingSystemImage = leadingSystemImage; self.trailingSystemImage = trailingSystemImage
        self.placeholder = placeholder; self.forcedState = forcedState
    }

    @FocusState private var isFocused: Bool
    @State private var hovering = false
    @State private var floatedLabelWidth: CGFloat = 0
    @Environment(\.isEnabled) private var enabled
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var textSize

    /// How much the text is scaled by the window's text size. The field grows by the same amount (its height, and where the label sits), so a
    /// larger label and value never meet; at the default size every number below is Material's own.
    private var textScale: CGFloat { CGFloat(PerchTypeScale.multiplier(for: PerchTextStep(textSize))) }

    var body: some View {
        let focused = forcedState?.focused ?? (isFocused && enabled)
        let hovered = (forcedState?.hovered ?? hovering) && enabled
        let visual = MaterialTextFieldLogic.visual(isEnabled: enabled, error: error, isFocused: focused, isHovered: hovered)
        let colours = MaterialTextFieldLogic.colours(style: style, visual: visual, increasedContrast: contrast == .increased, scheme: material)
        let floats = MaterialTextFieldLogic.labelFloats(isFocused: focused, text: text)
        let line = MaterialTextFieldLogic.supportingLine(supporting: supporting, error: error, isEnabled: enabled)

        VStack(alignment: .leading, spacing: MaterialTextFieldMetrics.supportingTopSpace) {
            container(colours: colours, floats: floats)
            if let line {
                Text(line.text)
                    .font(interfaceFont.materialFont(MaterialTextFieldMetrics.supportingRole))
                    .foregroundStyle(material.color(colours.supporting))
                    .padding(.horizontal, MaterialTextFieldMetrics.sideSpace)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
        .onHover { hovering = $0 && enabled }
        .onChange(of: isFocused) { _, now in focusChanged?(now) }
        .onAppear { if autofocus { DispatchQueue.main.async { isFocused = true } } }
        .materialEffects(.fastEffects, value: visual.interaction)
        .materialEffects(.fastEffects, value: visual.isError)
    }

    // MARK: Container

    private func container(colours: MaterialTextFieldLogic.Colours, floats: Bool) -> some View {
        let height = MaterialTextFieldMetrics.height * textScale
        let side = MaterialTextFieldMetrics.sideSpace
        let topCorner = MaterialTextFieldMetrics.corner.radius(forHeight: MaterialTextFieldMetrics.height)
        let outlined = style == .outlined
        let labelFont = interfaceFont.materialFont(MaterialTextFieldMetrics.restingLabelRole)
        let lineHeight = MaterialTextStyle.style(MaterialTextFieldMetrics.restingLabelRole).lineHeight * textScale
        // Where the label's top sits: resting, in the middle; floated, near the top of a filled field or on the outline of an outlined one.
        let restingTop = (height - lineHeight) / 2
        let floatedTop: CGFloat = outlined ? -lineHeight / 2 : 6 * textScale
        let hasLeading = leadingSystemImage != nil
        let leadingInset = hasLeading ? MaterialTextFieldMetrics.iconSize + 16 : 0

        return ZStack(alignment: .topLeading) {
            // The container and its lines.
            if outlined {
                outlineShape(colours: colours, floats: floats)
            } else {
                filledShape(colours: colours, topCorner: topCorner)
            }

            // The field itself: the system text field, with no chrome of its own.
            HStack(spacing: 16) {
                if let leadingSystemImage {
                    Image(systemName: leadingSystemImage).font(.system(size: 20)).foregroundStyle(material.color(colours.icon))
                        .frame(width: MaterialTextFieldMetrics.iconSize, height: MaterialTextFieldMetrics.iconSize)
                        .accessibilityHidden(true)
                }
                field(prompt: floats ? placeholder.map { Text($0).foregroundStyle(material.color(colours.placeholder)) } : nil)
                    .textFieldStyle(.plain)
                    .font(interfaceFont.materialFont(MaterialTextFieldMetrics.inputRole))
                    .foregroundStyle(material.color(colours.input))
                    .tint(material.color(colours.caret))
                    .focused($isFocused)
                    .focusEffectDisabled()
                    .accessibilityLabel(label)
                    .accessibilityHint(MaterialTextFieldLogic.accessibilityHint(supporting: supporting, error: error, isEnabled: enabled) ?? "")
                    .padding(.top, outlined ? 0 : 20 * textScale)
                if let trailingSystemImage {
                    Image(systemName: trailingSystemImage).font(.system(size: 20)).foregroundStyle(material.color(colours.icon))
                        .frame(width: MaterialTextFieldMetrics.iconSize, height: MaterialTextFieldMetrics.iconSize)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, side)
            .frame(height: height)

            // The label: one text that shrinks to 12 over 16 and moves up when the field has focus or text.
            Text(label)
                .font(labelFont)
                .foregroundStyle(material.color(colours.label))
                .lineLimit(1)
                .scaleEffect(floats ? MaterialTextFieldMetrics.floatedLabelScale : 1, anchor: .leading)
                .offset(x: side + leadingInset, y: floats ? floatedTop : restingTop)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: floats)
                .background(alignment: .topLeading) { measureFloatedLabel }
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .onTapGesture { if enabled { isFocused = true } }
    }

    /// The system field: secure when what is typed is hidden.
    @ViewBuilder private func field(prompt: Text?) -> some View {
        if isSecure { SecureField("", text: $text, prompt: prompt) } else { TextField("", text: $text, prompt: prompt) }
    }

    /// An invisible copy of the label at its floated size, to know how wide the gap in an outlined field's outline must be.
    private var measureFloatedLabel: some View {
        Text(label).font(interfaceFont.materialFont(MaterialTextFieldMetrics.floatedLabelRole)).lineLimit(1).fixedSize()
            .hidden()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { floatedLabelWidth = $0 }
    }

    private func filledShape(colours: MaterialTextFieldLogic.Colours, topCorner: CGFloat) -> some View {
        let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: topCorner, bottomLeading: 0, bottomTrailing: 0, topTrailing: topCorner), style: .circular)
        return ZStack(alignment: .bottom) {
            if let container = colours.container { shape.fill(material.color(container)) }
            if let layer = colours.hoverLayer { shape.fill(material.color(layer)) }
            Rectangle().fill(material.color(colours.indicator)).frame(height: colours.indicatorWidth)
        }
    }

    private func outlineShape(colours: MaterialTextFieldLogic.Colours, floats: Bool) -> some View {
        let corner = MaterialTextFieldMetrics.corner.radius(forHeight: MaterialTextFieldMetrics.height)
        let side = MaterialTextFieldMetrics.sideSpace
        let leadingInset = leadingSystemImage != nil ? MaterialTextFieldMetrics.iconSize + 16 : 0
        // The outline has a gap where the floated label sits on it: 4 points of air each side of the label.
        let gap = floats ? floatedLabelWidth + 8 : 0
        return RoundedRectangle(cornerRadius: corner, style: .circular)
            .strokeBorder(material.color(colours.indicator), lineWidth: colours.indicatorWidth)
            .mask {
                Rectangle().overlay(alignment: .topLeading) {
                    Rectangle().frame(width: gap, height: 12 * textScale).offset(x: side + leadingInset - 4, y: -6 * textScale).blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .animation(nil, value: floats)
    }
}
