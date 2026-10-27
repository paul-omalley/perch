import Foundation

// The plain values the windows area works with (docs/cli-api-v2.md section 9, "Displays and windows"). The platform host fills them from the
// operating system; the module (WindowsModule.swift) does everything else with pure code, so it is the same on both platforms and is tested
// with a fake host.

/// A rectangle in the desktop's global coordinates: y grows downwards from the top left of the main display. Points on the Mac, pixels on Windows.
public struct WRect: Equatable, Sendable {
    public var x: Double, y: Double, w: Double, h: Double
    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public init(_ r: CGRect) { self.init(x: Double(r.minX), y: Double(r.minY), w: Double(r.width), h: Double(r.height)) }
    public var cg: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    public var area: Double { max(0, w) * max(0, h) }

    /// Two decimals, so the same layout gives the same JSON on both platforms whatever the rounding of a division.
    public var json: JSONValue {
        func r(_ v: Double) -> JSONValue { .number((v * 100).rounded() / 100) }
        return ["x": r(x), "y": r(y), "w": r(w), "h": r(h)]
    }

    public func intersectionArea(_ o: WRect) -> Double {
        let ix = max(0, min(x + w, o.x + o.w) - max(x, o.x)), iy = max(0, min(y + h, o.y + o.h) - max(y, o.y))
        return ix * iy
    }

    /// `{x,y,w,h}` with numbers, or the text `x,y,w,h`. Nil when it is neither.
    public static func parse(_ value: JSONValue?) -> WRect? {
        guard let value else { return nil }
        if let s = value.asString {
            let parts = s.split(separator: ",", omittingEmptySubsequences: false).map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 4, parts.allSatisfy({ $0 != nil }) else { return nil }
            return WRect(x: parts[0]!, y: parts[1]!, w: parts[2]!, h: parts[3]!)
        }
        guard let o = value.asObject, let x = o["x"]?.asDouble, let y = o["y"]?.asDouble, let w = (o["w"] ?? o["width"])?.asDouble, let h = (o["h"] ?? o["height"])?.asDouble else { return nil }
        return WRect(x: x, y: y, w: w, h: h)
    }
}

/// One display as the host reports it. The module numbers them (`index`) and says which windows are on each.
public struct DisplayRecord: Equatable, Sendable {
    /// Stable (see `DisplayIds`): Mac, the lower-case CGDisplay UUID; Windows, `d-` and 12 hex digits from the monitor device path.
    public var id: String
    public var name: String
    public var main: Bool
    public var frame: WRect
    /// Without the menu bar, Dock or taskbar.
    public var usable: WRect
    /// Device pixels per point (the backing scale on the Mac, DPI over 96 on Windows).
    public var scale: Double
    public var pixelsWide: Int, pixelsHigh: Int
    public init(id: String, name: String, main: Bool, frame: WRect, usable: WRect? = nil, scale: Double = 1, pixelsWide: Int? = nil, pixelsHigh: Int? = nil) {
        self.id = id; self.name = name; self.main = main; self.frame = frame; self.usable = usable ?? frame; self.scale = scale
        self.pixelsWide = pixelsWide ?? Int((frame.w * scale).rounded()); self.pixelsHigh = pixelsHigh ?? Int((frame.h * scale).rounded())
    }
}

/// One window as the host reports it.
public struct WindowRecord: Equatable, Sendable {
    /// `w` and the CGWindowID (Mac) or the HWND as a decimal (Windows).
    public var id: String
    public var appName: String
    public var bundleId: String?
    public var exe: String?
    public var pid: Int
    /// Empty when the platform will not say (Mac without Screen Recording).
    public var title: String
    public var frame: WRect
    public var minimised: Bool
    public var fullscreen: Bool
    /// An ordinary, standard window of a regular app (what `window list` shows without `--all`).
    public var ordinary: Bool
    public var layer: Int
    /// Whether Perch can move and resize it (Mac: the accessibility attributes can be set; Windows: it is not an elevated window).
    public var canMove: Bool
    public var canResize: Bool
    /// Windows only: an elevated window, which an unelevated Perch cannot move.
    public var elevated: Bool?

    public init(id: String, appName: String, bundleId: String? = nil, exe: String? = nil, pid: Int = 0, title: String = "", frame: WRect, minimised: Bool = false,
                fullscreen: Bool = false, ordinary: Bool = true, layer: Int = 0, canMove: Bool = true, canResize: Bool = true, elevated: Bool? = nil) {
        self.id = id; self.appName = appName; self.bundleId = bundleId; self.exe = exe; self.pid = pid; self.title = title; self.frame = frame
        self.minimised = minimised; self.fullscreen = fullscreen; self.ordinary = ordinary; self.layer = layer; self.canMove = canMove
        self.canResize = canResize; self.elevated = elevated
    }

    /// The key that says two windows belong to one app: the bundle id or exe name, else the name.
    public var appKey: String { (bundleId ?? exe ?? appName) }
}

/// What the host says after it pinned a window.
public struct PinOutcome: Equatable, Sendable {
    public var changed: Bool
    public init(changed: Bool) { self.changed = changed }
}

/// What the windows area needs from the platform app: a narrow interface (docs/cli-api-v2.md section 15.1). Every method may be called from any thread;
/// the implementation hops to the main thread itself when it has to. Methods that act on a window return the window as it is afterwards (read
/// back from the system, so a window the system clamped shows its real size) or a typed failure.
public protocol WindowsAreaHost: AnyObject {
    /// `liveCopy` (Mac) or `topmost` (Windows): how Always On Top is done.
    var pinMode: String { get }
    /// Whether window titles are real (false on the Mac without Screen Recording permission, where they come back empty).
    var titlesAvailable: Bool { get }
    /// Whether Perch can move another elevated window (Windows: false unless Perch itself is elevated). Nil on a platform with no such rule.
    var elevatedWindowMove: Bool? { get }

    func displays() -> [DisplayRecord]
    /// Front to back. With `all` the helper, panel, menu-bar and other-layer windows are in it too.
    func windows(all: Bool) -> [WindowRecord]
    /// The window an action with no target would act on: the front app's front ordinary window (never one of Perch's own).
    func frontWindowId() -> String?
    func pinnedWindowIds() -> [String]

    /// Do a named layout (a `WindowLayout` name such as `leftHalf`, `nextDisplay`, `restoreWindow`) on this window, with the placement retry and the
    /// "restore" history the keyboard shortcuts use.
    func applyLayout(_ layout: String, to windowId: String) -> Result<WindowRecord, Failure>
    /// Put the window at this exact frame (the same retry: a window moved to a bigger display is clamped to the old one until it is said again).
    func place(frame: WRect, windowId: String) -> Result<WindowRecord, Failure>
    func minimise(windowId: String) -> Result<WindowRecord, Failure>
    /// Raise the window and make its app the front app (restoring it first when it is minimised).
    func focus(windowId: String) -> Result<WindowRecord, Failure>
    func pin(windowId: String) -> Result<PinOutcome, Failure>
    func unpin(windowId: String) -> Result<PinOutcome, Failure>
}
