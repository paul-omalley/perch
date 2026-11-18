import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive progress indicators: a linear one (determinate, indeterminate, and wavy), a circular one (the same), and the
// expressive loading indicator, a shape that morphs through seven shapes while it turns. The numbers, the timelines and the geometry are in
// RemapperCore (MaterialProgressControls.swift) with their sources; this file draws them.
//
// What they do:
//   - Determinate: an active bar (or arc) from the start with a 4 point gap, then the track, then a 4 point stop dot at the track's end;
//     the stop and the track are gone at 100 percent.
//   - Wavy: the active part is a travelling sine wave (3 point amplitude, 40 point wavelength; 1.6 and 15 for the ring), one wavelength a second.
//     A determinate wave flattens below 10 and from 95 percent.
//   - Indeterminate linear: two bars that chase each other on the official 1750 ms timeline; indeterminate circular: the official 6000 ms
//     rotation with an arc that grows from 10 to 87 percent and back.
//   - Loading indicator: seven shapes, a morph every 650 ms on a stiffness 200, damping 0.6 spring, a whole turn every 4.7 seconds.
// Reduce Motion: nothing travels, spins or morphs. A wave is drawn still; an indeterminate bar or ring is a still partial bar or ring, and the
// loading indicator its first shape, each pulsing in opacity from 100 down to 45 percent and back every 1.6 seconds (15 redraws a second, a fade
// and not movement), so they still show that work is going on. `MaterialProgressMetrics.clockMode` decides this and is tested.
// VoiceOver: each stands in for the system's own progress indicator (`accessibilityRepresentation`), so it is announced as a progress indicator
// with the label and "42 percent", or, with no value, "in progress".
// Nothing redraws while a still one is on screen: only wavy and indeterminate ones run a timeline.

/// A time source for a moving indicator: milliseconds since it appeared, or a fixed time for a picture.
private struct MaterialProgressClock<Content: View>: View {
    var fixedMilliseconds: Double?
    let mode: MaterialProgressMetrics.ClockMode
    @ViewBuilder let content: (Double) -> Content
    @State private var start = Date()

    var body: some View {
        if let fixedMilliseconds {
            content(fixedMilliseconds)
        } else {
            switch mode {
            case .still: content(0)
            case .animating: TimelineView(.animation) { timeline in content(timeline.date.timeIntervalSince(start) * 1000) }
            case .pulsing:
                TimelineView(.periodic(from: start, by: MaterialProgressMetrics.pulseIntervalSeconds)) { timeline in
                    content(timeline.date.timeIntervalSince(start) * 1000)
                }
            }
        }
    }
}

/// How bright a still indeterminate indicator is `milliseconds` in, for Reduce Motion: a slow fade between 45 and 100 percent.
private func materialPulse(_ milliseconds: Double) -> Double { MaterialProgressMetrics.pulseOpacity(atMilliseconds: milliseconds) }

// MARK: - Linear

struct MaterialLinearProgress: View {
    /// 0 through 1, or nil for an indeterminate indicator.
    var value: Double?
    var wavy = false
    var thickness: MaterialProgressThickness = .thin
    /// What VoiceOver calls it.
    var label = "Progress"
    /// For pictures only: the time, in milliseconds, to draw a moving indicator at.
    var fixedMilliseconds: Double?
    /// For pictures and the accessibility check only: pretend Reduce Motion is on or off (nil follows the system).
    var forcedReduceMotion: Bool?

    @Environment(\.material) private var material
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.isEnabled) private var enabled
    private var reduceMotion: Bool { forcedReduceMotion ?? systemReduceMotion }

    var body: some View {
        let height = MaterialProgressMetrics.linearHeight(wavy: wavy, thickness: thickness)
        let indeterminate = value == nil
        MaterialProgressClock(fixedMilliseconds: fixedMilliseconds, mode: MaterialProgressMetrics.clockMode(indeterminate: indeterminate, wavy: wavy, reduceMotion: reduceMotion)) { ms in
            Canvas { context, size in
                draw(into: &context, size: size, milliseconds: ms)
            }
        }
        .frame(height: height)
        .opacity(enabled ? 1 : MaterialPaint.disabledContent)
        .accessibilityRepresentation {
            Group {
                if let value { ProgressView(label, value: MaterialLinearProgressLogic.clamped(value), total: 1) } else { ProgressView(label) }
            }
            .accessibilityValue(MaterialProgressMetrics.accessibilityValue(fraction: value))
        }
    }

    private func draw(into context: inout GraphicsContext, size: CGSize, milliseconds ms: Double) {
        let colours = MaterialProgressMetrics.colours
        let active = material.color(colours.active), track = material.color(colours.track), stop = material.color(colours.stop)
        let t = MaterialProgressMetrics.linearThickness(thickness)
        let cy = size.height / 2, width = size.width
        func capsule(_ x: CGFloat, _ w: CGFloat) -> Path {
            Path(roundedRect: CGRect(x: x, y: cy - t / 2, width: max(w, 0), height: t), cornerRadius: t / 2, style: .continuous)
        }
        let phase = reduceMotion ? 0 : MaterialWave.phase(atSeconds: ms / 1000)

        if let value {
            let fraction = MaterialLinearProgressLogic.clamped(value)
            let parts = MaterialLinearProgressLogic.determinate(width: width, fraction: fraction)
            if parts.trackWidth > 0 { context.fill(capsule(parts.trackStart, parts.trackWidth), with: .color(track)) }
            if parts.showsStop, parts.trackWidth >= MaterialProgressMetrics.linearStopSize {
                let s = MaterialProgressMetrics.linearStopSize
                let x = width - MaterialProgressMetrics.linearStopTrailingSpace(thickness) - s
                context.fill(Path(ellipseIn: CGRect(x: x, y: cy - s / 2, width: s, height: s)), with: .color(stop))
            }
            if parts.activeWidth > 0 {
                if wavy {
                    let share = CGFloat(MaterialWave.amplitudeShare(progress: fraction))
                    stroke(wave: 0, length: parts.activeWidth, amplitude: MaterialProgressMetrics.linearWaveAmplitude * share,
                           wavelength: MaterialProgressMetrics.linearWavelength, phase: phase, cy: cy, t: t, colour: active, context: &context)
                } else {
                    context.fill(capsule(0, parts.activeWidth), with: .color(active))
                }
            }
        } else if reduceMotion {
            // Still: a partial bar in the middle, pulsing in opacity.
            let pulse = materialPulse(ms)
            context.fill(capsule(0, width), with: .color(track))
            let barStart = width * 0.30, barLength = width * 0.40
            if wavy {
                stroke(wave: barStart, length: barLength, amplitude: MaterialProgressMetrics.linearWaveAmplitude,
                       wavelength: MaterialProgressMetrics.linearIndeterminateWavelength, phase: 0, cy: cy, t: t, colour: active.opacity(pulse), context: &context)
            } else {
                context.fill(capsule(barStart, barLength), with: .color(active.opacity(pulse)))
            }
        } else {
            let bars = MaterialLinearProgressLogic.indeterminateLines(atMilliseconds: ms).map { MaterialLinearProgressLogic.span(of: $0, width: width) }
            for segment in MaterialLinearProgressLogic.trackSegments(width: width, bars: bars) {
                context.fill(capsule(segment.lowerBound, segment.upperBound - segment.lowerBound), with: .color(track))
            }
            for bar in bars where bar.length > 0 {
                if wavy {
                    stroke(wave: bar.start, length: bar.length, amplitude: MaterialProgressMetrics.linearWaveAmplitude,
                           wavelength: MaterialProgressMetrics.linearIndeterminateWavelength, phase: phase, cy: cy, t: t, colour: active, context: &context)
                } else {
                    context.fill(capsule(bar.start, bar.length), with: .color(active))
                }
            }
        }
    }

    /// The active wave from `wave` to `wave + length`: a sine drawn with a round-ended stroke as thick as the bar. A bar shorter than it
    /// is thick is drawn as a dot or a short flat pill.
    private func stroke(wave start: CGFloat, length: CGFloat, amplitude: CGFloat, wavelength: CGFloat, phase: Double, cy: CGFloat, t: CGFloat,
                        colour: Color, context: inout GraphicsContext) {
        guard length > 0 else { return }
        let x0 = start + t / 2, x1 = start + length - t / 2
        guard x1 > x0 else {
            context.fill(Path(roundedRect: CGRect(x: start, y: cy - t / 2, width: length, height: t), cornerRadius: t / 2), with: .color(colour))
            return
        }
        var path = Path()
        var x = x0
        while true {
            let y = cy + MaterialWave.offset(at: x, amplitude: amplitude, wavelength: wavelength, phase: phase)
            if x == x0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            if x >= x1 { break }
            x = min(x + 1, x1)
        }
        context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: t, lineCap: .round, lineJoin: .round))
    }
}

// MARK: - Circular

struct MaterialCircularProgress: View {
    var value: Double?
    var wavy = false
    var thickness: MaterialProgressThickness = .thin
    var label = "Progress"
    var fixedMilliseconds: Double?
    /// For pictures and the accessibility check only: pretend Reduce Motion is on or off (nil follows the system).
    var forcedReduceMotion: Bool?

    @Environment(\.material) private var material
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.isEnabled) private var enabled
    private var reduceMotion: Bool { forcedReduceMotion ?? systemReduceMotion }

    var body: some View {
        let size = MaterialProgressMetrics.circularSize(wavy: wavy, thickness: thickness)
        MaterialProgressClock(fixedMilliseconds: fixedMilliseconds, mode: MaterialProgressMetrics.clockMode(indeterminate: value == nil, wavy: wavy, reduceMotion: reduceMotion)) { ms in
            Canvas { context, canvas in
                draw(into: &context, size: canvas, milliseconds: ms)
            }
        }
        .frame(width: size, height: size)
        .opacity(enabled ? 1 : MaterialPaint.disabledContent)
        .accessibilityRepresentation {
            Group {
                if let value { ProgressView(label, value: MaterialLinearProgressLogic.clamped(value), total: 1) } else { ProgressView(label) }
            }
            .progressViewStyle(.circular)
            .accessibilityValue(MaterialProgressMetrics.accessibilityValue(fraction: value))
        }
    }

    private func draw(into context: inout GraphicsContext, size: CGSize, milliseconds ms: Double) {
        let colours = MaterialProgressMetrics.colours
        let active = material.color(colours.active), track = material.color(colours.track)
        let t = MaterialProgressMetrics.circularThickness(thickness)
        let amplitude: CGFloat = wavy ? MaterialProgressMetrics.circularWaveAmplitude : 0
        let radius = size.width / 2 - t / 2 - amplitude
        let phase = reduceMotion ? 0 : MaterialWave.phase(atSeconds: ms / 1000)

        context.translateBy(x: size.width / 2, y: size.height / 2)
        var fraction: Double
        var shownActive = active
        if let value {
            fraction = MaterialLinearProgressLogic.clamped(value)
        } else if reduceMotion {
            fraction = 0.25
            shownActive = active.opacity(materialPulse(ms))
        } else {
            let sweep = MaterialCircularProgressLogic.indeterminate(atMilliseconds: ms)
            fraction = sweep.fraction
            context.rotate(by: .degrees(sweep.rotationDegrees))
        }
        let arcs = MaterialCircularProgressLogic.arcs(fraction: fraction, radius: radius, thickness: t)
        let style = StrokeStyle(lineWidth: t, lineCap: .round, lineJoin: .round)
        // 12 o'clock is -90 degrees. A fraction of the circle is that many turns on from there.
        func angle(_ f: Double) -> Double { -Double.pi / 2 + f * 2 * Double.pi }
        func arc(_ range: ClosedRange<Double>, wave: Bool, phaseShift: Double) -> Path {
            let a0 = angle(range.lowerBound), a1 = angle(range.upperBound)
            var p = Path()
            if a1 - a0 < 1e-6 {
                // A dot.
                let a = (a0 + a1) / 2
                let c = CGPoint(x: radius * cos(a), y: radius * sin(a))
                p.addEllipse(in: CGRect(x: c.x - t / 2, y: c.y - t / 2, width: t, height: t))
                return p
            }
            if !wave {
                p.addArc(center: .zero, radius: radius, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
                return p
            }
            let waves = Double(MaterialWave.wavesAround(radius: radius, wavelength: MaterialProgressMetrics.circularWavelength))
            let steps = max(8, Int((a1 - a0) * Double(radius) / 1.5))
            for i in 0...steps {
                let a = a0 + (a1 - a0) * Double(i) / Double(steps)
                let r = radius + MaterialWave.offset(at: CGFloat(a / (2 * Double.pi) * waves * Double(MaterialProgressMetrics.circularWavelength)),
                                                    amplitude: amplitude, wavelength: MaterialProgressMetrics.circularWavelength, phase: phaseShift)
                let pt = CGPoint(x: r * cos(a), y: r * sin(a))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            return p
        }
        func draw(_ path: Path, range: ClosedRange<Double>, colour: Color) {
            if range.upperBound - range.lowerBound < 1e-9 { context.fill(path, with: .color(colour)) } else { context.stroke(path, with: .color(colour), style: style) }
        }
        if let trackArc = arcs.track { draw(arc(trackArc, wave: false, phaseShift: 0), range: trackArc, colour: track) }
        if let activeArc = arcs.active {
            let share = value == nil ? 1 : MaterialWave.amplitudeShare(progress: fraction)
            draw(arc(activeArc, wave: wavy && share > 0, phaseShift: phase), range: activeArc, colour: shownActive)
        }
    }
}

// MARK: - Loading indicator

/// The expressive loading indicator: a shape that morphs through seven shapes while it turns, for work of unknown length that is short.
struct MaterialLoadingIndicator: View {
    /// With a primary container disc behind it.
    var contained = false
    var label = "Loading"
    var fixedMilliseconds: Double?
    /// For pictures and the accessibility check only: pretend Reduce Motion is on or off (nil follows the system).
    var forcedReduceMotion: Bool?

    @Environment(\.material) private var material
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.isEnabled) private var enabled
    private var reduceMotion: Bool { forcedReduceMotion ?? systemReduceMotion }

    var body: some View {
        let side = MaterialProgressMetrics.loadingContainerSize
        MaterialProgressClock(fixedMilliseconds: fixedMilliseconds, mode: MaterialProgressMetrics.clockMode(indeterminate: true, wavy: false, reduceMotion: reduceMotion)) { ms in
            Canvas { context, size in draw(into: &context, size: size, milliseconds: ms) }
        }
        .frame(width: side, height: side)
        .opacity(enabled ? 1 : MaterialPaint.disabledContent)
        .accessibilityRepresentation {
            ProgressView(label).progressViewStyle(.circular).accessibilityValue(MaterialProgressMetrics.accessibilityValue(fraction: nil))
        }
    }

    private func draw(into context: inout GraphicsContext, size: CGSize, milliseconds ms: Double) {
        let colours = MaterialProgressMetrics.loadingColours(contained: contained)
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        if let container = colours.container {
            context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(material.color(container)))
        }
        // With Reduce Motion: the first shape, still, fading slowly.
        let frame = MaterialLoadingMotion.frame(atMilliseconds: reduceMotion ? 0 : ms)
        let rotation = reduceMotion ? 0 : frame.rotationDegrees * Double.pi / 180
        let radius = Double(MaterialProgressMetrics.loadingActiveSize) / 2
        var path = Path()
        let steps = 144
        for i in 0...steps {
            let a = Double(i) / Double(steps) * 2 * Double.pi
            let r = radius * MaterialLoadingMotion.radius(frame, at: a)
            let pt = CGPoint(x: centre.x + r * cos(a + rotation), y: centre.y + r * sin(a + rotation))
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        let colour = material.color(colours.indicator)
        context.fill(path, with: .color(reduceMotion ? colour.opacity(materialPulse(ms)) : colour))
    }
}
