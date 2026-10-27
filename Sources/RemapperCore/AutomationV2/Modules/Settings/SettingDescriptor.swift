import Foundation

/// One setting of the registry (docs/schemas/setting-descriptor.schema.json, docs/cli-api-v2.md section 8). The source of truth is
/// `docs/schemas/settings/<section>.json`; `tools/gen_settings_tables.py` embeds it as `SettingsTableData.json`.
public struct SettingDescriptor: Equatable, Sendable {
    public enum ValueType: String, Sendable { case bool, int, number, string, `enum`, color, durationMs = "duration-ms", list }
    public enum ScopeKind: String, Sendable { case global, computer, device, app, deviceApp = "device+app" }

    public var key: String
    public var aliases: [String]
    public var section: String
    public var title: String
    public var summary: String
    public var type: ValueType
    public var enumValues: [(value: String, label: String?)]
    public var min: Double?
    public var max: Double?
    public var step: Double?
    public var unit: String?
    public var maxLength: Int?
    public var allowed: [Double]?
    public var itemType: ValueType?
    public var minItems: Int?
    public var maxItems: Int?
    public var defaultValue: JSONValue
    public var scopeKind: ScopeKind
    public var inheritsGlobal: Bool
    public var tier: Tier
    public var secret: Bool
    public var readOnly: Bool
    public var platforms: [String]
    public var effects: [String]
    public var since: String?

    /// The members an enum (or a list of enums) accepts.
    public var enumNames: [String] { enumValues.map(\.value) }
    /// An unset value is a real state for this key (the device or platform decides): its default is null.
    public var isNullable: Bool { defaultValue == .null }
    /// A single-key set writes the device itself, so it is a job and cannot be in a batch.
    public var isHardwareWrite: Bool { effects.contains("hardware-write") }
    /// Whether a value for this key lives per device (`device.*`, and the keys whose device scope inherits the global value).
    public var takesDevice: Bool { scopeKind == .device }
    /// Whether this key is per device only: a device is required.
    public var needsDevice: Bool { scopeKind == .device && !inheritsGlobal && section == "device" }
    public func available(on platform: String) -> Bool { platforms.contains(platform) }

    /// The two enum-like lists of modifier names are kept in a fixed order and without repeats when stored.
    public var isUniqueList: Bool { type == .list && itemType == .enum }

    public static func == (a: SettingDescriptor, b: SettingDescriptor) -> Bool { a.json == b.json }

    /// As the table (and `GET /v2/settings`) states it.
    public var json: JSONValue {
        var o: [String: JSONValue] = [
            "key": .string(key), "section": .string(section), "title": .string(title), "description": .string(summary), "type": .string(type.rawValue),
            "scope": scopeJSON, "tier": .string(tier.rawValue), "platforms": .array(platforms.map { .string($0) }),
        ]
        if !aliases.isEmpty { o["aliases"] = .array(aliases.map { .string($0) }) }
        if !enumValues.isEmpty { o["enum"] = .array(enumValues.map { e in e.label.map { ["value": .string(e.value), "label": .string($0)] } ?? ["value": .string(e.value)] }) }
        if let min { o["min"] = .number(min) }
        if let max { o["max"] = .number(max) }
        if let step { o["step"] = .number(step) }
        if let unit { o["unit"] = .string(unit) }
        if let maxLength { o["maxLength"] = .num(maxLength) }
        if let allowed { o["allowed"] = .array(allowed.map { .number($0) }) }
        if let itemType { o["itemType"] = .string(itemType.rawValue) }
        if let minItems { o["minItems"] = .num(minItems) }
        if let maxItems { o["maxItems"] = .num(maxItems) }
        if !secret { o["default"] = defaultValue }
        if secret { o["secret"] = true }
        if readOnly { o["readOnly"] = true }
        if !effects.isEmpty { o["effects"] = .array(effects.map { .string($0) }) }
        if let since { o["since"] = .string(since) }
        return .object(o)
    }

    var scopeJSON: JSONValue {
        var s: [String: JSONValue] = ["kind": .string(scopeKind.rawValue)]
        if inheritsGlobal { s["inheritsGlobal"] = true }
        return .object(s)
    }

    /// Reads one entry of the table. Nil when the entry is malformed (the generator checks the table, so this does not happen for the real one).
    public init?(json j: JSONValue) {
        guard let key = j["key"]?.asString, let section = j["section"]?.asString, let t = j["type"]?.asString.flatMap(ValueType.init(rawValue:)),
              let scope = j["scope"], let sk = scope["kind"]?.asString.flatMap(ScopeKind.init(rawValue:)),
              let tier = j["tier"]?.asString.flatMap(AutomationSafety.init(rawValue:)), let platforms = j["platforms"]?.asArray?.compactMap(\.asString) else { return nil }
        self.key = key; self.section = section; self.type = t; self.scopeKind = sk; self.tier = tier; self.platforms = platforms
        aliases = j["aliases"]?.asArray?.compactMap(\.asString) ?? []
        title = j["title"]?.asString ?? key
        summary = j["description"]?.asString ?? ""
        enumValues = (j["enum"]?.asArray ?? []).compactMap { e in e["value"]?.asString.map { ($0, e["label"]?.asString) } }
        min = j["min"]?.asDouble; max = j["max"]?.asDouble; step = j["step"]?.asDouble
        unit = j["unit"]?.asString; maxLength = j["maxLength"]?.asInt
        allowed = j["allowed"]?.asArray?.compactMap(\.asDouble)
        itemType = j["itemType"]?.asString.flatMap(ValueType.init(rawValue:))
        minItems = j["minItems"]?.asInt; maxItems = j["maxItems"]?.asInt
        defaultValue = j["default"] ?? .null
        inheritsGlobal = scope["inheritsGlobal"]?.asBool ?? false
        secret = j["secret"]?.asBool ?? false
        readOnly = j["readOnly"]?.asBool ?? false
        effects = j["effects"]?.asArray?.compactMap(\.asString) ?? []
        since = j["since"]?.asString
    }
}

/// The descriptors, looked up by key or by a legacy name.
public final class SettingsRegistry: @unchecked Sendable {
    public let descriptors: [SettingDescriptor]
    private let byName: [String: SettingDescriptor]

    public init(descriptors: [SettingDescriptor]) {
        self.descriptors = descriptors.sorted { $0.key.lowercased() < $1.key.lowercased() }
        var names: [String: SettingDescriptor] = [:]
        for d in descriptors { names[d.key.lowercased()] = d; for a in d.aliases { names[a.lowercased()] = d } }
        byName = names
    }

    public convenience init?(tableJSON: String) {
        guard let rows = JSONValue.parse(tableJSON)?.asArray else { return nil }
        self.init(descriptors: rows.compactMap { SettingDescriptor(json: $0) })
    }

    /// The registry built from the generated table.
    public static let standard: SettingsRegistry = SettingsRegistry(tableJSON: SettingsTableData.json) ?? SettingsRegistry(descriptors: [])

    /// A key or an alias (the match ignores case), or nil.
    public func find(_ name: String) -> SettingDescriptor? { byName[name.trimmingCharacters(in: .whitespaces).lowercased()] }

    /// The closest key to a mistyped one, for the "did you mean" hint.
    public func suggestion(for name: String) -> String? {
        V2Router.suggest(name.lowercased(), from: descriptors.map { $0.key.lowercased() }).flatMap { s in descriptors.first { $0.key.lowercased() == s }?.key }
    }

    public func keys(inSection section: String) -> [SettingDescriptor] { descriptors.filter { $0.section == section } }
}
