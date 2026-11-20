import Foundation

// The four modifier keys a shortcut can hold, and the pure rules the shortcut editor's chips use. A stored shortcut is a list of names
// (`ButtonRow.modifiers`, `ActionSpec.modifiers`, `KeystrokeSettings.toggleModifiers`): "control", "option", "shift", "command". Files may also hold the
// aliases "ctrl", "alt" and "cmd" (and "fn"), which are folded here. Hyper is all four held together.

public enum ShortcutModifier: String, CaseIterable, Sendable {
    // The order macOS shows them in, and the order a stored list is kept in.
    case control, option, shift, command

    public var symbol: String {
        switch self { case .control: return "⌃"; case .option: return "⌥"; case .shift: return "⇧"; case .command: return "⌘" }
    }

    public var title: String {
        switch self { case .control: return "Control"; case .option: return "Option"; case .shift: return "Shift"; case .command: return "Command" }
    }

    /// The name this modifier has once folded, and the spellings that fold to it.
    fileprivate static func folding(_ name: String) -> ShortcutModifier? {
        switch name.lowercased() {
        case "control", "ctrl": return .control
        case "option", "alt": return .option
        case "shift": return .shift
        case "command", "cmd": return .command
        default: return nil
        }
    }
}

public enum ShortcutModifiers {
    /// Command, Option, Control and Shift together, in the stored order.
    public static let hyper: [String] = ShortcutModifier.allCases.map(\.rawValue)

    /// The list folded: aliases to their names, duplicates dropped, the four in the stored order (control, option, shift, command). A name this build does
    /// not know (a hand-edited "fn") is kept, lower case, after the four, so editing the chips never loses it.
    public static func normalised(_ names: [String]) -> [String] {
        var known = Set<ShortcutModifier>()
        var extra: [String] = []
        for name in names {
            if let m = ShortcutModifier.folding(name) { known.insert(m) }
            else if !extra.contains(name.lowercased()) { extra.append(name.lowercased()) }
        }
        return ShortcutModifier.allCases.filter(known.contains).map(\.rawValue) + extra
    }

    public static func contains(_ names: [String], _ m: ShortcutModifier) -> Bool {
        names.contains { ShortcutModifier.folding($0) == m }
    }

    /// The list with one modifier switched: added when absent, removed when present.
    public static func toggled(_ names: [String], _ m: ShortcutModifier) -> [String] {
        var known = Set(names.compactMap(ShortcutModifier.folding))
        if known.contains(m) { known.remove(m) } else { known.insert(m) }
        let extra = normalised(names).filter { ShortcutModifier.folding($0) == nil }
        return ShortcutModifier.allCases.filter(known.contains).map(\.rawValue) + extra
    }

    /// True only when the list is exactly the four modifiers (in any spelling or order), with nothing else.
    public static func isHyper(_ names: [String]) -> Bool { normalised(names) == hyper }

    /// What the Hyper chip does: with all four on it clears them; otherwise it sets all four. Names other than the four are left alone.
    public static func togglingHyper(_ names: [String]) -> [String] {
        let known = Set(names.compactMap(ShortcutModifier.folding))
        let extra = normalised(names).filter { ShortcutModifier.folding($0) == nil }
        return known.count == ShortcutModifier.allCases.count ? extra : hyper + extra
    }
}
