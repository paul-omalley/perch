import CoreGraphics
import Foundation

// The logic behind Workspaces: where a window goes on the displays that are here now, what a run will do, which windows can be captured, names, and
// the words that sum a run up. No system calls, so all of it is tested.

/// A display as the layout code needs it. Coordinates are global with a top left origin (the accessibility API's).
public struct DisplayInfo: Equatable, Sendable {
    public var name: String
    public var index: Int
    /// The whole display.
    public var frame: CGRect
    /// Below the menu bar and clear of the Dock.
    public var usable: CGRect
    public var isMain: Bool
    public init(name: String, index: Int, frame: CGRect, usable: CGRect? = nil, isMain: Bool = false) {
        self.name = name; self.index = index; self.frame = frame; self.usable = usable ?? frame; self.isMain = isMain
    }
}

public enum WorkspaceLayout {
    public struct Placement: Equatable, Sendable {
        public var rect: CGRect
        public var display: DisplayInfo
        /// The display the item named is not here, so another was used.
        public var usedFallback: Bool
    }

    /// The display an item's reference means now: by name (and when two share a name, the one at the same position), then by position, then the main one.
    public static func display(for ref: WorkspaceDisplayRef?, in displays: [DisplayInfo]) -> (display: DisplayInfo, fallback: Bool)? {
        guard !displays.isEmpty else { return nil }
        let main = displays.first(where: \.isMain) ?? displays[0]
        guard let ref else { return (main, false) }
        let name = ref.name.trimmingCharacters(in: .whitespaces).lowercased()
        if !name.isEmpty {
            let named = displays.filter { $0.name.lowercased() == name }
            if let exact = named.first(where: { $0.index == ref.index }) ?? named.first { return (exact, false) }
        }
        if let byIndex = displays.first(where: { $0.index == ref.index }) { return (byIndex, !name.isEmpty) }
        return (main, true)
    }

    /// Where an item's window goes: its fraction of the chosen display's usable area, kept inside it. Nil when the item has no frame to place or
    /// there are no displays.
    public static func resolve(item: WorkspaceItem, displays: [DisplayInfo]) -> Placement? {
        guard let frame = item.frame, let (display, fallback) = display(for: item.display, in: displays) else { return nil }
        let f = frame.clamped, area = display.usable
        let rect = CGRect(x: area.minX + f.x * area.width, y: area.minY + f.y * area.height, width: f.w * area.width, height: f.h * area.height)
        let whole = CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded())
        return Placement(rect: clamp(whole, in: area), display: display, usedFallback: fallback)
    }

    /// A rectangle moved and shrunk so it lies inside `area`.
    public static func clamp(_ rect: CGRect, in area: CGRect) -> CGRect {
        let w = min(rect.width, area.width), h = min(rect.height, area.height)
        return CGRect(x: min(max(rect.minX, area.minX), area.maxX - w), y: min(max(rect.minY, area.minY), area.maxY - h), width: w, height: h)
    }

    /// The display holding most of a window (or the nearest to its middle when it is on none).
    public static func displayHolding(_ rect: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        func area(_ r: CGRect) -> CGFloat { r.isNull || r.isEmpty ? 0 : r.width * r.height }
        guard let best = displays.max(by: { area(rect.intersection($0.frame)) < area(rect.intersection($1.frame)) }) else { return nil }
        if area(rect.intersection(best.frame)) > 0 { return best }
        let mid = CGPoint(x: rect.midX, y: rect.midY)
        return displays.min { distance(mid, $0.frame) < distance(mid, $1.frame) }
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX), dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// A window's place as the item stores it: the display it is on and its fraction of that display's usable area.
    public static func capture(_ rect: CGRect, displays: [DisplayInfo]) -> (display: WorkspaceDisplayRef, frame: WorkspaceFrame)? {
        guard let d = displayHolding(rect, in: displays), d.usable.width > 0, d.usable.height > 0 else { return nil }
        let a = d.usable
        let f = WorkspaceFrame(x: (rect.minX - a.minX) / a.width, y: (rect.minY - a.minY) / a.height, w: rect.width / a.width, h: rect.height / a.height)
        return (WorkspaceDisplayRef(index: d.index, name: d.name), WorkspaceFrame(x: round4(f.x), y: round4(f.y), w: round4(f.w), h: round4(f.h)).clamped)
    }

    private static func round4(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }
}

// MARK: What a run will do

/// An app that is running now, as far as the plan needs to know.
public struct RunningAppInfo: Equatable, Sendable {
    public var bundleID: String?
    public var name: String
    public var pid: Int32
    public init(bundleID: String?, name: String, pid: Int32) { self.bundleID = bundleID; self.name = name; self.pid = pid }
}

public enum WorkspaceAction: Equatable, Sendable {
    /// The app is open: only its window is placed.
    case move
    /// The app is closed: open it, wait for its first window, then place it.
    case launch
    /// Nothing to do, and why.
    case skip(String)
}

public struct WorkspaceStep: Equatable, Sendable {
    public var itemIndex: Int
    public var item: WorkspaceItem
    public var action: WorkspaceAction
    public var app: RunningAppInfo?
}

public enum WorkspacePlan {
    /// What a run does, item by item and in order: which to launch, which only to move, and which to skip and why. Mac items need a `mac` entry
    /// with a bundle id; an item that is closed and not set to launch is skipped.
    public static func make(workspace: Workspace, running: [RunningAppInfo]) -> [WorkspaceStep] {
        workspace.items.enumerated().map { index, item in
            let label = item.appName.isEmpty ? (item.mac?.bundleID ?? "An app") : item.appName
            guard let bundleID = item.mac?.bundleID, !bundleID.isEmpty else {
                return WorkspaceStep(itemIndex: index, item: item, action: .skip("\(label) has no Mac app"), app: nil)
            }
            let app = running.first { $0.bundleID?.lowercased() == bundleID.lowercased() }
            if let app { return WorkspaceStep(itemIndex: index, item: item, action: .move, app: app) }
            if item.launchIfClosed { return WorkspaceStep(itemIndex: index, item: item, action: .launch, app: nil) }
            return WorkspaceStep(itemIndex: index, item: item, action: .skip("\(label) is not open"), app: nil)
        }
    }

    /// Whether a window title fits the item's `titleContains` (anything fits when it has none).
    public static func titleMatches(_ title: String, item: WorkspaceItem) -> Bool {
        guard let want = item.titleContains?.trimmingCharacters(in: .whitespaces), !want.isEmpty else { return true }
        return title.range(of: want, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}

/// What happened to one item.
public struct WorkspaceOutcome: Equatable, Sendable {
    public enum Kind: String, Sendable { case launched, moved, skipped, failed }
    public var itemName: String
    public var kind: Kind
    public var note: String
    /// What the automation API adds to the per-item result of a run (docs/cli-api-v2.md section 6.2). The app's own summary ignores these.
    /// A code for why it was skipped or failed (`WorkspaceReason`), an error code for a failure, where the window went and on which display (0-based).
    public var reason: String?
    public var errorCode: String?
    public var frame: CGRect?
    public var displayIndex: Int?
    public init(itemName: String, kind: Kind, note: String = "", reason: String? = nil, errorCode: String? = nil, frame: CGRect? = nil, displayIndex: Int? = nil) {
        self.itemName = itemName; self.kind = kind; self.note = note; self.reason = reason; self.errorCode = errorCode; self.frame = frame; self.displayIndex = displayIndex
    }
}

public enum WorkspaceSummary {
    /// 'Launched 3, moved 2, skipped 1: Foo has no Mac app'. Zero counts are left out; at most two reasons are given.
    public static func text(_ outcomes: [WorkspaceOutcome]) -> String {
        guard !outcomes.isEmpty else { return "Nothing to do" }
        func count(_ k: WorkspaceOutcome.Kind) -> Int { outcomes.filter { $0.kind == k }.count }
        var parts: [String] = []
        if count(.launched) > 0 { parts.append("Launched \(count(.launched))") }
        if count(.moved) > 0 { parts.append("moved \(count(.moved))") }
        if count(.skipped) > 0 { parts.append("skipped \(count(.skipped))") }
        if count(.failed) > 0 { parts.append("could not place \(count(.failed))") }
        var line = parts.joined(separator: ", ")
        line = line.prefix(1).uppercased() + line.dropFirst()
        let notes = outcomes.filter { ($0.kind == .skipped || $0.kind == .failed) && !$0.note.isEmpty }.map(\.note)
        if !notes.isEmpty {
            line += ": " + notes.prefix(2).joined(separator: "; ") + (notes.count > 2 ? " and \(notes.count - 2) more" : "")
        }
        return line
    }
}

// MARK: Capturing open windows

public enum WorkspaceCapture {
    /// The windows a person may choose from: visible, ordinary, titled windows of regular apps. Not Perch, the Dock or the menu bar, not tool or
    /// helper windows, and not minimised or hidden ones. Without Screen Recording permission macOS gives no window titles, so `requireTitle` can be
    /// switched off and the app's name stands in.
    public static func candidates(from windows: [OpenWindow], ownPID: Int32, ownBundleID: String? = nil, requireTitle: Bool = true) -> [OpenWindow] {
        windows.filter { w in
            guard w.pid != ownPID, w.layer == 0, w.alpha > 0.05, w.isOnScreen, !w.isMinimised, !w.isAppHidden, w.isRegularApp, w.isBigEnough, w.isStandard != false else { return false }
            guard !OpenWindow.systemOwners.contains(w.appName), !w.appName.isEmpty else { return false }
            if let ownBundleID, w.bundleID == ownBundleID { return false }
            if requireTitle, w.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
            return true
        }
    }

    /// Items for the chosen windows, in the order given. An app with one chosen window gets no title filter; an app with several gets each window's
    /// title, so each item finds its own window again.
    public static func makeItems(from chosen: [OpenWindow], displays: [DisplayInfo]) -> [WorkspaceItem] {
        let perApp = Dictionary(grouping: chosen, by: { $0.bundleID ?? $0.appName }).mapValues(\.count)
        return chosen.map { w in
            let place = WorkspaceLayout.capture(w.frame, displays: displays)
            let several = (perApp[w.bundleID ?? w.appName] ?? 1) > 1
            let title = w.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return WorkspaceItem(appName: w.appName, mac: w.bundleID.map { WorkspaceMacApp(bundleID: $0) }, titleContains: several && !title.isEmpty ? title : nil,
                                 display: place?.display, frame: place?.frame, launchIfClosed: true)
        }
    }

    /// One line about a window for the capture sheet: the display it is on.
    public static func displayName(for w: OpenWindow, displays: [DisplayInfo]) -> String {
        guard displays.count > 1, let d = WorkspaceLayout.displayHolding(w.frame, in: displays) else { return "" }
        return d.name.isEmpty ? "Display \(d.index + 1)" : d.name
    }
}

// MARK: Names and lookup

public enum WorkspaceNames {
    /// A name nobody else has: the wanted one, or it with " 2", " 3" and so on. `except` is the workspace being renamed.
    public static func unique(_ wanted: String, existing: [Workspace], except id: String? = nil) -> String {
        var base = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = "Workspace" }
        let taken = Set(existing.filter { $0.id != id }.map { $0.name.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    /// The name a new capture starts with: "Workspace 1", "Workspace 2", whichever is free.
    public static func suggested(existing: [Workspace]) -> String {
        var n = existing.count + 1
        let taken = Set(existing.map { $0.name.lowercased() })
        while taken.contains("workspace \(n)") { n += 1 }
        return "Workspace \(n)"
    }

    /// A workspace by its id, its name (case does not matter), or a name that only one workspace contains. A reason in words when there is none or
    /// several.
    public static func find(_ key: String, in list: [Workspace]) -> Result<Workspace, AutomationError> {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return .failure(AutomationError("Give the name or id of a workspace.", kind: .invalid)) }
        if let w = list.first(where: { $0.id.lowercased() == k.lowercased() }) { return .success(w) }
        let exact = list.filter { $0.name.lowercased() == k.lowercased() }
        if exact.count == 1 { return .success(exact[0]) }
        if exact.count > 1 { return .failure(AutomationError("More than one workspace is called \"\(k)\". Use its id.", kind: .ambiguous)) }
        let partial = list.filter { $0.name.lowercased().contains(k.lowercased()) }
        if partial.count == 1 { return .success(partial[0]) }
        if partial.count > 1 { return .failure(AutomationError("\"\(k)\" fits \(partial.count) workspaces: \(partial.map(\.name).joined(separator: ", "))", kind: .ambiguous)) }
        return .failure(AutomationError("There is no workspace called \"\(k)\".", kind: .notFound))
    }
}

/// Did a window end up where it was asked to go? An app can refuse a size (a minimum, or the old display's limit while it is still on it),
/// so placement reads the frame back and tries again while the size is short. Pure, so it is tested.
public enum PlacementCheck {
    /// True when the window's size is noticeably short of (or past) the target, so the move and resize should be repeated.
    /// A window that cannot reach the target size at all (its own minimum or maximum) stops after the caller's attempts.
    public static func needsAnotherTry(now: CGRect, target: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(now.width - target.width) > tolerance || abs(now.height - target.height) > tolerance
            || abs(now.minX - target.minX) > tolerance || abs(now.minY - target.minY) > tolerance
    }
}
