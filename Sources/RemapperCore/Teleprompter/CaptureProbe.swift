import Foundation
import CoreGraphics

/// The pure part of the teleprompter's "Test capture": where the test strip goes, which captured pixels count as the strip, and
/// what the counts prove. The window, the screen capture and the pixel reading are in the app target.
public enum CaptureProbe {
    /// How much of the strip's area showed up in a capture.
    public enum Presence: Equatable { case present, partial, absent }

    public enum Outcome: Equatable {
        /// The strip showed in a capture. With `exclusionWasOn` the window was set to be excluded and was captured anyway, which means
        /// exclusion does not work here; without it, showing is what a window without exclusion should do.
        case visible(exclusionWasOn: Bool)
        /// With exclusion on, the strip was left out of two captures after a control capture (sharing allowed) had shown it.
        case hidden
        /// Nothing can be said: the strip never showed in the control, or showed in no capture with exclusion off.
        case inconclusive
    }

    /// What the check does next.
    public enum Step: Equatable {
        /// Capture the strip with sharing allowed, to prove the strip can be captured at all.
        case captureControl
        /// Capture the strip with the window's own sharing setting.
        case captureTest
        case done(Outcome)
    }

    /// Bright magenta, with room for colour management and anti-aliased edges.
    public static func isMagenta(r: UInt8, g: UInt8, b: UInt8) -> Bool {
        r >= 200 && g <= 80 && b >= 200
    }

    /// 60 percent or more of the strip's pixels magenta is present, 5 percent or less is absent, anything between is partial.
    public static func presence(matching: Int, of total: Int) -> Presence {
        guard total > 0 else { return .absent }
        let fraction = Double(matching) / Double(total)
        if fraction >= 0.6 { return .present }
        if fraction <= 0.05 { return .absent }
        return .partial
    }

    /// The order of captures, so that "hidden" can never come from a strip that was simply slow to appear. With exclusion on, the
    /// control (sharing allowed) comes first and must show the strip; then the test (exclusion on) is captured, and a test that shows
    /// nothing is captured once more before the strip counts as hidden. With exclusion off there is one capture, and a strip that
    /// shows is `visible(exclusionWasOn: false)`. Anything that showed at all counts as visible, so the check never over-promises.
    public static func nextStep(excluded: Bool, control: Presence?, tests: [Presence]) -> Step {
        guard excluded else {
            guard let first = tests.first else { return .captureTest }
            return .done(first == .absent ? .inconclusive : .visible(exclusionWasOn: false))
        }
        guard let control else { return .captureControl }
        guard control == .present else { return .done(.inconclusive) }
        if tests.contains(where: { $0 != .absent }) { return .done(.visible(exclusionWasOn: true)) }
        return tests.count >= 2 ? .done(.hidden) : .captureTest
    }

    /// The strip: centred in the panel, up to 60 points tall, inset up to 16 points at each side. Always inside `panel`.
    public static func stripFrame(inside panel: CGRect) -> CGRect {
        let margin = min(16, panel.width / 4)
        let width = max(1, panel.width - 2 * margin)
        let height = max(1, min(60, panel.height / 3))
        return CGRect(x: panel.midX - width / 2, y: panel.midY - height / 2, width: width, height: height)
    }

    /// The strip's rectangle in the captured image: from screen coordinates (points, origin at the bottom left) to image pixels
    /// (origin at the top left), scaled by the image's size over the screen's, rounded outward to whole pixels and clipped to the image.
    /// `.zero` when the strip is not on the screen.
    public static func pixelRect(for strip: CGRect, onScreen screen: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect {
        guard screen.width > 0, screen.height > 0, imageWidth > 0, imageHeight > 0 else { return .zero }
        let sx = Double(imageWidth) / screen.width
        let sy = Double(imageHeight) / screen.height
        let x0 = (strip.minX - screen.minX) * sx
        let x1 = (strip.maxX - screen.minX) * sx
        let y0 = (screen.maxY - strip.maxY) * sy
        let y1 = (screen.maxY - strip.minY) * sy
        let rect = CGRect(x: x0.rounded(.down), y: y0.rounded(.down),
                          width: x1.rounded(.up) - x0.rounded(.down), height: y1.rounded(.up) - y0.rounded(.down))
        let clipped = rect.intersection(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
        return clipped.isNull || clipped.isEmpty ? .zero : clipped
    }
}
