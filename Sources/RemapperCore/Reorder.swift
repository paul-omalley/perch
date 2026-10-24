import Foundation

// Drag to reorder: the arithmetic behind a list whose rows can be picked up and put somewhere else. The dragged row follows the pointer with
// the offset it was grabbed at, the rows it passes slide out of its way (a gap opens where it would land), and on release it settles into
// that gap. All of it is plain numbers, so it is the same on the Mac and Windows and is tested. The view that draws it is
// `ReorderableColumn` in Settings/Reorder.swift; the spring it settles with is `PerchMotionTokens.momentum`.

public enum ReorderMath {
    /// The top edge of each row when they are stacked with `spacing` between them.
    public static func origins(heights: [Double], spacing: Double) -> [Double] {
        var y = 0.0
        var out: [Double] = []
        for h in heights { out.append(y); y += h + spacing }
        return out
    }

    /// Total height of the stack.
    public static func totalHeight(heights: [Double], spacing: Double) -> Double {
        heights.reduce(0, +) + spacing * Double(max(heights.count - 1, 0))
    }

    /// Where the dragged row would land if it were let go now: the number of other rows whose middles are above the dragged row's middle.
    /// `translation` is how far the pointer has moved since the grab. Rows are measured in their resting places, so the answer does not
    /// flicker as the others slide.
    public static func targetIndex(from: Int, translation: Double, heights: [Double], spacing: Double) -> Int {
        guard heights.indices.contains(from) else { return from }
        let top = origins(heights: heights, spacing: spacing)
        let middle = top[from] + heights[from] / 2 + translation
        var above = 0
        for i in heights.indices where i != from {
            if top[i] + heights[i] / 2 < middle { above += 1 }
        }
        return min(max(above, 0), heights.count - 1)
    }

    /// How far a row that is not being dragged has moved out of the way while row `from` is hovering over slot `target`.
    public static func shift(of index: Int, from: Int, target: Int, heights: [Double], spacing: Double) -> Double {
        guard heights.indices.contains(from), heights.indices.contains(index), index != from else { return 0 }
        let room = heights[from] + spacing
        if from < target, index > from, index <= target { return -room }
        if target < from, index >= target, index < from { return room }
        return 0
    }

    /// How far the dragged row has to travel from its resting place to sit in slot `target`.
    public static func settleOffset(from: Int, target: Int, heights: [Double], spacing: Double) -> Double {
        guard heights.indices.contains(from), heights.indices.contains(target), from != target else { return 0 }
        if target > from {
            let passed = heights[(from + 1)...target].reduce(0, +)
            return passed + spacing * Double(target - from)
        }
        let passed = heights[target..<from].reduce(0, +)
        return -(passed + spacing * Double(from - target))
    }

    /// Keeps the dragged row inside the list, so it cannot be carried off the top or the bottom.
    public static func clamped(translation: Double, from: Int, heights: [Double], spacing: Double) -> Double {
        guard heights.indices.contains(from) else { return 0 }
        let top = origins(heights: heights, spacing: spacing)[from]
        let room = totalHeight(heights: heights, spacing: spacing) - heights[from]
        return min(max(translation, -top), room - top)
    }

    /// The list after row `from` has been put in slot `to`.
    public static func moved<T>(_ items: [T], from: Int, to: Int) -> [T] {
        guard items.indices.contains(from), items.indices.contains(to), from != to else { return items }
        var out = items
        let row = out.remove(at: from)
        out.insert(row, at: to)
        return out
    }

    /// The slot for a "move up" or "move down" from the keyboard or VoiceOver, or nil at the end of the list.
    public static func step(index: Int, by delta: Int, count: Int) -> Int? {
        let to = index + delta
        guard index >= 0, index < count, to >= 0, to < count, delta != 0 else { return nil }
        return to
    }

    /// What VoiceOver says after a move: "Moved Coding to position 2 of 5".
    public static func announcement(name: String, to index: Int, count: Int) -> String {
        "Moved \(name) to position \(index + 1) of \(count)"
    }

    /// The offset a row should be drawn at straight after the list has been rearranged for a drop, so that nothing seems to jump: the row
    /// is where the hand left it, and it eases to rest from there.
    public static func carryOver(translation: Double, settle: Double) -> Double { translation - settle }
}
