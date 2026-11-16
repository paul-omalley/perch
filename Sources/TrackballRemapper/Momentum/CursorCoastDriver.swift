import AppKit
import CoreGraphics
import Darwin
import Foundation
import RemapperCore

// Momentum: cursor coast on trackpads. Flick and lift, and the pointer keeps gliding until a finger lands, the mouse moves, a button
// or key is pressed, or the glide runs out.
//
// The driver around the pure engine is a port of Coast's (MIT licence, Copyright (c) 2026 Seth Eastwood; licence copy in
// docs/third-party/coast-LICENSE.txt): `Engine.contactFrame`, `record`, `coast()`, `sleep(until:)`, `postMove` and
// `makeThreadRealtime`, rewritten for Perch's event tap, settings and attribution. The decisions themselves (when to launch, how
// the glide decays, what an edge does) live in RemapperCore, where they are tested.

/// The clocks the momentum drivers use. `now` is monotonic and stands still while the Mac sleeps (mach_absolute_time), which is
/// what the sleep-gap check relies on; `wall` keeps running through sleep.
enum MomentumClock {
    /// Seconds per mach_absolute_time tick.
    static let machToSeconds: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb.denom == 0 ? 1e-9 : Double(tb.numer) / Double(tb.denom) * 1e-9
    }()
    static func now() -> Double { Double(mach_absolute_time()) * machToSeconds }
    static func wall() -> Double { Date().timeIntervalSince1970 }
}

/// A flag a thread can wait on, with a timeout (Coast's `Signal`). Setting it wakes every waiter at once.
final class MomentumSignal: @unchecked Sendable {
    private let condition = NSCondition()
    private var flag = false

    func set() { condition.lock(); flag = true; condition.broadcast(); condition.unlock() }
    func clear() { condition.lock(); flag = false; condition.unlock() }
    var isSet: Bool { condition.lock(); defer { condition.unlock() }; return flag }

    /// Waits up to `timeout` seconds; true if the flag is set.
    @discardableResult func wait(_ timeout: Double) -> Bool {
        condition.lock(); defer { condition.unlock() }
        let until = Date(timeIntervalSinceNow: max(timeout, 0))
        while !flag { if !condition.wait(until: until) { break } }
        return flag
    }
}

/// Cursor coast for the trackpad.
///
/// Threads: the tap's events, `apply`, launches and the watchdog run on the main thread; `contactFrame` runs on the multitouch
/// queue; each glide runs on its own short-lived real-time thread that ends with the glide. Shared state sits behind one lock and
/// is never held while waiting. Off means off: with cursor coast switched off or Perch paused, no thread runs, nothing is
/// measured, and the contact feed is detached (by the service).
final class CursorCoastDriver: MomentumDriver, @unchecked Sendable {
    /// The glide's tick (seconds), as Coast's: 120 Hz.
    static let frameInterval = 1.0 / 120
    /// The last part of each tick's wait is a precise mach_wait_until: a condition wait alone overshoots by a millisecond or more.
    private static let coarseWait = 0.002
    /// Real-time thread budget: CPU it may use each tick, and the window it must get it within (Coast's values).
    private static let realtimeComputation = 0.0015
    private static let realtimeConstraint = 0.004
    /// After a lift the launch is retried this often, for this long, because the tap's last cursor event can arrive just after the
    /// lift frame (Coast's launcher polls for the same reason).
    private static let launchRetryInterval = 0.01
    private static let launchRetryWindow = 0.15
    /// How long `stop` waits for a glide thread to finish before giving up on it.
    private static let stopWait = 0.25
    /// `PERCH_DEBUG_MOMENTUM=1`: log every launch decision and every brake.
    static let debug = ProcessInfo.processInfo.environment["PERCH_DEBUG_MOMENTUM"] == "1"

    // Main thread only.
    /// The bundle id of the app in front. Set by the service.
    var frontmostApp: () -> String? = { nil }
    /// Whether the pad is being read at all.
    var padReaderRunning: () -> Bool = { MultitouchMonitor.shared.isRunning }
    /// A glide has launched, at this speed in points per second. Main thread, only ever at a real launch, so it costs nothing
    /// while coast is off. The settings page's test strip reads it; set by the service.
    var onLaunch: (Double) -> Void = { _ in }
    /// Engine's slow-pointer mode is on. A coast never launches then: slow mode re-posts and counts Perch's own moves, and a glide
    /// would be counted as slow-pointer motion. Set by the service.
    var slowPointerActive: () -> Bool = { false }
    private var source: CGEventSource?
    private var glideFinished: DispatchSemaphore?
    private var retry: DispatchWorkItem?

    private struct State {
        var running = false
        var settings = CursorMomentum()
        var disabledApps: [String] = []
        var estimator = ReleaseVelocityEstimator()
        var contact = CoastContact()
        /// A finger landed: the next cursor event starts a fresh stroke (reset there, so the multitouch queue never frees memory).
        var resetStroke = false
        /// When the last finger lifted, while a launch is still being considered.
        var liftAt: Double?
        var lastPosition: CGPoint?
        var lastMonotonic = 0.0
        var lastWall = 0.0
        /// The last real (untagged) cursor event.
        var lastMove: Double?
        /// The last report from a mouse or ball, never the trackpad.
        var lastMouseActivity: Double?
        /// The unit of `CGEvent.timestamp` on this Mac, found from the first real event.
        var timestampScale: Double?
        /// Mouse buttons the tap saw go down and not yet up, one bit per button number. Only a hint: `CoastButtons.reconcile`
        /// drops it whenever the system says no button is down.
        var buttons: UInt32 = 0
        var gliding = false
    }
    private let lock = NSLock()
    private var state = State()
    /// Brakes the glide in flight. Set only under `lock`, and cleared only under it at a launch, so a brake can never be lost
    /// between deciding to launch and starting.
    private let brakeSignal = MomentumSignal()

    private func locked<T>(_ body: (inout State) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&state) }

    var isRunning: Bool { locked { $0.running } }
    var isGliding: Bool { locked { $0.gliding } }

    /// What the service installs as `MultitouchMonitor.onContact` while this driver runs. Made here, outside the main actor, so the
    /// closure carries no actor isolation onto the multitouch queue.
    var contactSink: (_ fingers: Int, _ time: Double) -> Void {
        { [weak self] fingers, _ in self?.contactFrame(fingers: fingers) }
    }

    // MARK: Lifecycle (main thread)

    func apply(_ config: AppConfig, allowed: Bool) {
        let momentum = config.momentum(for: .trackpad)
        let cursor = momentum.cursor.clamped
        if allowed, cursor.enabled { start(cursor, disabledApps: momentum.disabledApps) } else { stop() }
    }

    private func start(_ settings: CursorMomentum, disabledApps: [String]) {
        if source == nil {
            source = CGEventSource(stateID: .hidSystemState)
            // No post-event suppression, so a finger returning mid-glide is never ignored: this is what makes re-flicking instant.
            source?.localEventsSuppressionInterval = 0
        }
        let started: Bool = locked { s in
            s.settings = settings
            s.disabledApps = disabledApps
            if s.running { return false }
            s.running = true
            return true
        }
        if started { Log.info("momentum: cursor coast on") }
    }

    /// Stops and clears everything: brakes a glide in flight and waits for its thread, drops what was measured, forgets held
    /// buttons (a release can be lost across sleep) and pad contact. Returns once no glide can post again.
    func stop() {
        retry?.cancel(); retry = nil
        let wasRunning: Bool = locked { s in
            let was = s.running
            s.running = false
            if s.gliding { brakeSignal.set() }
            return was
        }
        if let done = glideFinished {
            if done.wait(timeout: .now() + Self.stopWait) == .timedOut { Log.info("momentum: a coast glide did not stop in time") }
            glideFinished = nil
        }
        locked { s in s = State() }
        if wasRunning { Log.info("momentum: cursor coast off") }
    }

    func brake() { brake(because: "asked") }

    private func brake(because reason: @autoclosure () -> String) {
        let braked: Bool = locked { s in
            guard s.gliding else { return false }
            brakeSignal.set()
            return true
        }
        if braked, Self.debug { Log.info("momentum: coast braked (\(reason()))") }
    }

    // MARK: Input

    func pointerDeviceActivity() {
        let now = MomentumClock.now()
        locked { s in if s.running { s.lastMouseActivity = now } }
    }

    func tapEvent(type: CGEventType, event: CGEvent) {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            // Held buttons are tracked whoever pressed them (a button Perch holds down is still a drag); only a real press brakes.
            let bit = Self.buttonBit(event)
            let gliding: Bool = locked { s in
                guard s.running else { return false }
                s.buttons |= bit
                return s.gliding
            }
            if gliding, !ActionRunner.isOurs(event) { brake(because: "button") }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let bit = Self.buttonBit(event)
            locked { s in s.buttons &= ~bit }
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            guard !ActionRunner.isOurs(event) else { return }      // our own glide, or another Perch move: never measured
            record(event)
        case .keyDown:
            guard !ActionRunner.isOurs(event) else { return }
            let brakes: Bool = locked { s in s.running && s.gliding && s.settings.stopOnKey }
            if brakes { brake(because: "key") }
        default:
            break
        }
    }

    /// A real cursor event: brake a glide in flight (the user has the pointer), then add it to the stroke.
    private func record(_ event: CGEvent) {
        guard isRunning else { return }       // coast is off (only the wheel or scroll glide is on): leave the event unread
        let monotonic = MomentumClock.now(), wall = MomentumClock.wall()
        let location = event.location
        let dx = event.getDoubleValueField(.mouseEventDeltaX), dy = event.getDoubleValueField(.mouseEventDeltaY)
        let stamp = event.timestamp
        let machNow = mach_absolute_time()
        let braked: Bool = locked { s in
            guard s.running else { return false }
            let braked = s.gliding
            if braked { brakeSignal.set() }
            // A sleep gap (wall clock ran on while the monotonic one stood still) clears the stroke, so a pre-sleep flick cannot launch.
            if s.lastMonotonic > 0 { s.estimator.noteGap(wallDelta: wall - s.lastWall, monotonicDelta: monotonic - s.lastMonotonic) }
            if s.resetStroke { s.estimator.reset(); s.resetStroke = false }
            if s.timestampScale == nil {
                s.timestampScale = CoastEventClock.secondsPerUnit(timestamp: stamp, machNow: machNow, machToSeconds: MomentumClock.machToSeconds)
            }
            let time = stamp > 0 ? s.timestampScale.map { Double(stamp) * $0 } ?? monotonic : monotonic
            s.estimator.add(MotionSample(x: location.x, y: location.y, dx: dx, dy: dy, time: time,
                                         fingersDown: s.contact.fingersDown, processedTime: monotonic))
            s.lastPosition = location
            s.lastMonotonic = monotonic
            s.lastWall = wall
            s.lastMove = monotonic
            return braked
        }
        if braked, Self.debug { Log.info("momentum: coast braked (real movement)") }
    }

    /// One multitouch frame (the multitouch queue). A landing finger brakes at once; a lift asks the main thread to consider a launch.
    func contactFrame(fingers: Int) {
        let now = MomentumClock.now()
        let change: CoastContact.Change = locked { s in
            guard s.running else { return .none }
            let change = s.contact.frame(fingers: fingers, at: now)
            switch change {
            case .touchDown:
                if s.gliding { brakeSignal.set() }
                s.resetStroke = true
                s.liftAt = nil
            case .lift:
                s.liftAt = now
            case .none:
                break
            }
            return change
        }
        if change == .lift { DispatchQueue.main.async { [weak self] in self?.considerLaunch() } }
    }

    // MARK: Launch (main thread)

    private struct Glide {
        var origin: CGPoint
        var vx, vy: Double
        var captured: Bool
        var tuning: MomentumTuning
        var edge: MomentumEdge
        var nanosecondStamps: Bool
    }

    private enum Decision { case launch(Glide), retry, done }

    private func considerLaunch() {
        retry?.cancel(); retry = nil
        let padReader = padReaderRunning()
        let app = frontmostApp()
        let systemButtons = Self.anyButtonPressed()
        let slow = slowPointerActive()
        let now = MomentumClock.now()
        var note = ""
        let decision: Decision = locked { s in
            guard s.running, let liftAt = s.liftAt else { return .done }
            let buttons = CoastButtons.reconcile(tracked: s.buttons, systemSaysAnyDown: systemButtons)
            s.buttons = buttons.tracked
            let ctx = LaunchContext(padLive: padReader && s.contact.isLive(now: now),
                                    fingersDown: s.contact.fingersDown,
                                    buttonHeld: buttons.held,
                                    secondsSinceMouseMotion: s.lastMouseActivity.map { now - $0 } ?? .greatestFiniteMagnitude,
                                    appDisabled: MomentumAppList.contains(app, in: s.disabledApps),
                                    busy: s.gliding || slow)
            // A finger landed and no cursor event has come since: the stroke on record is the previous one.
            let velocity = s.resetStroke ? nil : s.estimator.release(now: now)
            guard let v = CoastLaunchPolicy.launch(velocity, ctx, s.settings), let release = velocity, let origin = s.lastPosition else {
                if Self.debug { note = "no launch: \(ctx) v=\(velocity.map { "\(Int($0.vx)),\(Int($0.vy)) age=\(Int($0.age * 1000))ms touched=\($0.touched)" } ?? "none")" }
                return now - liftAt < Self.launchRetryWindow && !ctx.fingersDown ? .retry : .done
            }
            // Consume the flick so it cannot launch again, and claim the glide before anything else can.
            s.estimator.reset()
            s.liftAt = nil
            s.gliding = true
            brakeSignal.clear()
            return .launch(Glide(origin: origin, vx: v.vx, vy: v.vy, captured: release.captured, tuning: s.settings.tuning,
                                 edge: s.settings.edge, nanosecondStamps: s.timestampScale == 1e-9))
        }
        switch decision {
        case .done:
            if Self.debug, !note.isEmpty { Log.info("momentum: \(note)") }
        case .retry:
            let work = DispatchWorkItem { [weak self] in self?.considerLaunch() }
            retry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchRetryInterval, execute: work)
        case .launch(let glide):
            guard let source else { locked { s in s.gliding = false }; return }
            if Self.debug {
                Log.info(String(format: "momentum: coast launched v=(%.0f,%.0f) px/s%@", glide.vx, glide.vy, glide.captured ? " captured" : ""))
            }
            onLaunch((glide.vx * glide.vx + glide.vy * glide.vy).squareRoot())
            let bounds = Self.displayRects()
            let done = DispatchSemaphore(value: 0)
            glideFinished = done
            let thread = Thread { [self] in
                run(glide, bounds: bounds, source: source)
                done.signal()
            }
            thread.name = "Perch cursor coast"
            thread.qualityOfService = .userInteractive
            thread.start()
        }
    }

    // MARK: The glide (its own thread)

    /// Ticks are paced by absolute deadlines and each advances by the real time since the one before, so the motion is even
    /// whatever the scheduler does, and a capturing app (a game, a remote desktop) receives metronome-steady deltas.
    private func run(_ job: Glide, bounds: [CGRect], source: CGEventSource) {
        Self.makeThreadRealtime()
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                                                             reason: "Perch cursor coast")
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            locked { s in s.gliding = false }
        }
        var glide = MomentumGlide(tuning: job.tuning)
        glide.launch(vx: job.vx, vy: job.vy)
        var position = job.origin
        var dt = Self.frameInterval                     // the first tick advances one ideal frame
        var last = MomentumClock.now()
        var deadline = last + Self.frameInterval
        while glide.isActive, !brakeSignal.isSet {
            guard let step = glide.tick(dt: dt) else { break }
            var dx = step.dx, dy = step.dy
            if !job.captured {
                // The layout decides the edge: an axis held by it slides or bounces, and the changed velocity goes back to the glide.
                let v = glide.velocity
                let settled = MomentumEdgeRules.resolve(position: position, step: CGVector(dx: dx, dy: dy),
                                                        velocity: CGVector(dx: v.x, dy: v.y), bounds: bounds, mode: job.edge)
                if glide.isActive, settled.velocity.dx != v.x || settled.velocity.dy != v.y {
                    glide.launch(vx: settled.velocity.dx, vy: settled.velocity.dy)
                }
                dx = Int((settled.position.x - position.x).rounded())
                dy = Int((settled.position.y - position.y).rounded())
                position = settled.position
            }
            // Captured: the cursor is pinned, so post at the pin and let the deltas carry the motion.
            if dx != 0 || dy != 0 {
                if brakeSignal.isSet { break }
                Self.post(source, at: position, dx: dx, dy: dy, nanosecondStamps: job.nanosecondStamps)
            }
            if !glide.isActive { break }
            if sleep(until: deadline) { break }
            let now = MomentumClock.now()
            dt = now - last
            last = now
            deadline += Self.frameInterval
            if deadline <= now { deadline = now + Self.frameInterval }   // fell behind: restart the cadence rather than burst
        }
    }

    /// Waits until `deadline` (monotonic seconds); true if braked meanwhile. Waits on the brake (so a landing finger interrupts at
    /// once), then lands the last couple of milliseconds with mach_wait_until, which wakes on time where a condition wait overshoots.
    private func sleep(until deadline: Double) -> Bool {
        let remaining = deadline - MomentumClock.now()
        if remaining > Self.coarseWait, brakeSignal.wait(remaining - Self.coarseWait) { return true }
        if deadline > MomentumClock.now() { mach_wait_until(UInt64(deadline / MomentumClock.machToSeconds)) }
        return brakeSignal.isSet
    }

    /// Moves the cursor with a tagged mouse-moved event from the zero-suppression source. The relative fields are filled as real
    /// hardware fills them, because a mouse-capturing app reads only those (and some read the unaccelerated fields 170 and 171).
    private static func post(_ source: CGEventSource, at point: CGPoint, dx: Int, dy: Int, nanosecondStamps: Bool) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) else { return }
        event.setIntegerValueField(.eventSourceUserData, value: ActionRunner.sourceTag)
        // A live timestamp in the unit real events use, so an app pacing motion by event time never sees zero.
        let ticks = mach_absolute_time()
        event.timestamp = nanosecondStamps ? CGEventTimestamp(Double(ticks) * MomentumClock.machToSeconds * 1e9) : ticks
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        if let ux = CGEventField(rawValue: 170), let uy = CGEventField(rawValue: 171) {
            event.setDoubleValueField(ux, value: Double(dx))
            event.setDoubleValueField(uy, value: Double(dy))
        }
        event.post(tap: .cghidEventTap)
    }

    /// The time-constraint policy audio and display threads use: a tick-length period with a little CPU guaranteed inside a few
    /// milliseconds. The kernel demotes a thread that overruns, so a misbehaving glide cannot hog a core.
    private static func makeThreadRealtime() {
        func ticks(_ seconds: Double) -> UInt32 { UInt32(seconds / MomentumClock.machToSeconds) }
        var policy = thread_time_constraint_policy_data_t(period: ticks(frameInterval), computation: ticks(realtimeComputation),
                                                          constraint: ticks(realtimeConstraint), preemptible: 1)
        let thread = mach_thread_self()
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &policy) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(thread, thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        }
        mach_port_deallocate(mach_task_self_, thread)
        if result != KERN_SUCCESS, debug { Log.info("momentum: the real-time glide thread was refused (\(result))") }
    }

    // MARK: Watchdog (main thread)

    /// The pad reader looks dead: pointer motion with no contact frames and no mouse to explain it.
    func readerLooksDead(lastRebuild: Double?) -> Bool {
        let now = MomentumClock.now()
        return locked { s in
            s.running && CoastWatchdog.shouldRebuild(now: now, lastFrame: s.contact.lastFrame, lastPointerMove: s.lastMove,
                                                      lastMouseActivity: s.lastMouseActivity, lastRebuild: lastRebuild)
        }
    }

    // MARK: Helpers

    private static func buttonBit(_ event: CGEvent) -> UInt32 {
        let n = event.getIntegerValueField(.mouseEventButtonNumber)
        return n >= 0 && n < 32 ? UInt32(1) << UInt32(n) : 0
    }

    /// Whether any of the first five buttons is down right now, by the system's own count (posted presses included). This reading
    /// is never stuck by a release the tap missed, and `CoastButtons.reconcile` lets it clear the tap's bits.
    private static func anyButtonPressed() -> Bool {
        (0..<5).contains { n in CGMouseButton(rawValue: UInt32(n)).map { CGEventSource.buttonState(.combinedSessionState, button: $0) } ?? false }
    }

    /// The display layout, as Engine reads it.
    private static func displayRects() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
}
