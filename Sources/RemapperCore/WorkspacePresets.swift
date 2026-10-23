import CoreGraphics
import Foundation

// Placing a workspace item without capturing a window: the layout presets as fractions of a display, items made from an app and a preset, and
// the per-item edits (display, preset, numbers). No system calls, so all of it is tested. See docs/workspaces.md.

/// A named place on a display, as a fraction of its usable area. The fractions come from `WindowLayout`, so a preset lands exactly where the same
/// window layout action would put a window.
public enum WorkspacePreset: String, CaseIterable, Identifiable, Sendable {
    case wholeDisplay, leftHalf, rightHalf, centreHalf
    case firstThird, centreThird, lastThird, firstTwoThirds, lastTwoThirds
    case topLeft, topRight, bottomLeft, bottomRight

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wholeDisplay: return "Whole display"
        case .leftHalf: return "Left half"
        case .rightHalf: return "Right half"
        case .centreHalf: return "Centre half"
        case .firstThird: return "First third"
        case .centreThird: return "Middle third"
        case .lastThird: return "Last third"
        case .firstTwoThirds: return "First two thirds"
        case .lastTwoThirds: return "Last two thirds"
        case .topLeft: return "Top left quarter"
        case .topRight: return "Top right quarter"
        case .bottomLeft: return "Bottom left quarter"
        case .bottomRight: return "Bottom right quarter"
        }
    }

    /// The presets in menu order, in groups with a gap between them: whole, halves, thirds, quarters.
    public static let groups: [[WorkspacePreset]] = [
        [.wholeDisplay],
        [.leftHalf, .rightHalf, .centreHalf],
        [.firstThird, .centreThird, .lastThird, .firstTwoThirds, .lastTwoThirds],
        [.topLeft, .topRight, .bottomLeft, .bottomRight],
    ]

    private var layout: WindowLayout {
        switch self {
        case .wholeDisplay: return .maximise
        case .leftHalf: return .leftHalf
        case .rightHalf: return .rightHalf
        case .centreHalf: return .centreHalf
        case .firstThird: return .firstThird
        case .centreThird: return .centreThird
        case .lastThird: return .lastThird
        case .firstTwoThirds: return .firstTwoThirds
        case .lastTwoThirds: return .lastTwoThirds
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        }
    }

    /// The fractions of the display's usable area, rounded to four places and kept inside the display.
    public var frame: WorkspaceFrame {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let r = layout.target(in: unit, current: unit) ?? unit
        func round4(_ v: CGFloat) -> Double { (Double(v) * 10000).rounded() / 10000 }
        return WorkspaceFrame(x: round4(r.minX), y: round4(r.minY), w: round4(r.width), h: round4(r.height)).clamped
    }

    /// The preset a frame is (within a small tolerance), so a captured window can say "Left half" rather than numbers.
    public static func matching(_ frame: WorkspaceFrame?, tolerance: Double = 0.01) -> WorkspacePreset? {
        guard let f = frame else { return nil }
        return allCases.first { p in
            let t = p.frame
            return abs(t.x - f.x) <= tolerance && abs(t.y - f.y) <= tolerance && abs(t.w - f.w) <= tolerance && abs(t.h - f.h) <= tolerance
        }
    }
}

public extension WorkspaceDisplayRef {
    init(_ display: DisplayInfo) { self.init(index: display.index, name: display.name) }
}

/// Edits to one item or one workspace that need no window to capture.
public enum WorkspaceEdit {
    // MARK: One item's place

    /// An item for an app that need not be open: the app and bundle id, where it goes (a display and a preset), launched if closed.
    /// With no preset it only opens the app: no display and no frame are saved, so a run never moves its window.
    public static func item(appName: String, bundleID: String, display: DisplayInfo?, preset: WorkspacePreset?) -> WorkspaceItem {
        var item = WorkspaceItem(appName: appName, mac: WorkspaceMacApp(bundleID: bundleID), launchIfClosed: true)
        guard let preset else { return item }
        item.display = display.map { WorkspaceDisplayRef($0) }
        item.frame = preset.frame
        return item
    }

    /// The item set to a preset (on its display, or on `display` when one is given). Everything else about the item is kept.
    public static func placing(_ item: WorkspaceItem, preset: WorkspacePreset, display: DisplayInfo? = nil) -> WorkspaceItem {
        var out = item
        out.frame = preset.frame
        if let display { out.display = WorkspaceDisplayRef(display) }
        return out
    }

    /// The item moved to another display, with its place as it was. An item with no place yet fills the display, so the move means something.
    public static func moving(_ item: WorkspaceItem, to display: DisplayInfo) -> WorkspaceItem {
        var out = item
        out.display = WorkspaceDisplayRef(display)
        if out.frame == nil { out.frame = WorkspacePreset.wholeDisplay.frame }
        return out
    }

    /// The item with its place numbers typed in as percent of the display (0 to 100). The result is kept inside the display.
    public static func placing(_ item: WorkspaceItem, percentX x: Double, y: Double, width w: Double, height h: Double) -> WorkspaceItem {
        func f(_ v: Double) -> Double { v.isFinite ? (v / 100 * 10000).rounded() / 10000 : 0 }
        var out = item
        out.frame = WorkspaceFrame(x: f(x), y: f(y), w: f(w), h: f(h)).clamped
        return out
    }

    /// A frame as whole percent, for the number fields.
    public static func percents(_ frame: WorkspaceFrame) -> (x: Int, y: Int, w: Int, h: Int) {
        (Int((frame.x * 100).rounded()), Int((frame.y * 100).rounded()), Int((frame.w * 100).rounded()), Int((frame.h * 100).rounded()))
    }

    /// The item without a place: it is only opened.
    public static func notPlacing(_ item: WorkspaceItem) -> WorkspaceItem {
        var out = item
        out.frame = nil
        return out
    }

    // MARK: Order

    /// The items with one moved up (-1) or down (+1). Nothing changes at either end or for an id that is not there.
    public static func moved(_ items: [WorkspaceItem], id: String, by delta: Int) -> [WorkspaceItem] {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return items }
        let j = i + delta
        guard items.indices.contains(j) else { return items }
        var out = items
        out.swapAt(i, j)
        return out
    }

    // MARK: A whole workspace

    /// A copy with a new id, a new id for each item, a name nobody else has ("Morning setup copy", then "Morning setup copy 2") and today's date.
    /// Every other field, the Windows entries included, is kept.
    public static func duplicate(_ workspace: Workspace, existing: [Workspace], now: Date = Date()) -> Workspace {
        var copy = workspace
        copy.id = UUID().uuidString
        copy.name = WorkspaceNames.unique("\(workspace.name) copy", existing: existing)
        copy.createdAt = Workspace.timestamp(now)
        copy.items = workspace.items.map { var i = $0; i.id = UUID().uuidString; return i }
        return copy
    }
}
