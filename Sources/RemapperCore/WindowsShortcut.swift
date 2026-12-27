import Foundation

/// A shortcut recorded on Windows ("ctrl+alt+t", kept in `target` with no key code), made to work on the Mac. The reverse of
/// what Windows does with a Mac shortcut: Ctrl acts as Command, the Windows key as Control, Alt as Option.
public enum WindowsShortcut {
    /// Windows key names to Mac virtual key codes. Print Screen and Insert have no Mac key.
    private static let keys: [String: Int] = {
        var d: [String: Int] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
            "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32,
            "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
            "plus": 24, "=": 24, "minus": 27, "-": 27, "rbracket": 30, "lbracket": 33, "quote": 39, "semicolon": 41, "backslash": 42,
            "comma": 43, ",": 43, "slash": 44, "/": 44, "period": 47, ".": 47, "grave": 50, "`": 50,
            "enter": 36, "return": 36, "tab": 48, "space": 49, "backspace": 51, "esc": 53, "escape": 53,
            "delete": 117, "del": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "left": 123, "right": 124, "down": 125, "up": 126,
            "num0": 82, "num1": 83, "num2": 84, "num3": 85, "num4": 86, "num5": 87, "num6": 88, "num7": 89, "num8": 91, "num9": 92,
        ]
        let function = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
        for (i, code) in function.enumerated() { d["f\(i + 1)"] = code }
        return d
    }()

    private static let modifierNames = ["ctrl": "command", "control": "command", "alt": "option", "shift": "shift", "win": "control", "windows": "control"]

    /// The Mac key code and modifier names for Windows chord text, or nil if it is not one key with any modifiers the Mac has.
    public static func parse(_ text: String?) -> (keyCode: Int, modifiers: [String])? {
        guard var chord = text?.trimmingCharacters(in: .whitespaces).lowercased(), !chord.isEmpty else { return nil }
        if chord.hasSuffix("++") { chord = String(chord.dropLast()) + "plus" }     // "ctrl++" is Ctrl and the plus key
        var held: Set<String> = [], code: Int?
        for part in chord.split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
            if let m = modifierNames[part] { held.insert(m) }
            else if code == nil, let k = keys[part] { code = k }
            else { return nil }
        }
        guard let code else { return nil }
        // Where Command would do something else: tabs are Control+Tab on the Mac, and deleting a word is Option.
        if held.contains("command"), [48, 51, 117].contains(code) {
            held.remove("command")
            held.insert(code == 48 ? "control" : "option")
        }
        return (code, ["control", "option", "shift", "command"].filter(held.contains))
    }
}

public extension WindowsShortcut {
    /// Volume and playback keys are not ordinary keys on the Mac.
    static let mediaKeys = ["volumeup": "volumeUp", "volumedown": "volumeDown", "mute": "mute",
                            "playpause": "playPause", "nexttrack": "next", "prevtrack": "previous"]
}

public extension ActionSpec {
    /// The action as the Mac runs it: a Windows shortcut gains its Mac key. The stored action is never changed.
    var translatedForMac: ActionSpec {
        guard kind == .shortcut, keyCode == nil else { return self }
        if let media = WindowsShortcut.mediaKeys[(target ?? "").trimmingCharacters(in: .whitespaces).lowercased()] {
            return ActionSpec(.media, mediaKey: media)
        }
        guard let mac = WindowsShortcut.parse(target) else { return self }
        var a = self
        a.keyCode = mac.keyCode
        a.modifiers = mac.modifiers
        return a
    }
}
