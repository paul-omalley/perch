import CoreGraphics
import Foundation

// Always On Top (on the Mac, a floating live copy of a window) and the settings it shares with Windows. Pure logic only, no system calls, so
// it is tested. The design is in docs/workspaces.md.

public struct WindowToolsSettings: Codable, Equatable, Sendable {
    /// The shortcut that pins or unpins the front window (a macOS key code; nil for none).
    public var alwaysOnTopKeyCode: Int?
    /// Control, option, command and shift by name (option is Alt and command is Win on Windows).
    public var alwaysOnTopModifiers: [String]
    /// A thin coloured line around a pinned window (on the Mac, around its floating copy).
    public var pinBorder: Bool
    public var pinBorderColor: RGBA
    /// 0.3 to 1.
    public var pinOpacity: Double
    /// Mouse clicks go through the pinned copy to whatever is under it.
    public var pinClickThrough: Bool
    /// Mac: the copy hides while the real window is the front one, so you never see two.
    public var pinHideWhenFront: Bool
    /// Mac: clicks on the copy are sent to the real window at the matching point.
    public var pinSendClicks: Bool

    public static let defaultBorderColor = RGBA(0.20, 0.55, 1.0, 1)

    public init(alwaysOnTopKeyCode: Int? = nil, alwaysOnTopModifiers: [String] = [], pinBorder: Bool = true, pinBorderColor: RGBA = WindowToolsSettings.defaultBorderColor,
                pinOpacity: Double = 1, pinClickThrough: Bool = false, pinHideWhenFront: Bool = true, pinSendClicks: Bool = false) {
        self.alwaysOnTopKeyCode = alwaysOnTopKeyCode; self.alwaysOnTopModifiers = alwaysOnTopModifiers
        self.pinBorder = pinBorder; self.pinBorderColor = pinBorderColor; self.pinOpacity = pinOpacity
        self.pinClickThrough = pinClickThrough; self.pinHideWhenFront = pinHideWhenFront; self.pinSendClicks = pinSendClicks
    }

    /// Tolerant: a missing or odd key falls back to its default, so a file from Windows or an older build still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = WindowToolsSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        alwaysOnTopKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .alwaysOnTopKeyCode)) ?? nil
        alwaysOnTopModifiers = get(.alwaysOnTopModifiers, d.alwaysOnTopModifiers)
        pinBorder = get(.pinBorder, d.pinBorder); pinBorderColor = get(.pinBorderColor, d.pinBorderColor)
        pinOpacity = get(.pinOpacity, d.pinOpacity); pinClickThrough = get(.pinClickThrough, d.pinClickThrough)
        pinHideWhenFront = get(.pinHideWhenFront, d.pinHideWhenFront); pinSendClicks = get(.pinSendClicks, d.pinSendClicks)
    }

    public var clamped: WindowToolsSettings {
        var s = self
        s.pinOpacity = min(max(pinOpacity.isFinite ? pinOpacity : 1, 0.3), 1)
        s.alwaysOnTopModifiers = Self.cleanModifiers(alwaysOnTopModifiers)
        s.pinBorderColor = RGBA(min(max(pinBorderColor.r, 0), 1), min(max(pinBorderColor.g, 0), 1), min(max(pinBorderColor.b, 0), 1), 1)
        return s
    }

    /// Only the four modifier names, once each, in a fixed order.
    public static func cleanModifiers(_ names: [String]) -> [String] {
        let lowered = Set(names.map { $0.lowercased() })
        return ["control", "option", "command", "shift"].filter { lowered.contains($0) }
    }
}

// MARK: The windows Perch can see

/// One window as the window list reports it: what Always On Top picks from and what Workspaces captures. Coordinates are global, top left origin.
public struct OpenWindow: Equatable, Sendable {
    public var id: Int
    public var pid: Int32
    public var appName: String
    public var bundleID: String?
    public var title: String
    /// 0 is an ordinary window; menu bars, the Dock, overlays and floating panels sit at other levels.
    public var layer: Int
    public var frame: CGRect
    public var alpha: Double
    public var isOnScreen: Bool
    public var isMinimised: Bool
    /// The app is hidden (Command H).
    public var isAppHidden: Bool
    /// A regular app (it has a Dock icon), not an accessory or background one.
    public var isRegularApp: Bool
    /// What the accessibility API says when known: true for a standard window, false for a dialog, panel or tool window.
    public var isStandard: Bool?

    public init(id: Int, pid: Int32, appName: String, bundleID: String? = nil, title: String = "", layer: Int = 0, frame: CGRect,
                alpha: Double = 1, isOnScreen: Bool = true, isMinimised: Bool = false, isAppHidden: Bool = false, isRegularApp: Bool = true, isStandard: Bool? = nil) {
        self.id = id; self.pid = pid; self.appName = appName; self.bundleID = bundleID; self.title = title; self.layer = layer; self.frame = frame
        self.alpha = alpha; self.isOnScreen = isOnScreen; self.isMinimised = isMinimised; self.isAppHidden = isAppHidden
        self.isRegularApp = isRegularApp; self.isStandard = isStandard
    }

    /// The smallest window worth pinning or capturing (anything smaller is a helper, a badge or a sliver).
    public static let minimumSize = CGSize(width: 120, height: 80)
    public var isBigEnough: Bool { frame.width >= Self.minimumSize.width && frame.height >= Self.minimumSize.height }

    /// Apps that own windows Perch should never pin or capture.
    public static let systemOwners: Set<String> = ["Window Server", "Dock", "SystemUIServer", "Control Centre", "Control Center", "Notification Centre", "Notification Center", "Spotlight", "loginwindow", "WindowManager"]
}

public enum PinTarget {
    /// The window to pin: the front app's topmost ordinary window, or when Perch itself is in front, the topmost ordinary window of anything else.
    /// `windows` is in the window list's own order, front first. Nil when there is nothing sensible to pin.
    public static func choose(windows: [OpenWindow], frontPID: Int32?, ownPID: Int32) -> OpenWindow? {
        let usable = windows.filter { isPinnable($0, ownPID: ownPID) }
        if let frontPID, frontPID != ownPID, let w = usable.first(where: { $0.pid == frontPID }) { return w }
        return usable.first
    }

    public static func isPinnable(_ w: OpenWindow, ownPID: Int32) -> Bool {
        w.pid != ownPID && w.layer == 0 && w.alpha > 0.05 && w.isOnScreen && !w.isMinimised && w.isBigEnough && !OpenWindow.systemOwners.contains(w.appName) && w.isStandard != false
    }

    /// Whether a pinned window has closed: it is not in the window list at all, or it is there only as a fully see-through, off-screen ghost (what
    /// the window server keeps for a moment, or for good, after an app closes a window it has not yet freed). A minimised or hidden window is not gone.
    public static func isGone(_ window: OpenWindow?) -> Bool {
        guard let window else { return true }
        return !window.isOnScreen && window.alpha < 0.01
    }

    /// The id of the window that is in front of the others (the first ordinary window that is not Perch's), used to decide whether a pinned
    /// window's real self is the front one.
    public static func frontWindowID(windows: [OpenWindow], ownPID: Int32) -> Int? {
        windows.first { $0.pid != ownPID && $0.layer == 0 && $0.alpha > 0.05 && $0.isOnScreen && $0.isBigEnough && !OpenWindow.systemOwners.contains($0.appName) }?.id
    }
}

/// What the toggle does with the window that is in front.
public enum PinDecision: Equatable, Sendable {
    case pin(OpenWindow)
    case unpin(Int)
    case nothing(String)

    public static func toggle(target: OpenWindow?, pinned: Set<Int>) -> PinDecision {
        guard let target else { return .nothing("There is no window to pin") }
        return pinned.contains(target.id) ? .unpin(target.id) : .pin(target)
    }

    /// Words for the on-screen flash.
    public static func message(for decision: PinDecision) -> String {
        switch decision {
        case .pin(let w): return "Pinned " + PinText.name(of: w)
        case .unpin: return "Unpinned"
        case .nothing(let why): return why
        }
    }
}

// MARK: Geometry of the floating copy

public enum PinGeometry {
    /// The width a copy is never made narrower than.
    public static let minimumWidth: CGFloat = 140

    /// The first size of a copy: the window's own size, scaled down (never up) to fit inside `fraction` of the display's usable area.
    public static func initialSize(window: CGSize, display: CGRect, fraction: CGFloat = 0.5) -> CGSize {
        guard window.width > 0, window.height > 0 else { return CGSize(width: 320, height: 200) }
        let scale = min(1, display.width * fraction / window.width, display.height * fraction / window.height)
        return CGSize(width: max(minimumWidth, (window.width * scale).rounded()), height: max(minimumWidth * window.height / window.width, (window.height * scale).rounded()))
    }

    /// A size that keeps `aspect` (width over height) near what the person dragged to. `old` is the size before the drag: whichever side moved more
    /// (the height counted in widths) leads and the other follows. No narrower than the minimum, no bigger than `limit` (0 for no limit on a side).
    public static func fit(proposed: CGSize, from old: CGSize, aspect: CGFloat, limit: CGSize) -> CGSize {
        guard aspect > 0, aspect.isFinite else { return proposed }
        let widthMove = abs(proposed.width - old.width)
        let heightMove = abs(proposed.height - old.height) * aspect
        var w = widthMove >= heightMove ? proposed.width : proposed.height * aspect
        w = max(w, minimumWidth)
        var h = w / aspect
        if limit.width > 0, w > limit.width { w = limit.width; h = w / aspect }
        if limit.height > 0, h > limit.height { h = limit.height; w = h * aspect }
        return CGSize(width: w.rounded(), height: h.rounded())
    }

    /// Where the copy first sits: in the corner of the display's usable area (bottom right), each copy a little above and left of the last.
    public static func corner(size: CGSize, in area: CGRect, index: Int, margin: CGFloat = 16) -> CGPoint {
        let step = CGFloat(index % 6) * 28
        let x = area.maxX - size.width - margin - step
        let y = area.maxY - size.height - margin - step
        return CGPoint(x: max(area.minX, x), y: max(area.minY, y))
    }

    /// Keep a copy where it can be reached: at least `grab` points of it inside the area.
    public static func keepReachable(_ frame: CGRect, in area: CGRect, grab: CGFloat = 60) -> CGRect {
        var f = frame
        if f.maxX < area.minX + grab { f.origin.x = area.minX + grab - f.width }
        if f.minX > area.maxX - grab { f.origin.x = area.maxX - grab }
        if f.minY < area.minY { f.origin.y = area.minY }
        if f.minY > area.maxY - grab { f.origin.y = area.maxY - grab }
        return f
    }

    /// The point in the real window that matches a click in the copy. `local` is in the copy's own coordinates (origin top left); the result is
    /// in global coordinates (origin top left), for `CGEvent`. Nil when the click falls outside the copy.
    public static func clickTarget(local: CGPoint, copySize: CGSize, window: CGRect) -> CGPoint? {
        guard copySize.width > 0, copySize.height > 0, local.x >= 0, local.y >= 0, local.x <= copySize.width, local.y <= copySize.height else { return nil }
        return CGPoint(x: window.minX + local.x / copySize.width * window.width, y: window.minY + local.y / copySize.height * window.height)
    }

    /// Whether the copy is shown: always, unless it is set to hide while the real window is in front and that window is the front one.
    public static func copyShown(hideWhenFront: Bool, frontWindowID: Int?, pinnedID: Int) -> Bool {
        !(hideWhenFront && frontWindowID == pinnedID)
    }

    /// Whether the real window has changed shape enough since the copy was made to rebuild the capture (its proportions changed).
    public static func aspectChanged(from old: CGSize, to new: CGSize) -> Bool {
        guard old.height > 0, new.height > 0 else { return false }
        return abs(old.width / old.height - new.width / new.height) > 0.02
    }
}

public enum PinText {
    public static func name(of w: OpenWindow) -> String {
        let title = w.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty || title == w.appName ? w.appName : "\(w.appName), \(title.count > 32 ? String(title.prefix(31)) + "…" : title)"
    }

    /// "1 window", "2 windows": the detail the automation state gives.
    public static func detail(count: Int) -> String { count == 1 ? "1 window" : "\(count) windows" }

    public static let explanation = "macOS cannot float another app's own window, so Perch shows a live copy of it on top."
}
