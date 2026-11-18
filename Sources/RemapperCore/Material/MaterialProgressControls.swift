import CoreGraphics
import Foundation

// The Material 3 Expressive progress indicators as numbers and rules: the linear one (determinate, indeterminate, and wavy), the circular
// one (the same), and the loading indicator. The drawing is in Sources/TrackballRemapper/Material/MaterialProgress.swift.
//
// Sources (read 2026-11-18):
//   - Material Web design tokens, github.com/material-components/material-web (main c6e9a66), tokens/versions/latest/sass:
//     _md-comp-progress-indicator.scss, _md-comp-progress-indicator-linear.scss (track 4 thick (8 thick), the gap between the active
//     indicator and the track 4, the stop indicator 4, wave amplitude 3, wavelength 40 determinate and 20 indeterminate, height 10 with a wave
//     (14 thick)), _md-comp-progress-indicator-circular.scss (size 40, 52 thick, 48 with a wave; thickness 4 (8); wave amplitude 1.6,
//     wavelength 15; the gap 4) and _md-comp-loading-indicator.scss (container 48, active indicator 38, active primary, or on-primary-container
//     in a primary-container container when contained). The track is secondary-container and the active indicator primary, from
//     _md-comp-progress-indicator.scss.
//   - Compose Material3, github.com/androidx/androidx at androidx-main f7cfb95 (2026-11-18),
//     compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/ProgressIndicator.kt: the indeterminate linear
//     indicator is two lines, each with a head and a tail that move on their own timing over 1750 ms (first line head 0 to 1000 ms, tail
//     250 to 1250 ms; second line head 650 to 1500 ms, tail 900 to 1750 ms, eased with the emphasised accelerate curve
//     cubic-bezier(0.3, 0, 0.8, 0.15) from MotionTokens.kt). The indeterminate circular one turns 1080 degrees of global rotation and one
//     more turn in 90 degree steps over 6000 ms, with its arc growing from 10 to 87 percent and back (standard easing
//     cubic-bezier(0.2, 0, 0, 1)). WavyProgressIndicator.kt: a determinate wave has no amplitude below 10 percent or above 95 percent
//     progress, and the wave moves one wavelength a second.
//   - LoadingIndicator.kt, same commit: seven shapes in the order soft burst, 9 sided cookie, pentagon, pill, sunny, 4 sided cookie, oval,
//     each morphing into the next with a spring of stiffness 200 and damping ratio 0.6 every 650 ms, a quarter turn of rotation per morph
//     and one whole turn every 4666 ms. The shapes in Material are rounded polygons from the material shapes library, which Perch does not
//     have; the radial profiles below (`MaterialLoadingShape`) are Perch's own approximations of the same seven, and are recorded as such.
// MaterialInputTests checks the numbers, the timing and the geometry.

public enum MaterialProgressThickness: CaseIterable, Hashable, Sendable {
    case thin, thick
}

public enum MaterialProgressMetrics {
    // MARK: Linear

    /// The thickness of the track and the active indicator: 4, or 8 for thick.
    public static func linearThickness(_ t: MaterialProgressThickness) -> CGFloat { t == .thin ? 4 : 8 }
    /// The gap between the active indicator and the track: 4.
    public static let linearGap: CGFloat = 4
    /// The stop indicator at the end of the track: a 4 point dot, 0 (thin) or 2 (thick) from the end.
    public static let linearStopSize: CGFloat = 4
    public static func linearStopTrailingSpace(_ t: MaterialProgressThickness) -> CGFloat { t == .thin ? 0 : 2 }
    public static let linearWaveAmplitude: CGFloat = 3
    public static let linearWavelength: CGFloat = 40
    public static let linearIndeterminateWavelength: CGFloat = 20
    /// The height of the linear indicator: 4 (8 thick); with a wave 10 (14 thick).
    public static func linearHeight(wavy: Bool, thickness: MaterialProgressThickness) -> CGFloat {
        switch (wavy, thickness) {
        case (false, .thin): return 4
        case (false, .thick): return 8
        case (true, .thin): return 10
        case (true, .thick): return 14
        }
    }
    /// How far a wave travels each second, in wavelengths (Compose: one).
    public static let waveSpeedWavelengthsPerSecond: Double = 1

    // MARK: Circular

    /// The diameter: 40, 52 thick, 48 with a wave.
    public static func circularSize(wavy: Bool, thickness: MaterialProgressThickness) -> CGFloat {
        if wavy { return 48 }
        return thickness == .thin ? 40 : 52
    }
    public static func circularThickness(_ t: MaterialProgressThickness) -> CGFloat { t == .thin ? 4 : 8 }
    public static let circularGap: CGFloat = 4
    public static let circularWaveAmplitude: CGFloat = 1.6
    public static let circularWavelength: CGFloat = 15

    // MARK: Loading indicator

    public static let loadingContainerSize: CGFloat = 48
    public static let loadingActiveSize: CGFloat = 38

    // MARK: Colours

    public struct Colours: Equatable, Sendable {
        public let active: MaterialRole
        public let track: MaterialRole
        public let stop: MaterialRole
    }
    /// The active indicator is primary, the track secondary container and the stop indicator primary.
    public static let colours = Colours(active: .primary, track: .secondaryContainer, stop: .primary)

    public struct LoadingColours: Equatable, Sendable {
        /// The container behind the shape, or nil when it is not contained.
        public let container: MaterialRole?
        public let indicator: MaterialRole
    }
    public static func loadingColours(contained: Bool) -> LoadingColours {
        contained ? LoadingColours(container: .primaryContainer, indicator: .onPrimaryContainer) : LoadingColours(container: nil, indicator: .primary)
    }

    // MARK: Reduce Motion

    /// How a progress indicator is driven in time.
    public enum ClockMode: Equatable, Sendable {
        /// Drawn once, never redrawn (a determinate indicator; a wave with Reduce Motion on).
        case still
        /// Redrawn every frame: the official indeterminate motion, or a travelling wave.
        case animating
        /// Redrawn `pulseIntervalSeconds` apart so its opacity can fade in and out; nothing moves (Reduce Motion with no value).
        case pulsing
    }

    /// What drives an indicator. With Reduce Motion on, an indicator with no value pulses in opacity (a fade is not movement, and without
    /// any change a still partial bar would read as stuck progress), and a wave is still.
    public static func clockMode(indeterminate: Bool, wavy: Bool, reduceMotion: Bool) -> ClockMode {
        if indeterminate { return reduceMotion ? .pulsing : .animating }
        return wavy && !reduceMotion ? .animating : .still
    }

    /// How often a pulsing indicator is redrawn: 15 times a second is smooth enough for a 1.6 second fade and cheap.
    public static let pulseIntervalSeconds = 1.0 / 15
    /// The length of one fade out and back, in milliseconds (Perch's own).
    public static let pulsePeriodMilliseconds = 1600.0
    /// The least opacity of the pulse (Perch's own); the most is 1.
    public static let pulseMinimumOpacity = 0.45

    /// The opacity of a pulsing indicator `milliseconds` in: 1 at the start, down to `pulseMinimumOpacity` half a period later, and back.
    public static func pulseOpacity(atMilliseconds milliseconds: Double) -> Double {
        let t = milliseconds.isFinite ? milliseconds : 0
        let mid = (1 + pulseMinimumOpacity) / 2, half = (1 - pulseMinimumOpacity) / 2
        return mid + half * cos(t / pulsePeriodMilliseconds * 2 * Double.pi)
    }

    /// What VoiceOver says for a progress value: "42 percent", or "in progress" when there is no value.
    public static func accessibilityValue(fraction: Double?) -> String {
        guard let fraction, fraction.isFinite else { return "in progress" }
        return "\(Int((min(max(fraction, 0), 1) * 100).rounded())) percent"
    }
}

// MARK: - Linear

public enum MaterialLinearProgressLogic {
    /// A determinate fraction held to 0 through 1 (anything that is not a number is 0).
    public static func clamped(_ fraction: Double) -> Double { fraction.isFinite ? min(max(fraction, 0), 1) : 0 }

    /// The parts of a determinate linear indicator `width` wide: the active indicator from the start (a pill `activeWidth` long), the
    /// track from `trackStart` (the gap after the active one) to the end, and whether the stop indicator shows. The track and the stop
    /// are gone at 100 percent; the active indicator is gone at 0.
    public struct Parts: Equatable, Sendable {
        public let activeWidth: CGFloat
        public let trackStart: CGFloat
        public let trackWidth: CGFloat
        public let showsStop: Bool
    }

    public static func determinate(width: CGFloat, fraction: Double, gap: CGFloat = MaterialProgressMetrics.linearGap) -> Parts {
        let w = max(width, 0), f = CGFloat(clamped(fraction))
        let active = f * w
        if f >= 1 { return Parts(activeWidth: w, trackStart: w, trackWidth: 0, showsStop: false) }
        let start = min(active + (active > 0 ? gap : 0), w)
        return Parts(activeWidth: active, trackStart: start, trackWidth: max(w - start, 0), showsStop: true)
    }

    /// One moving bar of the indeterminate indicator, as the positions of its tail and head along the track, each 0 through 1.
    public struct Line: Equatable, Sendable { public let tail: Double, head: Double }

    /// The cycle's length in milliseconds.
    public static let indeterminateCycleMilliseconds = 1750

    /// The two bars at `time` milliseconds into the animation (any time; it repeats every 1750).
    public static func indeterminateLines(atMilliseconds time: Double) -> [Line] {
        let t = time.isFinite ? time.truncatingRemainder(dividingBy: Double(indeterminateCycleMilliseconds)) : 0
        let phase = t < 0 ? t + Double(indeterminateCycleMilliseconds) : t
        func move(delay: Double, duration: Double) -> Double {
            let x = min(max((phase - delay) / duration, 0), 1)
            return MaterialCurves.emphasisedAccelerate(x)
        }
        return [Line(tail: move(delay: 250, duration: 1000), head: move(delay: 0, duration: 1000)),
                Line(tail: move(delay: 900, duration: 850), head: move(delay: 650, duration: 850))]
    }

    /// The pieces of track left visible between the moving bars of an indeterminate indicator: the whole width less each bar grown by
    /// `gap` at both ends, in order, each at least `minimumLength` long (shorter ones are dropped).
    public static func trackSegments(width: CGFloat, bars: [(start: CGFloat, length: CGFloat)], gap: CGFloat = MaterialProgressMetrics.linearGap,
                                     minimumLength: CGFloat = 0.5) -> [ClosedRange<CGFloat>] {
        guard width > 0 else { return [] }
        let covered = bars.filter { $0.length > 0 }
            .map { max($0.start - gap, 0)...min($0.start + $0.length + gap, width) }
            .sorted { $0.lowerBound < $1.lowerBound }
        var segments: [ClosedRange<CGFloat>] = []
        var cursor: CGFloat = 0
        for c in covered {
            if c.lowerBound > cursor { segments.append(cursor...c.lowerBound) }
            cursor = max(cursor, c.upperBound)
        }
        if cursor < width { segments.append(cursor...width) }
        return segments.filter { $0.upperBound - $0.lowerBound >= minimumLength }
    }

    /// The bar's span along a track `width` wide as a start and a length, from a tail and a head (the head leads; the bar has no length
    /// while they are together).
    public static func span(of line: Line, width: CGFloat) -> (start: CGFloat, length: CGFloat) {
        let start = CGFloat(min(line.tail, line.head)) * width
        return (start, max(CGFloat(abs(line.head - line.tail)) * width, 0))
    }
}

/// The easing curves Material's progress and loading motion uses, and the spring response of its loading indicator.
public enum MaterialCurves {
    /// A cubic Bezier easing with control points (x1, y1) and (x2, y2), from 0 to 1, evaluated at progress `x`. Solved by bisection.
    public static func cubicBezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, at x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        func coord(_ a: Double, _ b: Double, _ t: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if coord(x1, x2, mid) < x { lo = mid } else { hi = mid }
        }
        return coord(y1, y2, (lo + hi) / 2)
    }

    /// Emphasised accelerate: cubic-bezier(0.3, 0, 0.8, 0.15) (MotionTokens.kt).
    public static func emphasisedAccelerate(_ x: Double) -> Double { cubicBezier(0.3, 0, 0.8, 0.15, at: x) }
    /// Standard: cubic-bezier(0.2, 0, 0, 1) (MotionTokens.kt).
    public static func standard(_ x: Double) -> Double { cubicBezier(0.2, 0, 0, 1, at: x) }

    /// The position of a unit-mass spring released from 0 toward 1, `time` seconds in (the closed form for an underdamped spring; a
    /// critically damped one for a damping ratio of 1 or more). Overshoots 1 when under-damped.
    public static func springStep(stiffness: Double, dampingRatio: Double, at time: Double) -> Double {
        guard time > 0 else { return 0 }
        let omega = stiffness.squareRoot()
        if dampingRatio < 1 {
            let damped = omega * (1 - dampingRatio * dampingRatio).squareRoot()
            let decay = exp(-dampingRatio * omega * time)
            return 1 - decay * (cos(damped * time) + dampingRatio * omega / damped * sin(damped * time))
        }
        return 1 - exp(-omega * time) * (1 + omega * time)
    }
}

// MARK: - Wave

public enum MaterialWave {
    /// The height of the wave at distance `x` along it: `amplitude` times a sine of one cycle per `wavelength`, shifted by `phase` radians.
    public static func offset(at x: CGFloat, amplitude: CGFloat, wavelength: CGFloat, phase: Double) -> CGFloat {
        guard wavelength > 0 else { return 0 }
        return amplitude * CGFloat(sin(2 * Double.pi * Double(x / wavelength) + phase))
    }

    /// The share of the full amplitude a determinate wave has at `progress`: none up to 10 percent and from 95 percent on, whole between
    /// (Compose `WavyProgressIndicatorDefaults.indicatorAmplitude`).
    public static func amplitudeShare(progress: Double) -> Double { progress <= 0.1 || progress >= 0.95 ? 0 : 1 }

    /// The phase a moving wave has `time` seconds in: it travels `waveSpeedWavelengthsPerSecond` wavelengths a second, so the phase
    /// advances 2 pi a second at the default speed (and backwards, so the crests travel toward the end).
    public static func phase(atSeconds time: Double) -> Double {
        -2 * Double.pi * MaterialProgressMetrics.waveSpeedWavelengthsPerSecond * (time.isFinite ? time : 0)
    }

    /// A whole number of waves around a circle of this `radius` that comes nearest the `wavelength` (at least 3), so the wave closes up.
    public static func wavesAround(radius: CGFloat, wavelength: CGFloat) -> Int {
        guard wavelength > 0, radius > 0 else { return 3 }
        return max(3, Int((2 * CGFloat.pi * radius / wavelength).rounded()))
    }
}

// MARK: - Circular

public enum MaterialCircularProgressLogic {
    /// The arcs of a determinate circular indicator, as fractions of the full circle along the centre line, from 12 o'clock clockwise: the
    /// active arc and the track arc. Both have round ends that stick out half the thickness past the arc, so each arc is drawn that much
    /// shorter, and the gap is the clear space between the round ends. Either is nil when there is nothing to draw: the active one at 0,
    /// the track at 100 percent. An arc shorter than its own thickness is a dot (its start equals its end).
    public struct Arcs: Equatable, Sendable {
        public let active: ClosedRange<Double>?
        public let track: ClosedRange<Double>?
    }

    public static func arcs(fraction: Double, radius: CGFloat, thickness: CGFloat, gap: CGFloat = MaterialProgressMetrics.circularGap) -> Arcs {
        let f = MaterialLinearProgressLogic.clamped(fraction)
        let length = 2 * Double.pi * Double(radius)
        guard length > 0 else { return Arcs(active: nil, track: nil) }
        let cap = Double(thickness) / 2
        let activeOuter = f * length
        // The active arc: from the cap's inner edge to one cap short of its end, never shorter than a dot at the middle.
        var active: ClosedRange<Double>?
        if f > 0 {
            let a = activeOuter - 2 * cap
            active = a > 0 ? (cap / length)...((cap + a) / length) : (activeOuter / 2 / length)...(activeOuter / 2 / length)
        }
        guard f < 1 else { return Arcs(active: active, track: nil) }
        let trackOuterStart = activeOuter + Double(gap)
        let trackOuterEnd = length - Double(gap)
        var track: ClosedRange<Double>?
        let outer = trackOuterEnd - trackOuterStart
        if outer > 0 {
            let a = outer - 2 * cap
            let mid = (trackOuterStart + trackOuterEnd) / 2
            track = a > 0 ? ((trackOuterStart + cap) / length)...((trackOuterEnd - cap) / length) : (mid / length)...(mid / length)
        }
        return Arcs(active: active, track: track)
    }

    /// The moving arc of the indeterminate indicator `time` milliseconds in: its rotation in degrees and how much of the circle it covers.
    public struct Sweep: Equatable, Sendable { public let rotationDegrees: Double, fraction: Double }

    public static func indeterminate(atMilliseconds time: Double) -> Sweep {
        let cycle = 6000.0
        let t = time.isFinite ? time.truncatingRemainder(dividingBy: cycle) : 0
        let phase = t < 0 ? t + cycle : t
        // Global rotation: 1080 degrees a cycle, linear.
        var rotation = 1080 * phase / cycle
        // Additional rotation: a quarter turn, taken in 300 ms at the start of every 1500 ms, held between (ProgressIndicator.kt).
        let step = Int(phase / 1500)
        let within = phase - Double(step) * 1500
        rotation += Double(step) * 90 + 90 * MaterialCurves.standard(min(within / 300, 1))
        // The arc grows from 10 to 87 percent over the first half and shrinks back over the second, on the standard curve.
        let half = phase < cycle / 2 ? phase / (cycle / 2) : (cycle - phase) / (cycle / 2)
        let fraction = 0.10 + (0.87 - 0.10) * MaterialCurves.standard(half)
        return Sweep(rotationDegrees: rotation.truncatingRemainder(dividingBy: 360), fraction: fraction)
    }
}

// MARK: - Loading indicator

/// The seven shapes of the expressive loading indicator, as radial profiles: the distance from the centre at an angle, 1 being the most
/// the shape reaches. Perch's own approximations of Material's rounded polygons (see the header).
public enum MaterialLoadingShape: Int, CaseIterable, Hashable, Sendable {
    case softBurst, cookie9, pentagon, pill, sunny, cookie4, oval

    /// The distance from the centre at `angle` radians, scaled so the farthest point of the shape is 1.
    public func radius(at angle: Double) -> Double { rawRadius(angle) / Self.maxima[rawValue] }

    /// The farthest each raw profile reaches, found once by sampling, so every shape is scaled to fit the same circle.
    private static let maxima: [Double] = allCases.map { shape in
        (0..<720).map { shape.rawRadius(Double($0) * Double.pi / 360) }.max() ?? 1
    }

    private func rawRadius(_ a: Double) -> Double {
        switch self {
        case .softBurst: return 0.88 + 0.12 * cos(10 * a)                  // ten soft points
        case .cookie9: return 0.93 + 0.07 * cos(9 * a)                      // nine shallow scallops
        case .pentagon:
            // A regular pentagon with a point up, rounded by blending it 30 percent of the way to a circle.
            let sector = 2 * Double.pi / 5
            var turn = (a + Double.pi / 2).truncatingRemainder(dividingBy: sector)
            if turn < 0 { turn += sector }
            let polygon = cos(Double.pi / 5) / cos(turn - sector / 2)
            return 0.7 * polygon + 0.3
        case .pill:
            // A wide stadium: a superellipse, 1 by 0.62, squared off by an exponent of 4.
            let c = abs(cos(a)), s = abs(sin(a)) / 0.62
            return pow(pow(c, 4) + pow(s, 4), -0.25)
        case .sunny: return 0.80 + 0.20 * cos(8 * a)                        // eight rays
        case .cookie4: return 0.86 + 0.14 * cos(4 * a)                      // four large scallops
        case .oval:
            let c = cos(a), s = sin(a) / 0.72
            return 1 / (c * c + s * s).squareRoot()
        }
    }
}

public enum MaterialLoadingMotion {
    /// A morph every 650 ms, the shape turning a quarter turn each time, and a whole turn every 4666 ms (LoadingIndicator.kt).
    public static let morphIntervalMilliseconds = 650.0
    public static let globalRotationMilliseconds = 4666.0
    public static let springStiffness = 200.0
    public static let springDampingRatio = 0.6

    /// What to draw `time` milliseconds in: the shape it is leaving, the one it is entering, how far through the morph it is (a spring, so
    /// it can overshoot 1 a little), and the rotation in degrees.
    public struct Frame: Equatable, Sendable {
        public let from: MaterialLoadingShape
        public let to: MaterialLoadingShape
        public let progress: Double
        public let rotationDegrees: Double
    }

    public static func frame(atMilliseconds time: Double) -> Frame {
        let t = max(time.isFinite ? time : 0, 0)
        let index = Int(t / morphIntervalMilliseconds)
        let within = t - Double(index) * morphIntervalMilliseconds
        let all = MaterialLoadingShape.allCases
        let from = all[index % all.count], to = all[(index + 1) % all.count]
        let progress = MaterialCurves.springStep(stiffness: springStiffness, dampingRatio: springDampingRatio, at: within / 1000)
        // A quarter turn per completed morph, easing in with the morph, plus the global rotation.
        let rotation = Double(index % 4) * 90 + 90 * progress + 360 * (t / globalRotationMilliseconds)
        return Frame(from: from, to: to, progress: progress, rotationDegrees: rotation.truncatingRemainder(dividingBy: 360))
    }

    /// The radius of the blended shape at an angle: the two profiles mixed by the morph's progress.
    public static func radius(_ frame: Frame, at angle: Double) -> Double {
        let a = frame.from.radius(at: angle), b = frame.to.radius(at: angle)
        return a + (b - a) * frame.progress
    }
}
