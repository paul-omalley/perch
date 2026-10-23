import Foundation

// Keystrokes: show the keys you press on screen as key caps, and play the sound of a mechanical keyboard as you type. One setting for the
// whole Mac (AppConfig.keystrokes, synced as `global/keystrokes`). Everything here is pure, so the rules are tested without a screen.

/// What the key caps show.
public enum KeystrokeDisplayMode: String, Codable, Sendable, CaseIterable {
    /// Every key you press.
    case all
    /// Only shortcuts: a key pressed while Command, Control or Option is held.
    case shortcuts
}

/// How a key cap is drawn.
public enum KeyCapStyle: String, Codable, Sendable, CaseIterable {
    /// A raised key with a depth edge, on a light tray.
    case retro
    /// A flat, rounded key.
    case flat
    /// A dark, translucent key with light lettering.
    case glass
}

public enum KeyCapSize: String, Codable, Sendable, CaseIterable {
    case verySmall, small, medium, large, extraLarge
    /// The width of a one-unit key, in points.
    public var keyWidth: Double {
        switch self { case .verySmall: return 34; case .small: return 46; case .medium: return 62; case .large: return 84; case .extraLarge: return 112 }
    }
    public var title: String {
        switch self { case .verySmall: return "Very small"; case .small: return "Small"; case .medium: return "Medium"; case .large: return "Large"; case .extraLarge: return "Extra large" }
    }
}

/// How the key caps arrive.
public enum KeyTransition: String, Codable, Sendable, CaseIterable {
    /// A squishy pop that overshoots, then settles.
    case blob
    case fade
    /// Rises from the edge they sit against.
    case slide
    /// A quick grow from slightly too large.
    case pop
    case none
    public var title: String {
        switch self { case .blob: return "Blob"; case .fade: return "Fade"; case .slide: return "Slide"; case .pop: return "Pop"; case .none: return "None" }
    }
}

/// Where on the screen the key caps sit.
public enum ScreenPosition: String, Codable, Sendable, CaseIterable {
    case topLeft, topCenter, topRight, centerLeft, center, centerRight, bottomLeft, bottomCenter, bottomRight
    public var title: String {
        switch self {
        case .topLeft: return "Top left"; case .topCenter: return "Top centre"; case .topRight: return "Top right"
        case .centerLeft: return "Left"; case .center: return "Centre"; case .centerRight: return "Right"
        case .bottomLeft: return "Bottom left"; case .bottomCenter: return "Bottom centre"; case .bottomRight: return "Bottom right"
        }
    }
    /// -1 left, 0 middle, 1 right.
    public var horizontal: Int {
        switch self { case .topLeft, .centerLeft, .bottomLeft: return -1; case .topRight, .centerRight, .bottomRight: return 1; default: return 0 }
    }
    /// -1 bottom, 0 middle, 1 top.
    public var vertical: Int {
        switch self { case .topLeft, .topCenter, .topRight: return 1; case .bottomLeft, .bottomCenter, .bottomRight: return -1; default: return 0 }
    }
}

/// Which screens show the key caps.
public enum KeystrokeScreens: String, Codable, Sendable, CaseIterable {
    /// The screen the pointer is on.
    case pointer
    case main
    case all
}

public struct KeystrokeSettings: Codable, Equatable, Sendable {
    /// Keystrokes is on: keys are watched, and shown and/or heard as the two switches below say.
    public var enabled: Bool
    public var showKeys: Bool
    public var displayMode: KeystrokeDisplayMode
    public var style: KeyCapStyle
    public var size: KeyCapSize
    public var transition: KeyTransition
    /// How long the last key stays on screen, in seconds.
    public var duration: Double
    public var keyColor: RGBA
    /// Modifier keys use the system accent colour (else `modifierColor`).
    public var modifierUsesAccent: Bool
    public var modifierColor: RGBA
    public var escapeUsesAccent: Bool
    public var escapeColor: RGBA
    public var borderColor: RGBA
    /// 0.3 to 1.
    public var opacity: Double
    public var position: ScreenPosition
    public var screens: KeystrokeScreens
    /// Space between key caps, in points.
    public var spacing: Double
    /// The shortcut that turns Keystrokes on and off: a key code and modifier names, or nil.
    public var toggleKeyCode: Int?
    public var toggleModifiers: [String]
    public var soundEnabled: Bool
    /// The folder name of a keyboard sound pack (see `KeyboardSoundPacks`).
    public var soundPack: String
    /// 0 to 1.
    public var soundVolume: Double
    /// Play the sound of a key coming back up too.
    public var keyUpSounds: Bool
    /// How far the sound of a key moves toward its side of the keyboard, 0 (all in the middle) to 1.
    public var soundSpread: Double
    /// Ring a typewriter bell instead of the usual sound when Return (or Enter) is pressed, like Klack's "Play ding sound on return key".
    public var returnBell: Bool

    public init(enabled: Bool = false, showKeys: Bool = true, displayMode: KeystrokeDisplayMode = .all, style: KeyCapStyle = .retro,
                size: KeyCapSize = .medium, transition: KeyTransition = .blob, duration: Double = 1.0,
                keyColor: RGBA = RGBA(0.24, 0.40, 0.92), modifierUsesAccent: Bool = true, modifierColor: RGBA = RGBA(0.30, 0.65, 0.25),
                escapeUsesAccent: Bool = true, escapeColor: RGBA = RGBA(0.30, 0.65, 0.25), borderColor: RGBA = RGBA(0.90, 0.90, 0.92),
                opacity: Double = 0.91, position: ScreenPosition = .bottomCenter, screens: KeystrokeScreens = .pointer, spacing: Double = 6,
                toggleKeyCode: Int? = nil, toggleModifiers: [String] = [],
                soundEnabled: Bool = false, soundPack: String = "Cream", soundVolume: Double = 0.6, keyUpSounds: Bool = true, soundSpread: Double = 0.5, returnBell: Bool = false) {
        self.returnBell = returnBell
        self.enabled = enabled; self.showKeys = showKeys; self.displayMode = displayMode; self.style = style; self.size = size
        self.transition = transition; self.duration = duration; self.keyColor = keyColor
        self.modifierUsesAccent = modifierUsesAccent; self.modifierColor = modifierColor
        self.escapeUsesAccent = escapeUsesAccent; self.escapeColor = escapeColor; self.borderColor = borderColor
        self.opacity = opacity; self.position = position; self.screens = screens; self.spacing = spacing
        self.toggleKeyCode = toggleKeyCode; self.toggleModifiers = toggleModifiers
        self.soundEnabled = soundEnabled; self.soundPack = soundPack; self.soundVolume = soundVolume; self.keyUpSounds = keyUpSounds
        self.soundSpread = soundSpread
    }

    // Every field is optional on decode, so a file from a build before a field existed still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = KeystrokeSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        enabled = get(.enabled, d.enabled); showKeys = get(.showKeys, d.showKeys); displayMode = get(.displayMode, d.displayMode)
        style = get(.style, d.style); size = get(.size, d.size); transition = get(.transition, d.transition); duration = get(.duration, d.duration)
        keyColor = get(.keyColor, d.keyColor); modifierUsesAccent = get(.modifierUsesAccent, d.modifierUsesAccent)
        modifierColor = get(.modifierColor, d.modifierColor); escapeUsesAccent = get(.escapeUsesAccent, d.escapeUsesAccent)
        escapeColor = get(.escapeColor, d.escapeColor); borderColor = get(.borderColor, d.borderColor); opacity = get(.opacity, d.opacity)
        position = get(.position, d.position); screens = get(.screens, d.screens); spacing = get(.spacing, d.spacing)
        toggleKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .toggleKeyCode)) ?? nil; toggleModifiers = get(.toggleModifiers, d.toggleModifiers)
        soundEnabled = get(.soundEnabled, d.soundEnabled); soundPack = get(.soundPack, d.soundPack); soundVolume = get(.soundVolume, d.soundVolume)
        keyUpSounds = get(.keyUpSounds, d.keyUpSounds); soundSpread = get(.soundSpread, d.soundSpread); returnBell = get(.returnBell, d.returnBell)
    }

    /// The same settings held inside the ranges the controls allow, so a hand-edited file cannot draw nonsense.
    public var clamped: KeystrokeSettings {
        var s = self
        s.duration = min(max(duration, 0.3), 5)
        s.opacity = min(max(opacity, 0.3), 1)
        s.spacing = min(max(spacing, 0), 40)
        s.soundVolume = min(max(soundVolume, 0), 1)
        s.soundSpread = min(max(soundSpread, 0), 1)
        return s
    }

    /// Named colours for the key caps, as the colour menu's choices.
    public static let colorPresets: [(name: String, value: RGBA)] = [
        ("Azure Blue", RGBA(0.24, 0.40, 0.92)), ("Graphite", RGBA(0.30, 0.31, 0.34)), ("Ruby", RGBA(0.80, 0.16, 0.22)),
        ("Amber", RGBA(0.95, 0.62, 0.10)), ("Emerald", RGBA(0.13, 0.62, 0.40)), ("Violet", RGBA(0.52, 0.30, 0.86)),
        ("Chalk", RGBA(0.90, 0.90, 0.92)), ("Midnight", RGBA(0.08, 0.09, 0.12)),
    ]
}

// MARK: - The key caps

/// One key as it is drawn: a symbol, a word, or both.
public struct KeyCap: Equatable, Sendable {
    public enum Kind: String, Sendable { case regular, modifier, escape }
    /// What makes two caps "the same key" when the row changes, so an unchanged key does not pop in again.
    public var id: String
    /// A symbol drawn small above the word, or alone (an arrow), or nil.
    public var symbol: String?
    /// The word, or the letter drawn large.
    public var title: String
    public var kind: Kind
    /// Wide keys (space, return, shift...) are drawn wider than one unit.
    public var width: Double

    public init(id: String, symbol: String? = nil, title: String, kind: Kind = .regular, width: Double = 1) {
        self.id = id; self.symbol = symbol; self.title = title; self.kind = kind; self.width = width
    }
}

public enum KeyCaps {
    // Modifier key codes, left and right.
    public static let modifierCodes: Set<Int> = [54, 55, 56, 58, 59, 60, 61, 62, 63]

    public static func isModifier(_ code: Int) -> Bool { modifierCodes.contains(code) }

    /// The modifier a key code is, in the order they are drawn: control, option, shift, command (fn first).
    public static func modifierOrder(_ code: Int) -> Int {
        switch code {
        case 63: return 0
        case 59, 62: return 1
        case 58, 61: return 2
        case 56, 60: return 3
        case 55, 54: return 4
        default: return 9
        }
    }

    /// Whether a key code is a Command, Control or Option key: one that makes a shortcut (Shift alone does not).
    public static func isShortcutModifier(_ code: Int) -> Bool { [54, 55, 58, 59, 61, 62].contains(code) }

    public static func modifierCap(_ code: Int) -> KeyCap? {
        switch code {
        case 63: return KeyCap(id: "fn", symbol: "🌐", title: "fn", kind: .modifier, width: 1)
        case 59, 62: return KeyCap(id: "control", symbol: "⌃", title: "control", kind: .modifier, width: 1.7)
        case 58, 61: return KeyCap(id: "option", symbol: "⌥", title: "option", kind: .modifier, width: 1.7)
        case 56, 60: return KeyCap(id: "shift", symbol: "⇧", title: "shift", kind: .modifier, width: 1.7)
        case 55, 54: return KeyCap(id: "command", symbol: "⌘", title: "cmd", kind: .modifier, width: 1.7)
        default: return nil
        }
    }

    private static let special: [Int: (String?, String, Double)] = [
        36: ("⏎", "return", 1.9), 76: ("⌤", "enter", 1.7), 48: ("⇥", "tab", 1.6), 49: ("␣", "space", 3.4), 51: ("⌫", "delete", 1.7), 117: ("⌦", "del", 1.3),
        53: ("⎋", "esc", 1.3), 57: ("⇪", "caps lock", 1.9),
        123: ("←", "", 1), 124: ("→", "", 1), 125: ("↓", "", 1), 126: ("↑", "", 1),
        115: ("↖", "home", 1.3), 119: ("↘", "end", 1.3), 116: ("⇞", "pg up", 1.3), 121: ("⇟", "pg dn", 1.3),
        114: ("?", "help", 1.3),
    ]

    private static let functionKeys: [Int: Int] = [
        122: 1, 120: 2, 99: 3, 118: 4, 96: 5, 97: 6, 98: 7, 100: 8, 101: 9, 109: 10, 103: 11, 111: 12,
        105: 13, 107: 14, 113: 15, 106: 16, 64: 17, 79: 18, 80: 19, 90: 20,
    ]

    private static let keypad: [Int: String] = [
        82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
        65: ".", 67: "*", 69: "+", 71: "clear", 75: "/", 78: "-", 81: "=",
    ]

    /// The cap for a key that is not a modifier. `characters` is what the key types on the current layout, ignoring modifiers (so ⌘C is "c").
    public static func cap(keyCode: Int, characters: String?) -> KeyCap {
        if let s = special[keyCode] {
            return KeyCap(id: "k\(keyCode)", symbol: s.0, title: s.1, kind: keyCode == 53 ? .escape : .regular, width: s.2)
        }
        if let n = functionKeys[keyCode] { return KeyCap(id: "k\(keyCode)", title: "F\(n)", width: 1.2) }
        if let t = keypad[keyCode] { return KeyCap(id: "k\(keyCode)", title: t, width: t.count > 1 ? 1.4 : 1) }
        let text = (characters ?? "").trimmingCharacters(in: .controlCharacters).uppercased()
        if let first = text.first, !text.isEmpty { return KeyCap(id: "k\(keyCode)", title: String(first)) }
        return KeyCap(id: "k\(keyCode)", title: "key \(keyCode)", width: 1.6)
    }
}

// MARK: - What is on screen

/// What is showing, and a counter that goes up each time a new press starts one (so the drawing knows to animate it in).
public struct KeystrokeDisplay: Equatable, Sendable {
    public var caps: [KeyCap]
    public var generation: Int
    public init(caps: [KeyCap], generation: Int) { self.caps = caps; self.generation = generation }
}

/// Follows the keys and says what should be on screen. Time is passed in, so every rule is tested.
public struct KeystrokeModel: Sendable {
    public var mode: KeystrokeDisplayMode
    public var duration: Double

    private var held: [Int] = []                 // modifier key codes that are down
    private var combo: [KeyCap] = []
    private var comboTime: Double = -1e9
    private var comboHasKey = false
    private var generation = 0

    public init(mode: KeystrokeDisplayMode = .all, duration: Double = 1) { self.mode = mode; self.duration = duration }

    private func modifierCaps() -> [KeyCap] {
        var seen = Set<String>()
        return held.sorted { KeyCaps.modifierOrder($0) < KeyCaps.modifierOrder($1) }
            .compactMap { KeyCaps.modifierCap($0) }
            .filter { seen.insert($0.id).inserted }
    }

    public var heldModifiers: [Int] { held }

    /// A key that is not a modifier went down. `isRepeat` is a held key repeating: it keeps the cap showing without animating it again.
    public mutating func keyDown(_ code: Int, characters: String?, isRepeat: Bool = false, at now: Double) {
        if KeyCaps.isModifier(code) { return }
        if mode == .shortcuts, !held.contains(where: KeyCaps.isShortcutModifier) { return }
        let caps = modifierCaps() + [KeyCaps.cap(keyCode: code, characters: characters)]
        if !isRepeat || caps != combo { generation += 1 }
        combo = caps; comboTime = now; comboHasKey = true
    }

    /// A modifier key went down or up.
    public mutating func modifier(_ code: Int, down: Bool, at now: Double) {
        guard KeyCaps.isModifier(code) else { return }
        if down {
            if held.contains(code) { return }
            held.append(code)
            guard mode == .all else { return }
            combo = modifierCaps(); comboTime = now; comboHasKey = false; generation += 1
        } else {
            held.removeAll { $0 == code }
            guard mode == .all else { return }
            if comboHasKey { return }                              // a shortcut stays up until its time is over
            let remaining = modifierCaps()
            if !remaining.isEmpty { combo = remaining }              // the last one let go lingers for the duration
            comboTime = now
        }
    }

    /// Forget everything shown (Keystrokes was turned off, or the keyboard changed under us).
    public mutating func reset() { held = []; combo = []; comboTime = -1e9; comboHasKey = false }

    /// What to show now, or nil for nothing.
    public func display(at now: Double) -> KeystrokeDisplay? {
        guard !combo.isEmpty else { return nil }
        let live = !comboHasKey && !held.isEmpty && mode == .all        // modifiers held on their own stay up while held
        guard live || now - comboTime < duration else { return nil }
        return KeystrokeDisplay(caps: combo, generation: generation)
    }

    /// Seconds until what is showing goes away, or nil when it stays (modifiers held) or nothing shows.
    public func timeLeft(at now: Double) -> Double? {
        guard !combo.isEmpty, !( !comboHasKey && !held.isEmpty && mode == .all) else { return nil }
        let left = duration - (now - comboTime)
        return left > 0 ? left : nil
    }
}

// MARK: - Keyboard sounds

/// Which recording of a keyboard pack a key uses. A pack is a set of numbered key sounds (each with a down and an up); the longest few
/// are the big keys' (space, return and so on), and the rest are shared out among the other keys, the same way every time.
public enum KeyboardSoundPacks {
    public struct Pack: Codable, Equatable, Sendable {
        /// Numbers that have both a down and an up sound.
        public var keys: [Int]
        /// The longest recordings, most substantial first.
        public var large: [Int]
        public init(keys: [Int], large: [Int]) { self.keys = keys; self.large = large }
    }

    /// Key codes drawn from the big end of a keyboard: space, return, delete, tab, caps lock, shift, enter.
    public static let largeKeyCodes: [Int] = [49, 36, 51, 48, 57, 56, 60, 76]

    /// The number of the sound a key uses in a pack.
    /// Return and the keypad's Enter: the keys that ring the bell when the typewriter bell is on.
    public static func isReturnKey(_ code: Int) -> Bool { code == 36 || code == 76 }

    public static func sound(forKeyCode code: Int, in pack: Pack) -> Int? {
        guard !pack.keys.isEmpty else { return nil }
        if let slot = largeKeyCodes.firstIndex(of: code), !pack.large.isEmpty { return pack.large[slot % pack.large.count] }
        let ordinary = pack.keys.filter { !pack.large.contains($0) && $0 < 1000 }
        let pool = ordinary.isEmpty ? pack.keys : ordinary
        return pool[(code &* 2654435761 & 0x7fffffff) % pool.count]
    }

    /// Where a key sits across the keyboard, 0 (left) to 1 (right), for panning its sound. Approximate for a US layout.
    public static func horizontalPosition(ofKeyCode code: Int) -> Double {
        // Rows of key codes, left to right.
        let rows: [[Int]] = [
            [50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24, 51],
            [48, 12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42],
            [57, 0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39, 36],
            [56, 6, 7, 8, 9, 11, 45, 46, 43, 47, 44, 60],
            [63, 59, 58, 55, 49, 54, 61, 62, 123, 125, 124],
        ]
        if code == 49 { return 0.45 }
        for row in rows {
            if let i = row.firstIndex(of: code) { return Double(i) / Double(max(row.count - 1, 1)) }
        }
        return 0.5
    }

    /// The stereo position (-1 left to 1 right) of a key's sound, narrowed by the spread setting.
    public static func pan(forKeyCode code: Int, spread: Double) -> Double {
        (horizontalPosition(ofKeyCode: code) - 0.5) * 2 * min(max(spread, 0), 1)
    }
}

public extension KeystrokeSettings {
    /// These settings with Keystrokes switched on. If neither key caps nor sounds are on (each was switched off on its own, from a Stream Deck
    /// for example), both come back on, so turning Keystrokes on always shows or plays something. If one of them is still on, nothing else changes:
    /// someone who keeps the sounds off to have silent key caps does not get them back.
    var switchedOn: KeystrokeSettings {
        var s = self
        s.enabled = true
        if !s.showKeys && !s.soundEnabled { s.showKeys = true; s.soundEnabled = true }
        return s
    }
}
