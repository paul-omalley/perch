import AppKit
import RemapperCore

/// Human-readable names for macOS virtual key codes and modifier lists, for
/// showing a recorded shortcut.
enum KeyNames {
    static func name(for keyCode: Int) -> String { KeyCodeNames.name(for: keyCode) }

    /// Modifier symbols in the order macOS shows them: control, option, shift, command.
    static func symbols(for modifiers: [String]) -> String {
        let set = Set(modifiers.map { $0.lowercased() })
        var s = ""
        if set.contains("control") || set.contains("ctrl") { s += "⌃" }
        if set.contains("option") || set.contains("alt") { s += "⌥" }
        if set.contains("shift") { s += "⇧" }
        if set.contains("command") || set.contains("cmd") { s += "⌘" }
        return s
    }

    static func description(keyCode: Int?, modifiers: [String]) -> String {
        guard let keyCode else { return "Not set" }
        return symbols(for: modifiers) + name(for: keyCode)
    }

    static func modifierNames(from flags: NSEvent.ModifierFlags) -> [String] {
        var out: [String] = []
        if flags.contains(.control) { out.append("control") }
        if flags.contains(.option) { out.append("option") }
        if flags.contains(.shift) { out.append("shift") }
        if flags.contains(.command) { out.append("command") }
        return out
    }

    /// The same from an event's flags (a tap sees `CGEventFlags`), all four modifiers.
    static func modifierNames(from flags: CGEventFlags) -> [String] {
        var out: [String] = []
        if flags.contains(.maskControl) { out.append("control") }
        if flags.contains(.maskAlternate) { out.append("option") }
        if flags.contains(.maskShift) { out.append("shift") }
        if flags.contains(.maskCommand) { out.append("command") }
        return out
    }
}
