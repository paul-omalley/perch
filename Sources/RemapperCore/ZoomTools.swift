import CoreGraphics
import Foundation

// Zoom, Draw and the Break Timer: a presenting tool in the spirit of Sysinternals ZoomIt (behaviour only). The settings, the zoom maths, the drawing
// model and the break timer live here with no system calls, so they are tested; the Mac and Windows apps do the capturing and the showing.
// The design contract is docs/zoomit.md.

public struct ZoomToolsSettings: Codable, Equatable, Sendable {
    // The three hot keys (a macOS key code; nil for none, which is how it starts).
    public var zoomKeyCode: Int?
    public var zoomModifiers: [String]
    public var drawKeyCode: Int?
    public var drawModifiers: [String]
    public var breakKeyCode: Int?
    public var breakModifiers: [String]

    /// Live draw: start or end, and switch between drawing and click-through.
    public var liveKeyCode: Int?
    public var liveModifiers: [String] = []
    public var liveThroughKeyCode: Int?
    public var liveThroughModifiers: [String] = []
    /// Whether live draw starts with laser ink, which fades after `laserSeconds` (1.5 to 4).
    public var liveLaser = false
    public var laserSeconds = 2.5

    /// Screen share covers: show or hide the boxes, and put up or take down the curtain.
    public var coverKeyCode: Int?
    public var coverModifiers: [String] = []
    public var curtainKeyCode: Int?
    public var curtainModifiers: [String] = []
    /// What the curtain says.
    public var curtainText = "Back in a moment"

    /// The level a still zoom opens at (1.25 to 8).
    public var zoomStartLevel: Double
    /// Glide between levels instead of jumping.
    public var zoomAnimates: Bool

    /// The pen colour a drawing starts with (alpha is always 1; the highlighter has its own opacity).
    public var penColor: RGBA
    /// 1 to 40 points.
    public var penWidth: Double
    /// 0.1 to 0.8.
    public var highlighterOpacity: Double
    /// 12 to 200 points.
    public var textSize: Double

    /// The break timer's length when it is started without one: 1 to 180 minutes.
    public var breakMinutes: Int
    public var breakBackground: RGBA
    /// Count up the time since the break ended.
    public var breakShowElapsed: Bool
    public var breakSound: Bool
    /// A macOS system sound name, or a Windows system sound alias. Empty means the platform's own default.
    public var breakSoundName: String

    public static let defaultPenColor = RGBA(1, 0.12, 0.10, 1)
    public static let defaultBreakBackground = RGBA(0, 0, 0, 1)

    public init(zoomKeyCode: Int? = nil, zoomModifiers: [String] = [], drawKeyCode: Int? = nil, drawModifiers: [String] = [],
                breakKeyCode: Int? = nil, breakModifiers: [String] = [],
                zoomStartLevel: Double = 2, zoomAnimates: Bool = true,
                penColor: RGBA = ZoomToolsSettings.defaultPenColor, penWidth: Double = 4, highlighterOpacity: Double = 0.35, textSize: Double = 36,
                breakMinutes: Int = 10, breakBackground: RGBA = ZoomToolsSettings.defaultBreakBackground, breakShowElapsed: Bool = true,
                breakSound: Bool = true, breakSoundName: String = "") {
        self.zoomKeyCode = zoomKeyCode; self.zoomModifiers = zoomModifiers; self.drawKeyCode = drawKeyCode; self.drawModifiers = drawModifiers
        self.breakKeyCode = breakKeyCode; self.breakModifiers = breakModifiers
        self.zoomStartLevel = zoomStartLevel; self.zoomAnimates = zoomAnimates
        self.penColor = penColor; self.penWidth = penWidth; self.highlighterOpacity = highlighterOpacity; self.textSize = textSize
        self.breakMinutes = breakMinutes; self.breakBackground = breakBackground; self.breakShowElapsed = breakShowElapsed
        self.breakSound = breakSound; self.breakSoundName = breakSoundName
    }

    /// Tolerant: a missing or odd key falls back to its default, so a file from Windows or an older build still reads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ZoomToolsSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        func optionalInt(_ key: CodingKeys) -> Int? {
            if let i = try? c.decodeIfPresent(Int.self, forKey: key) { return i }
            if let x = try? c.decodeIfPresent(Double.self, forKey: key), x.isFinite, abs(x) < 1e9 { return Int(x.rounded()) }
            return nil
        }
        zoomKeyCode = optionalInt(.zoomKeyCode); zoomModifiers = get(.zoomModifiers, d.zoomModifiers)
        drawKeyCode = optionalInt(.drawKeyCode); drawModifiers = get(.drawModifiers, d.drawModifiers)
        breakKeyCode = optionalInt(.breakKeyCode); breakModifiers = get(.breakModifiers, d.breakModifiers)
        liveKeyCode = optionalInt(.liveKeyCode); liveModifiers = get(.liveModifiers, d.liveModifiers)
        liveThroughKeyCode = optionalInt(.liveThroughKeyCode); liveThroughModifiers = get(.liveThroughModifiers, d.liveThroughModifiers)
        liveLaser = get(.liveLaser, d.liveLaser); laserSeconds = get(.laserSeconds, d.laserSeconds)
        coverKeyCode = optionalInt(.coverKeyCode); coverModifiers = get(.coverModifiers, d.coverModifiers)
        curtainKeyCode = optionalInt(.curtainKeyCode); curtainModifiers = get(.curtainModifiers, d.curtainModifiers)
        curtainText = get(.curtainText, d.curtainText)
        zoomStartLevel = get(.zoomStartLevel, d.zoomStartLevel); zoomAnimates = get(.zoomAnimates, d.zoomAnimates)
        penColor = get(.penColor, d.penColor); penWidth = get(.penWidth, d.penWidth)
        highlighterOpacity = get(.highlighterOpacity, d.highlighterOpacity); textSize = get(.textSize, d.textSize)
        breakMinutes = optionalInt(.breakMinutes) ?? d.breakMinutes
        breakBackground = get(.breakBackground, d.breakBackground); breakShowElapsed = get(.breakShowElapsed, d.breakShowElapsed)
        breakSound = get(.breakSound, d.breakSound); breakSoundName = get(.breakSoundName, d.breakSoundName)
    }

    public var clamped: ZoomToolsSettings {
        var s = self
        func number(_ x: Double, _ low: Double, _ high: Double, _ fallback: Double) -> Double { min(max(x.isFinite ? x : fallback, low), high) }
        func colour(_ c: RGBA, _ fallback: RGBA) -> RGBA {
            guard c.r.isFinite, c.g.isFinite, c.b.isFinite else { return fallback }
            return RGBA(min(max(c.r, 0), 1), min(max(c.g, 0), 1), min(max(c.b, 0), 1), 1)
        }
        s.zoomModifiers = WindowToolsSettings.cleanModifiers(zoomModifiers)
        s.drawModifiers = WindowToolsSettings.cleanModifiers(drawModifiers)
        s.breakModifiers = WindowToolsSettings.cleanModifiers(breakModifiers)
        s.liveModifiers = WindowToolsSettings.cleanModifiers(liveModifiers)
        s.liveThroughModifiers = WindowToolsSettings.cleanModifiers(liveThroughModifiers)
        s.laserSeconds = number(laserSeconds, LiveInk.laserRange.lowerBound, LiveInk.laserRange.upperBound, 2.5)
        s.coverModifiers = WindowToolsSettings.cleanModifiers(coverModifiers)
        s.curtainModifiers = WindowToolsSettings.cleanModifiers(curtainModifiers)
        s.curtainText = String(curtainText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        s.zoomStartLevel = number(zoomStartLevel, ZoomMath.minStartLevel, ZoomMath.maxLevel, 2)
        s.penColor = colour(penColor, Self.defaultPenColor)
        s.penWidth = number(penWidth, DrawingBoard.widthRange.lowerBound, DrawingBoard.widthRange.upperBound, 4)
        s.highlighterOpacity = number(highlighterOpacity, 0.1, 0.8, 0.35)
        s.textSize = number(textSize, DrawingBoard.textSizeRange.lowerBound, DrawingBoard.textSizeRange.upperBound, 36)
        s.breakMinutes = min(max(breakMinutes, BreakTimer.minutesRange.lowerBound), BreakTimer.minutesRange.upperBound)
        s.breakBackground = colour(breakBackground, Self.defaultBreakBackground)
        s.breakSoundName = String(breakSoundName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
        return s
    }
}

// MARK: Zoom maths

/// How a still picture of a display is placed in the overlay that covers it. The picture is `size` points across; at `level` it is drawn
/// `size * level` across, with its top left corner at `origin` (zero or negative in both directions, so it always covers the display).
/// All points are in the overlay's own coordinates: top left origin, y down.
public enum ZoomMath {
    public static let minLevel = 1.0
    public static let maxLevel = 8.0
    /// One wheel notch or arrow press: 25 percent.
    public static let step = 0.25
    /// The lowest level a start setting may have (1 is just a plain picture, which a zoom never starts at).
    public static let minStartLevel = 1.25

    public static func clampLevel(_ level: Double) -> Double {
        min(max(level.isFinite ? level : minLevel, minLevel), maxLevel)
    }

    /// The level after `steps` notches (negative zooms out): snapped to the 25 percent grid and kept between 1x and 8x.
    public static func stepped(_ level: Double, by steps: Int) -> Double {
        let snapped = (clampLevel(level) / step).rounded() * step
        return clampLevel(snapped + Double(steps) * step)
    }

    /// The top left corner, kept so the picture always covers the whole display.
    public static func clampedOrigin(_ origin: CGPoint, level: Double, size: CGSize) -> CGPoint {
        let z = clampLevel(level)
        let minX = size.width - size.width * z, minY = size.height - size.height * z
        return CGPoint(x: min(max(origin.x, minX), 0), y: min(max(origin.y, minY), 0))
    }

    /// Where the corner goes so that picture point `anchor` sits at view point `view` (the zoom in and out about a point), kept covering the display.
    public static func origin(keeping anchor: CGPoint, at view: CGPoint, level: Double, size: CGSize) -> CGPoint {
        let z = clampLevel(level)
        return clampedOrigin(CGPoint(x: view.x - anchor.x * z, y: view.y - anchor.y * z), level: z, size: size)
    }

    /// The corner for a pointer at `pointer`: the picture pans with the mouse, and the point of the screen you point at is the point under the
    /// pointer at every level (the pointer at the left edge shows the picture's left edge, at the right edge its right edge).
    public static func origin(pointer: CGPoint, level: Double, size: CGSize) -> CGPoint {
        origin(keeping: pointer, at: pointer, level: level, size: size)
    }

    /// Where the whole picture is drawn in the overlay.
    public static func pictureFrame(origin: CGPoint, level: Double, size: CGSize) -> CGRect {
        let z = clampLevel(level)
        return CGRect(x: origin.x, y: origin.y, width: size.width * z, height: size.height * z)
    }

    /// The part of the picture that is on show, in the picture's own points.
    public static func visibleRect(origin: CGPoint, level: Double, size: CGSize) -> CGRect {
        let z = clampLevel(level)
        return CGRect(x: -origin.x / z, y: -origin.y / z, width: size.width / z, height: size.height / z)
    }

    public static func picturePoint(forView v: CGPoint, origin: CGPoint, level: Double) -> CGPoint {
        let z = clampLevel(level)
        return CGPoint(x: (v.x - origin.x) / z, y: (v.y - origin.y) / z)
    }

    public static func viewPoint(forPicture p: CGPoint, origin: CGPoint, level: Double) -> CGPoint {
        let z = clampLevel(level)
        return CGPoint(x: origin.x + p.x * z, y: origin.y + p.y * z)
    }

    /// Wheel movement as whole notches. A mouse wheel gives about one unit a notch; a trackpad gives many small ones, which are gathered in
    /// `remainder` (keep it between calls) until they add up to a notch. Positive zooms in.
    public static func notches(delta: Double, precise: Bool, remainder: inout Double) -> Int {
        guard delta.isFinite, delta != 0 else { return 0 }
        if !precise {
            remainder = 0
            let n = Int(delta.rounded(.awayFromZero))
            return n == 0 ? (delta > 0 ? 1 : -1) : n
        }
        remainder += delta
        let unit = 8.0
        let whole = Int((remainder / unit).rounded(.towardZero))
        remainder -= Double(whole) * unit
        return whole
    }
}
