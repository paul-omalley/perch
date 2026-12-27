import CoreGraphics
import Foundation

// Live draw: ink on a transparent overlay while the apps underneath keep running, with laser ink that fades and numbered step stamps. Points are in the
// overlay's coordinates (top left origin, y down) and times are seconds on any steady clock. No system calls; docs/live-draw.md.

public enum LiveDrawMode: String, Sendable {
    /// Not there; taking the mouse to draw; letting every click through with the ink left on screen.
    case off, draw, clickThrough

    /// Start or end live draw (it starts drawing).
    public var toggled: LiveDrawMode { self == .off ? .draw : .off }
    /// Switch between drawing and clicking through. From off it starts drawing.
    public var toggledThrough: LiveDrawMode { self == .draw ? .clickThrough : .draw }
}

/// A numbered circle.
public struct StepStamp: Equatable, Sendable {
    public var at: CGPoint
    public var number: Int
    public var colour: RGBA
}

/// One thing on the overlay: a stroke or a stamp. `diesAt` is nil for ink that stays.
public struct LiveItem: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        case stroke(Stroke)
        case stamp(StepStamp)
    }
    public var content: Content
    public var diesAt: Double?
}

public struct LiveInk: Sendable {
    public static let laserRange = 1.5...4.0
    /// The last part of a laser stroke's life, over which it fades out.
    public static let fadeSeconds = 0.6
    public static let stampRadius = 18.0

    /// The pen and the stroke being dragged. Finished strokes are kept here in `items`, not in the board.
    public var board: DrawingBoard
    public var laser = false
    public var laserSeconds = 2.5
    public private(set) var items: [LiveItem] = []
    private enum Step: Sendable { case added(LiveItem), erased([LiveItem]) }
    private var history: [Step] = []

    public init(board: DrawingBoard = DrawingBoard()) { self.board = board }

    /// Something is fading, so the overlay has to keep repainting.
    public var hasLaserInk: Bool { items.contains { $0.diesAt != nil } }

    /// The number the next stamp gets: one more than the highest showing, so undo and erase give numbers back.
    public var nextStamp: Int {
        1 + (items.compactMap { item -> Int? in if case .stamp(let s) = item.content { return s.number }; return nil }.max() ?? 0)
    }

    /// Finish the stroke in progress. A laser stroke's time starts now.
    public mutating func endStroke(at now: Double) {
        guard board.endStroke(), case .stroke(let s)? = board.items.last else { return }
        board.undo()
        let life = min(max(laserSeconds, Self.laserRange.lowerBound), Self.laserRange.upperBound)
        add(LiveItem(content: .stroke(s), diesAt: laser ? now + life : nil))
    }

    /// Put the next numbered circle down. Stamps stay, whatever the ink does.
    @discardableResult
    public mutating func stamp(at p: CGPoint) -> StepStamp {
        let c = board.penColour
        let stamp = StepStamp(at: p, number: nextStamp, colour: RGBA(c.r, c.g, c.b, 1))
        add(LiveItem(content: .stamp(stamp), diesAt: nil))
        return stamp
    }

    /// How solid an item is now, 0 to 1 (before the highlighter's own opacity).
    public static func opacity(_ item: LiveItem, at now: Double) -> Double {
        guard let end = item.diesAt else { return 1 }
        return min(max((end - now) / fadeSeconds, 0), 1)
    }

    /// Drop laser ink that has faded away, from the screen and from what undo could bring back. True when something on screen went.
    @discardableResult
    public mutating func expire(at now: Double) -> Bool {
        func dead(_ item: LiveItem) -> Bool { item.diesAt.map { $0 <= now } ?? false }
        let before = items.count
        items.removeAll(where: dead)
        history = history.compactMap { step in
            switch step {
            case .added(let item): return dead(item) ? nil : step
            case .erased(let all):
                let left = all.filter { !dead($0) }
                return left.isEmpty ? nil : .erased(left)
            }
        }
        return items.count != before
    }

    private mutating func add(_ item: LiveItem) { items.append(item); history.append(.added(item)) }

    @discardableResult
    public mutating func undo() -> Bool {
        guard let step = history.popLast() else { return false }
        switch step {
        case .added(let item): if let i = items.lastIndex(of: item) { items.remove(at: i) }
        case .erased(let all): items.insert(contentsOf: all, at: 0)
        }
        return true
    }

    @discardableResult
    public mutating func eraseAll() -> Bool {
        guard !items.isEmpty else { return false }
        history.append(.erased(items))
        items = []
        return true
    }
}
