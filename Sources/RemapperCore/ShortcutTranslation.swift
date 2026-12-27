import Foundation

/// Windows-style shortcuts on the Mac: Control acts as Command. Key codes are the Mac's (ANSI positions).
public enum ShortcutTranslation {
    public struct Chord: Equatable {
        public let keyCode: Int
        public let command: Bool
        public let shift: Bool
        public init(keyCode: Int, command: Bool, shift: Bool) {
            self.keyCode = keyCode; self.command = command; self.shift = shift
        }
    }

    public static let defaultExclusions = "com.microsoft.rdc.macos, com.vmware.fusion, com.parallels.desktop.console, com.utmapp.UTM, com.teamviewer.TeamViewer"

    // C V X Z A S F N O P T W
    private static let letters: Set<Int> = [8, 9, 7, 6, 0, 1, 3, 45, 31, 35, 17, 13]
    // C V F N T W: what a terminal does with Command, reached with Control+Shift so that Control+C still interrupts.
    private static let terminalLetters: Set<Int> = [8, 9, 3, 45, 17, 13]
    private static let terminals: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "net.kovidgoyal.kitty", "com.github.wez.wezterm",
        "dev.warp.warp-stable", "io.alacritty", "org.alacritty", "com.mitchellh.ghostty",
    ]

    public static func excludes(_ app: String, list: String) -> Bool {
        list.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == app.lowercased() }
    }

    /// The chord to send instead, or nil to leave the press alone.
    public static func translate(keyCode: Int, control: Bool, shift: Bool, command: Bool, option: Bool,
                                 app: String?, exclusions: String) -> Chord? {
        guard control, !command, !option, let app, !excludes(app, list: exclusions) else { return nil }
        if terminals.contains(app.lowercased()) {
            return shift && terminalLetters.contains(keyCode) ? Chord(keyCode: keyCode, command: true, shift: false) : nil
        }
        if keyCode == 16, !shift { return Chord(keyCode: 6, command: true, shift: true) }   // Control+Y redoes: Command+Shift+Z
        return letters.contains(keyCode) ? Chord(keyCode: keyCode, command: true, shift: shift) : nil
    }
}
