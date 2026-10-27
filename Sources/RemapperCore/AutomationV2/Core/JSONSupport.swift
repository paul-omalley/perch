import Foundation

// Small conveniences over `JSONValue` for the API v2 code (docs/cli-api-v2.md). No system calls.

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral,
                     ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        var o: [String: JSONValue] = [:]
        for (k, v) in elements { o[k] = v }
        self = .object(o)
    }
}

extension JSONValue {
    public subscript(key: String) -> JSONValue? { if case .object(let o) = self { return o[key] }; return nil }
    public var asString: String? { if case .string(let s) = self { return s }; return nil }
    public var asDouble: Double? { if case .number(let n) = self { return n }; return nil }
    public var asInt: Int? { if case .number(let n) = self, n == n.rounded(), abs(n) < 9e15 { return Int(n) }; return nil }
    public var asBool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var asObject: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    public var asArray: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    public var isNull: Bool { if case .null = self { return true }; return false }

    public static func opt(_ s: String?) -> JSONValue { s.map { JSONValue.string($0) } ?? .null }
    public static func num(_ n: Int) -> JSONValue { .number(Double(n)) }

    /// Compact JSON with sorted keys (stable output for tests and for clients that diff replies).
    public func serialized(pretty: Bool = false) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }
    public var jsonText: String { String(decoding: serialized(), as: UTF8.self) }
    public var prettyText: String { String(decoding: serialized(pretty: true), as: UTF8.self) }

    /// Parse JSON (any value at the top level).
    public static func parse(_ data: Data) -> JSONValue? { try? JSONDecoder().decode(JSONValue.self, from: data) }
    public static func parse(_ text: String) -> JSONValue? { parse(Data(text.utf8)) }
}
