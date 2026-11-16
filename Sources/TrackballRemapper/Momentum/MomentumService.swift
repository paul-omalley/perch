import AppKit
import Combine
import CoreGraphics
import Foundation
import RemapperCore

/// One momentum feature's driver. The service decides when drivers may run; each driver decides what its own settings mean.
///
/// Extension point: the wheel flywheel, trackball scroll glide and trackpad inertia scrolling (Tasks 10 to 12) each conform and
/// are added to `MomentumService.drivers`. The service then starts, stops, brakes and feeds them with no further wiring.
protocol MomentumDriver: AnyObject {
    /// Whether the driver is on (measuring, possibly gliding).
    var isRunning: Bool { get }
    /// Main thread. Start, retune or stop to match `config`. `allowed` is false while Perch is paused or probing, the Mac is asleep
    /// or the session is inactive: then stop, brake and clear everything, leaving no thread, timer or callback behind.
    func apply(_ config: AppConfig, allowed: Bool)
    /// Main thread: every event the tap sees, before Engine acts on it, Perch's own (tagged) events included. Watch only: a driver
    /// never swallows or posts from here.
    func tapEvent(type: CGEventType, event: CGEvent)
    /// Main thread: a mouse or ball (never the trackpad) reported activity.
    func pointerDeviceActivity()
    /// Main thread: end any glide now, without turning off (the displays changed under it, say).
    func brake()
}

/// Owns momentum's lifecycle: which drivers run, and when everything stops.
///
/// Everything is off by default and nothing runs while it is off: no thread, no timer, no contact callback, and the tap hook
/// returns at its first check. Drivers run only while their setting is on, Perch is active (not paused, not probing), the Mac is
/// awake and the session is in front. Sleep, pause and a session switch stop and clear every driver; waking starts them again
/// fresh, once the pads have had a moment to come back. The trackpad itself is read by `TrackpadService`, which reads it while
/// trackpad momentum is on.
@MainActor
final class MomentumService: ObservableObject {
    static let shared = MomentumService(feedsFromPad: true)

    /// The last cursor coast that launched, for the Trackpad page's test strip: its speed in points per second and when. Nothing
    /// else reads it, and it is only written at a real launch.
    @Published private(set) var lastCoast: (speed: Double, at: Date)?

    let cursor = CursorCoastDriver()
    let wheel = WheelFlywheelDriver()
    /// The scroll glide emitter: a trackball's scroll mode carries on after release, and the trackpad's inertia scrolling reuses it.
    let scrollGlide = ScrollGlideDriver()
    /// Trackpad inertia scrolling: replaces macOS's momentum after a two-finger scroll with a glide on `scrollGlide`.
    let trackpadScroll: TrackpadScrollDriver
    /// Every driver, in the order they are applied and fed.
    private(set) lazy var drivers: [MomentumDriver] = [cursor, wheel, scrollGlide, trackpadScroll]

    /// Any driver is on. The tap hook's fast path.
    private(set) var isListening = false

    private weak var store: SettingsStore?
    private weak var engine: Engine?
    private var config: AppConfig?
    private var asleep = false
    private var sessionInactive = false
    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private var wakeWork: DispatchWorkItem?
    private var watchdog: Timer?
    private var lastRebuild: Double?
    /// Which drivers the contact feed installed in `MultitouchMonitor.onContact` goes to.
    private var contactRoute = ContactRoute()
    /// Only the app's own service installs the pad's contact feed and runs the watchdog; a self-test instance never does, so it
    /// cannot disturb the real one.
    private let feedsFromPad: Bool

    /// How often the watchdog looks at the pad reader while cursor coast is on.
    private static let watchdogInterval = 2.0
    /// The pads take a moment to come back after waking (as `TrackpadService` allows).
    private static let wakeSettle = 1.5

    init(feedsFromPad: Bool = false) {
        self.feedsFromPad = feedsFromPad
        trackpadScroll = TrackpadScrollDriver(glide: scrollGlide)
    }

    /// Must run after `TrackpadService.attach`, which sets the engine's `onActiveChanged`; this chains onto it.
    func attach(store: SettingsStore, engine: Engine) {
        self.store = store
        bind(engine: engine)
        store.$config
            .map(MomentumInputs.init)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { if let self, let config = self.store?.config { self.apply(config) } } }
            .store(in: &cancellables)

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wakeWork?.cancel(); self?.asleep = true; self?.refresh() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wakeWork?.cancel()
                // Should the sleep notice have been missed, nothing glides on from before the sleep.
                self.drivers.forEach { $0.brake() }
                let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.asleep = false; self?.refresh() } }
                self.wakeWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakeSettle, execute: work)
            }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sessionInactive = true; self?.refresh() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sessionInactive = false; self?.refresh() }
        })
        // A glide holds the display layout it started with, so a layout change ends it.
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.drivers.forEach { $0.brake() } }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutDown() }
        })
        apply(store.config)
    }

    /// Drive this service from `engine`: its pause state, frontmost app and tap. `attach` does this; the self-test calls it on
    /// its own instance, with no settings store and no system notifications.
    func bind(engine: Engine) {
        self.engine = engine
        cursor.frontmostApp = { [weak engine] in engine?.frontmostApp }
        wheel.frontmostApp = { [weak engine] in engine?.frontmostApp }
        scrollGlide.frontmostApp = { [weak engine] in engine?.frontmostApp }
        trackpadScroll.frontmostApp = { [weak engine] in engine?.frontmostApp }
        cursor.slowPointerActive = { [weak engine] in engine?.isSlow ?? false }
        cursor.onLaunch = { [weak self] speed in MainActor.assumeIsolated { self?.lastCoast = (speed, Date()) } }
        let previous = engine.onActiveChanged
        engine.onActiveChanged = { [weak self] in
            previous?()
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func apply(_ config: AppConfig) {
        self.config = config
        refresh()
    }

    /// Stops everything for good (Perch is quitting).
    func shutDown() {
        config = nil
        refresh()
    }

    private func refresh() {
        let allowed = config != nil && engine?.isActive == true && !asleep && !sessionInactive
        let config = self.config ?? AppConfig.default
        for driver in drivers { driver.apply(config, allowed: allowed) }
        isListening = drivers.contains { $0.isRunning }
        guard feedsFromPad else { return }
        // `onContact` is a single callback: cursor coast and trackpad scrolling share it, each fed only while it runs.
        let route = ContactRoute(cursor: cursor.isRunning, scroll: trackpadScroll.isRunning)
        if route != contactRoute {
            contactRoute = route
            MultitouchMonitor.shared.onContact = Self.contactFeed(cursor: route.cursor ? cursor.contactSink : nil,
                                                                  scroll: route.scroll ? trackpadScroll.contactSink : nil)
        }
        if route.cursor { startWatchdog() } else { stopWatchdog() }
    }

    /// The contact feed for the drivers that want it: nil for none, the one sink as is, or both in turn. Nonisolated, so the
    /// closure carries no actor isolation onto the multitouch queue, and it captures only the two sinks (no allocation per frame).
    nonisolated private static func contactFeed(cursor: ((Int, Double) -> Void)?,
                                                scroll: ((Int, Double) -> Void)?) -> ((Int, Double) -> Void)? {
        switch (cursor, scroll) {
        case (nil, nil): return nil
        case (let one?, nil), (nil, let one?): return one
        case (let a?, let b?): return { fingers, time in a(fingers, time); b(fingers, time) }
        }
    }

    // MARK: Watchdog

    /// Coast's watchdog, Perch's way: the event tap is already re-armed by the app's health timer and by `EventTap` itself, so
    /// this only revives a pad reader that died quietly, typically in a long sleep.
    private func startWatchdog() {
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: Self.watchdogInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.cursor.readerLooksDead(lastRebuild: self.lastRebuild) else { return }
                self.lastRebuild = MomentumClock.now()
                TrackpadService.shared.rebuildReader()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func stopWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
    }

    // MARK: Hooks (Engine calls these; one line each there)

    /// Every tap event, from the engine's tap handler, before Engine acts on it.
    nonisolated static func observe(type: CGEventType, event: CGEvent, from engine: Engine) {
        MainActor.assumeIsolated { shared.route(type: type, event: event, from: engine) }
    }

    /// A mouse or ball reported something (Engine's device attribution). The trackpad never counts.
    nonisolated static func pointerDeviceActivity(_ kind: DeviceKind?, from engine: Engine) {
        MainActor.assumeIsolated { shared.noteActivity(kind, from: engine) }
    }

    /// A mouse wheel click, before smooth scrolling sees it. True when the flywheel has taken it, so the original is swallowed.
    nonisolated static func wheelClick(_ event: CGEvent, device: DeviceKind?, deviceAge: TimeInterval, from engine: Engine) -> Bool {
        MainActor.assumeIsolated { shared.wheelClick(event, device: device, deviceAge: deviceAge, from: engine) }
    }

    /// Engine's slow-pointer mode changed. A glide in flight stops when it turns on.
    nonisolated static func slowPointerChanged(from engine: Engine) {
        MainActor.assumeIsolated { shared.slowPointerChanged(from: engine) }
    }

    /// Scroll mode produced some scroll output (whole pixels, in `postScroll`'s convention). Measured only while a ball glide is on.
    nonisolated static func ballScrolled(horizontal: Int, vertical: Int, from engine: Engine) {
        MainActor.assumeIsolated { shared.ballScrolled(horizontal: horizontal, vertical: vertical, from: engine) }
    }

    /// Scroll mode has begun: any glide that carried on from the last session ends now.
    nonisolated static func scrollModeBegan(from engine: Engine) {
        MainActor.assumeIsolated { shared.scrollModeBegan(from: engine) }
    }

    /// The ball reported a count (any mode). A glide still running ends when this is a fresh touch of the ball, not one still turning.
    nonisolated static func ballMoved(from engine: Engine) {
        MainActor.assumeIsolated { shared.ballMoved(from: engine) }
    }

    /// Scroll mode ended because the button was let go. True when a glide has launched and taken over the open scroll gesture, which
    /// the engine must then leave alone (the glide ends it).
    nonisolated static func ballReleased(device: DeviceKind?, gestureOpen: Bool, phases: Bool, from engine: Engine) -> Bool {
        MainActor.assumeIsolated { shared.ballReleased(device: device, gestureOpen: gestureOpen, phases: phases, from: engine) }
    }

    /// The ball has gone quiet in scroll mode and the engine is about to close its scroll gesture. True when a glide has launched
    /// and taken the gesture over, which the engine must then leave alone (the glide ends it). With momentum off it returns false
    /// at once, and the engine closes the gesture as it always has.
    nonisolated static func ballQuiet(device: DeviceKind?, gestureOpen: Bool, phases: Bool, from engine: Engine) -> Bool {
        MainActor.assumeIsolated { shared.ballQuiet(device: device, gestureOpen: gestureOpen, phases: phases, from: engine) }
    }

    /// A real scroll event, from the engine's scroll path before its other scroll handlers. True when the trackpad driver
    /// drops it (a native momentum event of a gesture Perch is gliding for); with trackpad inertia scrolling off it returns at once.
    nonisolated static func trackpadScroll(_ event: CGEvent, from engine: Engine) -> Bool {
        MainActor.assumeIsolated { shared.trackpadScroll(event, from: engine) }
    }

    func trackpadScroll(_ event: CGEvent, from engine: Engine) -> Bool {
        guard trackpadScroll.isRunning, engine === self.engine else { return false }
        return trackpadScroll.scrollEvent(event)
    }

    func ballScrolled(horizontal: Int, vertical: Int, from engine: Engine) {
        guard scrollGlide.isRunning, engine === self.engine else { return }
        scrollGlide.ballScrolled(horizontal: horizontal, vertical: vertical)
    }

    func scrollModeBegan(from engine: Engine) {
        guard scrollGlide.isRunning, engine === self.engine else { return }
        scrollGlide.scrollModeBegan()
    }

    func ballMoved(from engine: Engine) {
        guard scrollGlide.isActive, engine === self.engine else { return }
        scrollGlide.ballMoved()
    }

    func ballReleased(device: DeviceKind?, gestureOpen: Bool, phases: Bool, from engine: Engine) -> Bool {
        guard scrollGlide.isRunning, engine === self.engine else { return false }
        return scrollGlide.ballReleased(device: device, gestureOpen: gestureOpen, phases: phases)
    }

    func ballQuiet(device: DeviceKind?, gestureOpen: Bool, phases: Bool, from engine: Engine) -> Bool {
        guard scrollGlide.isRunning, engine === self.engine else { return false }
        return scrollGlide.ballQuiet(device: device, gestureOpen: gestureOpen, phases: phases)
    }

    func slowPointerChanged(from engine: Engine) {
        guard isListening, engine === self.engine, engine.isSlow else { return }
        for driver in drivers { driver.brake() }
    }

    func wheelClick(_ event: CGEvent, device: DeviceKind?, deviceAge: TimeInterval, from engine: Engine) -> Bool {
        guard wheel.isRunning, engine === self.engine else { return false }
        return wheel.wheelClick(event, device: device, deviceAge: deviceAge)
    }

    func route(type: CGEventType, event: CGEvent, from engine: Engine) {
        guard isListening, engine === self.engine else { return }
        for driver in drivers { driver.tapEvent(type: type, event: event) }
    }

    func noteActivity(_ kind: DeviceKind?, from engine: Engine) {
        guard isListening, engine === self.engine, kind?.isTrackpad != true else { return }
        for driver in drivers { driver.pointerDeviceActivity() }
    }
}

/// Which drivers get the pad's contact frames.
private struct ContactRoute: Equatable {
    var cursor = false
    var scroll = false
}
