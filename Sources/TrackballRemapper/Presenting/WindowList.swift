import AppKit
import ApplicationServices
import RemapperCore

/// What the Mac says about its windows and displays, turned into the plain values the tested core works with. Read only: it never touches a window.
enum WindowList {
    /// Every window the window server lists, front to back. With `onScreenOnly` false the minimised and other-Space windows are in it too (their
    /// `isOnScreen` is false), which is how a pinned window is told apart from one that has gone for good. Window titles are only given to apps
    /// holding Screen Recording permission.
    static func current(onScreenOnly: Bool = true) -> [OpenWindow] {
        let options: CGWindowListOption = onScreenOnly ? [.optionOnScreenOnly, .excludeDesktopElements] : [.optionAll]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        var apps: [Int32: NSRunningApplication?] = [:]
        func app(_ pid: Int32) -> NSRunningApplication? {
            if let known = apps[pid] { return known }
            let a = NSRunningApplication(processIdentifier: pid)
            apps[pid] = a
            return a
        }
        var out: [OpenWindow] = []
        for entry in raw {
            guard let number = entry[kCGWindowNumber as String] as? Int, let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            let running = app(pid)
            out.append(OpenWindow(
                id: number, pid: pid, appName: entry[kCGWindowOwnerName as String] as? String ?? running?.localizedName ?? "", bundleID: running?.bundleIdentifier,
                title: entry[kCGWindowName as String] as? String ?? "", layer: entry[kCGWindowLayer as String] as? Int ?? 0, frame: bounds,
                alpha: (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1, isOnScreen: (entry[kCGWindowIsOnscreen as String] as? Bool) ?? onScreenOnly,
                isMinimised: false, isAppHidden: running?.isHidden ?? false, isRegularApp: running?.activationPolicy == .regular, isStandard: nil))
        }
        return out
    }

    /// The displays now attached, in the accessibility API's coordinates (global, top left origin).
    static func displays() -> [DisplayInfo] {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return [] }
        let top = primary.frame.maxY
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
        return screens.enumerated().map { index, s in
            DisplayInfo(name: s.localizedName, index: index, frame: flip(s.frame), usable: flip(s.visibleFrame), isMain: index == 0)
        }
    }

    /// The screen whose area (top left coordinates) holds most of a rectangle, for placing a panel there.
    static func screen(holding rect: CGRect) -> NSScreen? {
        guard let primary = NSScreen.screens.first else { return nil }
        let top = primary.frame.maxY
        func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        return NSScreen.screens.max { a, b in
            let fa = CGRect(x: a.frame.minX, y: top - a.frame.maxY, width: a.frame.width, height: a.frame.height)
            let fb = CGRect(x: b.frame.minX, y: top - b.frame.maxY, width: b.frame.width, height: b.frame.height)
            return area(rect.intersection(fa)) < area(rect.intersection(fb))
        }
    }

    /// A rectangle in top left coordinates as AppKit's (bottom left origin) frame.
    static func appKitFrame(_ r: CGRect) -> CGRect {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
    }

    /// A rectangle in AppKit's coordinates as top left coordinates.
    static func topLeftFrame(_ r: CGRect) -> CGRect { appKitFrame(r) }          // the flip is its own inverse
}
