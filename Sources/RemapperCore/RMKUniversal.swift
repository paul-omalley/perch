import Foundation

extension RMK {
    /// Universal Symbols and Russian letters: RMK "user" actions the Ergohaven firmware gives a meaning to, so a punctuation key types the same character
    /// whichever of the two input layouts (English or Russian) is active. The ids and the characters are facts about that firmware, taken from the
    /// published protocol notes; the wording here is Perch's own. They need the capability bits `0x02` (symbols) and `0x04` (Russian letters).
    public enum Universal {
        public struct Symbol: Equatable, Sendable {
            public let id: UInt8
            public let character: String
            public let name: String
        }
        public struct Letter: Equatable, Sendable {
            public let id: UInt8
            public let character: String
        }
        /// A switch that changes how the firmware reads the other Universal keys, not a character.
        public struct Control: Equatable, Sendable {
            public let id: UInt8
            public let cap: String
            public let name: String
            public let detail: String
        }

        public static let controlBase: UInt8 = 0x80
        public static let symbolBase: UInt8 = 0x90
        public static let letterBase: UInt8 = 0xB0

        public static let controls: [Control] = [
            Control(id: 0x80, cap: "Toggle", name: "Toggle English and Russian", detail: "Switches the keyboard's idea of the input layout between English and Russian, and tells the computer to switch too."),
            Control(id: 0x81, cap: "Sync", name: "Sync the layout state", detail: "Makes the keyboard's idea of the layout match the computer's, without changing the computer's."),
            Control(id: 0x82, cap: "EN", name: "Switch to English", detail: "Switches to the English input layout."),
            Control(id: 0x83, cap: "RU", name: "Switch to Russian", detail: "Switches to the Russian input layout."),
            Control(id: 0x84, cap: "macOS", name: "Toggle PC and macOS Russian mappings", detail: "Switches between the Russian layout positions a PC uses and those macOS uses."),
        ]

        /// The 32 punctuation characters, in the order of ids `0x90` to `0xAF`.
        public static let symbols: [Symbol] = {
            let table: [(String, String)] = [
                (".", "Full stop"), (",", "Comma"), (";", "Semicolon"), (":", "Colon"), ("!", "Exclamation mark"), ("?", "Question mark"),
                ("/", "Slash"), ("`", "Grave accent"), ("~", "Tilde"), ("'", "Apostrophe"), ("\"", "Quotation mark"), ("(", "Left parenthesis"),
                (")", "Right parenthesis"), ("[", "Left bracket"), ("]", "Right bracket"), ("{", "Left brace"), ("}", "Right brace"),
                ("<", "Less-than sign"), (">", "Greater-than sign"), ("-", "Hyphen-minus"), ("+", "Plus sign"), ("*", "Asterisk"),
                ("=", "Equals sign"), ("#", "Number sign"), ("@", "At sign"), ("$", "Dollar sign"), ("%", "Percent sign"), ("^", "Caret"),
                ("&", "Ampersand"), ("|", "Vertical bar"), ("\\", "Backslash"), ("_", "Underscore"),
            ]
            return table.enumerated().map { Symbol(id: symbolBase + UInt8($0.offset), character: $0.element.0, name: $0.element.1) }
        }()

        /// The four Russian letters that sit on punctuation keys of an English layout, ids `0xB0` to `0xB3`.
        public static let russianLetters: [Letter] = ["х", "б", "ю", "ъ"].enumerated().map { Letter(id: letterBase + UInt8($0.offset), character: $0.element) }

        public static func symbol(id: UInt8) -> Symbol? { symbols.first { $0.id == id } }
        public static func letter(id: UInt8) -> Letter? { russianLetters.first { $0.id == id } }
        public static func control(id: UInt8) -> Control? { controls.first { $0.id == id } }
        public static func isUniversal(id: UInt8) -> Bool { symbol(id: id) != nil || letter(id: id) != nil || control(id: id) != nil }

        /// What a key that types a Universal Symbol or letter holds.
        public static func action(forSymbol symbol: Symbol) -> RMK.KeyAction { .single(.user(symbol.id)) }
        public static func action(forLetter letter: Letter) -> RMK.KeyAction { .single(.user(letter.id)) }
    }
}
