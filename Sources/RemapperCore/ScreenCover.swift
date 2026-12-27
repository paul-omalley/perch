import CoreGraphics
import Foundation

// Cover boxes for screen shares: solid rectangles over parts of a display, kept as fractions of it. They belong to one computer (its
// screens), so they are not synced. No system calls; docs/screen-cover.md.

/// One box, in fractions (0 to 1) of its display, from the top left.
public struct CoverBox: Equatable, Sendable {
    public static let minSide = 0.01
    public var x, y, w, h: Double

    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }

    /// Held inside the display and never too small to see or grab.
    public var clamped: CoverBox {
        func finite(_ v: Double) -> Double { v.isFinite ? v : 0 }
        let width = min(max(finite(w), Self.minSide), 1), height = min(max(finite(h), Self.minSide), 1)
        return CoverBox(x: min(max(finite(x), 0), 1 - width), y: min(max(finite(y), 0), 1 - height), w: width, h: height)
    }

    /// The box between two corners of a drag.
    public static func between(_ a: CGPoint, _ b: CGPoint) -> CoverBox {
        CoverBox(x: min(a.x, b.x), y: min(a.y, b.y), w: abs(a.x - b.x), h: abs(a.y - b.y)).clamped
    }

    public func moved(dx: Double, dy: Double) -> CoverBox { CoverBox(x: x + dx, y: y + dy, w: w, h: h).clamped }
    /// The bottom right corner moved; the top left stays.
    public func resized(dx: Double, dy: Double) -> CoverBox { CoverBox(x: x, y: y, w: min(w + dx, 1 - x), h: min(h + dy, 1 - y)).clamped }
    public func contains(_ p: CGPoint) -> Bool { p.x >= x && p.x <= x + w && p.y >= y && p.y <= y + h }
}

/// The boxes of each display this computer has had them drawn on. The file is the same shape as the Windows one.
public struct CoverLayouts: Equatable, Sendable {
    private var displays: [String: [CoverBox]] = [:]

    public init() {}

    public static func key(x: Int, y: Int, width: Int, height: Int) -> String { "\(width)x\(height)@\(x),\(y)" }

    /// The boxes for a display. When displays have been rearranged, those drawn on one of the same size still apply: better covered than not.
    /// Another connected display's boxes are never borrowed.
    public func boxes(for key: String, connected: Set<String> = []) -> [CoverBox] {
        if let exact = displays[key] { return exact }
        let size = String(key.prefix(while: { $0 != "@" })) + "@"
        return displays.filter { $0.key.hasPrefix(size) && !connected.contains($0.key) }.min { $0.key < $1.key }?.value ?? []
    }

    public mutating func set(_ key: String, _ boxes: [CoverBox]) { displays[key] = boxes.map(\.clamped) }

    public var json: Data {
        (try? JSONEncoder().encode(displays.mapValues { $0.map { [$0.x, $0.y, $0.w, $0.h] } })) ?? Data("{}".utf8)
    }

    /// Forgiving: anything that cannot be read is left out.
    public static func parse(_ data: Data?) -> CoverLayouts {
        var layouts = CoverLayouts()
        guard let data, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return layouts }
        for (key, value) in root where key.contains("@") {
            guard let list = value as? [Any] else { continue }
            layouts.set(key, list.compactMap { item in
                guard let n = item as? [Double], n.count == 4 else { return nil }
                return CoverBox(x: n[0], y: n[1], w: n[2], h: n[3])
            })
        }
        return layouts
    }
}
