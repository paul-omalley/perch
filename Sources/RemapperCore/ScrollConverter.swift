import Foundation

/// Settings for scroll mode, where the trackball ball acts like a scroll wheel.
public struct ScrollSettings: Codable, Equatable, Sendable {
    /// Scroll pixels produced per pixel of ball movement. 1.0 = one for one.
    public var speed: Double
    /// Flip the vertical direction.
    public var invertVertical: Bool
    /// Flip the horizontal direction.
    public var invertHorizontal: Bool
    /// Allow left/right scrolling at all. Off gives a pure up/down wheel.
    public var horizontal: Bool
    /// Scroll only along whichever axis the movement mostly follows, which stops a
    /// slightly wobbly roll from drifting sideways while you scroll down a page.
    public var lockAxis: Bool
    /// Tag scroll events with begin/change/end phases, the way a trackpad does. Off by
    /// default: some web pages (Chrome on Threads and Google Photos) react badly to it.
    public var smoothPhases: Bool

    public init(speed: Double = 0.35, invertVertical: Bool = false, invertHorizontal: Bool = false,
                horizontal: Bool = true, lockAxis: Bool = true, smoothPhases: Bool = false) {
        self.speed = speed
        self.invertVertical = invertVertical
        self.invertHorizontal = invertHorizontal
        self.horizontal = horizontal
        self.lockAxis = lockAxis
        self.smoothPhases = smoothPhases
    }

    // Files written before `smoothPhases` existed must still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        speed = try c.decode(Double.self, forKey: .speed)
        invertVertical = try c.decode(Bool.self, forKey: .invertVertical)
        invertHorizontal = try c.decode(Bool.self, forKey: .invertHorizontal)
        horizontal = try c.decode(Bool.self, forKey: .horizontal)
        lockAxis = try c.decode(Bool.self, forKey: .lockAxis)
        smoothPhases = try c.decodeIfPresent(Bool.self, forKey: .smoothPhases) ?? false
    }
}

/// Turns ball movement into whole-pixel scroll steps, carrying the fractional part
/// so slow rolling still scrolls (the same dead-zone problem as the slow pointer).
public struct ScrollConverter {
    private var remainderX = 0.0
    private var remainderY = 0.0
    private var travelX = 0.0
    private var travelY = 0.0
    private var lockedVertical: Bool?

    /// Movement (counts) before the axis lock commits to a direction.
    public static let lockDistance = 6.0

    public init() {}

    /// `dx`/`dy` are raw ball counts (right and down positive); `speed` is scroll pixels per count.
    /// Returns scroll amounts to send, in the same sign convention as the movement:
    /// vertical follows `dy`, horizontal follows `dx`, before any inversion.
    public mutating func convert(dx: Double, dy: Double, settings s: ScrollSettings)
        -> (horizontal: Int, vertical: Int) {
        var mx = dx, my = dy
        if s.lockAxis && s.horizontal {          // with sideways off there is nothing to lock out
            // The first direction moved wins and is kept until the lock is released, so a wobble cannot switch axis mid-scroll.
            if lockedVertical == nil {
                travelX += abs(mx); travelY += abs(my)
                if travelX + travelY >= Self.lockDistance { lockedVertical = travelY >= travelX }
            }
            if lockedVertical ?? (abs(my) >= abs(mx)) { mx = 0 } else { my = 0 }
        }
        if !s.horizontal { mx = 0 }

        let speed = max(s.speed, 0)
        var sx = mx * speed + remainderX
        var sy = my * speed + remainderY
        if s.invertHorizontal { sx = -sx }
        if s.invertVertical { sy = -sy }
        // Same float nudge as the slow pointer, so exact multiples are not held back.
        let ix = Int((sx + (sx < 0 ? -1e-9 : 1e-9)).rounded(.towardZero))
        let iy = Int((sy + (sy < 0 ? -1e-9 : 1e-9)).rounded(.towardZero))
        // The remainder is kept in the pre-inversion frame so flipping a setting
        // mid-scroll cannot create a jump.
        remainderX = (s.invertHorizontal ? -(sx - Double(ix)) : (sx - Double(ix)))
        remainderY = (s.invertVertical ? -(sy - Double(iy)) : (sy - Double(iy)))
        return (ix, iy)
    }

    public mutating func reset() {
        remainderX = 0
        remainderY = 0
        unlock()
    }

    /// Forget the locked direction, keeping the fractions.
    public mutating func unlock() {
        travelX = 0; travelY = 0; lockedVertical = nil
    }
}
