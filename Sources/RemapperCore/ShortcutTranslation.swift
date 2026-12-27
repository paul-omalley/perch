import Foundation

/// Windows-style shortcuts on the Mac: Control acts as Command. Key codes are the Mac's (ANSI positions).
public enum ShortcutTranslation {
    public struct Chord: Equatable {
        public let keyCode: Int
        public let modifiers: Set<String>          // "command", "shift", "option", "control"
        public init(keyCode: Int, modifiers: Set<String>) {
            self.keyCode = keyCode; self.modifiers = modifiers
        }
    }

    public static let defaultExclusions = "com.microsoft.rdc.macos, com.vmware.fusion, com.parallels.desktop.console, com.utmapp.UTM, com.teamviewer.TeamViewer"

    // C V X Z A S F N O P T W
    private static let letters: Set<Int> = [8, 9, 7, 6, 0, 1, 3, 45, 31, 35, 17, 13]
    // C V F N T W: what a terminal does with Command, reached with Control+Shift so that Control+C still interrupts.
    private static let terminalLetters: Set<Int> = [8, 9, 3, 45, 17, 13]
    private static let terminals: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "net.kovidgoyal.kitty", "com.github.wez.wezterm",
        "dev.warp.warp-stable", "io.alacritty", "org.alacritty", "com.mitchellh.ghostty", "co.zeit.hyper", "org.tabby",
    ]

    /// Editors with a terminal inside: the app cannot say which has the keyboard, so Control+C is left alone to interrupt.
    private static func hasTerminalInside(_ app: String) -> Bool {
        app.hasPrefix("com.jetbrains.") || ["com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.todesktop.230313mzl4w4u92", "dev.zed.zed"].contains(app)
    }

    /// The ANSI key code of a letter, which is what `translate` speaks.
    public static func keyCode(forLetter letter: String) -> Int? { WindowsShortcut.keys[letter] }

    public static func excludes(_ app: String, list: String) -> Bool {
        list.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == app.lowercased() }
    }

    private static let modifierWords = ["cmd": "command", "command": "command", "ctrl": "control", "control": "control",
                                        "opt": "option", "option": "option", "alt": "option", "shift": "shift"]

    /// Keys the person has changed: "r=cmd+r, shift+s=none". The left side is the key pressed with Control (and Shift).
    static func change(for keyCode: Int, shift: Bool, in changes: String) -> String? {
        for entry in changes.lowercased().split(separator: ",") {
            let sides = entry.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard sides.count == 2 else { continue }
            let from = sides[0].replacingOccurrences(of: "shift+", with: "")
            if sides[0].hasPrefix("shift+") == shift, WindowsShortcut.keys[from] == keyCode { return sides[1] }
        }
        return nil
    }

    static func chord(_ text: String) -> Chord? {
        var modifiers: Set<String> = [], code: Int?
        for part in text.split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if let m = modifierWords[part] { modifiers.insert(m) }
            else if code == nil, let k = WindowsShortcut.keys[part] { code = k }
            else { return nil }
        }
        return code.map { Chord(keyCode: $0, modifiers: modifiers) }
    }

    /// The chord to send instead, or nil to leave the press alone.
    public static func translate(keyCode: Int, control: Bool, shift: Bool, command: Bool, option: Bool,
                                 app: String?, exclusions: String, changes: String = "") -> Chord? {
        guard control, !command, !option, let app, !excludes(app, list: exclusions) else { return nil }
        if let to = change(for: keyCode, shift: shift, in: changes) {
            if to == "none" { return nil }
            if let changed = chord(to) { return changed }
        }
        if terminals.contains(app.lowercased()) {
            return shift && terminalLetters.contains(keyCode) ? Chord(keyCode: keyCode, modifiers: ["command"]) : nil
        }
        if keyCode == 8, !shift, hasTerminalInside(app.lowercased()) { return nil }
        if keyCode == 16, !shift { return Chord(keyCode: 6, modifiers: ["command", "shift"]) }   // Control+Y redoes: Command+Shift+Z
        guard letters.contains(keyCode) else { return nil }
        return Chord(keyCode: keyCode, modifiers: shift ? ["command", "shift"] : ["command"])
    }
}
