import AppKit
import QuartzCore
import RemapperCore

/// The teleprompter's frame clock: a display link on the window's view, so the script moves by frame time on whichever display the window is on
/// (and follows it to another display). It only ticks while something needs it (a running pace or a count in), so a paused window costs nothing.
/// Every delta goes through `FrameClock`, so the pace maths never sees a negative, infinite or huge step after a stall or sleep.
final class ScrollDriver: NSObject {
    /// One frame: the seconds since the last one (0 on the first).
    var onTick: ((Double) -> Void)?

    private var link: CADisplayLink?
    private var previous: CFTimeInterval?

    /// Ties the clock to the view (call again if the window's view changes). Starts stopped.
    func attach(to view: NSView) {
        link?.invalidate()
        let l = view.displayLink(target: self, selector: #selector(frame(_:)))
        l.isPaused = true
        l.add(to: .main, forMode: .common)
        link = l
        previous = nil
    }

    var isRunning: Bool { link.map { !$0.isPaused } ?? false }

    /// Starts or stops the ticks. Starting again begins a fresh delta, so the time spent stopped is never counted.
    func setRunning(_ on: Bool) {
        guard let link, link.isPaused == on else { return }
        previous = nil
        link.isPaused = !on
    }

    func invalidate() {
        link?.invalidate()
        link = nil
        previous = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = FrameClock.delta(from: previous, to: now)
        previous = now
        onTick?(dt)
    }

    deinit { link?.invalidate() }
}
