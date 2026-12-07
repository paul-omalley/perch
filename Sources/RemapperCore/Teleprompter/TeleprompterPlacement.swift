import Foundation

// Where the teleprompter window goes, with no AppKit: rectangles in screen points (origin bottom left, as AppKit's), so it is tested.
// The window remembers a frame per display; a remembered frame is always clamped onto the display it is shown on, so a frame saved on an
// external screen that has since been unplugged can never leave the window off screen.
public enum TeleprompterPlacement {
    public static let minimumSize = CGSize(width: 240, height: 120)
    public static let defaultSize = CGSize(width: 720, height: 320)

    /// The window centred at the top of the display's usable area: just under the menu bar, where the camera is on a laptop.
    public static func topCentre(size: CGSize, visible: CGRect) -> CGRect {
        let w = min(max(size.width, minimumSize.width), visible.width)
        let h = min(max(size.height, minimumSize.height), visible.height)
        return CGRect(x: (visible.midX - w / 2).rounded(), y: visible.maxY - h, width: w, height: h)
    }

    /// The first frame on a display: under the camera when snapping, otherwise centred a little below the top.
    public static func defaultFrame(visible: CGRect, snapToTop: Bool) -> CGRect {
        let top = topCentre(size: defaultSize, visible: visible)
        guard !snapToTop else { return top }
        return clamp(top.offsetBy(dx: 0, dy: -(visible.height * 0.08).rounded()), into: visible)
    }

    /// The frame moved (and if need be shrunk, never below the minimum unless the display is smaller) so all of it is on the display.
    public static func clamp(_ frame: CGRect, into visible: CGRect) -> CGRect {
        let w = min(max(frame.width, minimumSize.width), visible.width)
        let h = min(max(frame.height, minimumSize.height), visible.height)
        let x = min(max(frame.minX, visible.minX), visible.maxX - w)
        let y = min(max(frame.minY, visible.minY), visible.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// The index of the display that holds the largest part of the frame, or nil when it is on none of them.
    public static func bestDisplay(for frame: CGRect, among visibles: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (i, v) in visibles.enumerated() {
            let r = frame.intersection(v)
            guard !r.isNull, r.width > 0, r.height > 0 else { continue }
            let area = r.width * r.height
            if best == nil || area > best!.area { best = (i, area) }
        }
        return best?.index
    }

    /// The frame to show on a display: the remembered one clamped onto it (moved under the camera, keeping its size, when snapping),
    /// or the default when nothing usable was remembered.
    public static func restore(saved: CGRect?, visible: CGRect, snapToTop: Bool) -> CGRect {
        guard let saved, isUsable(saved) else { return defaultFrame(visible: visible, snapToTop: snapToTop) }
        return snapToTop ? topCentre(size: saved.size, visible: visible) : clamp(saved, into: visible)
    }

    /// A frame as text for the preferences ("x,y,w,h"), and back. Anything that does not read as four finite numbers is nil.
    public static func encode(_ frame: CGRect) -> String {
        [frame.minX, frame.minY, frame.width, frame.height].map { String(Double($0)) }.joined(separator: ",")
    }

    public static func decode(_ text: String) -> CGRect? {
        let parts = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 4, parts.allSatisfy(\.isFinite) else { return nil }
        let r = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
        return isUsable(r) ? r : nil
    }

    private static func isUsable(_ r: CGRect) -> Bool {
        [r.origin.x, r.origin.y, r.width, r.height].allSatisfy(\.isFinite) && r.width > 0 && r.height > 0
    }
}
