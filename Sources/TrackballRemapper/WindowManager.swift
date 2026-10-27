import AppKit
import RemapperCore
import ApplicationServices

/// Moves and resizes the front window of the front app through the Accessibility API, which
/// Perch already needs for remapping. Coordinates here are Accessibility's: points, origin at
/// the top left of the main display, y growing downwards.
enum WindowManager {
    typealias Layout = WindowLayout
    private struct SavedFrame {
        let window: AXUIElement
        let original: CGRect
        var last: CGRect
    }
    private static var savedFrames: [SavedFrame] = []

    /// Returns a short message for the on-screen flash, or nil when it worked quietly.
    @discardableResult
    static func apply(_ layout: Layout) -> String? {
        guard let window = frontWindow() else { return "No window to move" }
        return apply(layout, to: window)
    }

    /// The same, for a window the caller chose (automation's `target`): the placement retry and the restore history are the same as for the front window.
    @discardableResult
    static func apply(_ layout: Layout, to window: AXUIElement) -> String? {
        guard let current = frame(of: window) else { return "Could not read that window" }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        let visible = screens.map(visibleFrame)
        // The screen holding most of the window.
        let index = visible.indices.max { area(current.intersection(visible[$0])) < area(current.intersection(visible[$1])) } ?? 0
        let area = visible[index]

        let target: CGRect
        let saved = savedFrames.firstIndex { CFEqual($0.window, window) }
        if layout == .restoreWindow {
            guard let saved else { return "No previous window size to restore" }
            target = savedFrames[saved].original
        } else if layout == .nextDisplay || layout == .previousDisplay {
            guard visible.count > 1 else { return "Only one display" }
            let direction = layout == .nextDisplay ? 1 : -1
            let next = visible[(index + direction + visible.count) % visible.count]
            let rx = (current.minX - area.minX) / area.width, ry = (current.minY - area.minY) / area.height
            target = CGRect(x: next.minX + rx * next.width, y: next.minY + ry * next.height,
                            width: current.width / area.width * next.width, height: current.height / area.height * next.height)
        } else {
            guard let calculated = layout.target(in: area, current: current) else { return "Unknown layout" }
            target = calculated
        }
        // Retain the original frame across a sequence of layout actions. A manual move starts a new sequence.
        if layout != .restoreWindow {
            if let saved, approximatelyEqual(current, savedFrames[saved].last) {
                savedFrames[saved].last = target
            } else {
                if let saved { savedFrames.remove(at: saved) }
                savedFrames.append(SavedFrame(window: window, original: current, last: target))
                if savedFrames.count > 50 { savedFrames.removeFirst() }
            }
        }
        set(window, to: target)
        if let index = savedFrames.firstIndex(where: { CFEqual($0.window, window) }) {
            if layout == .restoreWindow { savedFrames.remove(at: index) }
            else { savedFrames[index].last = frame(of: window) ?? target }
        }
        return nil
    }

    /// Put a window at an exact frame (automation's `window place --frame`). It joins the same history, so `restoreWindow` goes back to where it was.
    @discardableResult
    static func place(_ target: CGRect, on window: AXUIElement) -> String? {
        guard let current = frame(of: window) else { return "Could not read that window" }
        let saved = savedFrames.firstIndex { CFEqual($0.window, window) }
        if let saved, approximatelyEqual(current, savedFrames[saved].last) {
            savedFrames[saved].last = target
        } else {
            if let saved { savedFrames.remove(at: saved) }
            savedFrames.append(SavedFrame(window: window, original: current, last: target))
            if savedFrames.count > 50 { savedFrames.removeFirst() }
        }
        set(window, to: target)
        if let index = savedFrames.firstIndex(where: { CFEqual($0.window, window) }) { savedFrames[index].last = frame(of: window) ?? target }
        return nil
    }

    private static func approximatelyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    // MARK: Accessibility plumbing

    private static func frontWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func frame(of window: AXUIElement) -> CGRect? {
        var pos = CGPoint.zero, size = CGSize.zero
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &s) == .success,
              let p, let s,
              AXValueGetValue(p as! AXValue, .cgPoint, &pos),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: pos, size: size)
    }

    /// Position, size, then position again: some windows clamp the size to the screen and
    /// would otherwise be left hanging off the edge. A window that is moved to a bigger display is
    /// still clamped to the old display's size when the size lands first, so the result is read
    /// back and, if the size is short, the three steps are repeated (a few times, a moment apart).
    static func set(_ window: AXUIElement, to rect: CGRect) {
        var origin = rect.origin, size = rect.size
        guard let o = AXValueCreate(.cgPoint, &origin), let s = AXValueCreate(.cgSize, &size) else { return }
        for attempt in 0..<4 {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, o)
            if attempt > 0 { usleep(40_000) }
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s)
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, o)
            guard let now = frame(of: window), PlacementCheck.needsAnotherTry(now: now, target: rect) else { return }
        }
    }

    /// A screen's usable area (below the menu bar, clear of the Dock) in Accessibility coordinates.
    private static func visibleFrame(_ screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let v = screen.visibleFrame
        return CGRect(x: v.minX, y: primaryHeight - v.maxY, width: v.width, height: v.height)
    }

    private static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
}
