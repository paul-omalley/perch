import Foundation

// Momentum: the glide itself. Pure physics over a velocity, with no clock and no screen, so the cursor driver, the scroll driver and
// every platform share it. The caller supplies the time step; the result does not depend on how that step is chosen.
//
// The shape of the glide (a speed that fades exponentially, with a small constant drag that makes the tail stop rather than drift)
// follows Coast (MIT licence, Copyright (c) 2026 Seth Eastwood; licence copy in docs/third-party/coast-LICENSE.txt). Coast steps
// per animation frame; this integrates the same law in closed form, so a stalled or irregular tick changes nothing but its length.

/// A running glide: a velocity in pixels per second that decays until it is too slow to matter.
///
/// The law is `v' = -k v - c sign(v)`, a linear fade plus a constant drag. It is applied to the speed with the direction held, so a
/// diagonal glide stays on its line instead of one axis stopping before the other and bending the path.
///
/// - `k` comes from `glide`. The time constant `1/k` runs from 0.25 s at glide 0 to 2.5 s at glide 1, geometrically (so each
///   equal step of the slider is the same ratio of extra travel): `1/k = 0.25 * 10^glide`. Glide 0.6, the default, is about 1 s.
///   Glide 0 is the shortest glide this physics makes, not no glide: "off" is the caller's decision, not a speed.
/// - `c` comes from `firmness`, linearly from 0 (none: a pure exponential tail that ends only at the minimum speed) to
///   `firmestDrag` at 1. 1000 px/s^2 makes the tail firm: a glide at 250 px/s, where the exponential tail is just creeping, stops
///   in about a quarter of a second.
public struct MomentumGlide: Sendable {
    /// Below this speed (px/s) a glide ends. Under about 8 px/s the motion is a crawl no one sees as inertia.
    public static let minimumSpeed = 8.0
    /// The longest time step one tick may advance (seconds). A stall (the main thread blocked, a sleep) loses the distance it
    /// would have covered rather than lurching the cursor across the screen in one jump.
    public static let maxTick = 0.05
    /// The glide time constant (seconds) at the two ends of the glide slider.
    public static let shortestTimeConstant = 0.25
    public static let longestTimeConstant = 2.5
    /// The constant drag (px/s^2) at firmness 1.
    public static let firmestDrag = 1000.0
    /// The fastest a glide may be launched (px/s). Far above any real flick; it keeps the arithmetic, and the whole-pixel steps
    /// handed back, finite whatever a driver passes in.
    public static let maxSpeed = 100_000.0

    private var tuning: MomentumTuning
    private var vx = 0.0
    private var vy = 0.0
    // The part of a pixel not yet delivered. Each tick hands out whole pixels and keeps the rest for the next.
    private var carryX = 0.0
    private var carryY = 0.0
    private var active = false

    public init(tuning: MomentumTuning) { self.tuning = tuning.clamped }

    public var isActive: Bool { active }
    /// Pixels per second.
    public var velocity: (x: Double, y: Double) { (vx, vy) }

    /// The launch speed (px/s) whose glide travels `distance` pixels in total before it ends, for these tuning values. This is what
    /// lets a driver turn "this much distance" (a wheel click's worth, say) into an impulse without the glide's drag and fade
    /// shortening it.
    ///
    /// From the exact solution used by `tick`: a glide launched at `s0` travels `s0/k - (c/k^2) ln(1 + k s0 / c)` before it stops,
    /// and an ending glide drops the last part below `minimumSpeed`, which is added back here so the whole distance is delivered.
    /// Held to `maxSpeed`. A distance that is zero, negative or not a number gives 0.
    public static func launchSpeed(forDistance distance: Double, tuning: MomentumTuning) -> Double {
        guard distance.isFinite, distance > 0 else { return 0 }
        let t = tuning.clamped
        let k = 1 / timeConstant(glide: t.glide)
        let c = drag(firmness: t.firmness)
        func travel(_ s: Double) -> Double { c > 0 ? s / k - (c / (k * k)) * log1p(k * s / c) : s / k }
        let target = distance + travel(minimumSpeed)
        if travel(maxSpeed) <= target { return maxSpeed }
        var lo = 0.0, hi = maxSpeed
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            if travel(mid) < target { lo = mid } else { hi = mid }
        }
        return hi
    }

    /// Starts a glide at this velocity (px/s), replacing any glide in flight. Too slow to matter (or not a number), and any glide in
    /// flight ends and none starts. Faster than `maxSpeed` is held to it, direction kept.
    public mutating func launch(vx: Double, vy: Double) {
        carryX = 0; carryY = 0
        set(vx: vx, vy: vy)
    }

    /// Adds to the glide in flight. The same direction speeds it up; against it, the impulse first cancels the glide and
    /// whatever is left over carries it the other way, all at once. On an idle glide this is a launch.
    public mutating func addImpulse(vx dvx: Double, vy dvy: Double) {
        set(vx: vx + dvx, vy: vy + dvy)
    }

    /// Stops now, without a tail.
    public mutating func cancel() {
        vx = 0; vy = 0; carryX = 0; carryY = 0; active = false
    }

    /// Advances the glide by `dt` seconds (held to `maxTick`) and returns the whole pixels to move, or nil when there is no glide.
    /// The tick that ends a glide still returns its last step.
    public mutating func tick(dt: Double) -> (dx: Int, dy: Int)? {
        guard active else { return nil }
        let step = dt.isFinite ? min(max(dt, 0), Self.maxTick) : 0
        let speed = hypot(vx, vy)
        guard speed > 0 else { cancel(); return nil }

        let k = 1 / Self.timeConstant(glide: tuning.glide)
        let c = Self.drag(firmness: tuning.firmness)
        // The speed against time is s(t) = (s0 + c/k) e^(-kt) - c/k, until it reaches zero at t = ln(1 + k s0 / c) / k.
        // The distance is its integral. Both are exact for any step, which is what makes the glide the same at any tick rate.
        var t = step
        if c > 0 { t = min(t, log(1 + k * speed / c) / k) }
        let fade = -expm1(-k * t)                        // 1 - e^(-kt), without losing the small values
        let drift = c / k
        let distance = (speed + drift) * fade / k - drift * t
        let remaining = max(0, (speed + drift) * (1 - fade) - drift)

        let ux = vx / speed, uy = vy / speed
        carryX += ux * distance
        carryY += uy * distance
        let dx = Int(carryX.rounded(.towardZero)), dy = Int(carryY.rounded(.towardZero))
        carryX -= Double(dx); carryY -= Double(dy)

        if remaining < Self.minimumSpeed {
            cancel()
        } else {
            vx = ux * remaining; vy = uy * remaining
        }
        return (dx, dy)
    }

    /// The time constant (seconds) for a glide slider value.
    static func timeConstant(glide: Double) -> Double {
        shortestTimeConstant * pow(longestTimeConstant / shortestTimeConstant, glide)
    }

    /// The constant drag (px/s^2) for a firmness slider value.
    static func drag(firmness: Double) -> Double { firmestDrag * firmness }

    private mutating func set(vx newX: Double, vy newY: Double) {
        guard newX.isFinite, newY.isFinite else { cancel(); return }
        var x = newX, y = newY
        // Scale down by the larger component first so hypot cannot overflow, then hold the speed itself to the maximum.
        let big = max(abs(x), abs(y))
        if big > Self.maxSpeed { x *= Self.maxSpeed / big; y *= Self.maxSpeed / big }
        let speed = hypot(x, y)
        if speed > Self.maxSpeed { x *= Self.maxSpeed / speed; y *= Self.maxSpeed / speed }
        if speed < Self.minimumSpeed {
            cancel()
        } else {
            vx = x; vy = y; active = true
        }
    }
}
