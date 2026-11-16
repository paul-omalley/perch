import CoreGraphics
import Foundation
import RemapperCore

// Momentum: trackpad inertia scrolling. When a two-finger scroll ends, macOS sends its own momentum scroll events with a fixed
// friction; with the trackpad's "Inertia scrolling" on, Perch glides the page instead, with the user's own glide, firmness and
// sensitivity, and stops it the instant a finger lands.
//
// How it works:
//   - Engine hands every real scroll event to `scrollEvent` (one hook, before its other scroll handlers) and swallows it if this
//     says so. The decisions are `TrackpadScrollTracker`'s (RemapperCore, pure and tested): which events are a trackpad gesture,
//     the release velocity from the gesture's last ~80 ms of deltas, and when native momentum may be dropped.
//   - Only a clearly-trackpad scroll is ever acted on: a continuous (pixel) scroll with a scroll phase, with two or more fingers on
//     the pad in the contact feed just now and no mouse or ball reporting (`TrackpadScrollRules.isPadScroll`). Engine's own device
//     attribution never names the trackpad for scrolls (only a recognised gesture sets it), so the pad's contact frames are the
//     attribution here, as the spec's wrong-device rule asks for cursor coast. A Magic Mouse is not read by the contact feed, so
//     its phased scrolls are never the pad's. Anything else passes through untouched and macOS behaves as it always does.
//   - When the gesture's `ended` arrives a glide is launched on the shared emitter (`ScrollGlideDriver.launch`, no device). Only
//     if it actually started are that gesture's native momentum events dropped; a gesture too slow to glide keeps macOS's own
//     momentum, and so does one whose momentum began before its `ended` (rare; launching then would be braked by the late `ended`).
//   - Brakes: any real scroll with a phase (a finger landing sends `mayBegin`) or any other real scroll (the emitter's own tap
//     watch); a new finger contact on the pad (the contact feed, polled by the emitter's tick); a real button press when
//     `stopOnClick`; pause, sleep and switching it off (the service).
//
// Output is VELOCITY ONLY by default: continuous pixel scrolls with no phase fields. For hardware experiments a hidden switch,
// `defaults write <Perch's domain> perch.momentum.trackpadScrollPhases -bool YES`, makes the glide a phased gesture of its own
// (began, changed, ended) through `ScrollGlideStepper`. It is read at each launch; there is no UI for it.
//
// `PERCH_DEBUG_MOMENTUM=1` logs every decision: the launch speed, how many native momentum events were dropped, and why a
// gesture was left to macOS.
//
// Off means off: with the trackpad's inertia scrolling switched off (the default) or Perch paused, the hook returns at once, nothing
// is measured, and the contact feed is detached (by the service). Threads: everything is main thread except `contactFrame`, which
// the multitouch queue calls; the contact state sits behind a lock, and nothing there allocates, blocks or posts.

/// The trackpad scroll driver. Conforms to `MomentumDriver` so the service starts, stops and brakes it with the rest.
final class TrackpadScrollDriver: MomentumDriver, @unchecked Sendable {
    /// The hidden switch for phased output (see the header).
    static let phasesDefaultsKey = "perch.momentum.trackpadScrollPhases"

    /// The bundle id of the app in front. Set by the service.
    var frontmostApp: () -> String? = { nil }

    // Main thread only.
    private let glide: ScrollGlideDriver
    private var running = false
    private var momentum = MomentumSettings()
    private var tracker = TrackpadScrollTracker()
    /// The last report from a mouse or ball, never the trackpad.
    private var lastMouseActivity: Double?

    /// What the contact feed has said (behind `lock`: the multitouch queue writes it).
    private struct Contact {
        /// When the pad last had two or more fingers on it.
        var lastTwoFingers: Double?
        var fingers = 0
        /// Counts each first finger landing (no fingers, then some).
        var landings: UInt64 = 0
    }
    private let lock = NSLock()
    private var contact = Contact()

    init(glide: ScrollGlideDriver) { self.glide = glide }

    // MARK: State (for the self-test)

    /// On: the trackpad has inertia scrolling switched on and Perch is active.
    var isRunning: Bool { running }
    /// A glide launched for the last gesture and its native momentum is being dropped.
    var isSwallowingMomentum: Bool { tracker.isSwallowingMomentum }

    // MARK: Lifecycle (main thread)

    func apply(_ config: AppConfig, allowed: Bool) {
        let m = config.momentum(for: .trackpad)
        guard allowed, m.scroll.enabled else { stop(); return }
        momentum = m.clamped
        if !running {
            running = true
            tracker.reset()
            lastMouseActivity = nil
            locked { $0 = Contact() }
            Log.info("momentum: trackpad inertia scrolling on")
        }
    }

    private func stop() {
        guard running else { return }
        running = false
        tracker.reset()
        lastMouseActivity = nil
        locked { $0 = Contact() }
        Log.info("momentum: trackpad inertia scrolling off")
    }

    /// The glide itself is the emitter's, which the service brakes too.
    func brake() {}

    // MARK: Input

    func pointerDeviceActivity() {
        guard running else { return }
        lastMouseActivity = MomentumClock.now()
    }

    /// Watch only (the emitter does the braking on a real scroll or click); the decisions come through `scrollEvent`.
    func tapEvent(type: CGEventType, event: CGEvent) {}

    /// What the service installs into `MultitouchMonitor.onContact` while this driver runs. Made here, outside the main actor, so
    /// the closure carries no actor isolation onto the multitouch queue.
    var contactSink: (_ fingers: Int, _ time: Double) -> Void {
        { [weak self] fingers, _ in self?.contactFrame(fingers: fingers) }
    }

    /// Multitouch queue: one frame's finger count. Tiny on purpose: a clock read and a few stores under the lock.
    private func contactFrame(fingers: Int) {
        let now = MomentumClock.now()
        lock.lock()
        if fingers > 0, contact.fingers == 0 { contact.landings &+= 1 }
        contact.fingers = max(fingers, 0)
        if fingers >= 2 { contact.lastTwoFingers = now }
        lock.unlock()
    }

    // MARK: The hook

    /// One real scroll event, from Engine's scroll path. True to swallow it (a native momentum event of a gesture Perch glides for).
    func scrollEvent(_ event: CGEvent) -> Bool {
        guard running else { return false }
        let now = MomentumClock.now()
        let sample = TrackpadScrollSample.fromEvent(
            isOurs: ActionRunner.isOurs(event),
            isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) == 1,
            scrollPhase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            momentumPhase: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            axis1: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
            axis2: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
        let pad = TrackpadScrollRules.isPadScroll(now: now, lastTwoFingerContact: locked { $0.lastTwoFingers },
                                                  lastMouseActivity: lastMouseActivity)
        let conditions = TrackpadScrollConditions(momentum: momentum.scroll, appDisabled: MomentumAppList.contains(frontmostApp(), in: momentum.disabledApps),
                                                  padAttributed: pad)
        switch tracker.handle(sample, conditions, now: now, wall: MomentumClock.wall()) {
        case .pass(let declined):
            // Braking a glide on a real scroll is the emitter's own tap watch (it saw this event first).
            if let declined, CursorCoastDriver.debug { Log.info("momentum: trackpad scroll left to macOS (\(declined.rawValue))") }
            return false
        case .swallow:
            if sample.momentumPhase == TrackpadMomentumPhase.end, CursorCoastDriver.debug {
                Log.info("momentum: dropped \(tracker.swallowed) native momentum events")
            }
            return true
        case .launch(let v):
            let started = launch(v)
            tracker.launchResult(started: started, at: now)
            if CursorCoastDriver.debug {
                Log.info(started ? String(format: "momentum: trackpad glide launched at %.0f, %.0f px/s (%.0f)", v.vx, v.vy, v.speed)
                                 : "momentum: trackpad scroll left to macOS (\(TrackpadScrollDecline.emitterDeclined.rawValue))")
            }
            return false                            // the `ended` itself always goes through
        }
    }

    // MARK: Private

    private func launch(_ v: TrackpadScrollVelocity) -> Bool {
        let landingsAtLaunch = locked { $0.landings }
        let phases = UserDefaults.standard.bool(forKey: Self.phasesDefaultsKey)
        return glide.launch(vx: v.vx, vy: v.vy, phases: phases, gestureOpen: false, tuning: momentum.scroll.tuning,
                            stopOnClick: momentum.scroll.stopOnClick, device: nil,
                            interrupted: { [weak self] in self.map { $0.locked { $0.landings } != landingsAtLaunch } ?? true })
    }

    private func locked<T>(_ body: (inout Contact) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&contact) }
}
