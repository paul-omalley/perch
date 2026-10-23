import CoreGraphics
import Foundation

// The pointer tools: Cursor Wrap, Auto Hide Cursor, the double-tap spotlight and Mouse Jump. Settings and the pure logic live here (no system
// calls), so they are tested; the Mac and Windows apps do the drawing and the moving.

/// Which modifier key, tapped twice, shines the spotlight on the pointer.
public enum SpotlightKey: String, Codable, Sendable, CaseIterable {
    case control, option, shift, command
    public var title: String { rawValue.capitalized }
}

public struct PointerToolsSettings: Codable, Equatable, Sendable {
    // Cursor Wrap
    public var wrapEnabled: Bool
    public var wrapHorizontal: Bool
    public var wrapVertical: Bool
    /// With one display there is nothing to wrap between, so by default it stays out of the way.
    public var wrapOnSingleDisplay: Bool
    /// A button held down (dragging a window or a selection) never wraps unless this is on.
    public var wrapWhileDragging: Bool

    // Auto Hide Cursor
    public var hideEnabled: Bool
    /// Seconds without moving before the pointer hides.
    public var hideAfterSeconds: Double
    public var hideWhileTyping: Bool

    // Spotlight (tap a modifier twice)
    public var spotlightEnabled: Bool
    public var spotlightKey: SpotlightKey
    public var spotlightRadius: Double
    public var spotlightDim: Double
    /// 0 keeps it until a click, Esc or another double tap; above 0 it fades away after that many seconds.
    public var spotlightFadeSeconds: Double

    // Mouse Jump
    public var jumpEnabled: Bool
    public var jumpKeyCode: Int?
    public var jumpModifiers: [String]
    /// How wide the map is, as a fraction of the display it opens on.
    public var jumpMapWidth: Double
    /// Show a picture of each display on the map (needs Screen Recording); without it the map shows names.
    public var jumpPreviews: Bool

    public init(wrapEnabled: Bool = false, wrapHorizontal: Bool = true, wrapVertical: Bool = true, wrapOnSingleDisplay: Bool = false, wrapWhileDragging: Bool = false,
                hideEnabled: Bool = false, hideAfterSeconds: Double = 3, hideWhileTyping: Bool = true,
                spotlightEnabled: Bool = false, spotlightKey: SpotlightKey = .control, spotlightRadius: Double = 140, spotlightDim: Double = 0.6, spotlightFadeSeconds: Double = 0,
                jumpEnabled: Bool = false, jumpKeyCode: Int? = nil, jumpModifiers: [String] = [], jumpMapWidth: Double = 0.6, jumpPreviews: Bool = true) {
        self.wrapEnabled = wrapEnabled; self.wrapHorizontal = wrapHorizontal; self.wrapVertical = wrapVertical
        self.wrapOnSingleDisplay = wrapOnSingleDisplay; self.wrapWhileDragging = wrapWhileDragging
        self.hideEnabled = hideEnabled; self.hideAfterSeconds = hideAfterSeconds; self.hideWhileTyping = hideWhileTyping
        self.spotlightEnabled = spotlightEnabled; self.spotlightKey = spotlightKey; self.spotlightRadius = spotlightRadius
        self.spotlightDim = spotlightDim; self.spotlightFadeSeconds = spotlightFadeSeconds
        self.jumpEnabled = jumpEnabled; self.jumpKeyCode = jumpKeyCode; self.jumpModifiers = jumpModifiers
        self.jumpMapWidth = jumpMapWidth; self.jumpPreviews = jumpPreviews
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PointerToolsSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        wrapEnabled = get(.wrapEnabled, d.wrapEnabled); wrapHorizontal = get(.wrapHorizontal, d.wrapHorizontal); wrapVertical = get(.wrapVertical, d.wrapVertical)
        wrapOnSingleDisplay = get(.wrapOnSingleDisplay, d.wrapOnSingleDisplay); wrapWhileDragging = get(.wrapWhileDragging, d.wrapWhileDragging)
        hideEnabled = get(.hideEnabled, d.hideEnabled); hideAfterSeconds = get(.hideAfterSeconds, d.hideAfterSeconds); hideWhileTyping = get(.hideWhileTyping, d.hideWhileTyping)
        spotlightEnabled = get(.spotlightEnabled, d.spotlightEnabled); spotlightKey = get(.spotlightKey, d.spotlightKey)
        spotlightRadius = get(.spotlightRadius, d.spotlightRadius); spotlightDim = get(.spotlightDim, d.spotlightDim)
        spotlightFadeSeconds = get(.spotlightFadeSeconds, d.spotlightFadeSeconds)
        jumpEnabled = get(.jumpEnabled, d.jumpEnabled)
        jumpKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .jumpKeyCode)) ?? nil
        jumpModifiers = get(.jumpModifiers, d.jumpModifiers); jumpMapWidth = get(.jumpMapWidth, d.jumpMapWidth); jumpPreviews = get(.jumpPreviews, d.jumpPreviews)
    }

    public var clamped: PointerToolsSettings {
        var s = self
        s.hideAfterSeconds = min(max(hideAfterSeconds, 0.5), 60)
        s.spotlightRadius = min(max(spotlightRadius, 60), 400)
        s.spotlightDim = min(max(spotlightDim, 0.1), 0.95)
        s.spotlightFadeSeconds = min(max(spotlightFadeSeconds, 0), 30)
        s.jumpMapWidth = min(max(jumpMapWidth, 0.3), 0.9)
        return s
    }
}

// MARK: Cursor Wrap

public enum CursorWrap {
    /// Where the pointer should go when it is pushed against the outer edge of the display layout, or nil when it is not (or the layout
    /// does not allow wrapping). `position` is in global display coordinates (origin top left, y down) and `delta` is the push of that move.
    /// The new point is a couple of points inside the far side, at the same height (or width), on the display that is there.
    public static func target(position p: CGPoint, delta d: CGVector, displays: [CGRect], horizontal: Bool, vertical: Bool, singleDisplayOK: Bool = false) -> CGPoint? {
        guard !displays.isEmpty, singleDisplayOK || displays.count > 1 else { return nil }
        let edge: CGFloat = 1.5, inset: CGFloat = 2
        guard let cur = displays.first(where: { $0.insetBy(dx: -0.5, dy: -0.5).contains(p) }) ?? nearest(to: p, in: displays) else { return nil }
        func hasDisplay(at point: CGPoint) -> Bool { displays.contains { $0.contains(point) } }

        if horizontal {
            if d.dx < 0, p.x <= cur.minX + edge, !hasDisplay(at: CGPoint(x: cur.minX - 1, y: p.y)) {
                let far = displays.map(\.maxX).max() ?? cur.maxX
                if let t = farDisplay(displays, y: p.y, x: far, matching: { $0.maxX == far }) {
                    return CGPoint(x: t.maxX - inset, y: min(max(p.y, t.minY + 1), t.maxY - inset))
                }
            }
            if d.dx > 0, p.x >= cur.maxX - edge, !hasDisplay(at: CGPoint(x: cur.maxX + 1, y: p.y)) {
                let far = displays.map(\.minX).min() ?? cur.minX
                if let t = farDisplay(displays, y: p.y, x: far, matching: { $0.minX == far }) {
                    return CGPoint(x: t.minX + inset, y: min(max(p.y, t.minY + 1), t.maxY - inset))
                }
            }
        }
        if vertical {
            if d.dy < 0, p.y <= cur.minY + edge, !hasDisplay(at: CGPoint(x: p.x, y: cur.minY - 1)) {
                let far = displays.map(\.maxY).max() ?? cur.maxY
                if let t = farDisplay(displays, x: p.x, y: far, matching: { $0.maxY == far }) {
                    return CGPoint(x: min(max(p.x, t.minX + 1), t.maxX - inset), y: t.maxY - inset)
                }
            }
            if d.dy > 0, p.y >= cur.maxY - edge, !hasDisplay(at: CGPoint(x: p.x, y: cur.maxY + 1)) {
                let far = displays.map(\.minY).min() ?? cur.minY
                if let t = farDisplay(displays, x: p.x, y: far, matching: { $0.minY == far }) {
                    return CGPoint(x: min(max(p.x, t.minX + 1), t.maxX - inset), y: t.minY + inset)
                }
            }
        }
        return nil
    }

    private static func nearest(to p: CGPoint, in displays: [CGRect]) -> CGRect? {
        displays.min { distance(p, $0) < distance(p, $1) }
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }

    /// The display on the far side that is level with the pointer; when none is, the one on that side nearest to it.
    private static func farDisplay(_ displays: [CGRect], y: CGFloat, x: CGFloat, matching: (CGRect) -> Bool) -> CGRect? {
        let side = displays.filter(matching)
        return side.first { $0.minY <= y && y < $0.maxY } ?? side.min { abs($0.midY - y) < abs($1.midY - y) }
    }

    private static func farDisplay(_ displays: [CGRect], x: CGFloat, y: CGFloat, matching: (CGRect) -> Bool) -> CGRect? {
        let side = displays.filter(matching)
        return side.first { $0.minX <= x && x < $0.maxX } ?? side.min { abs($0.midX - x) < abs($1.midX - x) }
    }
}

// MARK: Auto Hide Cursor

/// When the pointer should be hidden: after it has been still for a while, or while typing, and shown again by the next movement.
public struct AutoHideCursor: Equatable, Sendable {
    public var after: TimeInterval
    public var whileTyping: Bool
    public private(set) var hidden = false
    private var lastMove: TimeInterval
    /// A key went down since the pointer last moved (typing hides it at once).
    private var typed = false

    public init(after: TimeInterval, whileTyping: Bool, now: TimeInterval) {
        self.after = after; self.whileTyping = whileTyping; self.lastMove = now
    }

    public enum Change: Equatable, Sendable { case none, hide, show }

    public mutating func moved(at t: TimeInterval) -> Change {
        lastMove = t; typed = false
        guard hidden else { return .none }
        hidden = false
        return .show
    }

    public mutating func keyPressed(at t: TimeInterval) -> Change {
        guard whileTyping else { return .none }
        typed = true
        guard !hidden else { return .none }
        hidden = true
        return .hide
    }

    /// Call about ten times a second.
    public mutating func tick(at t: TimeInterval) -> Change {
        guard !hidden, t - lastMove >= after else { return .none }
        hidden = true
        return .hide
    }

    /// The feature was switched off or Perch is quitting: the pointer must come back.
    public mutating func reset(at t: TimeInterval) -> Change {
        lastMove = t; typed = false
        guard hidden else { return .none }
        hidden = false
        return .show
    }
}

// MARK: Spotlight: tap a modifier twice

public struct DoubleTapDetector: Equatable, Sendable {
    public var interval: TimeInterval
    /// A press held longer than this is not a tap.
    public var longestTap: TimeInterval
    private var pressedAt: TimeInterval?
    private var lastTap: TimeInterval?

    public init(interval: TimeInterval = 0.4, longestTap: TimeInterval = 0.3) { self.interval = interval; self.longestTap = longestTap }

    /// The watched modifier went down. True when this is the second tap.
    public mutating func pressed(at t: TimeInterval) -> Bool {
        pressedAt = t
        if let last = lastTap, t - last <= interval { lastTap = nil; pressedAt = nil; return true }
        return false
    }

    public mutating func released(at t: TimeInterval) {
        defer { pressedAt = nil }
        guard let p = pressedAt, t - p <= longestTap else { lastTap = nil; return }
        lastTap = p
    }

    /// Any other key or modifier was used (as in Control+C): that was not a tap.
    public mutating func interrupted() { pressedAt = nil; lastTap = nil }
}

// MARK: Mouse Jump

/// A small map of the displays: where each one is drawn, and which real point a click on the map means.
public struct JumpMap: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var index: Int
        public var real: CGRect
        public var drawn: CGRect
    }
    public var size: CGSize
    public var scale: CGFloat
    public var entries: [Entry]

    /// Fit all the displays (global coordinates) into `width` points across, with `padding` around the edge.
    public static func layout(displays: [CGRect], width: CGFloat, padding: CGFloat = 16, gap: CGFloat = 6) -> JumpMap {
        guard let first = displays.first else { return JumpMap(size: .zero, scale: 1, entries: []) }
        let union = displays.dropFirst().reduce(first) { $0.union($1) }
        let scale = (width - padding * 2) / max(union.width, 1)
        let entries = displays.enumerated().map { i, r -> Entry in
            let drawn = CGRect(x: padding + (r.minX - union.minX) * scale, y: padding + (r.minY - union.minY) * scale, width: r.width * scale, height: r.height * scale)
            return Entry(index: i, real: r, drawn: displays.count > 1 ? drawn.insetBy(dx: gap / 2, dy: gap / 2) : drawn)
        }
        return JumpMap(size: CGSize(width: width, height: union.height * scale + padding * 2), scale: scale, entries: entries)
    }

    /// The real point for a click on the map, or nil when the click is between displays.
    public func realPoint(forMapPoint m: CGPoint) -> CGPoint? {
        guard let e = entries.first(where: { $0.drawn.contains(m) }) else { return nil }
        let fx = (m.x - e.drawn.minX) / max(e.drawn.width, 1), fy = (m.y - e.drawn.minY) / max(e.drawn.height, 1)
        return CGPoint(x: e.real.minX + fx * e.real.width, y: e.real.minY + fy * e.real.height)
    }

    /// Where a real point sits on the map (for the marker showing where the pointer is now).
    public func mapPoint(forReal p: CGPoint) -> CGPoint? {
        guard let e = entries.first(where: { $0.real.contains(p) }) else { return nil }
        let fx = (p.x - e.real.minX) / max(e.real.width, 1), fy = (p.y - e.real.minY) / max(e.real.height, 1)
        return CGPoint(x: e.drawn.minX + fx * e.drawn.width, y: e.drawn.minY + fy * e.drawn.height)
    }
}
