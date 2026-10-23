import CoreGraphics
import Foundation

// The drawing model for Draw: strokes and shapes made from drag points, text, undo, erase and the whiteboard or blackboard. No system calls and
// no drawing; the Mac and Windows overlays paint what is here. Points are in the overlay's own coordinates (top left origin, y down).

public enum DrawShapeKind: String, Codable, Sendable, CaseIterable {
    case freehand, line, rectangle, ellipse, arrow
}

/// Which modifier keys are held while dragging, as the platform reports them. The rectangle key is Command on the Mac and Control on Windows;
/// the ellipse key is Option on the Mac and Tab on Windows.
public struct DrawModifiers: Equatable, Sendable {
    public var shift: Bool
    public var rectangleKey: Bool
    public var ellipseKey: Bool
    public init(shift: Bool = false, rectangleKey: Bool = false, ellipseKey: Bool = false) {
        self.shift = shift; self.rectangleKey = rectangleKey; self.ellipseKey = ellipseKey
    }

    /// Nothing held draws freehand; Shift a straight line; the rectangle key a rectangle; the ellipse key an ellipse; Shift with the rectangle key an arrow.
    public var kind: DrawShapeKind {
        if rectangleKey { return shift ? .arrow : .rectangle }
        if ellipseKey { return .ellipse }
        return shift ? .line : .freehand
    }
}

/// The six pen colours on the keys R G B O Y P.
public enum DrawPalette {
    public static let red = RGBA(1, 0.12, 0.10, 1)
    public static let green = RGBA(0.10, 0.78, 0.25, 1)
    public static let blue = RGBA(0.13, 0.42, 1, 1)
    public static let orange = RGBA(1, 0.58, 0.10, 1)
    public static let yellow = RGBA(1, 0.90, 0.10, 1)
    public static let pink = RGBA(1, 0.45, 0.75, 1)

    public static func colour(forKey key: Character) -> RGBA? {
        switch Character(key.lowercased()) {
        case "r": return red
        case "g": return green
        case "b": return blue
        case "o": return orange
        case "y": return yellow
        case "p": return pink
        default: return nil
        }
    }
}

/// Geometry of the shapes, from the two drag points.
public enum ShapeGeometry {
    /// The rectangle (or the box of an ellipse) between two corners, whichever way it was dragged.
    public static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    public static func distance(_ a: CGPoint, _ b: CGPoint) -> Double { Double(hypot(a.x - b.x, a.y - b.y)) }

    /// The two ends of the arrow head's barbs for an arrow from `tail` to `tip`. Both are the tip itself when there is no length.
    public static func arrowHead(tail: CGPoint, tip: CGPoint, width: Double) -> (left: CGPoint, right: CGPoint) {
        let length = distance(tail, tip)
        guard length > 0.001 else { return (tip, tip) }
        let head = min(max(14, width * 4), length * 0.6)
        let angle = atan2(Double(tip.y - tail.y), Double(tip.x - tail.x))
        let spread = 0.5                                              // about 28 degrees each side
        func barb(_ side: Double) -> CGPoint {
            CGPoint(x: tip.x - CGFloat(head * cos(angle + side)), y: tip.y - CGFloat(head * sin(angle + side)))
        }
        return (barb(spread), barb(-spread))
    }
}

/// One thing drawn with the pen: a freehand line (every point of the drag) or a shape (the point it started at and the point it is dragged to).
public struct Stroke: Equatable, Sendable {
    public var kind: DrawShapeKind
    public var points: [CGPoint]
    /// With the alpha already in it (the highlighter's is less than 1).
    public var colour: RGBA
    public var width: Double
    public var isHighlighter: Bool

    public init(kind: DrawShapeKind, points: [CGPoint], colour: RGBA, width: Double, isHighlighter: Bool = false) {
        self.kind = kind; self.points = points; self.colour = colour; self.width = width; self.isHighlighter = isHighlighter
    }

    public var start: CGPoint? { points.first }
    public var end: CGPoint? { points.last }

    /// A shape with no size (a click without a drag) is not worth keeping; a freehand click is a dot and is.
    public var isDrawable: Bool {
        guard let a = start, let b = end else { return false }
        if kind == .freehand { return true }
        return ShapeGeometry.distance(a, b) >= 1
    }

    /// Where the ink lands, for tests and for repainting only what changed.
    public var bounds: CGRect {
        guard let first = points.first else { return .null }
        var box = CGRect(origin: first, size: .zero)
        for p in points.dropFirst() { box = box.union(CGRect(origin: p, size: .zero)) }
        if kind != .freehand, let a = start, let b = end { box = ShapeGeometry.rect(from: a, to: b) }
        return box.insetBy(dx: -CGFloat(width) / 2, dy: -CGFloat(width) / 2)
    }
}

/// Typed text placed on the picture. `origin` is the top left of the first line.
public struct TextNote: Equatable, Sendable {
    public var text: String
    public var origin: CGPoint
    public var size: Double
    public var colour: RGBA
    public init(text: String, origin: CGPoint, size: Double, colour: RGBA) {
        self.text = text; self.origin = origin; self.size = size; self.colour = colour
    }
}

public enum DrawItem: Equatable, Sendable {
    case stroke(Stroke)
    case text(TextNote)
}

/// What the drawing sits on: the picture of the screen, or a white or black board.
public enum DrawBackdrop: String, Sendable, CaseIterable {
    case picture, white, black
}

/// Everything about one drawing session: what has been drawn, the pen, undo, the backdrop and the text being typed.
public struct DrawingBoard: Equatable, Sendable {
    public static let widthRange = 1.0...40.0
    public static let textSizeRange = 12.0...200.0
    /// The highlighter is a broad pen: this many times the pen width.
    public static let highlighterWidthFactor = 3.0

    public private(set) var items: [DrawItem] = []
    public private(set) var backdrop: DrawBackdrop = .picture
    /// The stroke being dragged now, shown but not yet kept.
    public private(set) var inProgress: Stroke?
    /// The text being typed now.
    public private(set) var pendingText: TextNote?
    private var history: [[DrawItem]] = []

    // The pen.
    public private(set) var penColour: RGBA
    public private(set) var penWidth: Double
    public private(set) var isHighlighter = false
    public var highlighterOpacity: Double
    public private(set) var textSize: Double

    public init(penColour: RGBA = ZoomToolsSettings.defaultPenColor, penWidth: Double = 4, highlighterOpacity: Double = 0.35, textSize: Double = 36) {
        self.penColour = penColour
        self.penWidth = min(max(penWidth, Self.widthRange.lowerBound), Self.widthRange.upperBound)
        self.highlighterOpacity = min(max(highlighterOpacity, 0.1), 0.8)
        self.textSize = min(max(textSize, Self.textSizeRange.lowerBound), Self.textSizeRange.upperBound)
    }

    public init(settings: ZoomToolsSettings) {
        let s = settings.clamped
        self.init(penColour: s.penColor, penWidth: s.penWidth, highlighterOpacity: s.highlighterOpacity, textSize: s.textSize)
    }

    public var isEmpty: Bool { items.isEmpty }
    public var canUndo: Bool { !history.isEmpty }

    // MARK: Pen

    /// The colour a new stroke gets, with the highlighter's see-through alpha when it is on.
    public var strokeColour: RGBA { RGBA(penColour.r, penColour.g, penColour.b, isHighlighter ? highlighterOpacity : 1) }
    public var strokeWidth: Double { isHighlighter ? penWidth * Self.highlighterWidthFactor : penWidth }

    /// A colour key was pressed: R G B O Y P. With Shift the pen becomes the highlighter in that colour. False for any other key.
    @discardableResult
    public mutating func pressColourKey(_ key: Character, shift: Bool) -> Bool {
        guard let c = DrawPalette.colour(forKey: key) else { return false }
        penColour = c; isHighlighter = shift
        return true
    }

    public mutating func setPenColour(_ c: RGBA) { penColour = RGBA(c.r, c.g, c.b, 1) }

    public mutating func adjustWidth(by delta: Double) {
        penWidth = min(max(penWidth + delta, Self.widthRange.lowerBound), Self.widthRange.upperBound)
    }

    public mutating func adjustTextSize(by delta: Double) {
        textSize = min(max(textSize + delta, Self.textSizeRange.lowerBound), Self.textSizeRange.upperBound)
        pendingText?.size = textSize
    }

    // MARK: Strokes

    /// A drag starts. `kind` is what the modifier keys say right now.
    public mutating func beginStroke(at p: CGPoint, kind: DrawShapeKind) {
        commitText()
        pathStorage = [p]
        inProgress = Stroke(kind: kind, points: [p], colour: strokeColour, width: strokeWidth, isHighlighter: isHighlighter)
    }

    /// The drag moves. The modifier keys may have changed since it began, so the shape can change as it goes: a freehand drag that gains Shift
    /// becomes a line from where it started, and drops back to the path it drew when Shift is let go.
    public mutating func extendStroke(to p: CGPoint, kind: DrawShapeKind) {
        guard var s = inProgress, let first = pathStorage.first else { return }
        if let last = pathStorage.last, ShapeGeometry.distance(last, p) >= 0.75 { pathStorage.append(p) }
        s.kind = kind
        s.points = kind == .freehand ? pathStorage : [first, p]
        inProgress = s
    }

    /// Every point of the drag so far, kept while a drag is temporarily a shape.
    private var pathStorage: [CGPoint] = []

    /// The drag ends. True when something was kept.
    @discardableResult
    public mutating func endStroke() -> Bool {
        defer { inProgress = nil; pathStorage = [] }
        guard let s = inProgress, s.isDrawable else { return false }
        push()
        items.append(.stroke(s))
        return true
    }

    /// Abandon the drag (the pointer left, or the mode ended).
    public mutating func cancelStroke() { inProgress = nil; pathStorage = [] }

    // MARK: Text

    /// Click to place text: the pen colour and the current size, typed at `p`. Whatever was being typed is kept first.
    public mutating func beginText(at p: CGPoint) {
        commitText()
        pendingText = TextNote(text: "", origin: p, size: textSize, colour: RGBA(penColour.r, penColour.g, penColour.b, 1))
    }

    public mutating func typeText(_ s: String) {
        guard pendingText != nil else { return }
        // Printable characters only: no control characters, and none of the private-use codes macOS gives the arrow and function keys.
        let printable = s.filter { ch in !ch.isNewline && (ch.unicodeScalars.first.map { $0.value >= 32 && $0.value != 127 && !(0xF700...0xF8FF).contains($0.value) } ?? false) }
        pendingText?.text += printable
    }

    public mutating func deleteBackward() {
        guard var t = pendingText, !t.text.isEmpty else { return }
        t.text.removeLast()
        pendingText = t
    }

    /// Return or Esc: keep what was typed (nothing when it is empty). True when a note was kept.
    @discardableResult
    public mutating func commitText() -> Bool {
        defer { pendingText = nil }
        guard let t = pendingText, !t.text.isEmpty else { return false }
        push()
        items.append(.text(t))
        return true
    }

    // MARK: Undo, erase and the backdrop

    private mutating func push() { history.append(items) }

    /// Command or Ctrl Z, as many times as you like. True when something was undone.
    @discardableResult
    public mutating func undo() -> Bool {
        guard let before = history.popLast() else { return false }
        items = before
        return true
    }

    /// E: clear everything drawn (undo brings it back). True when there was anything to clear.
    @discardableResult
    public mutating func eraseAll() -> Bool {
        guard !items.isEmpty else { return false }
        push()
        items = []
        return true
    }

    /// W (white) or K (black): the picture becomes that board; the same key again gives the picture back, the other key swaps boards.
    public mutating func toggleBackdrop(_ target: DrawBackdrop) {
        backdrop = backdrop == target ? .picture : target
    }

    /// The drawing is over (or a fresh one starts): nothing kept.
    public mutating func reset() {
        items = []; history = []; backdrop = .picture; inProgress = nil; pendingText = nil; pathStorage = []
    }
}
