import Foundation

/// Checking a value against its descriptor, exactly as strictly on both platforms (docs/cli-api-v2.md section 8.3): types are not coerced,
/// a number outside min and max is `validation-failed` (never clamped), an enum member must be one of the members. Pure.
/// What is wrong with a value: `Failure.problem` objects.
public struct SettingProblems: Error, ExpressibleByArrayLiteral {
    public var list: [JSONValue]
    public init(_ list: [JSONValue]) { self.list = list }
    public init(arrayLiteral elements: JSONValue...) { list = elements }
    public var first: JSONValue? { list.first }
}

public enum SettingValidation {
    /// The value tidied (a colour in capitals, a list without repeats), or the problems found (`Failure.problem` objects).
    public static func check(_ d: SettingDescriptor, _ value: JSONValue, path: String = "value") -> Result<JSONValue, SettingProblems> {
        if value.isNull {
            if d.isNullable { return .success(.null) }
            return .failure([Failure.problem(path: path, code: "not-null", message: "\(d.key) cannot be empty.")])
        }
        switch d.type {
        case .bool:
            guard case .bool = value else { return .failure([wrongType(d, path, "true or false")]) }
            return .success(value)
        case .int, .number, .durationMs:
            return number(d, value, path: path, integer: d.type != .number)
        case .string:
            guard let s = value.asString else { return .failure([wrongType(d, path, "text")]) }
            if let m = d.maxLength, s.count > m { return .failure([Failure.problem(path: path, code: "too-long", message: "\(d.key) is at most \(m) characters.", max: Double(m))]) }
            return .success(value)
        case .enum:
            guard let s = value.asString else { return .failure([wrongType(d, path, "text")]) }
            guard d.enumNames.contains(s) else { return .failure([notAllowed(d, path)]) }
            return .success(value)
        case .color:
            guard let s = value.asString else { return .failure([wrongType(d, path, "a colour such as #FFCC00")]) }
            guard let c = Colour(hex: s) else { return .failure([Failure.problem(path: path, code: "not-a-colour", message: "\(d.key) is a colour written #RRGGBB or #RRGGBBAA.")]) }
            return .success(.string(c.hex))
        case .list:
            return list(d, value, path: path)
        }
    }

    private static func wrongType(_ d: SettingDescriptor, _ path: String, _ expected: String) -> JSONValue {
        Failure.problem(path: path, code: "wrong-type", message: "\(d.key) must be \(expected).")
    }

    private static func notAllowed(_ d: SettingDescriptor, _ path: String) -> JSONValue {
        Failure.problem(path: path, code: "not-allowed", message: "\(d.key) must be one of \(d.enumNames.joined(separator: ", ")).", allowed: d.enumNames)
    }

    private static func fmt(_ n: Double) -> String { n == n.rounded() && abs(n) < 1e9 ? String(Int(n)) : String(n) }

    private static func number(_ d: SettingDescriptor, _ value: JSONValue, path: String, integer: Bool, member: Bool = false) -> Result<JSONValue, SettingProblems> {
        guard case .number(let n) = value, n.isFinite else { return .failure([wrongType(d, path, integer ? "a whole number" : "a number")]) }
        if integer && n != n.rounded() { return .failure([wrongType(d, path, "a whole number")]) }
        if let lo = d.min, n < lo - 1e-9 { return .failure([range(d, path)]) }
        if let hi = d.max, n > hi + 1e-9 { return .failure([range(d, path)]) }
        if let allowed = d.allowed, !allowed.contains(n) {
            return .failure([Failure.problem(path: path, code: "not-allowed", message: "\(d.key) must be one of \(allowed.map(fmt).joined(separator: ", ")).", allowed: allowed.map(fmt))])
        }
        // A step is the control's granularity, not a rule, except where the device itself only takes steps (a resolution in hundreds).
        if d.isHardwareWrite, let step = d.step, step > 0 {
            let lo = d.min ?? 0
            let k = (n - lo) / step
            if abs(k - k.rounded()) > 1e-6 { return .failure([Failure.problem(path: path, code: "not-a-step", message: "\(d.key) goes in steps of \(fmt(step)) from \(fmt(lo)).", min: lo, max: d.max)]) }
        }
        return .success(.number(n))
    }

    private static func range(_ d: SettingDescriptor, _ path: String) -> JSONValue {
        let lo = d.min.map(fmt), hi = d.max.map(fmt)
        let words: String
        if let lo, let hi { words = "between \(lo) and \(hi)" } else if let lo { words = "at least \(lo)" } else { words = "at most \(hi ?? "")" }
        return Failure.problem(path: path, code: "out-of-range", message: "\(d.key) must be \(words).", min: d.min, max: d.max)
    }

    private static func list(_ d: SettingDescriptor, _ value: JSONValue, path: String) -> Result<JSONValue, SettingProblems> {
        guard let items = value.asArray else { return .failure([wrongType(d, path, "a list")]) }
        if let lo = d.minItems, items.count < lo { return .failure([Failure.problem(path: path, code: "too-few", message: "\(d.key) needs \(lo == d.maxItems ? "exactly \(lo)" : "at least \(lo)") values.", min: Double(lo), max: d.maxItems.map(Double.init))]) }
        if let hi = d.maxItems, items.count > hi { return .failure([Failure.problem(path: path, code: "too-many", message: "\(d.key) takes \(countWord(d)) \(hi) values.", min: d.minItems.map(Double.init), max: Double(hi))]) }
        var out: [JSONValue] = [], problems: [JSONValue] = []
        for (i, item) in items.enumerated() {
            let p = "\(path)[\(i)]"
            switch d.itemType ?? .string {
            case .int, .number:
                switch number(d, item, path: p, integer: d.itemType == .int, member: true) { case .success(let v): out.append(v); case .failure(let ps): problems += ps.list }
            case .enum:
                guard let s = item.asString else { problems.append(wrongType(d, p, "text")); continue }
                guard d.enumNames.contains(s) else { problems.append(notAllowed(d, p)); continue }
                if out.contains(.string(s)) { problems.append(Failure.problem(path: p, code: "repeated", message: "\(d.key) lists \(s) more than once.")); continue }
                out.append(item)
            default:
                guard item.asString != nil else { problems.append(wrongType(d, p, "text")); continue }
                out.append(item)
            }
        }
        return problems.isEmpty ? .success(.array(out)) : .failure(SettingProblems(problems))
    }

    private static func countWord(_ d: SettingDescriptor) -> String { d.minItems == d.maxItems ? "exactly" : "at most" }

    // MARK: Text from a terminal

    /// Reads a typed value from text (`perch setting set ring.size 64`): on and off for a bool, a number, an enum member in any case, a colour, a comma
    /// separated list, and `null` or `unset` for a key that can be unset (a key that has a `none` member keeps that). Text that cannot be read as the type stays text, so `check` reports it.
    public static func coerce(_ d: SettingDescriptor, text raw: String) -> JSONValue {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if d.isNullable, ["null", "unset"].contains(t.lowercased()) { return .null }
        switch d.type {
        case .bool: return Automation.parseBool(t).map { .bool($0) } ?? .string(raw)
        case .int, .number, .durationMs: return Double(t).map { .number($0) } ?? .string(raw)
        case .enum: return .string(d.enumNames.first { $0.lowercased() == t.lowercased() } ?? t)
        case .color: return .string(t)
        case .string: return .string(raw)
        case .list:
            if t.hasPrefix("["), let v = JSONValue.parse(t) { return v }
            if t.isEmpty { return .array([]) }
            let parts = t.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            switch d.itemType ?? .string {
            case .int, .number: return .array(parts.map { Double($0).map { .number($0) } ?? .string($0) })
            case .enum: return .array(parts.map { p in .string(d.enumNames.first { $0.lowercased() == p.lowercased() } ?? p) })
            default: return .array(parts.map { .string($0) })
            }
        }
    }

    /// The legacy spellings of the ten original keys that differ from the model's own (`scroll.direction system`, `focus-dim.mode allWindows`).
    public static func legacyValue(forAlias alias: String, key: String, _ value: JSONValue) -> JSONValue {
        guard let s = value.asString else { return value }
        switch (key, s.lowercased()) {
        case ("sharedWheel.scrollDirection", "system"): return .string("followSystem")
        case ("desktop.dimMode", "allwindows"): return .string("allWindowsOfActiveApp")
        default: return value
        }
    }

    // MARK: Colours

    /// A colour as the config stores it (red, green, blue and alpha from 0 to 1) and as the API writes it (`#RRGGBB`, or `#RRGGBBAA` when not opaque).
    public struct Colour: Equatable, Sendable {
        public var r: Double, g: Double, b: Double, a: Double
        public init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }

        public init?(hex: String) {
            var t = hex.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("#") else { return nil }
            t.removeFirst()
            guard t.count == 6 || t.count == 8, t.allSatisfy({ $0.isHexDigit }), t.allSatisfy({ $0.isASCII }) else { return nil }
            let v = UInt64(t, radix: 16) ?? 0
            if t.count == 6 { self.init(r: Double((v >> 16) & 255) / 255, g: Double((v >> 8) & 255) / 255, b: Double(v & 255) / 255) }
            else { self.init(r: Double((v >> 24) & 255) / 255, g: Double((v >> 16) & 255) / 255, b: Double((v >> 8) & 255) / 255, a: Double(v & 255) / 255) }
        }

        public init?(json: JSONValue) {
            guard let r = json["r"]?.asDouble, let g = json["g"]?.asDouble, let b = json["b"]?.asDouble else { return nil }
            self.init(r: r, g: g, b: b, a: json["a"]?.asDouble ?? 1)
        }

        public var hex: String {
            func byte(_ x: Double) -> Int { Swift.min(Swift.max(Int((x * 255).rounded()), 0), 255) }
            let rgb = String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
            return byte(a) == 255 ? rgb : rgb + String(format: "%02X", byte(a))
        }

        public var json: JSONValue { ["r": .number(r), "g": .number(g), "b": .number(b), "a": .number(a)] }

        /// Whether two colours write the same hex (the API's precision).
        public func sameHex(as other: Colour) -> Bool { hex == other.hex }
    }
}
