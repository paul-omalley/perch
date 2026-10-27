import CoreGraphics
import Foundation

// The named places on a display that the API accepts (`--layout left-half`), how a frame reads in words, how a person names a display, and how a
// frame is checked. The same table and rules are in the Windows module (`WorkspaceLayouts.cs`); the conformance cases pin both. No system calls.

public enum WorkspaceLayouts {
    public struct Layout: Equatable, Sendable {
        public var name: String
        public var title: String
        /// Fractions of the display's usable area, rounded to four places. Nil for `just-open` (open the app, do not place it).
        public var frame: WorkspaceFrame?
    }

    private static func f(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> WorkspaceFrame { WorkspaceFrame(x: x, y: y, w: w, h: h) }

    public static let all: [Layout] = [
        Layout(name: "whole-display", title: "Whole display", frame: f(0, 0, 1, 1)),
        Layout(name: "left-half", title: "Left half", frame: f(0, 0, 0.5, 1)),
        Layout(name: "right-half", title: "Right half", frame: f(0.5, 0, 0.5, 1)),
        Layout(name: "top-half", title: "Top half", frame: f(0, 0, 1, 0.5)),
        Layout(name: "bottom-half", title: "Bottom half", frame: f(0, 0.5, 1, 0.5)),
        Layout(name: "centre-half", title: "Centre half", frame: f(0.25, 0, 0.5, 1)),
        Layout(name: "first-third", title: "First third", frame: f(0, 0, 0.3333, 1)),
        Layout(name: "centre-third", title: "Middle third", frame: f(0.3333, 0, 0.3333, 1)),
        Layout(name: "last-third", title: "Last third", frame: f(0.6667, 0, 0.3333, 1)),
        Layout(name: "first-two-thirds", title: "First two thirds", frame: f(0, 0, 0.6667, 1)),
        Layout(name: "last-two-thirds", title: "Last two thirds", frame: f(0.3333, 0, 0.6667, 1)),
        Layout(name: "top-left", title: "Top left quarter", frame: f(0, 0, 0.5, 0.5)),
        Layout(name: "top-right", title: "Top right quarter", frame: f(0.5, 0, 0.5, 0.5)),
        Layout(name: "bottom-left", title: "Bottom left quarter", frame: f(0, 0.5, 0.5, 0.5)),
        Layout(name: "bottom-right", title: "Bottom right quarter", frame: f(0.5, 0.5, 0.5, 0.5)),
        Layout(name: "just-open", title: "Just open it, do not place it", frame: nil),
    ]

    public static var names: [String] { all.map(\.name) }

    private static func squash(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// A layout by name. `left-half`, `leftHalf` and `Left half` all find the same one.
    public static func named(_ text: String) -> Layout? {
        let key = squash(text)
        if key == "centrethird" || key == "middlethird" { return all.first { $0.name == "centre-third" } }
        if key == "centerhalf" { return all.first { $0.name == "centre-half" } }
        return all.first { squash($0.name) == key }
    }

    /// The layout a frame is, within a small tolerance (so a captured window can say "Left half"). Nil for a frame of its own or no frame.
    public static func matching(_ frame: WorkspaceFrame?, tolerance: Double = 0.01) -> Layout? {
        guard let frame else { return nil }
        return all.first { l in
            guard let t = l.frame else { return false }
            return abs(t.x - frame.x) <= tolerance && abs(t.y - frame.y) <= tolerance && abs(t.w - frame.w) <= tolerance && abs(t.h - frame.h) <= tolerance
        }
    }

    /// A whole number of percent, halves rounded away from zero (the Windows module rounds the same way).
    static func percent(_ v: Double) -> Int { Int((v * 100).rounded(.toNearestOrAwayFromZero)) }

    /// A frame in words: "Left half", or "40% wide, 100% tall, at 0%, 0%".
    public static func words(_ frame: WorkspaceFrame) -> String {
        if let l = matching(frame) { return l.title }
        return "\(percent(frame.w))% wide, \(percent(frame.h))% tall, at \(percent(frame.x))%, \(percent(frame.y))%"
    }

    /// Four places, halves away from zero.
    public static func round4(_ v: Double) -> Double { (v * 10000).rounded(.toNearestOrAwayFromZero) / 10000 }
}

public enum WorkspaceFrames {
    public static let minimumSide = 0.05

    /// A frame from what a person sent: `{x,y,w,h}` or the text `x,y,w,h` (commas or spaces). Fractions of the display, checked strictly:
    /// x and y from 0 to 1, w and h from 0.05 to 1, and the window must fit on the display. Four places are kept.
    public static func parse(_ value: JSONValue, path: String = "frame") -> Result<WorkspaceFrame, Failure> {
        var numbers: [String: Double] = [:]
        func bad(_ message: String) -> Result<WorkspaceFrame, Failure> {
            .failure(.validation(message, problems: [Failure.problem(path: path, code: "bad-frame", message: message)], hint: "A frame is fractions of the display: x, y, w and h, for example 0, 0, 0.5, 1."))
        }
        if let text = value.asString {
            let parts = text.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
            guard parts.count == 4, let x = Double(parts[0]), let y = Double(parts[1]), let w = Double(parts[2]), let h = Double(parts[3]) else { return bad("The frame must be four numbers: x,y,w,h.") }
            numbers = ["x": x, "y": y, "w": w, "h": h]
        } else if let o = value.asObject {
            for key in ["x", "y", "w", "h"] {
                guard let n = o[key]?.asDouble else { return bad("The frame needs a number for \(key).") }
                numbers[key] = n
            }
            if let extra = o.keys.sorted().first(where: { !["x", "y", "w", "h"].contains($0) }) { return bad("The frame has no \"\(extra)\" member.") }
        } else { return bad("The frame must be {x, y, w, h} or the text x,y,w,h.") }
        let x = numbers["x"]!, y = numbers["y"]!, w = numbers["w"]!, h = numbers["h"]!
        guard [x, y, w, h].allSatisfy({ $0.isFinite }) else { return bad("The frame numbers must be finite.") }
        guard x >= 0, x <= 1, y >= 0, y <= 1 else { return bad("x and y are from 0 to 1.") }
        guard w >= minimumSide, w <= 1, h >= minimumSide, h <= 1 else { return bad("w and h are from 0.05 to 1.") }
        guard x + w <= 1.0001, y + h <= 1.0001 else { return bad("The window must fit on the display: x + w and y + h are at most 1.") }
        return .success(WorkspaceFrame(x: WorkspaceLayouts.round4(x), y: WorkspaceLayouts.round4(y), w: WorkspaceLayouts.round4(w), h: WorkspaceLayouts.round4(h)))
    }
}

public enum WorkspaceDisplayRefs {
    /// A display by what a person types (docs/cli-api-v2.md section 5.2): `main` or `primary`, a 1-based number, an id, or a name (exact, then a unique start).
    public static func resolve(_ text: String, in displays: [WorkspaceDisplay], options: RefOptions = RefOptions()) -> Result<(WorkspaceDisplay, RefMatch), Failure> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failure(.invalid("Give a display: main, a number, an id or a name.", reason: "empty-ref", member: "display")) }
        if displays.isEmpty { return .failure(Failure(.notFound, "There are no displays to choose from.", details: ["kind": "display", "ref": .string(text)])) }
        let lower = trimmed.lowercased()
        if lower == "main" || lower == "primary" { return .success((displays.first { $0.info.isMain } ?? displays[0], .name)) }
        if !displays.contains(where: { $0.id.lowercased() == lower }), let n = Int(lower), n >= 1 {
            if let d = displays.first(where: { $0.info.index + 1 == n }) { return .success((d, .id)) }
            return .failure(Failure(.notFound, "There is no display number \(n) (there are \(displays.count)).", details: ["kind": "display", "ref": .string(text)]))
        }
        let candidates = displays.map { RefCandidate(id: $0.id, name: $0.name) }
        switch Ref.resolve(kind: "display", ref: trimmed, in: candidates, options: options) {
        case .failure(let f): return .failure(f)
        case .success(let (c, how)): return .success((displays.first { $0.id == c.id }!, how))
        }
    }

    /// What an item stores for a display: its 0-based position and its name.
    public static func ref(for d: WorkspaceDisplay) -> WorkspaceDisplayRef { WorkspaceDisplayRef(index: d.info.index, name: d.info.name) }
}
