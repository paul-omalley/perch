import XCTest
@testable import RemapperCore

/// The settings registry against the real model (docs/cli-api-v2.md section 8.1): the table matches its fragments, every field of the config structs has a descriptor
/// or a reason it has none, every default is the model's, every range sits inside what the model's `clamped` allows, and the tiers follow the rules.
final class SettingsRegistryTests: XCTestCase {
    static let registry = SettingsRegistry.standard
    static let dir = RepoRoot.url.appendingPathComponent("docs/schemas/settings")

    static func fragments() -> [JSONValue] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".json") && !$0.hasPrefix("_") }.sorted()
        return names.flatMap { name in (try? Data(contentsOf: dir.appendingPathComponent(name))).flatMap { JSONValue.parse($0)?.asArray } ?? [] }
    }

    static func excluded() -> [String: String] {
        let rows = (try? Data(contentsOf: dir.appendingPathComponent("_excluded.json"))).flatMap { JSONValue.parse($0)?.asArray } ?? []
        var out: [String: String] = [:]
        for r in rows { if let p = r["path"]?.asString { out[p] = r["reason"]?.asString ?? "" } }
        return out
    }

    // MARK: The table

    func testEmbeddedTableIsTheMergeOfTheFragments() throws {
        let fromFiles = Dictionary(uniqueKeysWithValues: Self.fragments().compactMap { f in f["key"]?.asString.map { ($0, f) } })
        let embedded = try XCTUnwrap(JSONValue.parse(SettingsTableData.json)?.asArray)
        let fromTable = Dictionary(uniqueKeysWithValues: embedded.compactMap { f in f["key"]?.asString.map { ($0, f) } })
        XCTAssertEqual(Set(fromFiles.keys), Set(fromTable.keys), "run tools/gen_settings_tables.py")
        for (k, v) in fromFiles { XCTAssertEqual(fromTable[k], v, "\(k) differs: run tools/gen_settings_tables.py") }
        XCTAssertEqual(Self.registry.descriptors.count, fromFiles.count, "an entry of the table could not be read")
        XCTAssertGreaterThan(fromFiles.count, 200)
    }

    func testEveryDescriptorIsWellFormed() {
        for d in Self.registry.descriptors {
            XCTAssertFalse(d.summary.isEmpty, d.key)
            XCTAssertFalse(d.summary.contains("\u{2014}"), "\(d.key): an em dash")
            XCTAssertTrue(d.key.hasPrefix(d.section + "."), d.key)
            if d.type == .enum { XCTAssertFalse(d.enumValues.isEmpty, d.key) }
            if d.type == .list { XCTAssertNotNil(d.itemType, d.key) }
            if !d.secret && !d.isNullable { if case .failure(let p) = SettingValidation.check(d, d.defaultValue) { XCTFail("\(d.key): its default is not allowed: \(p.first?["message"]?.asString ?? "")") } }
            if let lo = d.min, let hi = d.max { XCTAssertLessThanOrEqual(lo, hi, d.key) }
            XCTAssertEqual(d.scopeKind == .computer, d.section == "computer", d.key)
        }
    }

    func testTierRules() {
        for d in Self.registry.descriptors {
            if d.isHardwareWrite || d.secret || d.readOnly || d.effects.contains("moves-data-off-machine") || d.effects.contains("changes-what-runs") { XCTAssertEqual(d.tier, .guarded, d.key) }
            if d.key.hasSuffix("KeyCode") || d.key.hasSuffix("Modifiers") { XCTAssertEqual(d.tier, .guarded, "\(d.key): a hotkey runs a command") }
            if ["computer.sync.", "computer.backup.", "computer.automation."].contains(where: { d.key.hasPrefix($0) }) { XCTAssertEqual(d.tier, .guarded, d.key) }
            XCTAssertNotEqual(d.tier, .destructive, "\(d.key): only the reset of everything is destructive")
            if d.secret { XCTAssertTrue(d.readOnly || d.key.hasPrefix("computer."), d.key); XCTAssertNil(JSONValue.parse(d.json.jsonText)?["default"], "\(d.key): a secret has no default") }
        }
        XCTAssertEqual(Self.registry.descriptors.filter(\.secret).map(\.key).sorted(),
                       ["computer.automation.token", "computer.backup.passphrase", "computer.sync.headers", "computer.sync.password"])
        XCTAssertEqual(Self.registry.descriptors.filter(\.readOnly).map(\.key).sorted(),
                       ["computer.automation.enabled", "computer.automation.links", "computer.automation.linksAny", "computer.automation.token"])
    }

    func testTheTenOriginalKeysAreAliasesAndSafe() throws {
        XCTAssertEqual(Automation.settings.count, 10)
        let canonical = ["scroll.direction": "sharedWheel.scrollDirection", "scroll.smooth": "sharedWheel.smoothScroll.enabled", "pointer.slowFactor": "pointerSpeed.factor",
                         "keep-awake.allowScreenSaver": "keepAwake.allowScreenSaver", "focus-dim.mode": "desktop.dimMode", "focus-dim.strength": "desktop.dimStrength",
                         "keystrokes.showKeys": "keystrokes.showKeys", "keystrokes.sound": "keystrokes.soundEnabled", "keystrokes.volume": "keystrokes.soundVolume",
                         "keystrokes.returnBell": "keystrokes.returnBell"]
        for s in Automation.settings {
            let d = try XCTUnwrap(Self.registry.find(s.key), s.key)
            XCTAssertEqual(d.key, canonical[s.key], s.key)
            XCTAssertEqual(d.tier, .safe, "\(s.key) stays safe for links")
            switch s.kind {
            case .bool: XCTAssertEqual(d.type, .bool, s.key)
            case .number(let r): XCTAssertLessThanOrEqual(d.min ?? -.infinity, r.lowerBound, s.key); XCTAssertGreaterThanOrEqual(d.max ?? .infinity, r.upperBound, s.key)
            case .choice(let list):
                for c in list {
                    let v = SettingValidation.legacyValue(forAlias: s.key, key: d.key, .string(c))
                    if case .failure = SettingValidation.check(d, v) { XCTFail("\(s.key): \(c) is not accepted by \(d.key)") }
                }
            }
        }
    }

    // MARK: The model

    /// The keys of every settable leaf of a struct, by mirror, so a field added later (even an optional that is nil) is seen.
    static func leaves(_ value: Any, prefix: String, nested: [String: Any], into out: inout Set<String>) {
        for child in Mirror(reflecting: value).children {
            guard let label = child.label else { continue }
            let key = prefix + "." + label
            // Momentum's sliders sit in `tuning` in the model, but their keys are flat (device.momentum.cursor.glide).
            if label == "tuning", let tuning = child.value as? MomentumTuning { leaves(tuning, prefix: prefix, nested: nested, into: &out); continue }
            // The teleprompter's hot keys are a dictionary by name; each name has a key code and modifiers (teleprompter.keys.show.keyCode).
            if key == "teleprompter.keys", child.value is [String: TeleprompterKey] {
                for name in TeleprompterSettings.keyNames { out.insert("\(key).\(name).keyCode"); out.insert("\(key).\(name).modifiers") }
                continue
            }
            if let inner = nested[key] { leaves(inner, prefix: key, nested: nested, into: &out) } else { out.insert(key) }
        }
    }

    static let modelSections: [(String, Any)] = [
        ("gate", GateConfig()), ("pointerSpeed", PointerSpeedSettings()), ("scroll", ScrollSettings()), ("effects", EffectSettings()), ("ring", RingSettings()),
        ("sharedWheel", SharedWheelSettings()), ("keystrokes", KeystrokeSettings()), ("keepAwake", KeepAwakeSettings()), ("desktop", DesktopSettings()),
        ("mirror", MirrorSettings()), ("audio", AudioSettings()), ("hyperKey", HyperKeySettings()), ("pointerTools", PointerToolsSettings()), ("windowTools", WindowToolsSettings()), ("zoomTools", ZoomToolsSettings()),
        ("teleprompter", TeleprompterSettings()), ("home", HomeSettings()), ("device", DeviceSettings()),
    ]
    static let nested: [String: Any] = ["teleprompter.cleaner": CleanerOptions(), "sharedWheel.smoothScroll": SmoothScrollSettings(), "device.smoothScroll": SmoothScrollSettings(), "device.trackpad": TrackpadGestureSettings(),
                                  "device.momentum": MomentumSettings(), "device.momentum.cursor": CursorMomentum(), "device.momentum.scroll": ScrollMomentum(),
                                  "sharedWheel.momentum": MomentumSettings(), "sharedWheel.momentum.cursor": CursorMomentum(), "sharedWheel.momentum.scroll": ScrollMomentum()]

    func testEveryFieldOfTheModelHasADescriptorOrAReason() {
        var model = Set<String>()
        for (name, value) in Self.modelSections { Self.leaves(value, prefix: name, nested: Self.nested, into: &model) }
        let excluded = Self.excluded()
        func isExcluded(_ key: String) -> Bool { excluded.keys.contains { key == $0 || key.hasPrefix($0 + ".") } }
        for key in model.sorted() {
            if let d = Self.registry.find(key), d.platforms.contains("mac") { continue }
            XCTAssertTrue(isExcluded(key), "\(key) is a field of the model with no descriptor in docs/schemas/settings and no reason in _excluded.json")
        }
        // The other way: every descriptor of the config names a real field.
        for d in Self.registry.descriptors where d.scopeKind != .computer && d.platforms.contains("mac") {
            XCTAssertTrue(model.contains(d.key), "\(d.key) is not a field of the Mac model")
        }
        for (path, reason) in excluded where !path.hasPrefix("computer.") { XCTAssertFalse(reason.isEmpty, path) }
    }

    func testTheTopLevelOfTheConfigIsAccountedFor() {
        let names = Set(Mirror(reflecting: AppConfig.default).children.compactMap(\.label))
        let known = Set(Self.modelSections.map(\.0)).union(["effects", "deviceSettings", "deviceOverrides"])
        let excluded = Set(Self.excluded().keys)
        for n in names { XCTAssertTrue(known.contains(n) || excluded.contains(n), "\(n) is a part of the config that settings neither describe nor exclude") }
        // A mouse's own copy covers exactly the four shared sections.
        XCTAssertEqual(Set(Mirror(reflecting: DeviceOverrides()).children.compactMap(\.label)), ["effects", "pointerSpeed", "scroll", "gate"])
        for s in ["effects", "pointerSpeed", "scroll", "gate"] { XCTAssertTrue(Self.registry.keys(inSection: s).allSatisfy { $0.inheritsGlobal && $0.takesDevice }, s) }
    }

    /// What the model itself holds for a key at its defaults, in the API's terms.
    static func modelDefault(_ d: SettingDescriptor) -> JSONValue {
        func json<T: Encodable>(_ v: T) -> JSONValue { (try? JSONValue.of(v)) ?? [:] }
        let base: JSONValue
        switch d.section {
        case "gate": base = json(GateConfig()); case "pointerSpeed": base = json(PointerSpeedSettings()); case "scroll": base = json(ScrollSettings())
        case "effects": base = json(EffectSettings()); case "ring": base = json(RingSettings()); case "sharedWheel": base = json(SharedWheelSettings())
        case "keystrokes": base = json(KeystrokeSettings()); case "keepAwake": base = json(KeepAwakeSettings()); case "desktop": base = json(DesktopSettings())
        case "mirror": base = json(MirrorSettings()); case "audio": base = json(AudioSettings()); case "hyperKey": base = json(HyperKeySettings()); case "pointerTools": base = json(PointerToolsSettings()); case "windowTools": base = json(WindowToolsSettings())
        case "zoomTools": base = json(ZoomToolsSettings()); case "teleprompter": base = json(TeleprompterSettings())
        case "device": base = json(DeviceSettings()); default: return d.defaultValue
        }
        var cur: JSONValue? = base
        let path = ConfigSettings.path(d)
        for (i, p) in path.enumerated() {
            if cur?[p] == nil, i < path.count - 1, p == "smoothScroll" || p == "trackpad" || p == "momentum" { cur = ConfigSettings.nestedDefault(p) } else { cur = cur?[p] }
        }
        var v = cur ?? .null
        if v.isNull, let off = Self.absentMeansOff[d.key] { v = off }
        if d.type == .color, let c = SettingValidation.Colour(json: v) { v = .string(c.hex) }
        return v
    }

    /// Switches the model stores as absent (nil) when off, which the table and API read as false; and a teleprompter hot key that is not in
    /// the dictionary, which has no modifiers.
    static let absentMeansOff: [String: JSONValue] = Dictionary(uniqueKeysWithValues: TeleprompterSettings.keyNames.map { ("teleprompter.keys.\($0).modifiers", JSONValue.array([])) })
        .merging(["sharedWheel.momentumOnTrackpad": .bool(false)]) { a, _ in a }

    func testEveryDefaultIsTheModelsDefault() {
        for d in Self.registry.descriptors where d.scopeKind != .computer && d.platforms.contains("mac") {
            XCTAssertTrue(ConfigSettings.same(Self.modelDefault(d), d.defaultValue), "\(d.key): the table says \(d.defaultValue.jsonText), the model's default is \(Self.modelDefault(d).jsonText)")
        }
    }

    /// Every numeric range sits inside what the section's own `clamped` leaves alone, so a value the API accepts is never one the app would have to change.
    func testEveryRangeIsInsideWhatTheModelClamps() throws {
        func holds<S: Equatable>(_ section: String, _ get: (AppConfig) -> S, _ clamped: (S) -> S) throws {
            for d in Self.registry.keys(inSection: section) where d.platforms.contains("mac") && (d.type == .int || d.type == .number) && d.min != nil {
                for edge in [d.min!, d.max!] {
                    var config = AppConfig.default
                    _ = try ConfigSettings.apply([(d, SettingRef(d.key), .number(edge))], to: &config)
                    let s = get(config)
                    XCTAssertEqual(clamped(s), s, "\(d.key) = \(edge) is a value the app would clamp")
                }
            }
        }
        try holds("ring", { $0.ring }, { $0.clamped })
        try holds("keystrokes", { $0.keystrokes }, { $0.clamped })
        try holds("keepAwake", { $0.keepAwake }, { $0.clamped })
        try holds("desktop", { $0.desktop }, { $0.clamped })
        try holds("mirror", { $0.mirror }, { $0.clamped })
        try holds("pointerTools", { $0.pointerTools }, { $0.clamped })
        try holds("windowTools", { $0.windowTools }, { $0.clamped })
        try holds("zoomTools", { $0.zoomTools }, { $0.clamped })
        try holds("teleprompter", { $0.teleprompter }, { $0.clamped })
        XCTAssertEqual(TeleprompterSettings.wpmRange, 60...300)
        XCTAssertEqual(SmoothScrollSettings.smoothnessRange, 0...1)
        XCTAssertEqual(SmoothScrollSettings.distanceRange, 0.4...3)
        XCTAssertEqual(ElecomIstPro.cpiRange, 100...12000)
        XCTAssertEqual(MirrorQuality.frameRates, [24, 25, 30, 60])
    }

    // MARK: Reading and writing every key

    func samples(_ d: SettingDescriptor) -> [JSONValue] {
        switch d.type {
        case .bool: return [true, false]
        case .int, .number, .durationMs:
            var list: [Double] = [d.min ?? 0, d.max ?? 1]
            if let min = d.min, let max = d.max { list.append(((min + max) / 2 / (d.step ?? 1)).rounded() * (d.step ?? 1)) }
            if let a = d.allowed { list = a }
            return list.map { .number($0) }
        case .enum: return d.enumNames.map { .string($0) }
        case .string: return [.string("a"), .string("")]
        case .color: return ["#102030", "#AABBCC80"]
        case .list:
            switch d.itemType ?? .string {
            case .enum: return [.array([]), .array([.string(d.enumNames.last!)]), .array(d.enumNames.map { .string($0) })]
            case .int, .number:
                let n = d.minItems ?? 0
                return [.array((0..<n).map { _ in .number(d.min ?? 0) }), .array((0..<(d.maxItems ?? n)).map { _ in .number(d.max ?? 1) })]
            default: return [.array([.string("x")])]
            }
        }
    }

    func testEveryConfigKeyStoresAndReadsBack() throws {
        var checked = 0
        for d in Self.registry.descriptors where d.scopeKind != .computer && d.platforms.contains("mac") {
            let device: String? = d.takesDevice ? "istPro" : nil
            for v in samples(d) {
                guard case .success(let value) = SettingValidation.check(d, v) else { XCTFail("\(d.key): \(v.jsonText) is not allowed"); continue }
                var config = AppConfig.default
                let applied = try ConfigSettings.apply([(d, SettingRef(d.key, device: device), value)], to: &config)
                XCTAssertTrue(ConfigSettings.same(applied[0].value, value), "\(d.key): stored \(value.jsonText), read back \(applied[0].value.jsonText)")
                XCTAssertTrue(ConfigSettings.same(ConfigSettings.read(d, in: config, device: device).value, value), d.key)
                // Back to the default (or unset).
                let reset = try ConfigSettings.apply([(d, SettingRef(d.key, device: device), d.isNullable || (d.inheritsGlobal && device != nil) ? .null : d.defaultValue)], to: &config)
                XCTAssertTrue(ConfigSettings.same(reset[0].value, d.defaultValue), "\(d.key): reset gave \(reset[0].value.jsonText)")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 400)
    }

    func testWritingOneKeyChangesNothingElse() throws {
        let d = try XCTUnwrap(Self.registry.find("ring.diameter"))
        var config = AppConfig.default
        _ = try ConfigSettings.apply([(d, SettingRef(d.key), 77)], to: &config)
        var expected = AppConfig.default
        expected.ring.diameter = 77
        XCTAssertEqual(config, expected)
    }

    func testAMouseGetsItsOwnCopyAndGivesItBack() throws {
        let freeze = try XCTUnwrap(Self.registry.find("effects.freeze"))
        var config = AppConfig.default
        _ = try ConfigSettings.apply([(freeze, SettingRef(freeze.key, device: "istPro"), true)], to: &config)
        XCTAssertEqual(config.deviceOverrides["istPro"]?.effects?.freeze, true)
        XCTAssertEqual(config.effects.freeze, false, "the shared value is untouched")
        XCTAssertTrue(ConfigSettings.read(freeze, in: config, device: "istPro").isOwn)
        XCTAssertFalse(ConfigSettings.read(freeze, in: config, device: "trackpad").isOwn)
        let r = try ConfigSettings.apply([(freeze, SettingRef(freeze.key, device: "istPro"), .null)], to: &config)
        XCTAssertEqual(r[0].value, false)
        XCTAssertNil(config.deviceOverrides["istPro"], "an own copy that equals the shared one is dropped")
        XCTAssertEqual(config, AppConfig.default)
    }

    func testDeviceSettingsAreKeptWhileTheyHoldSomething() throws {
        let dpi = try XCTUnwrap(Self.registry.find("device.dpi"))
        var config = AppConfig.default
        _ = try ConfigSettings.apply([(dpi, SettingRef(dpi.key, device: "istPro"), 1600)], to: &config)
        XCTAssertEqual(config.deviceSettings["istPro"]?.dpi, 1600)
        _ = try ConfigSettings.apply([(dpi, SettingRef(dpi.key, device: "istPro"), .null)], to: &config)
        XCTAssertNil(config.deviceSettings["istPro"])
    }

    func testNestedStructsStartFromTheirDefaults() throws {
        let tap = try XCTUnwrap(Self.registry.find("device.trackpad.tapTime"))
        var config = AppConfig.default
        _ = try ConfigSettings.apply([(tap, SettingRef(tap.key, device: "trackpad"), 0.3)], to: &config)
        XCTAssertEqual(config.deviceSettings["trackpad"]?.trackpad, TrackpadGestureSettings(tapTime: 0.3))
        let smooth = try XCTUnwrap(Self.registry.find("sharedWheel.smoothScroll.enabled"))
        _ = try ConfigSettings.apply([(smooth, SettingRef(smooth.key), true)], to: &config)
        XCTAssertEqual(config.sharedWheel.smoothScroll, SmoothScrollSettings(enabled: true))
    }

    func testWhichKeysChanged() throws {
        let old = AppConfig.default
        var new = old
        new.ring.diameter = 55
        new.desktop.dimStrength = 0.7
        new.deviceOverrides["istPro"] = DeviceOverrides(effects: { var e = old.effects; e.freeze = true; return e }())
        new.deviceSettings["trackpad"] = DeviceSettings(dpi: 800)
        XCTAssertEqual(ConfigSettings.changedKeys(old: old, new: new), ["desktop.dimStrength", "device.dpi", "effects.freeze", "ring.diameter"])
        XCTAssertEqual(ConfigSettings.changedKeys(old: old, new: old), [])
    }

    // MARK: Values

    func testValuesAreCheckedStrictly() throws {
        func d(_ k: String) -> SettingDescriptor { Self.registry.find(k)! }
        func ok(_ k: String, _ v: JSONValue) -> Bool { if case .success = SettingValidation.check(d(k), v) { return true }; return false }
        XCTAssertTrue(ok("ring.diameter", 40)); XCTAssertFalse(ok("ring.diameter", "40")); XCTAssertFalse(ok("ring.diameter", 15.9)); XCTAssertTrue(ok("ring.diameter", 400))
        XCTAssertFalse(ok("ring.diameter", .number(.nan))); XCTAssertFalse(ok("ring.diameter", .null))
        XCTAssertTrue(ok("keepAwake.defaultMinutes", .null)); XCTAssertFalse(ok("keepAwake.defaultMinutes", 1.5)); XCTAssertFalse(ok("keepAwake.defaultMinutes", 0))
        XCTAssertFalse(ok("ring.alwaysOn", 1)); XCTAssertFalse(ok("ring.alwaysOn", "true"))
        XCTAssertFalse(ok("ring.shape", "Circle")); XCTAssertTrue(ok("ring.shape", "circle"))
        XCTAssertTrue(ok("ring.color", "#abc123")); XCTAssertFalse(ok("ring.color", "abc123")); XCTAssertFalse(ok("ring.color", "#abc"))
        XCTAssertEqual(try? SettingValidation.check(d("ring.color"), "#aabbcc").get(), "#AABBCC")
        XCTAssertEqual(try? SettingValidation.check(d("ring.color"), "#aabbccff").get(), "#AABBCC")
        XCTAssertFalse(ok("device.cpiStages", [100, 200])); XCTAssertFalse(ok("device.cpiStages", [150, 200, 300])); XCTAssertTrue(ok("device.cpiStages", [100, 200, 300]))
        XCTAssertFalse(ok("device.dpi", 125)); XCTAssertTrue(ok("device.dpi", 150))
        XCTAssertTrue(ok("ring.opacity", 0.93), "a slider's step is not a rule")
    }

    func testTextFromATerminalIsReadByType() {
        func c(_ k: String, _ text: String) -> JSONValue { SettingValidation.coerce(Self.registry.find(k)!, text: text) }
        XCTAssertEqual(c("ring.alwaysOn", "On"), true); XCTAssertEqual(c("ring.alwaysOn", "0"), false); XCTAssertEqual(c("ring.alwaysOn", "maybe"), "maybe")
        XCTAssertEqual(c("ring.diameter", "64"), 64); XCTAssertEqual(c("ring.opacity", "0.5"), 0.5)
        XCTAssertEqual(c("ring.shape", "Squircle"), "squircle")
        XCTAssertEqual(c("keepAwake.defaultMinutes", "unset"), .null); XCTAssertEqual(c("keepAwake.defaultMinutes", "45"), 45)
        XCTAssertEqual(c("sharedWheel.scrollDirection", "natural"), "natural")
        XCTAssertEqual(c("effects.selected", "ring, magnifier"), ["ring", "magnifier"])
        XCTAssertEqual(c("device.cpiStages", "500,1000,1500"), [500, 1000, 1500])
        XCTAssertEqual(c("keystrokes.soundPack", "unset"), "unset", "a string key keeps its text")
    }
}
