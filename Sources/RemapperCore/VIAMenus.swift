import Foundation

/// A JSON value of any shape, for the parts of a VIA definition that vary.
public indirect enum JSONValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), array([JSONValue]), object([String: JSONValue]), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "unreadable value") }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    /// Any Codable value as JSON, for comparing and storing without knowing its type.
    public static func of<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    /// Back into a typed value.
    public func decoded<T: Decodable>(_ type: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(self))
    }

    var int: Int? { if case .number(let n) = self { return Int(n) } else { return nil } }
    var text: String? { if case .string(let s) = self { return s } else { return nil } }
}

/// One entry of a keyboard's own menu (lighting, settings): either a group of entries or one control that reads and
/// writes a value inside the keyboard. A control's address is a channel and value number, sent with VIA's "custom
/// value" commands.
public struct VIAMenu: Decodable, Equatable, Identifiable, Sendable {
    public struct Choice: Equatable, Sendable {
        public let label: String
        public let value: Int
        public init(label: String, value: Int) { self.label = label; self.value = value }
    }

    public enum Kind: Equatable, Sendable {
        case group
        case range(Int, Int)
        case toggle
        case dropdown([Choice])
        case color
        case keycode
        case unsupported
    }

    /// Where a control's value lives on the keyboard. `name` is also what conditions in `showIf` call it.
    public struct Address: Equatable, Hashable, Sendable {
        public let name: String
        public let channel: UInt8
        public let ids: [UInt8]
    }

    public let label: String
    public let kind: Kind
    public let showIf: String?
    public let children: [VIAMenu]
    public let address: Address?

    public var id: String { address?.name ?? "group:\(label)" }

    /// How many bytes the control's value takes on the keyboard.
    public var valueSize: Int {
        switch kind {
        case .range(_, let high): return high > 255 ? 2 : 1
        case .dropdown(let choices): return (choices.map(\.value).max() ?? 0) > 255 ? 2 : 1
        case .toggle: return 1
        case .color, .keycode: return 2
        case .group, .unsupported: return 0
        }
    }

    /// Every control under this entry (or this entry itself), in order.
    public var controls: [VIAMenu] {
        address != nil && kind != .group ? [self] : children.flatMap(\.controls)
    }

    private enum Keys: String, CodingKey { case label, type, showIf, content, options }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        showIf = try? c.decodeIfPresent(String.self, forKey: .showIf)
        let type = try? c.decodeIfPresent(String.self, forKey: .type)
        let options = (try? c.decodeIfPresent(JSONValue.self, forKey: .options)) ?? nil

        // A group's content is a list of entries; a control's is [name, channel, value id, ...].
        if let kids = try? c.decode([VIAMenu].self, forKey: .content) {
            children = kids; address = nil; kind = .group
            return
        }
        children = []
        guard case .array(let parts)? = try? c.decode(JSONValue.self, forKey: .content),
              let name = parts.first?.text, parts.count >= 3, let channel = parts[1].int else {
            address = nil; kind = .unsupported
            return
        }
        let ids = parts.dropFirst(2).compactMap(\.int).filter { (0...255).contains($0) }.map { UInt8($0) }
        guard (0...255).contains(channel), !ids.isEmpty else { address = nil; kind = .unsupported; return }
        address = Address(name: name, channel: UInt8(channel), ids: ids)
        switch type {
        case "range":
            if case .array(let bounds)? = options, bounds.count == 2, let low = bounds[0].int, let high = bounds[1].int, low <= high {
                kind = .range(low, high)
            } else { kind = .unsupported }
        case "toggle": kind = .toggle
        case "color": kind = .color
        case "keycode": kind = .keycode
        case "dropdown":
            if case .array(let items)? = options {
                let choices = items.enumerated().compactMap { index, item -> Choice? in
                    switch item {
                    case .string(let s): return Choice(label: s, value: index)
                    case .array(let pair): if pair.count == 2, let l = pair[0].text, let v = pair[1].int { return Choice(label: l, value: v) } else { return nil }
                    default: return nil
                    }
                }
                kind = choices.isEmpty ? .unsupported : .dropdown(choices)
            } else { kind = .unsupported }
        default: kind = .unsupported
        }
    }

    // MARK: Value bytes

    /// The value as the keyboard stores it (big-endian when it takes two bytes).
    public func encode(_ value: Int) -> [UInt8] {
        let v = UInt16(clamping: max(0, value))
        return valueSize == 2 ? [UInt8(v >> 8), UInt8(v & 0xFF)] : [UInt8(v & 0xFF)]
    }

    public func decode(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= valueSize, valueSize > 0 else { return nil }
        return valueSize == 2 ? Int(bytes[0]) << 8 | Int(bytes[1]) : Int(bytes[0])
    }
}

/// A definition's menus, skipping any entry this version cannot read (a name that stands for a built-in menu, say)
/// instead of failing the whole definition.
struct LossyMenus: Decodable, Sendable {
    let items: [VIAMenu]
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [VIAMenu] = []
        while !c.isAtEnd {
            if let menu = try? c.decode(VIAMenu.self) { out.append(menu) } else { _ = try? c.decode(JSONValue.self) }
        }
        items = out
    }
}

/// Evaluates a menu entry's `showIf`: a small expression over other controls' values, written `{name}`, such as
/// `{id_effect} != 0 && {id_effect} != 35`.
public enum VIAMenuCondition {
    public static func isShown(_ expression: String?, values: [String: Int]) -> Bool {
        guard let expression, !expression.trimmingCharacters(in: .whitespaces).isEmpty else { return true }
        var parser = Parser(Array(expression), values)
        guard let result = parser.parseOr(), parser.atEnd else { return true }      // an expression that cannot be read shows the entry
        return result != 0
    }

    private struct Parser {
        let text: [Character]
        let values: [String: Int]
        var i = 0
        init(_ text: [Character], _ values: [String: Int]) { self.text = text; self.values = values }

        var atEnd: Bool { mutating get { skip(); return i >= text.count } }

        mutating func skip() { while i < text.count, text[i].isWhitespace { i += 1 } }
        mutating func take(_ s: String) -> Bool {
            skip()
            let chars = Array(s)
            guard i + chars.count <= text.count, Array(text[i..<(i + chars.count)]) == chars else { return false }
            i += chars.count
            return true
        }

        mutating func parseOr() -> Double? {
            guard var left = parseAnd() else { return nil }
            while take("||") { guard let right = parseAnd() else { return nil }; left = (left != 0 || right != 0) ? 1 : 0 }
            return left
        }

        mutating func parseAnd() -> Double? {
            guard var left = parseCompare() else { return nil }
            while take("&&") { guard let right = parseCompare() else { return nil }; left = (left != 0 && right != 0) ? 1 : 0 }
            return left
        }

        mutating func parseCompare() -> Double? {
            guard let left = parseSum() else { return nil }
            for op in ["===", "!==", "==", "!=", ">=", "<=", ">", "<"] where take(op) {
                guard let right = parseSum() else { return nil }
                switch op {
                case "==", "===": return left == right ? 1 : 0
                case "!=", "!==": return left != right ? 1 : 0
                case ">=": return left >= right ? 1 : 0
                case "<=": return left <= right ? 1 : 0
                case ">": return left > right ? 1 : 0
                default: return left < right ? 1 : 0
                }
            }
            return left
        }

        mutating func parseSum() -> Double? {
            guard var left = parseUnary() else { return nil }
            while true {
                if take("+") { guard let r = parseUnary() else { return nil }; left += r }
                else if take("-") { guard let r = parseUnary() else { return nil }; left -= r }
                else { return left }
            }
        }

        mutating func parseUnary() -> Double? {
            skip()
            if i < text.count, text[i] == "!", !(i + 1 < text.count && text[i + 1] == "=") {
                i += 1
                guard let v = parseUnary() else { return nil }
                return v == 0 ? 1 : 0
            }
            if take("(") {
                guard let v = parseOr(), take(")") else { return nil }
                return v
            }
            if i < text.count, text[i] == "{" {
                guard let close = text[i...].firstIndex(of: "}") else { return nil }
                let name = String(text[(i + 1)..<close])
                i = close + 1
                return Double(values[name] ?? 0)
            }
            var digits = ""
            while i < text.count, text[i].isNumber || text[i] == "." { digits.append(text[i]); i += 1 }
            return Double(digits)
        }
    }
}
