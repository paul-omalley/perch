import AppKit
import ApplicationServices

/// Moves and resizes the front window of the front app through the Accessibility API, which
/// Perch already needs for remapping. Coordinates here are Accessibility's: points, origin at
/// the top left of the main display, y growing downwards.
enum WindowManager {
    enum Layout: String, CaseIterable {
        case leftHalf, rightHalf, topHalf, bottomHalf, maximise, centre, nextDisplay
    }

    /// Returns a short message for the on-screen flash, or nil when it worked quietly.
    @discardableResult
    static func apply(_ layout: Layout) -> String? {
        guard let window = frontWindow() else { return "No window to move" }
        guard let current = frame(of: window) else { return "Could not read that window" }

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        let visible = screens.map(visibleFrame)
        // The screen holding most of the window.
        let index = visible.indices.max { area(current.intersection(visible[$0])) < area(current.intersection(visible[$1])) } ?? 0
        let area = visible[index]

        let target: CGRect
        switch layout {
        case .leftHalf:   target = CGRect(x: area.minX, y: area.minY, width: area.width / 2, height: area.height)
        case .rightHalf:  target = CGRect(x: area.midX, y: area.minY, width: area.width / 2, height: area.height)
        case .topHalf:    target = CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height / 2)
        case .bottomHalf: target = CGRect(x: area.minX, y: area.midY, width: area.width, height: area.height / 2)
        case .maximise:   target = area
        case .centre:
            let w = min(current.width, area.width), h = min(current.height, area.height)
            target = CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
        case .nextDisplay:
            guard visible.count > 1 else { return "Only one display" }
            let next = visible[(index + 1) % visible.count]
            // Keep the same place and share of the screen.
            let rx = (current.minX - area.minX) / area.width, ry = (current.minY - area.minY) / area.height
            let rw = current.width / area.width, rh = current.height / area.height
            target = CGRect(x: next.minX + rx * next.width, y: next.minY + ry * next.height,
                            width: rw * next.width, height: rh * next.height)
        }
        set(window, to: target)
        return nil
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

    private static func frame(of window: AXUIElement) -> CGRect? {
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
    /// would otherwise be left hanging off the edge.
    private static func set(_ window: AXUIElement, to rect: CGRect) {
        var origin = rect.origin, size = rect.size
        guard let o = AXValueCreate(.cgPoint, &origin), let s = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, o)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, o)
    }

    /// A screen's usable area (below the menu bar, clear of the Dock) in Accessibility coordinates.
    private static func visibleFrame(_ screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let v = screen.visibleFrame
        return CGRect(x: v.minX, y: primaryHeight - v.maxY, width: v.width, height: v.height)
    }

    private static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
}
