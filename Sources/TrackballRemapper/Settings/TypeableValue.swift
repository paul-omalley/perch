import AppKit
import RemapperCore
import SwiftUI

/// The number beside a slider, as a field you can click and type into. Return applies, Esc leaves it as it was, and clicking
/// elsewhere or Tab applies too. What is typed is read leniently ("1,5", "95%", "2 s"), pulled into the slider's range and moved
/// to its step (`NumberEntry`); when that changed it, a short orange note says so for a few seconds.
///
/// It works in the slider's own units and reports the result once through `onCommit`, so a row whose binding is scaled (a percent
/// shown for a fraction) and a slider that writes to a device only when let go both behave: typing counts as one release.
struct TypeableValue: View {
    /// The name the row shows, used for the field's accessibility label.
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    /// How the value is shown when it is not being edited ("%.0f%%", "%.1f s"). A format with no number in it ("Click or Esc") is shown as it is.
    var format = "%.0f"
    /// What follows the number while editing. Left nil it comes from `format`; a row whose format has no number says it here.
    var unit: String?
    /// A fixed width for the whole value, so rows line up; nil lets it be as wide as its text (but never narrower than a short number).
    var width: CGFloat?
    let onCommit: (Double) -> Void

    @State private var editing = false
    @State private var typed = ""
    @State private var note: String?
    @State private var noteValue = 0.0
    @State private var noteTask: Task<Void, Never>?

    /// The width every value takes where the sliders have a fixed layout (the keyboard pages), so the sliders line up from row to row.
    static let fixedWidth: CGFloat = 62
    /// The same height showing and editing, so the row does not move when the field opens.
    private static let height: CGFloat = 22

    private var shownUnit: String { unit ?? NumberEntry.unit(fromFormat: format) }
    private var decimals: Int { NumberEntry.decimals(fromFormat: format, step: step) }
    private var display: String { String(format: format, value) }
    private var rangeText: String { "\(NumberEntry.compact(range.lowerBound)) to \(NumberEntry.compact(range.upperBound))" }

    var body: some View {
        // Showing and editing take the same height (and the same width where it is fixed), so nothing around the value moves.
        Group {
            if editing {
                field
            } else {
                Button(action: begin) {
                    Text(display)
                        .monospacedDigit()
                        .foregroundStyle(.perchSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .frame(minWidth: width ?? 44, maxWidth: width, minHeight: Self.height, maxHeight: Self.height, alignment: .trailing)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                }
                .perchPress(radius: 6)
                .help("Click to type a number (\(rangeText))")
                .accessibilityLabel("\(title), \(display)")
                .accessibilityValue(display)
                .accessibilityHint("Type a value from \(rangeText) instead of using the slider")
            }
        }
        .overlay(alignment: .leading) { noteView }
        .onChange(of: value) { _, now in if note != nil, abs(now - noteValue) > 1e-9 { clearNote() } }
        .onDisappear { noteTask?.cancel() }
        .onAppear(perform: snapshotDemo)
    }

    /// Testing aid for window snapshots: PERCH_SNAPSHOT_EDIT="<row title>" opens that row's field, and
    /// PERCH_SNAPSHOT_TYPE="<row title>|<text>" types the text into it and applies it, so the note can be photographed.
    private func snapshotDemo() {
        let env = ProcessInfo.processInfo.environment
        if env["PERCH_SNAPSHOT_EDIT"] == title { begin() }
        if let spec = env["PERCH_SNAPSHOT_TYPE"], spec.hasPrefix(title + "|") {
            begin()
            typed = String(spec.dropFirst(title.count + 1))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { commit() }
        }
    }

    private var field: some View {
        HStack(spacing: 3) {
            ValueTextField(text: $typed, label: "\(title), type a value from \(rangeText)", onCommit: commit, onCancel: { editing = false })
                .frame(height: 18)
            if !shownUnit.isEmpty { Text(shownUnit).foregroundStyle(.perchTertiary).lineLimit(1).fixedSize() }
        }
        .padding(.horizontal, 6)
        .frame(width: width ?? 92, height: Self.height)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.material(PerchRoles.accent), lineWidth: 1.5))
    }

    /// The orange note sits just left of the value, over whatever is there, so it never pushes anything.
    @ViewBuilder private var noteView: some View {
        if let note {
            Text(note)
                .perchFont(.caption)
                .foregroundStyle(.orange)
                .lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .perchMaterial(.regularMaterial, in: Capsule())
                .fixedSize()
                .frame(width: 0, alignment: .trailing)      // zero wide, trailing edge at the value: the note grows leftwards
                .offset(x: -6)
                .transition(.opacity)
                .accessibilityLabel(note)
        }
    }

    private func begin() {
        typed = NumberEntry.plain(value, decimals: decimals)
        clearNote()
        editing = true
    }

    /// Take what was typed. Words or nothing leave the value as it was, quietly.
    private func commit() {
        guard editing else { return }
        editing = false
        guard let number = NumberEntry.parse(typed) else { return }
        let result = NumberEntry.apply(number, range: range, step: step)
        if abs(result.value - value) > 1e-9 { onCommit(result.value) }
        if let message = result.note {
            showNote(message, for: result.value)
            Haptics.fire(.snapToStep)       // what was typed had to move to the nearest value the slider allows
        }
    }

    private func showNote(_ message: String, for resulting: Double) {
        noteTask?.cancel()
        noteValue = resulting
        withAnimation(.easeOut(duration: 0.15)) { note = message }
        noteTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            await MainActor.run { clearNote() }
        }
    }

    private func clearNote() {
        noteTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { note = nil }
    }
}

/// A one-line number field with the behaviour the value needs: it takes focus and selects its text at once, Return or Tab or
/// clicking elsewhere applies, and Esc cancels. (AppKit's own field, so it is the same height and weight as the text it replaces
/// whatever the interface font.)
private struct ValueTextField: NSViewRepresentable {
    @Binding var text: String
    let label: String
    let onCommit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .right
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.lineBreakMode = .byClipping
        field.delegate = context.coordinator
        field.setAccessibilityLabel(label)
        // After SwiftUI has put the field in its place, or the move would end the editing as it began.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard let window = field.window else { return }
            window.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil, field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ValueTextField
        private var finished = false
        init(_ parent: ValueTextField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                finish { parent.onCommit() }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                finish { parent.onCancel() }
                return true
            default:
                return false
            }
        }

        /// Tab, or a click somewhere else: the typing ends, so it applies.
        func controlTextDidEndEditing(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            // AppKit re-seats the field's own editor when it is given focus again; that is not the typing ending.
            if (note.userInfo?["_NSFirstResponderReplacingFieldEditor"] as? NSTextField) === field { return }
            parent.text = field.stringValue
            finish { parent.onCommit() }
        }

        private func finish(_ action: () -> Void) {
            guard !finished else { return }
            finished = true
            action()
        }
    }
}
