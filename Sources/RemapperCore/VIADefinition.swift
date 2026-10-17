import CoreGraphics
import Foundation

/// A keyboard's VIA definition (the JSON its configurator loads): matrix size, where each key sits, which keys the
/// layout options add or swap, custom keycodes, and the lighting menus.
public struct VIADefinition: Decodable, Sendable {
    public struct Matrix: Decodable, Sendable { public let rows: Int; public let cols: Int }

    public struct CustomKeycode: Decodable, Sendable {
        public let name: String
        public let title: String?
        public let shortName: String?
    }

    /// One key: its matrix position and where it is drawn, in key units. Rotation is about (rx, ry).
    public struct Key: Decodable, Equatable, Sendable {
        public let row: Int
        public let col: Int
        public let x: Double
        public let y: Double
        public let w: Double
        public let h: Double
        public let r: Double
        public let rx: Double
        public let ry: Double
        /// A decal is drawn but is not a key.
        public let d: Bool?
        /// For a knob's push: which rotary encoder this key belongs to. Its turns are stored apart from the matrix.
        public let ei: Int?

        enum CodingKeys: String, CodingKey { case row, col, x, y, w, h, r, rx, ry, d, ei }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            row = try c.decode(Int.self, forKey: .row); col = try c.decode(Int.self, forKey: .col)
            x = try c.decode(Double.self, forKey: .x); y = try c.decode(Double.self, forKey: .y)
            w = try c.decodeIfPresent(Double.self, forKey: .w) ?? 1; h = try c.decodeIfPresent(Double.self, forKey: .h) ?? 1
            r = try c.decodeIfPresent(Double.self, forKey: .r) ?? 0
            rx = try c.decodeIfPresent(Double.self, forKey: .rx) ?? 0; ry = try c.decodeIfPresent(Double.self, forKey: .ry) ?? 0
            d = try c.decodeIfPresent(Bool.self, forKey: .d)
            ei = try c.decodeIfPresent(Int.self, forKey: .ei)
        }

        public init(row: Int, col: Int, x: Double, y: Double, w: Double = 1, h: Double = 1, r: Double = 0, rx: Double = 0, ry: Double = 0, ei: Int? = nil) {
            self.row = row; self.col = col; self.x = x; self.y = y; self.w = w; self.h = h; self.r = r; self.rx = rx; self.ry = ry; self.d = nil; self.ei = ei
        }

        /// The four corners in key units, rotated about (rx, ry).
        public var corners: [CGPoint] {
            let pts = [CGPoint(x: x, y: y), CGPoint(x: x + w, y: y), CGPoint(x: x + w, y: y + h), CGPoint(x: x, y: y + h)]
            guard r != 0 else { return pts }
            let a = r * .pi / 180, c = cos(a), s = sin(a)
            return pts.map { p in
                let dx = Double(p.x) - rx, dy = Double(p.y) - ry
                return CGPoint(x: rx + dx * c - dy * s, y: ry + dx * s + dy * c)
            }
        }

        public var center: CGPoint {
            let c = corners
            return CGPoint(x: c.map(\.x).reduce(0, +) / 4, y: c.map(\.y).reduce(0, +) / 4)
        }
    }

    public struct Layouts: Decodable, Sendable {
        public let labels: [OptionLabel]?
        public let keys: [Key]
        /// For each option group (by index), the keys each choice adds.
        public let optionKeys: [String: [String: [Key]]]?
    }

    /// A layout option's label: a plain name (a switch) or `[name, choice, choice...]` (a choice list).
    public struct OptionLabel: Decodable, Sendable {
        public let name: String
        public let choices: [String]
        public init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { name = s; choices = [] }
            else { let a = try c.decode([String].self); name = a.first ?? ""; choices = Array(a.dropFirst()) }
        }
    }

    public let name: String
    public let vendorProductId: Int?
    public let matrix: Matrix
    public let customKeycodes: [CustomKeycode]?
    public let layouts: Layouts
    private let menuList: LossyMenus?

    private enum CodingKeys: String, CodingKey {
        case name, vendorProductId, matrix, customKeycodes, layouts
        case menuList = "menus"
    }

    /// The keyboard's own menus (lighting, settings), as far as this version can read them.
    public var menus: [VIAMenu] { menuList?.items ?? [] }

    public static func decode(_ data: Data) throws -> VIADefinition { try JSONDecoder().decode(VIADefinition.self, from: data) }

    /// How many choices each option group has (2 for a switch).
    public var optionChoiceCounts: [Int] {
        let labels = layouts.labels ?? []
        return labels.enumerated().map { i, label in
            if !label.choices.isEmpty { return label.choices.count }
            return max(2, layouts.optionKeys?[String(i)]?.count ?? 2)
        }
    }

    /// Unpack the keyboard's layout-options value: the first group sits in the highest bits.
    public func selectedOptions(from value: UInt32) -> [Int] {
        let counts = optionChoiceCounts
        let widths = counts.map { Self.bitWidth(for: $0) }
        var shift = widths.reduce(0, +)
        var out: [Int] = []
        for w in widths {
            shift -= w
            out.append(Int((value >> UInt32(shift)) & ((1 << UInt32(w)) - 1)))
        }
        return out
    }

    public func packOptions(_ choices: [Int]) -> UInt32 {
        var v: UInt32 = 0
        for (i, w) in optionChoiceCounts.map({ Self.bitWidth(for: $0) }).enumerated() {
            v = v << UInt32(w) | UInt32(choices.indices.contains(i) ? choices[i] : 0)
        }
        return v
    }

    static func bitWidth(for choices: Int) -> Int { choices <= 2 ? 1 : Int(ceil(log2(Double(choices)))) }

    /// How many rotary encoders (knobs) the keyboard has.
    public var encoderCount: Int {
        let all = layouts.keys + (layouts.optionKeys?.values.flatMap { $0.values.flatMap { $0 } } ?? [])
        return (all.compactMap(\.ei).max()).map { $0 + 1 } ?? 0
    }

    /// The keys to draw for the chosen layout options: the base keys, plus each group's chosen keys.
    public func visibleKeys(options: [Int]) -> [Key] {
        var keys = layouts.keys.filter { $0.d != true }
        if let extra = layouts.optionKeys {
            for group in extra.keys.compactMap({ Int($0) }).sorted() {
                let choice = options.indices.contains(group) ? options[group] : 0
                keys += extra[String(group)]?[String(choice)] ?? []
            }
        }
        return keys
    }

    /// The box around all the keys (key units).
    public func bounds(of keys: [Key]) -> CGRect {
        let pts = keys.flatMap(\.corners)
        guard let minX = pts.map(\.x).min(), let maxX = pts.map(\.x).max(), let minY = pts.map(\.y).min(), let maxY = pts.map(\.y).max() else { return .zero }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
