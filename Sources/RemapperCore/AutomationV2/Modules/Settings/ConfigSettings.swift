import Foundation

/// Reads and writes the settings that live in `config.json`, on an `AppConfig` value (no store, no screen, so it is tested). The key `<section>.<field>` is the
/// path of the field in the section's JSON; `device.<field>` is a field of `deviceSettings[<device>]`; a key whose scope is `device` with `inheritsGlobal`
/// (gate, effects, pointerSpeed, scroll) reads and writes the mouse's own copy in `deviceOverrides[<device>]` when a device is given.
/// A write decodes the changed section through the model's own tolerant decoder, so a value goes through exactly the types the app saves.
public enum ConfigSettings {
    /// The sections that are stored in `config.json` as one struct each (the computer section is not).
    public static let sections = ["gate", "pointerSpeed", "scroll", "effects", "ring", "sharedWheel", "keystrokes", "keepAwake", "desktop", "mirror", "audio", "hyperKey", "pointerTools", "windowTools", "zoomTools", "teleprompter", "device"]

    static func json<T: Encodable>(_ v: T) -> JSONValue { (try? JSONValue.of(v)) ?? [:] }

    /// The JSON of one section, and whether it is the device's own copy (always true when no device is asked for).
    public static func readSection(_ c: AppConfig, _ section: String, device: String?) -> (json: JSONValue, own: Bool)? {
        func over<T: Encodable>(_ shared: T, _ own: T?) -> (JSONValue, Bool) {
            if device == nil { return (json(shared), true) }
            return (json(own ?? shared), own != nil)
        }
        let o = device.flatMap { c.deviceOverrides[$0] }
        switch section {
        case "gate": return over(c.gate, o?.gate)
        case "pointerSpeed": return over(c.pointerSpeed, o?.pointerSpeed)
        case "scroll": return over(c.scroll, o?.scroll)
        case "effects": return over(c.effects, o?.effects)
        case "ring": return (json(c.ring), true)
        case "sharedWheel": return (json(c.sharedWheel), true)
        case "keystrokes": return (json(c.keystrokes), true)
        case "keepAwake": return (json(c.keepAwake), true)
        case "desktop": return (json(c.desktop), true)
        case "mirror": return (json(c.mirror), true)
        case "audio": return (json(c.audio), true)
        case "hyperKey": return (json(c.hyperKey), true)
        case "pointerTools": return (json(c.pointerTools), true)
        case "windowTools": return (json(c.windowTools), true)
        case "zoomTools": return (json(c.zoomTools), true)
        case "teleprompter": return (json(c.teleprompter), true)
        case "device":
            guard let device else { return nil }
            let own = c.deviceSettings[device]
            return (json(own ?? DeviceSettings()), own != nil)
        default: return nil
        }
    }

    /// Puts a section's JSON back through the model's decoder. A mouse's own copy is created on its first write.
    static func setSection(_ c: inout AppConfig, _ section: String, device: String?, _ j: JSONValue) throws {
        func over<T: Decodable>(_ type: T.Type, shared: WritableKeyPath<AppConfig, T>, own: WritableKeyPath<DeviceOverrides, T?>) throws {
            let v: T = try j.decoded()
            if let device { var o = c.deviceOverrides[device] ?? DeviceOverrides(); o[keyPath: own] = v; c.deviceOverrides[device] = o } else { c[keyPath: shared] = v }
        }
        switch section {
        case "gate": try over(GateConfig.self, shared: \.gate, own: \.gate)
        case "pointerSpeed": try over(PointerSpeedSettings.self, shared: \.pointerSpeed, own: \.pointerSpeed)
        case "scroll": try over(ScrollSettings.self, shared: \.scroll, own: \.scroll)
        case "effects": try over(EffectSettings.self, shared: \.effects, own: \.effects)
        case "ring": c.ring = try j.decoded()
        case "sharedWheel":
            var v: SharedWheelSettings = try j.decoded()
            // Callers store nil rather than an all-default momentum (as the app does).
            if v.momentum == MomentumSettings() { v.momentum = nil }
            // And nil rather than false for the trackpad switch.
            if v.momentumOnTrackpad == false { v.momentumOnTrackpad = nil }
            c.sharedWheel = v
        case "keystrokes": c.keystrokes = try j.decoded()
        case "keepAwake": c.keepAwake = try j.decoded()
        case "desktop": c.desktop = try j.decoded()
        case "mirror": c.mirror = try j.decoded()
        case "audio": c.audio = try j.decoded()
        case "hyperKey": c.hyperKey = try j.decoded()
        case "pointerTools": c.pointerTools = try j.decoded()
        case "windowTools": c.windowTools = try j.decoded()
        case "zoomTools": c.zoomTools = try j.decoded()
        case "teleprompter": c.teleprompter = try j.decoded()
        case "device":
            guard let device else { throw Failure.invalidSetting("A device is needed.") }
            var v: DeviceSettings = try j.decoded()
            // An all-default momentum is stored as nil, unless a mouse would then inherit a shared one that is not the defaults.
            if v.momentum == MomentumSettings(), inheritedMomentum(c, device: device) == MomentumSettings() { v.momentum = nil }
            if v.isEmpty { c.deviceSettings.removeValue(forKey: device) } else { c.deviceSettings[device] = v }
        default: throw Failure.invalidSetting("There is no section \(section).")
        }
    }

    /// What a device's momentum is when it has none of its own: the shared wheel default for a mouse, nothing (all off) for the trackpad.
    static func inheritedMomentum(_ c: AppConfig, device: String) -> MomentumSettings {
        let kind = DeviceKind(device)
        return (kind.isTrackpad ? nil : c.sharedWheel.momentum) ?? MomentumSettings()
    }

    /// The struct a missing nested object starts from (a mouse with no smooth scrolling settings yet, a trackpad with the usual ones).
    static func nestedDefault(_ name: String) -> JSONValue {
        switch name {
        case "smoothScroll": return json(SmoothScrollSettings())
        case "trackpad": return json(TrackpadGestureSettings())
        case "momentum": return json(MomentumSettings())
        default: return [:]
        }
    }

    /// The three sliders and the preset of a momentum group are one level down in the JSON (`momentum.cursor.tuning.glide`), but the key is flat
    /// (`device.momentum.cursor.glide`), so the path steps through `tuning`.
    static let momentumTuningFields: Set<String> = ["preset", "glide", "firmness", "sensitivity"]

    static func path(_ d: SettingDescriptor) -> [String] {
        var p = Array(d.key.split(separator: ".").dropFirst().map(String.init))
        if let i = p.firstIndex(of: "momentum"), p.count == i + 3, ["cursor", "scroll"].contains(p[i + 1]), momentumTuningFields.contains(p[i + 2]) { p.insert("tuning", at: i + 2) }
        return p
    }

    // MARK: Reading

    public static func read(_ d: SettingDescriptor, in c: AppConfig, device: String?) -> SettingReading {
        let dev = d.takesDevice ? device : nil
        guard let (section, own) = readSection(c, d.section, device: dev) else { return SettingReading(value: d.defaultValue, isOwn: false) }
        var cur: JSONValue? = section
        // A device with no momentum of its own reads what it inherits (the shared wheel default for a mouse), as the app does.
        if d.section == "device", let dev, path(d).first == "momentum", section["momentum"] == nil { cur = ["momentum": json(inheritedMomentum(c, device: dev))] }
        for p in path(d) { cur = cur?[p] }
        var v = cur ?? d.defaultValue
        if d.type == .color, let col = SettingValidation.Colour(json: v) { v = .string(col.hex) }
        return SettingReading(value: v, isOwn: own)
    }

    // MARK: Writing

    private static func setting(_ j: JSONValue, _ path: ArraySlice<String>, to value: JSONValue?) -> JSONValue {
        guard let first = path.first else { return value ?? .null }
        var o = j.asObject ?? [:]
        if path.count == 1 { o[first] = value }
        else { o[first] = setting(o[first]?.asObject != nil ? o[first]! : nestedDefault(first), path.dropFirst(), to: value) }
        return .object(o)
    }

    /// Equal as the API says them: colours by their hex, numbers by value.
    public static func same(_ a: JSONValue, _ b: JSONValue) -> Bool {
        if case .number(let x) = a, case .number(let y) = b { return abs(x - y) < 1e-9 }
        return a == b
    }

    /// Applies every change, in order, to a copy: the caller assigns the result in one go. Returns what each was and became.
    public static func apply(_ changes: [(descriptor: SettingDescriptor, ref: SettingRef, value: JSONValue)], to config: inout AppConfig) throws -> [SettingApplied] {
        var out: [SettingApplied] = []
        for ch in changes {
            let d = ch.descriptor
            let dev = d.takesDevice ? ch.ref.device : nil
            let before = read(d, in: config, device: dev)
            // What goes in: a colour as its parts, an unset value as nothing, a reset of a non-nullable key as its default.
            var target = ch.value
            if target.isNull && !d.isNullable { target = d.defaultValue }
            // A mouse's own copy that is reset takes the shared value.
            let resetToShared = ch.value.isNull && d.inheritsGlobal && dev != nil
            if resetToShared { target = read(d, in: config, device: nil).value }
            let needsWrite = resetToShared ? before.isOwn : (!same(before.value, target) || (dev != nil && d.inheritsGlobal && !before.isOwn))
            if needsWrite {
                guard var (section, _) = readSection(config, d.section, device: dev) else { throw Failure.invalidSetting("There is no section \(d.section).") }
                var stored: JSONValue? = target
                if d.type == .color, let hex = target.asString, let col = SettingValidation.Colour(hex: hex) { stored = col.json }
                if target.isNull { stored = nil }
                // A device's first momentum write starts from what it inherits, so a mouse keeps the shared choices it did not touch.
                if d.section == "device", let dev, path(d).first == "momentum", section["momentum"] == nil, var o = section.asObject {
                    o["momentum"] = json(inheritedMomentum(config, device: dev)); section = .object(o)
                }
                section = setting(section, path(d)[...], to: stored)
                do { try setSection(&config, d.section, device: dev, section) } catch let f as Failure { throw f } catch { throw Failure.invalidSetting("\(d.key) could not be stored.") }
                if resetToShared { collapse(&config, d.section, device: dev) }
            }
            let after = read(d, in: config, device: dev)
            // The decoder is tolerant and would drop what it cannot read: say so rather than report a value that did not stick.
            if !same(after.value, target) && !(target.isNull && after.value.isNull) {
                throw Failure.invalidSetting("\(d.key) could not be stored as \(target.jsonText).")
            }
            out.append(SettingApplied(ref: ch.ref, previous: before.value, value: after.value, changed: !same(before.value, after.value)))
        }
        return out
    }

    /// The canonical keys whose value differs between two configs (what `setting.changed` lists): the shared values, a mouse's own copy of the shared sections, and
    /// each device's own settings. Works a section at a time, so a slider drag costs a few small encodes.
    public static func changedKeys(old: AppConfig, new: AppConfig, registry: SettingsRegistry = .standard) -> [String] {
        var out = Set<String>()
        let devices = Set(old.deviceSettings.keys).union(new.deviceSettings.keys).union(old.deviceOverrides.keys).union(new.deviceOverrides.keys)
        for section in sections {
            let rows = registry.keys(inSection: section).filter { $0.scopeKind != .computer }
            guard !rows.isEmpty else { continue }
            var scopes: [String?] = section == "device" ? Array(devices) : [nil]
            if rows.contains(where: { $0.inheritsGlobal && section != "device" }) { scopes += Array(devices) as [String?] }
            for dev in scopes {
                let a = readSection(old, section, device: dev), b = readSection(new, section, device: dev)
                if a?.json == b?.json { continue }
                for d in rows where dev == nil || d.takesDevice {
                    var x: JSONValue? = a?.json, y: JSONValue? = b?.json
                    for p in path(d) { x = x?[p]; y = y?[p] }
                    if x != y { out.insert(d.key) }
                }
            }
        }
        return out.sorted()
    }

    /// A mouse whose own copy equals the shared one has no use for it: drop it (and the whole record when nothing else is in it).
    static func collapse(_ c: inout AppConfig, _ section: String, device: String?) {
        guard let device, var o = c.deviceOverrides[device] else { return }
        switch section {
        case "gate": if o.gate == c.gate { o.gate = nil }
        case "pointerSpeed": if o.pointerSpeed == c.pointerSpeed { o.pointerSpeed = nil }
        case "scroll": if o.scroll == c.scroll { o.scroll = nil }
        case "effects": if o.effects == c.effects { o.effects = nil }
        default: return
        }
        if o.isEmpty { c.deviceOverrides.removeValue(forKey: device) } else { c.deviceOverrides[device] = o }
    }
}

extension Failure {
    /// A setting that cannot be stored (the decoder dropped it): a bug, never a user mistake.
    static func invalidSetting(_ message: String) -> Failure { Failure(.internal, message) }
}
