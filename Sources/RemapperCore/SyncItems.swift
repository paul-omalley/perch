import Foundation

/// A keyboard as sync and backups carry it: its keys, knobs, lighting and settings. Never its macros, which can hold
/// passwords (a backup can include them, but only inside a passphrase-protected file).
public struct KeyboardSyncState: Codable, Equatable, Sendable {
    public var name: String
    public var vendorID: Int
    public var productID: Int
    public var protocolVersion: Int
    public var layers: Int
    public var rows: Int
    public var cols: Int
    public var codes: [UInt16]
    public var layoutOptions: [Int]
    public var encoders: [UInt16]?
    public var menuValues: [String: Int]
    public var keychron: KeychronSnapshot?
    /// RMK native key actions, where the keyboard has them (see `KeyboardState.nativeActions`). Absent in older backups.
    public var nativeActions: [NativeActionBackup]?

    public init(name: String, state: KeyboardState) {
        self.name = name; vendorID = state.vendorID; productID = state.productID; protocolVersion = state.protocolVersion
        layers = state.layers; rows = state.rows; cols = state.cols; codes = state.codes; layoutOptions = state.layoutOptions
        encoders = state.encoders; menuValues = state.menuValues; keychron = state.keychron; nativeActions = state.nativeActions
    }

    /// As a snapshot state (without macros), for comparing and restoring.
    public func state(macros: Data? = nil, macroCount: Int = 0) -> KeyboardState {
        KeyboardState(vendorID: vendorID, productID: productID, protocolVersion: protocolVersion, layers: layers, rows: rows, cols: cols, codes: codes,
                      layoutOptions: layoutOptions, macroCount: macroCount, macros: macros, encoders: encoders, menuValues: menuValues, keychron: keychron,
                      nativeActions: nativeActions)
    }
}

/// What of a registered device travels: how it is named. Its ids, photo, pin positions and where it was learned from stay on each Mac,
/// so two Macs that differ in those never keep overwriting each other.
public struct RegistryItem: Codable, Equatable, Sendable {
    public var name: String
    public var maker: String
    public var buttonNames: [String]
    public init(name: String, maker: String, buttonNames: [String]) { self.name = name; self.maker = maker; self.buttonNames = buttonNames }
}

/// Perch's settings broken into named items: the unit that sync merges and a backup lists. One item is a device's settings, one
/// app profile, one keyboard, and so on, so two Macs that changed different things merge without asking.
///
/// What is left out, and why: whether the app starts at login, the permissions it holds and window positions (each Mac's own);
/// the key-use counts and battery history (measurements of this Mac's use); photos and pin positions (files that live on one Mac);
/// history snapshots (they would grow without limit); audio device lists (the hidden and muted lists name devices by UID, which is per machine); and the sync password.
public enum SyncItems {
    public static let globalKeys = ["global/gate", "global/effects", "global/pointerSpeed", "global/scroll", "global/bindings", "global/macros", "global/modifierBindings", "global/ring", "global/sharedWheel", "global/keystrokes", "global/keepAwake", "global/desktop", "global/mirror", "global/pointerTools", "global/windowTools", "global/workspaces", "global/scenes", "global/zoomTools", "global/teleprompter", "global/talkTimer", "global/deskKvm", "global/cheatSheet", "global/home", "global/hyperKey"]

    public static func profileKey(_ p: BindingProfile) -> String { "profile/\(p.device?.rawValue ?? "any")/\(p.app ?? "any")" }

    /// Everything Perch holds that can travel, as items.
    public static func items(config: AppConfig, registry: [String: DeviceTraits], keyboards: [String: KeyboardSyncState]) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        func put(_ key: String, _ value: some Encodable) { if let v = try? JSONValue.of(value) { out[key] = v } }
        put("global/gate", config.gate); put("global/effects", config.effects); put("global/pointerSpeed", config.pointerSpeed)
        put("global/scroll", config.scroll); put("global/bindings", config.bindings); put("global/ring", config.ring); put("global/sharedWheel", config.sharedWheel); put("global/keystrokes", config.keystrokes); put("global/keepAwake", config.keepAwake); put("global/desktop", config.desktop); put("global/mirror", config.mirror); put("global/pointerTools", config.pointerTools); put("global/windowTools", config.windowTools); put("global/workspaces", config.workspaces); put("global/scenes", config.scenes); put("global/zoomTools", config.zoomTools); put("global/teleprompter", config.teleprompter); put("global/talkTimer", config.talkTimer); put("global/deskKvm", config.deskKvm); put("global/cheatSheet", config.cheatSheet); put("global/home", config.home); put("global/hyperKey", config.hyperKey)
        // Macros travel with the settings in the clear, the way the plain "Type some text" action does, so a backup or a sync holds
        // whatever text they type. They are never put in a backup's sealed section, which is for keyboard macros.
        put("global/macros", config.macroList)
        put("global/modifierBindings", config.modifierBindings ?? [])
        for (id, s) in config.deviceSettings where !s.isEmpty { put("device/\(id)/settings", s) }
        for (id, o) in config.deviceOverrides where !o.isEmpty { put("device/\(id)/overrides", o) }
        for p in config.profiles { put(profileKey(p), p) }
        for (id, t) in registry { put("registry/\(id)", RegistryItem(name: t.name, maker: t.maker, buttonNames: t.buttonNames)) }
        for (id, k) in keyboards { put("keyboard/\(id)", k) }
        return out
    }

    /// Replace the synced parts of `config` with `items`. A global item that is missing is left as it is; a device or profile item
    /// that is missing has been removed by the other side, so it is removed here too.
    public static func apply(_ items: [String: JSONValue], to config: inout AppConfig) {
        func read<T: Decodable>(_ key: String, _ type: T.Type) -> T? { items[key].flatMap { try? $0.decoded(T.self) } }
        if let v = read("global/gate", GateConfig.self) { config.gate = v }
        if let v = read("global/effects", EffectSettings.self) { config.effects = v }
        if let v = read("global/pointerSpeed", PointerSpeedSettings.self) { config.pointerSpeed = v }
        if let v = read("global/scroll", ScrollSettings.self) { config.scroll = v }
        if let v = read("global/bindings", [ButtonBinding].self) { config.bindings = v }
        if let v = read("global/macros", [PerchMacro].self) { config.macroList = v }
        if let v = read("global/modifierBindings", [ModifierBinding].self) { config.modifierBindings = v.isEmpty ? nil : v }
        if let v = read("global/ring", RingSettings.self) { config.ring = v }
        if let v = read("global/sharedWheel", SharedWheelSettings.self) { config.sharedWheel = v }
        if let v = read("global/keystrokes", KeystrokeSettings.self) { config.keystrokes = v }
        if let v = read("global/keepAwake", KeepAwakeSettings.self) { config.keepAwake = v }
        if let v = read("global/desktop", DesktopSettings.self) { config.desktop = v }
        if let v = read("global/mirror", MirrorSettings.self) { config.mirror = v }
        if let v = read("global/pointerTools", PointerToolsSettings.self) { config.pointerTools = v }
        if let v = read("global/windowTools", WindowToolsSettings.self) { config.windowTools = v }
        if let v = read("global/workspaces", [Workspace].self) { config.workspaces = v }
        if let v = read("global/scenes", [PerchScene].self) { config.scenes = v }
        if let v = read("global/zoomTools", ZoomToolsSettings.self) { config.zoomTools = v }
        if let v = read("global/teleprompter", TeleprompterSettings.self) { config.teleprompter = v }
        if let v = read("global/talkTimer", TalkTimerSettings.self) { config.talkTimer = v }
        if let v = read("global/deskKvm", DeskKvmSettings.self) { config.deskKvm = v }
        if let v = read("global/cheatSheet", CheatSheetSettings.self) { config.cheatSheet = v }
        if let v = read("global/home", HomeSettings.self) { config.home = v }
        if let v = read("global/hyperKey", HyperKeySettings.self) { config.hyperKey = v }
        var settings: [String: DeviceSettings] = [:], overrides: [String: DeviceOverrides] = [:], profiles: [BindingProfile] = []
        for (key, value) in items.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: "/", maxSplits: 2).map(String.init)
            if parts.count == 3, parts[0] == "device" {
                if parts[2] == "settings", let v = try? value.decoded(DeviceSettings.self) { settings[parts[1]] = v }
                if parts[2] == "overrides", let v = try? value.decoded(DeviceOverrides.self) { overrides[parts[1]] = v }
            } else if parts.first == "profile", let v = try? value.decoded(BindingProfile.self) { profiles.append(v) }
        }
        config.deviceSettings = settings; config.deviceOverrides = overrides; config.profiles = profiles
    }

    public static func registry(from items: [String: JSONValue]) -> [String: RegistryItem] {
        var out: [String: RegistryItem] = [:]
        for (key, value) in items where key.hasPrefix("registry/") {
            if let t = try? value.decoded(RegistryItem.self) { out[String(key.dropFirst("registry/".count))] = t }
        }
        return out
    }

    public static func keyboards(from items: [String: JSONValue]) -> [String: KeyboardSyncState] {
        var out: [String: KeyboardSyncState] = [:]
        for (key, value) in items where key.hasPrefix("keyboard/") {
            if let k = try? value.decoded(KeyboardSyncState.self) { out[String(key.dropFirst("keyboard/".count))] = k }
        }
        return out
    }

    /// An item's name in words, for a conflict or a preview. `deviceName` turns a device id into its name.
    public static func title(_ key: String, deviceName: (String) -> String) -> String {
        let parts = key.split(separator: "/", maxSplits: 2).map(String.init)
        switch parts.first {
        case "global":
            switch parts.dropFirst().first {
            case "gate": return "Effect activation (all mice)"
            case "effects": return "Effects (all mice)"
            case "pointerSpeed": return "Slow pointer (all mice)"
            case "scroll": return "Scroll mode (all mice)"
            case "macros": return "Macros (all devices)"
            case "modifierBindings": return "Buttons with modifier keys"
            case "ring": return "Cursor ring and magnifier"
            case "sharedWheel": return "Wheel and smooth scrolling (all mice)"
            case "keystrokes": return "Keystrokes"
            case "keepAwake": return "Keep Awake"
            case "desktop": return "Hide Desktop and Focus Dim"
            case "mirror": return "Mirror"
            case "pointerTools": return "Pointer tools (wrap, auto hide, find my pointer, Mouse Jump)"
            case "windowTools": return "Always On Top"
            case "workspaces": return "Workspaces"
            case "scenes": return "Scenes"
            case "zoomTools": return "Zoom and Draw"
            case "teleprompter": return "Teleprompter"
            case "home": return "Home (quick actions)"
            case "hyperKey": return "Hyper key"
            default: return "Shared button settings"
            }
        case "device":
            let name = parts.count > 1 ? deviceName(parts[1]) : "A device"
            return parts.last == "overrides" ? "\(name): pointer and scroll" : "\(name): settings"
        case "profile":
            let name = parts.count > 1 && parts[1] != "any" ? deviceName(parts[1]) : "all mice"
            let app = parts.count > 2 && parts[2] != "any" ? parts[2] : "every app"
            return "Buttons for \(name) in \(app)"
        case "registry": return "\(parts.count > 1 ? deviceName(parts[1]) : "A device") (its name and details)"
        case "keyboard": return "\(parts.count > 1 ? deviceName(parts[1]) : "A keyboard") (keys, knobs and lighting)"
        default: return key
        }
    }
}
