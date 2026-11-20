import AppKit
import RemapperCore
import SwiftUI

/// Click, then press the key combination you want. Esc cancels. Under the button, four chips (Control, Option, Shift, Command) and a Hyper chip
/// (all four together) set the modifiers without pressing anything, so a combination another app owns as a global hotkey, or one the keyboard cannot
/// easily hold, can still be chosen. Recording (`ShortcutCapture`) catches all four modifiers with the key.
struct ShortcutRecorder: View {
    @Binding var keyCode: Int?
    @Binding var modifiers: [String]
    /// What the shortcut is for, to keep several editors on one page apart for VoiceOver ("Control" becomes "Shortcut, Control"). Nothing: the bare names.
    var name: String?
    /// Material buttons for the recording row (the Buttons page's detail) instead of the native ones (a native form).
    var material = false
    @State private var recording = false
    @State private var capture = ShortcutCapture()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if material {
                MaterialShortcutRecorder(name: name ?? "Shortcut", keyCode: $keyCode, modifiers: $modifiers)
            } else {
                HStack(spacing: 8) {
                    Button(recording ? "Press a key combination…" : KeyNames.description(keyCode: keyCode, modifiers: modifiers)) {
                        recording ? stop() : start()
                    }
                    .frame(minWidth: 170)
                    if keyCode != nil && !recording {
                        Button("Clear") { keyCode = nil; modifiers = [] }
                    }
                }
            }
            ShortcutModifierChips(name: name, modifiers: $modifiers, keyCode: $keyCode)
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        capture.start { code, mods in
            recording = false
            if let code { keyCode = code; modifiers = mods }
        }
    }

    private func stop() {
        recording = false
        capture.stop()
    }
}

/// The four modifier chips and the Hyper chip. Each is one filter chip (one Tab stop, named for its modifier, "selected" when on); Hyper is selected
/// only while all four are on, and pressing it sets all four or clears them. Given a `keyCode`, a "Key" menu follows them, which sets the key alone
/// (the chips set the modifiers and the recorder sets both), so a whole shortcut can be made without pressing it.
struct ShortcutModifierChips: View {
    var name: String?
    @Binding var modifiers: [String]
    var keyCode: Binding<Int?>?

    var body: some View {
        ChipFlow(spacing: 6, lineSpacing: 6) {
            ForEach(ShortcutModifier.allCases, id: \.self) { m in
                chip(m.title, symbol: Self.symbol(m), on: ShortcutModifiers.contains(modifiers, m)) { modifiers = ShortcutModifiers.toggled(modifiers, m) }
            }
            chip("Hyper", symbol: nil, on: ShortcutModifiers.isHyper(modifiers)) { modifiers = ShortcutModifiers.togglingHyper(modifiers) }
            if let keyCode { ShortcutKeyMenu(name: name, keyCode: keyCode) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// SF Symbols draws the four keys' own caps.
    static func symbol(_ m: ShortcutModifier) -> String { m.rawValue }

    private func chip(_ title: String, symbol: String?, on: Bool, action: @escaping () -> Void) -> some View {
        MaterialChip(kind: .filter, label: title, systemImage: symbol, isSelected: on, action: action)
            .accessibilityLabel(name.map { "\($0), \(title)" } ?? title)
    }
}

/// The "Key" pop-up: a tonal button showing the key now set (the same words as the summary, "R" or "Not set") that opens the system's menu of keys, a
/// submenu for each group (`KeyPickerGroups`). One Tab stop, Space or Return opens it; named "Key, R" so the name holds the words it shows.
struct ShortcutKeyMenu: View {
    var name: String?
    @Binding var keyCode: Int?

    var body: some View {
        let title = keyCode.map { KeyNames.name(for: $0) } ?? "Not set"
        MaterialActionMenuButton(look: .tonal(title: title, systemImage: nil), label: [name, "Key", title].compactMap { $0 }.joined(separator: ", "),
                                 entries: { Self.entries(current: keyCode) },
                                 choose: { id in if let code = Int(id) { keyCode = code } })
    }

    static func entries(current: Int?) -> [ActionMenuEntry] {
        KeyPickerGroups.groups.map { group in
            .submenu(title: group.title, entries: group.keyCodes.map { .item(id: "\($0)", title: KeyCodeNames.name(for: $0), checked: $0 == current) })
        }
    }
}
