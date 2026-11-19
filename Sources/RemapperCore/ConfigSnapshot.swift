import Foundation

/// A device's whole configuration at one moment, kept so a change can be seen and undone. Everything in it is what
/// Perch can read back or already holds; nothing is a guess.
public struct DeviceSnapshot: Codable, Equatable, Sendable, Identifiable {
    public enum Reason: String, Codable, Sendable {
        /// Taken when Perch started or the device appeared, so there is always a "before".
        case connected
        /// Taken just before the first change of a session.
        case beforeChange
        /// Taken a little after changes stop, so the result of an editing session is kept.
        case afterChange
        /// Saved by hand.
        case manual
        /// Taken just before a restore, so a restore can itself be undone.
        case beforeRestore

        public var title: String {
            switch self {
            case .connected: return "When it connected"
            case .beforeChange: return "Before a change"
            case .afterChange: return "After changes"
            case .manual: return "Saved by you"
            case .beforeRestore: return "Before a restore"
            }
        }

        /// Snapshots the person asked for, or that make a restore reversible, are never thinned out.
        public var isPinned: Bool { self == .manual || self == .beforeRestore }
    }

    public var id: String
    public var deviceID: String
    public var deviceName: String
    public var date: Date
    public var reason: Reason
    public var note: String?
    public var keyboard: KeyboardState?
    public var mouse: MouseState?

    public init(id: String = "", deviceID: String, deviceName: String, date: Date = Date(), reason: Reason, note: String? = nil,
                keyboard: KeyboardState? = nil, mouse: MouseState? = nil) {
        self.id = id; self.deviceID = deviceID; self.deviceName = deviceName; self.date = date; self.reason = reason
        self.note = note; self.keyboard = keyboard; self.mouse = mouse
    }

    /// The same configuration, whatever the label and time.
    public func sameContent(as other: DeviceSnapshot) -> Bool { keyboard == other.keyboard && mouse == other.mouse }
}

/// Keyboard: the keys, knobs, macros and settings read from the keyboard.
public struct KeyboardState: Codable, Equatable, Sendable {
    public var vendorID: Int
    public var productID: Int
    public var protocolVersion: Int
    public var layers: Int
    public var rows: Int
    public var cols: Int
    public var codes: [UInt16]
    public var layoutOptions: [Int]
    public var macroCount: Int
    /// The raw macro buffer. It can hold typed text, so it is only ever shown as sizes, never as words.
    public var macros: Data?
    /// Knob by knob, layer by layer: anticlockwise then clockwise. Nil for a keyboard with no knob.
    public var encoders: [UInt16]?
    /// The keyboard's own lighting and settings menus, by control name.
    public var menuValues: [String: Int]
    public var keychron: KeychronSnapshot?
    /// RMK native key actions (Ergohaven Velvet), position by position as the firmware's own bytes. Nil for a keyboard that has none to give (or an older
    /// snapshot); an empty list says "none were set", so a restore can put a plain key back.
    public var nativeActions: [NativeActionBackup]?

    public init(vendorID: Int, productID: Int, protocolVersion: Int, layers: Int, rows: Int, cols: Int, codes: [UInt16],
                layoutOptions: [Int] = [], macroCount: Int = 0, macros: Data? = nil, encoders: [UInt16]? = nil,
                menuValues: [String: Int] = [:], keychron: KeychronSnapshot? = nil, nativeActions: [NativeActionBackup]? = nil) {
        self.vendorID = vendorID; self.productID = productID; self.protocolVersion = protocolVersion
        self.layers = layers; self.rows = rows; self.cols = cols; self.codes = codes; self.layoutOptions = layoutOptions
        self.macroCount = macroCount; self.macros = macros; self.encoders = encoders; self.menuValues = menuValues; self.keychron = keychron
        self.nativeActions = nativeActions
    }

    public var keymap: VIAKeymap { VIAKeymap(layers: layers, rows: rows, cols: cols, codes: codes) }
}

/// One RMK native key action as a backup keeps it: where it is, and the firmware's own bytes in hex (so nothing is lost, even for an action Perch cannot name).
public struct NativeActionBackup: Codable, Equatable, Hashable, Sendable {
    public var layer: Int
    public var row: Int
    public var col: Int
    public var hex: String

    public struct Position: Hashable, Sendable {
        public let layer: Int, row: Int, col: Int
        public init(layer: Int, row: Int, col: Int) { self.layer = layer; self.row = row; self.col = col }
    }
    public var position: Position { Position(layer: layer, row: row, col: col) }

    public init(layer: Int, row: Int, col: Int, hex: String) { self.layer = layer; self.row = row; self.col = col; self.hex = hex }
    public init(layer: Int, row: Int, col: Int, payload: [UInt8]) {
        self.init(layer: layer, row: row, col: col, hex: payload.map { String(format: "%02x", $0) }.joined())
    }

    /// The firmware's bytes; nil if the text is not a whole number of hex pairs.
    public var payload: [UInt8]? {
        guard hex.count % 2 == 0 else { return nil }
        var out: [UInt8] = [], i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            out.append(b); i = j
        }
        return out
    }
    public var action: RMK.KeyAction { RMK.KeyAction.decode(payload ?? []) }

    /// The list a backup keeps for a keyboard: sorted by place, so two copies of the same keys compare equal.
    public static func list(_ found: [(layer: Int, row: Int, col: Int, payload: [UInt8])]) -> [NativeActionBackup] {
        found.map { NativeActionBackup(layer: $0.layer, row: $0.row, col: $0.col, payload: $0.payload) }
            .sorted { ($0.layer, $0.row, $0.col) < ($1.layer, $1.row, $1.col) }
    }
}

/// What a Keychron board holds beyond VIA.
public struct KeychronSnapshot: Codable, Equatable, Sendable {
    public var debounceType: Int?
    public var debounceMilliseconds: Int?
    /// Each pair: type, first key, second key.
    public var snapClicks: [[Int]]
    public var backlightSeconds: Int?
    public var sleepSeconds: Int?

    public init(debounceType: Int? = nil, debounceMilliseconds: Int? = nil, snapClicks: [[Int]] = [], backlightSeconds: Int? = nil, sleepSeconds: Int? = nil) {
        self.debounceType = debounceType; self.debounceMilliseconds = debounceMilliseconds; self.snapClicks = snapClicks
        self.backlightSeconds = backlightSeconds; self.sleepSeconds = sleepSeconds
    }
}

/// Mouse: what Perch holds for it (the device's own memory is mirrored here and re-applied on each connection).
public struct MouseState: Codable, Equatable, Sendable {
    public var settings: DeviceSettings?
    public var overrides: DeviceOverrides?
    public var profiles: [BindingProfile]

    public init(settings: DeviceSettings? = nil, overrides: DeviceOverrides? = nil, profiles: [BindingProfile] = []) {
        self.settings = settings; self.overrides = overrides; self.profiles = profiles
    }

    /// What `config` holds for one device.
    public init(config: AppConfig, device: DeviceKind) {
        self.init(settings: config.deviceSettings[device.rawValue], overrides: config.deviceOverrides[device.rawValue],
                  profiles: config.profiles.filter { $0.device == device })
    }

    /// Put this state back into `config` for one device, replacing what it held.
    public func apply(to config: inout AppConfig, device: DeviceKind) {
        config.deviceSettings[device.rawValue] = settings
        config.deviceOverrides[device.rawValue] = overrides
        config.profiles.removeAll { $0.device == device }
        config.profiles += profiles
    }
}

// MARK: - What changed

/// One difference between two snapshots, in words a person can read. Macro text and typed text are never included.
public struct SnapshotChange: Equatable, Sendable, Identifiable {
    public let area: String
    public let text: String
    public var id: String { area + "|" + text }
    public init(area: String, text: String) { self.area = area; self.text = text }
}

public enum SnapshotDiff {
    /// Names the diff needs from the app: a keyboard's own keycodes, its menu control titles, and a mouse's button names.
    public struct Naming: Sendable {
        public var customKeycodes: [String]
        public var menuTitles: [String: String]
        public var trigger: @Sendable (Trigger) -> String
        public init(customKeycodes: [String] = [], menuTitles: [String: String] = [:], trigger: @escaping @Sendable (Trigger) -> String = SnapshotDiff.defaultTriggerName) {
            self.customKeycodes = customKeycodes; self.menuTitles = menuTitles; self.trigger = trigger
        }
    }

    public static let defaultTriggerName: @Sendable (Trigger) -> String = { t in
        switch t.kind {
        case .hidBit: return "Button \(t.value + 1)"
        case .key: return "Key \(t.value)"
        case .wheel: return WheelDirection(rawValue: t.value)?.title ?? "Wheel \(t.value)"
        case .control: return String(format: "Control 0x%02X", t.value)
        case .gesture: return TrackpadGesture(rawValue: t.value)?.title ?? "Gesture \(t.value)"
        }
    }

    /// What `new` changes compared with `old`.
    public static func between(_ old: DeviceSnapshot, _ new: DeviceSnapshot, naming: Naming = Naming()) -> [SnapshotChange] {
        var out: [SnapshotChange] = []
        if let a = old.keyboard, let b = new.keyboard { out += keyboard(a, b, naming) }
        else if old.keyboard != nil || new.keyboard != nil { out.append(SnapshotChange(area: "Keyboard", text: "One of these snapshots has no keyboard settings.")) }
        if let a = old.mouse, let b = new.mouse { out += mouse(a, b, naming) }
        else if old.mouse != nil || new.mouse != nil { out.append(SnapshotChange(area: "Mouse", text: "One of these snapshots has no mouse settings.")) }
        return out
    }

    // MARK: Keyboard

    private static func keyboard(_ a: KeyboardState, _ b: KeyboardState, _ n: Naming) -> [SnapshotChange] {
        var out: [SnapshotChange] = []
        func key(_ code: UInt16) -> String {
            let main = QMKKeycode.label(code, custom: n.customKeycodes).main
            return main.isEmpty ? "none" : main
        }
        if (a.layers, a.rows, a.cols) != (b.layers, b.rows, b.cols) {
            out.append(SnapshotChange(area: "Keys", text: "The keyboard's shape changed (\(a.layers) layers of \(a.rows)×\(a.cols), now \(b.layers) of \(b.rows)×\(b.cols)), so its keys cannot be compared."))
        } else {
            let per = a.rows * a.cols
            for i in 0..<min(a.codes.count, b.codes.count) where a.codes[i] != b.codes[i] {
                let layer = i / max(per, 1), position = i % max(per, 1)
                out.append(SnapshotChange(area: "Keys", text: "Layer \(layer), row \(position / max(a.cols, 1)), column \(position % max(a.cols, 1)): \(key(a.codes[i])) → \(key(b.codes[i]))"))
            }
        }
        if let na = a.nativeActions, let nb = b.nativeActions { out += nativeChanges(na, nb) }
        if let ea = a.encoders, let eb = b.encoders, ea.count == eb.count, a.layers > 0 {
            let perKnob = a.layers * 2
            for i in 0..<ea.count where ea[i] != eb[i] {
                let knob = i / perKnob, layer = (i % perKnob) / 2, turn = i % 2 == 0 ? "left" : "right"
                out.append(SnapshotChange(area: "Knob", text: "Layer \(layer), knob \(knob + 1) turn \(turn): \(key(ea[i])) → \(key(eb[i]))"))
            }
        }
        if a.macros != b.macros {
            let count = max(a.macroCount, b.macroCount)
            let old = VIAMacros.decode([UInt8](a.macros ?? Data()), count: count), new = VIAMacros.decode([UInt8](b.macros ?? Data()), count: count)
            for i in 0..<count where old[i] != new[i] {
                out.append(SnapshotChange(area: "Macros", text: "Macro \(i) changed (\(VIAMacros.size(of: old[i]) ?? 0) → \(VIAMacros.size(of: new[i]) ?? 0) bytes)"))
            }
            if out.last?.area != "Macros" { out.append(SnapshotChange(area: "Macros", text: "The macro memory changed")) }
        }
        for name in Set(a.menuValues.keys).union(b.menuValues.keys).sorted() where a.menuValues[name] != b.menuValues[name] {
            let title = n.menuTitles[name] ?? name.replacingOccurrences(of: "id_", with: "")
            out.append(SnapshotChange(area: "Lighting & settings", text: "\(title): \(a.menuValues[name].map(String.init) ?? "unknown") → \(b.menuValues[name].map(String.init) ?? "unknown")"))
        }
        if a.layoutOptions != b.layoutOptions { out.append(SnapshotChange(area: "Layout", text: "Layout choices \(a.layoutOptions) → \(b.layoutOptions)")) }
        if a.keychron != b.keychron, let ka = a.keychron, let kb = b.keychron {
            if ka.debounceType != kb.debounceType || ka.debounceMilliseconds != kb.debounceMilliseconds {
                out.append(SnapshotChange(area: "Keychron", text: "Debounce: \(debounce(ka)) → \(debounce(kb))"))
            }
            if ka.snapClicks != kb.snapClicks { out.append(SnapshotChange(area: "Keychron", text: "Snap click pairs changed")) }
            if ka.backlightSeconds != kb.backlightSeconds || ka.sleepSeconds != kb.sleepSeconds {
                out.append(SnapshotChange(area: "Keychron", text: "Wireless power saving: backlight \(ka.backlightSeconds.map { "\($0) s" } ?? "unknown"), sleep \(ka.sleepSeconds.map { "\($0) s" } ?? "unknown") → backlight \(kb.backlightSeconds.map { "\($0) s" } ?? "unknown"), sleep \(kb.sleepSeconds.map { "\($0) s" } ?? "unknown")"))
            }
        }
        return out
    }

    /// Native key actions that differ, as words ("Layer 0, row 1, column 2: Native A -> Universal ,").
    private static func nativeChanges(_ a: [NativeActionBackup], _ b: [NativeActionBackup]) -> [SnapshotChange] {
        func name(_ e: NativeActionBackup?) -> String { e.map { $0.action.title() } ?? "a normal key" }
        let before = Dictionary(a.map { ($0.position, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(b.map { ($0.position, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [SnapshotChange] = []
        for position in Set(before.keys).union(after.keys).sorted(by: { ($0.layer, $0.row, $0.col) < ($1.layer, $1.row, $1.col) }) where before[position]?.hex != after[position]?.hex {
            out.append(SnapshotChange(area: "Native actions", text: "Layer \(position.layer), row \(position.row), column \(position.col): \(name(before[position])) → \(name(after[position]))"))
        }
        return out
    }

    private static func debounce(_ k: KeychronSnapshot) -> String {
        guard let type = k.debounceType, let ms = k.debounceMilliseconds else { return "unknown" }
        return "\(Keychron.DebounceType(rawValue: UInt8(clamping: type))?.label ?? "type \(type)"), \(ms) ms"
    }

    // MARK: Mouse

    private static let settingTitles: [String: String] = [
        "dpi": "Resolution (DPI)", "wheelMode": "Wheel mode", "smartShift": "SmartShift", "smartShiftThreshold": "SmartShift threshold",
        "scrollForce": "Scroll force",
        "invertScroll": "Invert scroll", "invertThumbWheel": "Invert thumb wheel", "hapticsEnabled": "Haptics", "hapticLevel": "Haptic strength",
        "hapticPowerSave": "Haptics battery saving", "panelPress": "Panel press",
        "reportRate": "Report rate", "liftOffDistance": "Lift-off distance", "triggerActuation": "Click actuation", "triggerRapid": "Rapid trigger",
        "triggerHaptics": "Click haptics", "runOnMouse": "Run on the mouse", "reverseVerticalScroll": "Reverse vertical scroll",
        "reverseHorizontalScroll": "Reverse horizontal scroll", "cpiStages": "Resolution stages", "scrollDirection": "Scroll direction",
    ]

    private static func mouse(_ a: MouseState, _ b: MouseState, _ n: Naming) -> [SnapshotChange] {
        var out: [SnapshotChange] = []
        for change in flatDifferences(a.settings, b.settings) {
            out.append(SnapshotChange(area: "Settings", text: "\(settingTitles[change.path] ?? humanise(change.path)): \(change.old) → \(change.new)"))
        }
        for change in flatDifferences(a.overrides, b.overrides) {
            out.append(SnapshotChange(area: "Pointer and scroll", text: "\(humanise(change.path)): \(change.old) → \(change.new)"))
        }
        func scope(_ p: BindingProfile) -> String { p.appName ?? p.app ?? "All apps" }
        let oldProfiles = Dictionary(a.profiles.map { ($0.app ?? "", $0) }, uniquingKeysWith: { first, _ in first })
        let newProfiles = Dictionary(b.profiles.map { ($0.app ?? "", $0) }, uniquingKeysWith: { first, _ in first })
        for app in Set(oldProfiles.keys).union(newProfiles.keys).sorted() {
            let old = oldProfiles[app], new = newProfiles[app]
            let name = (new ?? old).map(scope) ?? "All apps"
            func map(_ p: BindingProfile?) -> [Trigger: ButtonBinding] { Dictionary((p?.bindings ?? []).map { ($0.trigger, $0) }, uniquingKeysWith: { first, _ in first }) }
            let ob = map(old), nb = map(new)
            for trigger in Set(ob.keys).union(nb.keys).sorted(by: { ($0.kind.rawValue, $0.value) < ($1.kind.rawValue, $1.value) }) where ob[trigger]?.action != nb[trigger]?.action {
                let button = n.trigger(trigger)
                switch (ob[trigger], nb[trigger]) {
                case (nil, let new?): out.append(SnapshotChange(area: "Buttons", text: "\(name) · \(button): set to \(describe(new.action))"))
                case (let old?, nil): out.append(SnapshotChange(area: "Buttons", text: "\(name) · \(button): removed (was \(describe(old.action)))"))
                case (let old?, let new?): out.append(SnapshotChange(area: "Buttons", text: "\(name) · \(button): \(describe(old.action)) → \(describe(new.action))"))
                default: break
                }
            }
        }
        return out
    }

    /// An action in a few words. Typed text and shell commands are not repeated, since they can hold secrets.
    public static func describe(_ action: ActionSpec) -> String {
        if let preset = action.preset, !preset.isEmpty, case let title = ActionCatalog.title(for: preset), !title.isEmpty { return title }
        switch action.kind {
        case .shortcut: return "a keyboard shortcut"
        case .typeText: return "type text"
        case .shell: return "run a command"
        case .launch: return "open " + (action.target.map { URL(string: $0)?.host ?? ($0 as NSString).lastPathComponent } ?? "something")
        case .system: return action.systemAction ?? "a system action"
        case .media: return action.mediaKey ?? "a media key"
        case .mouseClick: return "a mouse click"
        case .none: return "nothing"
        case .passthrough: return "the button's normal action"
        case .ring: return (action.ring ?? .optionsPlusDefaults).summary      // a count only: what a slot types or runs is not repeated
        default: return action.kind.rawValue
        }
    }

    private struct FlatChange { let path: String; let old: String; let new: String }

    /// The leaf values that differ between two Codable values, by name.
    private static func flatDifferences<T: Encodable>(_ a: T?, _ b: T?) -> [FlatChange] {
        func flat(_ value: T?) -> [String: String] {
            guard let value, let data = try? JSONEncoder().encode(value), let object = try? JSONSerialization.jsonObject(with: data) else { return [:] }
            var out: [String: String] = [:]
            func walk(_ any: Any, _ path: String) {
                if let dict = any as? [String: Any] { for (k, v) in dict { walk(v, path.isEmpty ? k : path + "." + k) } }
                else if let array = any as? [Any] { out[path] = array.map { "\($0)" }.joined(separator: ", ") }
                else if let number = any as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { out[path] = number.boolValue ? "on" : "off" }
                else { out[path] = "\(any)" }
            }
            walk(object, "")
            return out
        }
        let fa = flat(a), fb = flat(b)
        return Set(fa.keys).union(fb.keys).sorted().compactMap { k in
            fa[k] == fb[k] ? nil : FlatChange(path: k, old: fa[k] ?? "not set", new: fb[k] ?? "not set")
        }
    }

    private static func humanise(_ path: String) -> String {
        let spaced = path.replacingOccurrences(of: ".", with: " · ").unicodeScalars.reduce(into: "") { result, s in
            if CharacterSet.uppercaseLetters.contains(s), !result.isEmpty, result.last != " " { result += " " }
            result.unicodeScalars.append(s)
        }
        return spaced.prefix(1).uppercased() + spaced.dropFirst().lowercased()
    }
}
