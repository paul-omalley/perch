import Foundation

/// Names for RMK's key codes: the golden file's spelling (`rustName`), and cap text and sentences for people.
extension RMK {

    // MARK: Lookups

    public static func hidName(_ index: Int) -> String? { hidTable.indices.contains(index) ? hidTable[index].name : nil }
    /// The USB HID usage number of a keyboard key (the same numbers QMK's basic keycodes use), nil for an index this table has not met.
    public static func hidUsage(_ index: Int) -> Int? { hidTable.indices.contains(index) ? hidTable[index].value : nil }
    /// The firmware's position for a usage number: what a key's code in Perch's 16-bit numbering (below 0x100) becomes in a native action.
    public static func hidIndex(usage: Int) -> Int? { hidIndexByUsage[usage] }
    public static func hidIndex(named name: String) -> Int? { hidTable.firstIndex { $0.name == name } }
    public static func consumerIndex(named name: String) -> Int? { consumerTable.firstIndex { $0.name == name } }

    private static let hidIndexByUsage: [Int: Int] = Dictionary(hidTable.enumerated().map { ($0.element.value, $0.offset) }, uniquingKeysWith: { first, _ in first })

    /// "KbVolumeUp" as "Kb Volume Up", "International1" as "International 1".
    static func spaced(_ name: String) -> String {
        var out = ""
        var previous: Character?
        for c in name {
            if let p = previous, (c.isUppercase && (p.isLowercase || p.isNumber)) || (c.isNumber && p.isLetter) { out.append(" ") }
            out.append(c)
            previous = c
        }
        return out
    }

    // MARK: Consumer keys

    private static let consumerNames: [String: (String, String)] = [
        "No": ("", "No consumer key"), "SnapShot": ("Snap", "Snapshot"), "BrightnessUp": ("Bri +", "Brightness up"), "BrightnessDown": ("Bri −", "Brightness down"),
        "Play": ("Play", "Play"), "Pause": ("Pause", "Pause"), "Record": ("Rec", "Record"), "FastForward": ("FF", "Fast forward"), "Rewind": ("Rew", "Rewind"),
        "NextTrack": ("Next", "Next track"), "PrevTrack": ("Prev", "Previous track"), "StopPlay": ("Stop", "Stop"), "Eject": ("Eject", "Eject"),
        "RandomPlay": ("Shuffle", "Random play"), "Repeat": ("Repeat", "Repeat (media)"), "StopEject": ("Stop/Ej", "Stop and eject"), "PlayPause": ("Play", "Play / Pause"),
        "Mute": ("Mute", "Mute"), "VolumeIncrement": ("Vol +", "Volume up"), "VolumeDecrement": ("Vol −", "Volume down"), "Reserved": ("Rsvd", "Reserved consumer key"),
        "Email": ("Mail", "Mail"), "Calculator": ("Calc", "Calculator"), "LocalBrowser": ("My PC", "Local browser / My computer"), "Lock": ("Lock", "Lock the screen"),
        "ControlPanel": ("Ctrl Pnl", "Control panel"), "Assistant": ("Assist", "Assistant"), "New": ("New", "New"), "Open": ("Open", "Open"), "Close": ("Close", "Close"),
        "Exit": ("Exit", "Exit"), "Maximize": ("Max", "Maximise"), "Minimize": ("Min", "Minimise"), "Save": ("Save", "Save"), "Print": ("Print", "Print"),
        "Properties": ("Props", "Properties"), "Undo": ("Undo", "Undo"), "Copy": ("Copy", "Copy"), "Cut": ("Cut", "Cut"), "Paste": ("Paste", "Paste"),
        "SelectAll": ("Sel All", "Select all"), "Find": ("Find", "Find"), "Search": ("Search", "Web search"), "Home": ("Web", "Web home"), "Back": ("Back", "Web back"),
        "Forward": ("Fwd", "Web forward"), "Stop": ("Stop", "Web stop"), "Refresh": ("Reload", "Web refresh"), "Bookmarks": ("Fav", "Bookmarks"),
        "NextKeyboardLayoutSelect": ("Next Lang", "Next keyboard layout"), "DesktopShowAllWindows": ("Mission", "Show all windows (Mission Control)"),
        "AcSoftKeyLeft": ("Launch", "Launchpad"),
    ]

    private static let systemNames: [String: (String, String)] = [
        "No": ("", "No system key"), "PowerDown": ("Power", "System power down"), "Sleep": ("Sleep", "System sleep"), "WakeUp": ("Wake", "System wake up"),
        "Restart": ("Restart", "System restart"),
    ]

    // MARK: Lights and keyboard controls

    private static let lightNames: [String: (String, String)] = [
        "BacklightOn": ("BL On", "Backlight on"), "BacklightOff": ("BL Off", "Backlight off"), "BacklightToggle": ("BL Tog", "Backlight toggle"),
        "BacklightDown": ("BL −", "Backlight down"), "BacklightUp": ("BL +", "Backlight up"), "BacklightStep": ("BL Step", "Backlight step"),
        "BacklightToggleBreathing": ("BL Breath", "Backlight breathing"), "RgbTog": ("RGB Tog", "RGB lighting toggle"),
        "RgbModeForward": ("RGB Mode +", "RGB next mode"), "RgbModeReverse": ("RGB Mode −", "RGB previous mode"),
        "RgbHui": ("Hue +", "RGB hue up"), "RgbHud": ("Hue −", "RGB hue down"), "RgbSai": ("Sat +", "RGB saturation up"), "RgbSad": ("Sat −", "RGB saturation down"),
        "RgbVai": ("Val +", "RGB brightness up"), "RgbVad": ("Val −", "RGB brightness down"), "RgbSpi": ("Speed +", "RGB effect speed up"), "RgbSpd": ("Speed −", "RGB effect speed down"),
        "RgbModePlain": ("RGB Plain", "RGB plain colour"), "RgbModeBreathe": ("RGB Breathe", "RGB breathing"), "RgbModeRainbow": ("RGB Rainbow", "RGB rainbow"),
        "RgbModeSwirl": ("RGB Swirl", "RGB swirl"), "RgbModeSnake": ("RGB Snake", "RGB snake"), "RgbModeKnight": ("RGB Knight", "RGB knight"),
        "RgbModeXmas": ("RGB Xmas", "RGB Christmas"), "RgbModeGradient": ("RGB Gradient", "RGB gradient"), "RgbModeRgbtest": ("RGB Test", "RGB test pattern"),
        "RgbModeTwinkle": ("RGB Twinkle", "RGB twinkle"),
    ]

    private static let keyboardControlNames: [String: (String, String)] = [
        "Bootloader": ("Boot", "Reset to the bootloader"), "Reboot": ("Reboot", "Reboot the keyboard"), "DebugToggle": ("Debug", "Toggle debug"),
        "ClearEeprom": ("Clr EEPROM", "Clear the stored settings"), "OutputAuto": ("Out Auto", "Choose the output (USB or Bluetooth) automatically"),
        "OutputUsb": ("Out USB", "Send keys over USB"), "OutputBluetooth": ("Out BT", "Send keys over Bluetooth"), "ComboOn": ("Combo On", "Turn combos on"),
        "ComboOff": ("Combo Off", "Turn combos off"), "ComboToggle": ("Combo Tog", "Toggle combos"), "CapsWordToggle": ("Caps Word", "Toggle Caps Word"),
    ]

    private static func pair(_ table: [String: (String, String)], _ names: [String], _ index: Int, unknown: String) -> (cap: String, long: String) {
        guard names.indices.contains(index) else { return ("\(unknown) \(index)", "\(unknown) \(index) (not in Perch's table)") }
        let n = names[index]
        if let p = table[n] { return (p.0, p.1) }
        let s = spaced(n)
        return (s, s)
    }

    // MARK: Key codes

    /// What `KeyCode` is called in the golden file: `Hid(A)`, `Consumer(PlayPause)`, `SystemControl(Sleep)`.
    public static func rustName(_ code: KeyCode) -> String {
        switch code {
        case .hid(let i): return "Hid(\(hidName(i) ?? "#\(i)"))"
        case .consumer(let i): return "Consumer(\(consumerTable.indices.contains(i) ? consumerTable[i].name : "#\(i)"))"
        case .system(let i): return "SystemControl(\(systemTable.indices.contains(i) ? systemTable[i].name : "#\(i)"))"
        }
    }

    /// Cap text and a long name for a keyboard key. Keys Perch draws already (letters, numbers, F keys, arrows, media and mouse keys) use the same text.
    static func hidText(_ index: Int, naming: KeyNaming) -> (label: QMKKeycode.Label, long: String) {
        guard let usage = hidUsage(index) else {
            return (QMKKeycode.Label("Key #\(index)", kind: .unknown), "A keyboard key this version of Perch has no name for (position \(index) in the firmware's list)")
        }
        let label = QMKKeycode.label(UInt16(usage), naming: naming)
        let name = hidTable[index].name
        if label.kind == .unknown || label.main.hasPrefix("0x") {
            return (QMKKeycode.Label(spaced(name), kind: .basic), spaced(name))
        }
        let detail = QMKKeycode.detail(UInt16(usage), naming: naming)
        return (label, detail.hasPrefix("Keycode 0x") ? spaced(name) : detail)
    }

    static func keyText(_ code: KeyCode, naming: KeyNaming) -> (label: QMKKeycode.Label, long: String) {
        switch code {
        case .hid(let i): return hidText(i, naming: naming)
        case .consumer(let i):
            let p = pair(consumerNames, consumerTable.map(\.name), i, unknown: "Consumer key")
            return (QMKKeycode.Label(p.cap, kind: .media), p.long)
        case .system(let i):
            let p = pair(systemNames, systemTable.map(\.name), i, unknown: "System key")
            return (QMKKeycode.Label(p.cap, kind: .system), p.long)
        }
    }

    // MARK: Words for modifiers

    /// "Shift", "Ctrl + Shift", "Right Alt": the modifiers in words for a sentence (Option and Command on a Mac).
    public static func words(_ mods: Mods, naming: KeyNaming) -> String {
        func side(_ bits: UInt8, _ prefix: String) -> [String] {
            var out: [String] = []
            if bits & 1 != 0 { out.append(prefix + (naming == .mac ? "Control" : "Ctrl")) }
            if bits & 2 != 0 { out.append(prefix + "Shift") }
            if bits & 4 != 0 { out.append(prefix + (naming == .mac ? "Option" : "Alt")) }
            if bits & 8 != 0 { out.append(prefix + (naming == .mac ? "Command" : "Win")) }
            return out
        }
        let parts = side(mods.left, mods.right != 0 ? "Left " : "") + side(mods.right, "Right ")
        return parts.isEmpty ? "no modifier" : parts.joined(separator: " + ")
    }

    // MARK: The golden file's names

    public static func rustName(_ action: Action) -> String {
        switch action {
        case .no: return "No"
        case .key(let k): return "Key(\(rustName(k)))"
        case .modifier(let m): return "Modifier(\(m.rustName))"
        case .keyWithModifier(let k, let m): return "KeyWithModifier(\(hidName(k) ?? "#\(k)"), \(m.rustName))"
        case .layerOn(let n): return "LayerOn(\(n))"
        case .layerOnWithModifier(let n, let m): return "LayerOnWithModifier(\(n), \(m.rustName))"
        case .layerOff(let n): return "LayerOff(\(n))"
        case .layerToggle(let n): return "LayerToggle(\(n))"
        case .defaultLayer(let n): return "DefaultLayer(\(n))"
        case .layerToggleOnly(let n): return "LayerToggleOnly(\(n))"
        case .triLayerLower: return "TriLayerLower"
        case .triLayerUpper: return "TriLayerUpper"
        case .triggerMacro(let n): return "TriggerMacro(\(n))"
        case .oneShotLayer(let n): return "OneShotLayer(\(n))"
        case .oneShotModifier(let m): return "OneShotModifier(\(m.rustName))"
        case .oneShotKey(let k): return "OneShotKey(\(hidName(k) ?? "#\(k)"))"
        case .light(let i): return "Light(\(lightTable.indices.contains(i) ? lightTable[i] : "#\(i)"))"
        case .keyboardControl(let i): return "KeyboardControl(\(keyboardActionTable.indices.contains(i) ? keyboardActionTable[i] : "#\(i)"))"
        case .special(let i): return "Special(\(specialTable.indices.contains(i) ? specialTable[i] : "#\(i)"))"
        case .user(let n): return "User(\(n))"
        case .persistentDefaultLayer(let n): return "PersistentDefaultLayer(\(n))"
        }
    }

    public static func rustName(_ action: KeyAction) -> String {
        switch action {
        case .no: return "No"
        case .transparent: return "Transparent"
        case .single(let a): return "Single(\(rustName(a)))"
        case .tap(let a): return "Tap(\(rustName(a)))"
        case .tapHold(let tap, let hold, let profile): return "TapHold(\(rustName(tap)), \(rustName(hold)), \(profile.rustName))"
        case .morse(let n): return "Morse(\(n))"
        case .raw(let b): return "Raw(\(b.map { String(format: "%02x", $0) }.joined()))"
        }
    }

    // MARK: Pieces for the labels

    static func lightText(_ index: Int) -> (cap: String, long: String) { pair(lightNames, lightTable, index, unknown: "Light") }
    static func keyboardControlText(_ index: Int) -> (cap: String, long: String) { pair(keyboardControlNames, keyboardActionTable, index, unknown: "Control") }
    static func specialText(_ index: Int) -> (cap: String, long: String) {
        switch index {
        case 0: return ("Esc `", "Grave / Escape")
        case 1: return ("Repeat", "Repeat key")
        default: return ("Special \(index)", "Special key \(index) (not in Perch's table)")
        }
    }
}
