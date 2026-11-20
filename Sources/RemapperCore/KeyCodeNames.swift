import Foundation

/// Names for macOS virtual key codes, for showing a recorded shortcut and for the key picker.
public enum KeyCodeNames {
    public static func name(for keyCode: Int) -> String { names[keyCode] ?? "Key \(keyCode)" }

    /// Whether the key code has a name of its own (not the "Key 123" fallback).
    public static func isNamed(_ keyCode: Int) -> Bool { names[keyCode] != nil }

    static let names: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "Return", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space", 50: "`",
        51: "Delete", 53: "Esc",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11",
        105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12", 113: "F15",
        115: "Home", 116: "Page Up", 117: "Forward Delete", 118: "F4", 119: "End",
        120: "F2", 121: "Page Down", 122: "F1",
        123: "Left", 124: "Right", 125: "Down", 126: "Up",
        64: "F17", 79: "F18", 80: "F19", 90: "F20",
        65: "Keypad .", 67: "Keypad *", 69: "Keypad +", 71: "Keypad Clear", 75: "Keypad /", 76: "Keypad Enter", 78: "Keypad -", 81: "Keypad =",
        82: "Keypad 0", 83: "Keypad 1", 84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4", 87: "Keypad 5", 88: "Keypad 6", 89: "Keypad 7",
        91: "Keypad 8", 92: "Keypad 9",
    ]
}

/// The keys the shortcut editor's "Key" menu offers, in groups, so a whole shortcut can be set without pressing it.
public enum KeyPickerGroups {
    public struct Group: Equatable, Sendable {
        public let title: String
        public let keyCodes: [Int]
    }

    /// Letters A to Z, Numbers 1 to 9 then 0, Function keys F1 to F20, Navigation, Editing, Punctuation, Keypad: each in the order a person looks for them.
    public static let groups: [Group] = [
        Group(title: "Letters", keyCodes: [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]),
        Group(title: "Numbers", keyCodes: [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]),
        Group(title: "Function keys", keyCodes: [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]),
        Group(title: "Navigation", keyCodes: [126, 125, 123, 124, 115, 119, 116, 121]),
        Group(title: "Editing", keyCodes: [36, 48, 49, 51, 117, 53]),
        Group(title: "Punctuation", keyCodes: [27, 24, 33, 30, 41, 39, 43, 47, 44, 42, 50]),
        Group(title: "Keypad", keyCodes: [82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 65, 67, 69, 78, 75, 81, 76, 71]),
    ]

    public static var allKeyCodes: [Int] { groups.flatMap(\.keyCodes) }

    /// The group a key code is in, or nil for a key the menu does not list.
    public static func group(of keyCode: Int) -> String? { groups.first { $0.keyCodes.contains(keyCode) }?.title }
}
