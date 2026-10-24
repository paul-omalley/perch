import Foundation

/// QMK's 16-bit keycodes as VIA protocol 12 uses them: what a code means, how to draw it on a key cap, and the
/// codes the picker offers. Ranges follow QMK 0.2x (`quantum/keycodes.h`).
/// How modifier keys are named: Option and Command (and their symbols) on a Mac, Alt and Win on a PC.
public enum KeyNaming: Sendable { case mac, windows }

public enum QMKKeycode {
    public enum Kind: Equatable, Sendable {
        case none, transparent, basic, modifier, wrapped, modTap, layerTap, layer, oneShotMod, layerMod, tapDance
        case macro, media, system, mouse, lighting, quantum, custom, unknown
    }

    /// What goes on a key cap: a main line and, for keys that do two things, a small second line.
    public struct Label: Equatable, Sendable {
        public var main: String
        public var sub: String?
        public var kind: Kind
        public init(_ main: String, sub: String? = nil, kind: Kind) { self.main = main; self.sub = sub; self.kind = kind }
    }

    public struct Item: Identifiable, Equatable, Sendable {
        public let code: UInt16
        public let label: String
        public let detail: String
        public var id: UInt16 { code }
        public init(code: UInt16, label: String, detail: String) { self.code = code; self.label = label; self.detail = detail }
    }

    public struct Group: Identifiable, Equatable, Sendable {
        public let title: String
        public let items: [Item]
        public var id: String { title }
        public init(title: String, items: [Item]) { self.title = title; self.items = items }
    }

    // MARK: Ranges

    public static let modsBase: UInt16 = 0x0100, modTapBase: UInt16 = 0x2000, layerTapBase: UInt16 = 0x4000
    public static let toBase: UInt16 = 0x5200, momentaryBase: UInt16 = 0x5220, defaultLayerBase: UInt16 = 0x5240
    public static let toggleLayerBase: UInt16 = 0x5260, oneShotLayerBase: UInt16 = 0x5280, oneShotModBase: UInt16 = 0x52A0
    public static let layerTapToggleBase: UInt16 = 0x52C0, layerModBase: UInt16 = 0x5000, tapDanceBase: UInt16 = 0x5700
    public static let macroBase: UInt16 = 0x7700, customBase: UInt16 = 0x7E00

    // MARK: Modifiers

    public struct Mods: OptionSet, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let control = Mods(rawValue: 0x01), shift = Mods(rawValue: 0x02), alt = Mods(rawValue: 0x04)
        public static let gui = Mods(rawValue: 0x08), right = Mods(rawValue: 0x10)

        /// The symbols for the modifiers set, in the usual order.
        public var symbols: String { text(.mac) }

        /// The modifiers set, in the usual order: symbols on a Mac, names ("Ctrl+Alt") on a PC.
        public func text(_ naming: KeyNaming) -> String {
            if naming == .mac {
                var s = ""
                if contains(.control) { s += "⌃" }
                if contains(.alt) { s += "⌥" }
                if contains(.shift) { s += "⇧" }
                if contains(.gui) { s += "⌘" }
                return s.isEmpty ? "" : (contains(.right) ? "R" + s : s)
            }
            let prefix = contains(.right) ? "R" : ""
            var names: [String] = []
            if contains(.control) { names.append(prefix + "Ctrl") }
            if contains(.alt) { names.append(prefix + "Alt") }
            if contains(.shift) { names.append(prefix + "Shift") }
            if contains(.gui) { names.append(prefix + "Win") }
            return names.joined(separator: "+")
        }
    }

    public static func wrap(_ key: UInt16, with mods: Mods) -> UInt16 { UInt16(mods.rawValue & 0x1F) << 8 | (key & 0xFF) }
    public static func modTap(_ tap: UInt16, hold mods: Mods) -> UInt16 { modTapBase | UInt16(mods.rawValue & 0x1F) << 8 | (tap & 0xFF) }
    public static func layerTap(_ tap: UInt16, layer: Int) -> UInt16 { layerTapBase | UInt16(layer & 0xF) << 8 | (tap & 0xFF) }

    // MARK: Basic keys (USB HID usage numbers plus QMK's media and mouse extras)

    private static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)

    /// Short caps and long names for the basic range.
    private static let basicNames: [UInt16: (String, String)] = {
        var m: [UInt16: (String, String)] = [:]
        m[0x00] = ("", "No key")
        for (i, l) in letters.enumerated() { m[UInt16(0x04 + i)] = (l, "Letter \(l)") }
        for (i, d) in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"].enumerated() { m[UInt16(0x1E + i)] = (d, "Number \(d)") }
        let table: [(UInt16, String, String)] = [
            (0x28, "Enter", "Enter"), (0x29, "Esc", "Escape"), (0x2A, "⌫", "Backspace"), (0x2B, "Tab", "Tab"), (0x2C, "Space", "Space"),
            (0x2D, "-", "Minus"), (0x2E, "=", "Equals"), (0x2F, "[", "Left bracket"), (0x30, "]", "Right bracket"), (0x31, "\\", "Backslash"),
            (0x32, "#", "Non-US hash"), (0x33, ";", "Semicolon"), (0x34, "'", "Quote"), (0x35, "`", "Grave accent"), (0x36, ",", "Comma"),
            (0x37, ".", "Full stop"), (0x38, "/", "Slash"), (0x39, "Caps", "Caps Lock"),
            (0x46, "PrtSc", "Print Screen"), (0x47, "ScrLk", "Scroll Lock"), (0x48, "Pause", "Pause"), (0x49, "Ins", "Insert"),
            (0x4A, "Home", "Home"), (0x4B, "PgUp", "Page Up"), (0x4C, "Del", "Delete"), (0x4D, "End", "End"), (0x4E, "PgDn", "Page Down"),
            (0x4F, "→", "Right arrow"), (0x50, "←", "Left arrow"), (0x51, "↓", "Down arrow"), (0x52, "↑", "Up arrow"),
            (0x53, "Num", "Num Lock"), (0x54, "KP /", "Keypad /"), (0x55, "KP *", "Keypad *"), (0x56, "KP -", "Keypad -"), (0x57, "KP +", "Keypad +"),
            (0x58, "KP ⏎", "Keypad Enter"), (0x63, "KP .", "Keypad ."), (0x64, "\\", "Non-US backslash"), (0x65, "Menu", "Application / Menu"),
            (0x66, "Power", "Power"), (0x67, "KP =", "Keypad ="),
            (0xE0, "Ctrl", "Left Control"), (0xE1, "Shift", "Left Shift"), (0xE2, "Option", "Left Option"), (0xE3, "Command", "Left Command"),
            (0xE4, "R Ctrl", "Right Control"), (0xE5, "R Shift", "Right Shift"), (0xE6, "R Option", "Right Option"), (0xE7, "R Command", "Right Command"),
        ]
        for (c, s, l) in table { m[c] = (s, l) }
        for i in 0..<12 { m[UInt16(0x3A + i)] = ("F\(i + 1)", "F\(i + 1)") }
        for i in 0..<12 { m[UInt16(0x68 + i)] = ("F\(i + 13)", "F\(i + 13)") }
        for (i, d) in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"].enumerated() { m[UInt16(0x59 + i)] = ("KP \(d)", "Keypad \(d)") }
        return m
    }()

    /// Option and Command keys on a key cap: the symbol, with its short name underneath so nobody has to guess.
    private static let macModifierCaps: [UInt16: (String, String)] = [0xE2: ("⌥", "Opt"), 0xE3: ("⌘", "Cmd"), 0xE6: ("R ⌥", "Opt"), 0xE7: ("R ⌘", "Cmd")]

    private static let windowsModifierNames: [UInt16: (String, String)] = [
        0xE2: ("Alt", "Left Alt"), 0xE3: ("Win", "Left Windows key"), 0xE6: ("R Alt", "Right Alt"), 0xE7: ("R Win", "Right Windows key"),
    ]

    /// A basic key's cap text and long name, in the chosen naming (only Alt and the Windows/Command keys differ).
    private static func basic(_ code: UInt16, _ naming: KeyNaming) -> (String, String)? {
        naming == .windows ? (windowsModifierNames[code] ?? basicNames[code]) : basicNames[code]
    }

    /// Mods in front of a key's name: "⌃C" on a Mac, "Ctrl+C" on a PC.
    private static func joined(_ mods: Mods, _ main: String, _ naming: KeyNaming) -> String {
        let t = mods.text(naming)
        return naming == .mac || t.isEmpty ? t + main : t + "+" + main
    }

    private static let mediaNames: [UInt16: (String, String)] = [
        0xA5: ("Power", "System power"), 0xA6: ("Sleep", "System sleep"), 0xA7: ("Wake", "System wake"),
        0xA8: ("Mute", "Mute"), 0xA9: ("Vol +", "Volume up"), 0xAA: ("Vol −", "Volume down"), 0xAB: ("Next", "Next track"),
        0xAC: ("Prev", "Previous track"), 0xAD: ("Stop", "Stop"), 0xAE: ("Play", "Play / Pause"), 0xAF: ("Media", "Media select"),
        0xB0: ("Eject", "Eject"), 0xB1: ("Mail", "Mail"), 0xB2: ("Calc", "Calculator"), 0xB3: ("My PC", "My computer"),
        0xB4: ("Search", "Web search"), 0xB5: ("Web", "Web home"), 0xB6: ("Back", "Web back"), 0xB7: ("Fwd", "Web forward"),
        0xB8: ("Stop", "Web stop"), 0xB9: ("Reload", "Web refresh"), 0xBA: ("Fav", "Web favourites"), 0xBB: ("FF", "Fast forward"),
        0xBC: ("Rew", "Rewind"), 0xBD: ("Bri +", "Brightness up"), 0xBE: ("Bri −", "Brightness down"), 0xBF: ("Ctrl Pnl", "Control panel"),
        0xC0: ("Launch", "Launchpad"),
    ]

    private static let mouseNames: [UInt16: (String, String)] = [
        0xCD: ("M ↑", "Mouse up"), 0xCE: ("M ↓", "Mouse down"), 0xCF: ("M ←", "Mouse left"), 0xD0: ("M →", "Mouse right"),
        0xD1: ("Btn 1", "Mouse button 1"), 0xD2: ("Btn 2", "Mouse button 2"), 0xD3: ("Btn 3", "Mouse button 3"),
        0xD4: ("Btn 4", "Mouse button 4"), 0xD5: ("Btn 5", "Mouse button 5"), 0xD6: ("Btn 6", "Mouse button 6"),
        0xD7: ("Btn 7", "Mouse button 7"), 0xD8: ("Btn 8", "Mouse button 8"),
        0xD9: ("Wh ↑", "Wheel up"), 0xDA: ("Wh ↓", "Wheel down"), 0xDB: ("Wh ←", "Wheel left"), 0xDC: ("Wh →", "Wheel right"),
        0xDD: ("Acc 0", "Mouse acceleration 0"), 0xDE: ("Acc 1", "Mouse acceleration 1"), 0xDF: ("Acc 2", "Mouse acceleration 2"),
    ]

    private static let lightingNames: [UInt16: (String, String)] = {
        var m: [UInt16: (String, String)] = [
            0x7800: ("BL On", "Backlight on"), 0x7801: ("BL Off", "Backlight off"), 0x7802: ("BL Tog", "Backlight toggle"),
            0x7803: ("BL −", "Backlight down"), 0x7804: ("BL +", "Backlight up"), 0x7805: ("BL Step", "Backlight step"), 0x7806: ("BL Breath", "Backlight breathing"),
        ]
        let under = ["Toggle", "Next effect", "Previous effect", "Hue +", "Hue −", "Saturation +", "Saturation −", "Brightness +", "Brightness −", "Speed +", "Speed −"]
        let matrix = ["On", "Off"] + under
        for (i, n) in under.enumerated() { m[UInt16(0x7820 + i)] = ("UG " + short(n), "Underglow: " + n) }
        for (i, n) in matrix.enumerated() { m[UInt16(0x7840 + i)] = ("RM " + short(n), "RGB matrix: " + n) }
        return m
    }()

    private static func short(_ s: String) -> String {
        s.replacingOccurrences(of: "Saturation", with: "Sat").replacingOccurrences(of: "Brightness", with: "Val")
            .replacingOccurrences(of: "Previous effect", with: "Prev").replacingOccurrences(of: "Next effect", with: "Next")
            .replacingOccurrences(of: "Toggle", with: "Tog")
    }

    private static let quantumNames: [UInt16: (String, String)] = [
        0x7C00: ("Boot", "Reset to bootloader"), 0x7C01: ("Reboot", "Reboot"), 0x7C02: ("Debug", "Toggle debug"), 0x7C03: ("Clr EEPROM", "Clear EEPROM"),
        0x7C16: ("Esc `", "Grave / Escape"), 0x7C58: ("Lead", "Leader key"), 0x7C59: ("Lock", "Key lock"), 0x7C73: ("Caps Word", "Caps Word"),
        0x7C74: ("AC On", "Autocorrect on"), 0x7C75: ("AC Off", "Autocorrect off"), 0x7C76: ("AC Tog", "Autocorrect toggle"),
        0x7C77: ("Lower", "Tri-layer lower"), 0x7C78: ("Upper", "Tri-layer upper"), 0x7C79: ("Repeat", "Repeat key"), 0x7C7A: ("Alt Rep", "Alternate repeat key"),
    ]

    // MARK: Alt and GUI swap

    /// What `code` does when the keyboard's "swap Alt and GUI" setting is on (its macOS switch position, on boards
    /// that tie the two together): Option and Command trade places, as keys on their own and inside Ctrl+key,
    /// mod-tap, one-shot and layer-mod codes. Everything else is unchanged.
    public static func swappingAltGui(_ code: UInt16) -> UInt16 {
        func swapBits(_ m: UInt16) -> UInt16 { (m & ~0x0C) | ((m & 0x04) << 1) | ((m & 0x08) >> 1) }
        switch code {
        case 0x00E2: return 0x00E3
        case 0x00E3: return 0x00E2
        case 0x00E6: return 0x00E7
        case 0x00E7: return 0x00E6
        case 0x0100...0x3FFF: return (code & 0xE0FF) | (swapBits((code >> 8) & 0x1F) << 8)
        case 0x52A0...0x52BF: return (code & ~0x1F) | swapBits(code & 0x1F)
        case 0x5000...0x51FF: return (code & ~0x1F) | swapBits(code & 0x1F)
        default: return code
        }
    }

    // MARK: Decoding

    /// The key cap text for `code`. `custom` are the keyboard's own keycodes (from its definition), by index.
    public static func label(_ code: UInt16, custom: [String] = [], naming: KeyNaming = .mac) -> Label {
        switch code {
        case 0x0000: return Label("", kind: .none)
        case 0x0001: return Label("▽", kind: .transparent)
        case 0x0002...0x00FF:
            if naming == .mac, let cap = macModifierCaps[code] { return Label(cap.0, sub: cap.1, kind: .modifier) }
            if let (s, _) = basic(code, naming) { return Label(s, kind: code >= 0xE0 && code <= 0xE7 ? .modifier : .basic) }
            if let (s, _) = mediaNames[code] { return Label(s, kind: code <= 0xA7 ? .system : .media) }
            if let (s, _) = mouseNames[code] { return Label(s, kind: .mouse) }
            return Label(String(format: "0x%02X", code), kind: .unknown)
        case 0x0100...0x1FFF:
            let mods = Mods(rawValue: UInt8(code >> 8) & 0x1F), kc = code & 0xFF
            return Label(joined(mods, label(kc, custom: custom, naming: naming).main, naming), kind: .wrapped)
        case 0x2000...0x3FFF:
            let mods = Mods(rawValue: UInt8(code >> 8) & 0x1F), tap = code & 0xFF
            return Label(label(tap, custom: custom, naming: naming).main, sub: mods.text(naming), kind: .modTap)
        case 0x4000...0x4FFF:
            return Label(label(code & 0xFF, custom: custom, naming: naming).main, sub: "L\((code >> 8) & 0xF)", kind: .layerTap)
        case 0x5200...0x521F: return Label("TO \(code & 0x1F)", kind: .layer)
        case 0x5220...0x523F: return Label("MO \(code & 0x1F)", kind: .layer)
        case 0x5240...0x525F: return Label("DF \(code & 0x1F)", kind: .layer)
        case 0x5260...0x527F: return Label("TG \(code & 0x1F)", kind: .layer)
        case 0x5280...0x529F: return Label("OSL \(code & 0x1F)", kind: .layer)
        case 0x52A0...0x52BF: return Label("OS " + Mods(rawValue: UInt8(code & 0x1F)).text(naming), kind: .oneShotMod)
        case 0x52C0...0x52DF: return Label("TT \(code & 0x1F)", kind: .layer)
        case 0x5700...0x57FF: return Label("TD \(code & 0xFF)", kind: .tapDance)
        case 0x5000...0x51FF: return Label("LM \((code >> 5) & 0xF)", sub: Mods(rawValue: UInt8(code & 0x1F)).text(naming), kind: .layerMod)
        case 0x7700...0x777F: return Label("M\(code - macroBase)", kind: .macro)
        case 0x7800...0x784F:
            if let (s, _) = lightingNames[code] { return Label(s, kind: .lighting) }
            return Label(String(format: "0x%04X", code), kind: .lighting)
        case 0x7C00...0x7CFF:
            if let (s, _) = quantumNames[code] { return Label(s, kind: .quantum) }
            return Label(String(format: "0x%04X", code), kind: .quantum)
        case 0x7E00...0x7E3F:
            let i = Int(code - customBase)
            return Label(custom.indices.contains(i) ? oneLine(custom[i]) : "Custom \(i)", kind: .custom)
        default: return Label(String(format: "0x%04X", code), kind: .unknown)
        }
    }

    /// A keyboard's own key name on one line: Vial definitions break long names ("Next\nBT") for the keyboard's own screen.
    static func oneLine(_ name: String) -> String {
        name.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    /// A sentence for the key's inspector.
    public static func detail(_ code: UInt16, custom: [(name: String, title: String?)] = [], naming: KeyNaming = .mac) -> String {
        switch code {
        case 0x0000: return "No key: pressing it does nothing."
        case 0x0001: return "Transparent: uses whatever the layer below has for this key."
        case 0x0002...0x00FF:
            return basic(code, naming)?.1 ?? mediaNames[code]?.1 ?? mouseNames[code]?.1 ?? String(format: "Keycode 0x%02X", code)
        case 0x0100...0x1FFF:
            let mods = Mods(rawValue: UInt8(code >> 8) & 0x1F)
            return "\(mods.text(naming)) + \(detail(code & 0xFF, custom: custom, naming: naming))"
        case 0x2000...0x3FFF:
            let mods = Mods(rawValue: UInt8(code >> 8) & 0x1F)
            return "Tap: \(detail(code & 0xFF, custom: custom, naming: naming)). Hold: \(mods.text(naming))."
        case 0x4000...0x4FFF: return "Tap: \(detail(code & 0xFF, custom: custom, naming: naming)). Hold: layer \((code >> 8) & 0xF)."
        case 0x5200...0x521F: return "Go to layer \(code & 0x1F) and stay there."
        case 0x5220...0x523F: return "Layer \(code & 0x1F) while held."
        case 0x5240...0x525F: return "Make layer \(code & 0x1F) the default layer."
        case 0x5260...0x527F: return "Toggle layer \(code & 0x1F) on and off."
        case 0x5280...0x529F: return "Layer \(code & 0x1F) for the next key press only."
        case 0x52A0...0x52BF: return "\(Mods(rawValue: UInt8(code & 0x1F)).text(naming)) for the next key press only."
        case 0x52C0...0x52DF: return "Layer \(code & 0x1F) while held; tap several times to toggle it."
        case 0x5700...0x57FF: return "Tap dance \(code & 0xFF) (set up in the keyboard's firmware)."
        case 0x5000...0x51FF: return "Layer \((code >> 5) & 0xF) with \(Mods(rawValue: UInt8(code & 0x1F)).text(naming)) held."
        case 0x7700...0x777F: return "Runs macro \(code - macroBase) (see the Macros page)."
        case 0x7800...0x784F: return lightingNames[code]?.1 ?? "Lighting"
        case 0x7C00...0x7CFF: return quantumNames[code]?.1 ?? "QMK special function"
        case 0x7E00...0x7E3F:
            let i = Int(code - customBase)
            if custom.indices.contains(i) { return custom[i].title ?? custom[i].name }
            return "Keyboard-specific key \(i)"
        default: return String(format: "Keycode 0x%04X", code)
        }
    }

    // MARK: The picker

    private static func items(_ table: [UInt16: (String, String)], _ codes: [UInt16]) -> [Item] {
        codes.compactMap { c in table[c].map { Item(code: c, label: $0.0, detail: $0.1) } }
    }

    /// The codes offered for typing into a key, grouped.
    public static func groups(layers: Int, macros: Int, custom: [(name: String, short: String?, title: String?)], naming: KeyNaming = .mac, tapDances: Int = 0) -> [Group] {
        var g: [Group] = []
        g.append(Group(title: "Special", items: [
            Item(code: 0x0000, label: "None", detail: "No key"),
            Item(code: 0x0001, label: "▽", detail: "Transparent: use the layer below"),
            Item(code: 0x7C73, label: "Caps Word", detail: "Caps Word"), Item(code: 0x7C16, label: "Esc `", detail: "Grave / Escape"),
            Item(code: 0x7C79, label: "Repeat", detail: "Repeat key"),
        ]))
        g.append(Group(title: "Letters", items: items(basicNames, (0x04...0x1D).map(UInt16.init))))
        g.append(Group(title: "Numbers and symbols", items: items(basicNames, (0x1E...0x27).map(UInt16.init) + [0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38])))
        // The characters Shift gives on a US layout, as one key each (Shift with the key under them), as QMK's own table has them.
        let shifted: [(UInt16, String)] = [(0x1E, "!"), (0x1F, "@"), (0x20, "#"), (0x21, "$"), (0x22, "%"), (0x23, "^"), (0x24, "&"), (0x25, "*"), (0x26, "("), (0x27, ")"),
                                           (0x2D, "_"), (0x2E, "+"), (0x2F, "{"), (0x30, "}"), (0x31, "|"), (0x33, ":"), (0x34, "\""), (0x35, "~"), (0x36, "<"), (0x37, ">"), (0x38, "?")]
        g.append(Group(title: "Shifted symbols", items: shifted.map { Item(code: 0x0200 | $0.0, label: $0.1, detail: "Shift with \(basicNames[$0.0]?.1.lowercased() ?? "the key"): types \($0.1) on a US layout") }))
        g.append(Group(title: "Editing", items: items(basicNames, [0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x39, 0x49, 0x4C, 0x65])))
        g.append(Group(title: "Navigation", items: items(basicNames, [0x4A, 0x4B, 0x4D, 0x4E, 0x4F, 0x50, 0x51, 0x52, 0x46, 0x47, 0x48])))
        g.append(Group(title: "Function keys", items: items(basicNames, (0x3A...0x45).map(UInt16.init) + (0x68...0x73).map(UInt16.init))))
        g.append(Group(title: "Modifiers", items: (0xE0...0xE7).compactMap { c in basic(UInt16(c), naming).map { Item(code: UInt16(c), label: $0.0, detail: $0.1) } }))
        g.append(Group(title: "Keypad", items: items(basicNames, [0x53, 0x54, 0x55, 0x56, 0x57, 0x58] + (0x59...0x63).map(UInt16.init) + [0x67])))
        g.append(Group(title: "Media", items: items(mediaNames, (0xA8...0xB0).map(UInt16.init) + [0xBB, 0xBC, 0xBD, 0xBE])))
        g.append(Group(title: "Launch and web", items: items(mediaNames, [0xB1, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xBF, 0xC0])))
        g.append(Group(title: "System", items: items(mediaNames, [0xA5, 0xA6, 0xA7])))
        g.append(Group(title: "Mouse", items: items(mouseNames, (0xCD...0xDF).map(UInt16.init))))
        var layerItems: [Item] = []
        for l in 0..<max(1, layers) {
            layerItems += [Item(code: momentaryBase + UInt16(l), label: "MO \(l)", detail: "Layer \(l) while held"),
                           Item(code: toggleLayerBase + UInt16(l), label: "TG \(l)", detail: "Toggle layer \(l)"),
                           Item(code: toBase + UInt16(l), label: "TO \(l)", detail: "Go to layer \(l)"),
                           Item(code: oneShotLayerBase + UInt16(l), label: "OSL \(l)", detail: "Layer \(l) for one key"),
                           Item(code: defaultLayerBase + UInt16(l), label: "DF \(l)", detail: "Default layer \(l)"),
                           Item(code: layerTapToggleBase + UInt16(l), label: "TT \(l)", detail: "Layer \(l) held, or toggled by tapping")]
        }
        g.append(Group(title: "Layers", items: layerItems))
        g.append(Group(title: "Tap dance", items: (0..<min(max(0, tapDances), 256)).map { Item(code: tapDanceBase + UInt16($0), label: "TD \($0)", detail: "Tap dance \($0)") }))
        g.append(Group(title: "Macros", items: (0..<max(0, macros)).map { Item(code: macroBase + UInt16($0), label: "M\($0)", detail: "Macro \($0)") }))
        g.append(Group(title: "Lighting", items: items(lightingNames, (0x7800...0x7806).map(UInt16.init) + (0x7820...0x782A).map(UInt16.init) + (0x7840...0x784C).map(UInt16.init))))
        if !custom.isEmpty {
            g.append(Group(title: "This keyboard", items: custom.enumerated().map {
                Item(code: customBase + UInt16($0.offset), label: oneLine($0.element.short ?? $0.element.name), detail: $0.element.title ?? $0.element.name)
            }))
        }
        g.append(Group(title: "Advanced", items: items(quantumNames, [0x7C58, 0x7C59, 0x7C74, 0x7C75, 0x7C76, 0x7C77, 0x7C78, 0x7C7A, 0x7C00, 0x7C01, 0x7C03])))
        return g.filter { !$0.items.isEmpty }
    }
}
