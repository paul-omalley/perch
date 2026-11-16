import AppKit
import Combine
import Foundation
import RemapperCore

/// Decides when the trackpads are read, and passes what they recognise to the engine.
///
/// The pad is only read while it is wanted: at least one gesture is bound or trackpad momentum (cursor coast or inertia scrolling)
/// is on, Perch is not paused, and the Mac is awake (or the Trackpad page is open to test). Momentum needs the pad's contact frames
/// to know when a finger lands and lifts. With nothing to do, the multitouch devices are not started and nothing runs, not even a timer.
/// A Magic Trackpad that connects later is noticed by looking again every 30 seconds while the pad is wanted, and after waking.
///
/// The interface is Apple's and undocumented. If it is missing, `available` is false. If Perch quit while it was starting the
/// pad, the feature stays off until you say try again, so a macOS change that crashes it cannot trap Perch in a crash loop. That
/// guard covers every start, whichever feature asked for the pad, and the momentum watchdog's rebuilds go through it too.
@MainActor
final class TrackpadService: ObservableObject {
    static let shared = TrackpadService()

    /// The framework and the functions Perch needs are there.
    let available = MultitouchAPI.shared != nil
    /// The pad is being read now.
    @Published private(set) var watching = false
    /// A trackpad is attached to this Mac (whether or not it is being read).
    @Published private(set) var present = false
    @Published private(set) var fingers = 0
    @Published private(set) var largestSize = 0.0
    @Published private(set) var last: (gesture: TrackpadGesture, at: Date)?
    /// Why the pad is not being read although it should be.
    @Published private(set) var problem: String?
    /// Perch is paused or probing: gestures are recognised for the Test strip but their actions do not run.
    @Published private(set) var actionsPaused = false
    /// Perch quit while starting the pad last time, so it has stayed off.
    @Published private(set) var turnedOffAfterCrash = false

    private weak var store: SettingsStore?
    private weak var engine: Engine?
    private let monitor = MultitouchMonitor.shared
    private var cancellables = Set<AnyCancellable>()
    private var testing = false
    private var asleep = false
    private var timer: Timer?
    private var settleWork: DispatchWorkItem?
    private var wakeWork: DispatchWorkItem?
    private var bound: Set<TrackpadGesture> = []
    /// Trackpad cursor coast or trackpad inertia scrolling is on.
    private var momentumWantsPad = false

    /// Set just before the pad is started and cleared once it has run for a few seconds, so an exit in between is noticed.
    private static let pendingKey = "perch.trackpad.startedButNotSettled"

    private init() {}

    func attach(store: SettingsStore, engine: Engine) {
        self.store = store
        self.engine = engine
        turnedOffAfterCrash = UserDefaults.standard.bool(forKey: Self.pendingKey)
        if turnedOffAfterCrash { Log.info("trackpad: Perch quit while starting the pad last time, so it stays off until you try again") }

        monitor.onGesture = { [weak self] gesture in MainActor.assumeIsolated { self?.recognised(gesture) } }
        monitor.onReadout = { [weak self] count, size in
            MainActor.assumeIsolated {
                guard let self, self.watching else { return }
                if self.fingers != count { self.fingers = count }
                if abs(self.largestSize - size) > 0.01 { self.largestSize = size }
            }
        }
        engine.onActiveChanged = { [weak self] in MainActor.assumeIsolated { self?.update() } }

        store.$config
            .map(PadInputs.init)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                MainActor.assumeIsolated { self?.bound = value.bound; self?.momentumWantsPad = value.momentum; self?.update() }
            }
            .store(in: &cancellables)

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.asleep = true; self?.wakeWork?.cancel(); self?.update() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // The pads take a moment to come back after waking.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wakeWork?.cancel()
                let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.asleep = false; self?.refreshPresence(); self?.update() } }
                self.wakeWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.monitor.stop(); UserDefaults.standard.removeObject(forKey: Self.pendingKey) }
        }

        bound = store.config.boundTrackpadGestures
        momentumWantsPad = Self.momentumWantsPad(store.config)
        refreshPresence()
        update()
    }

    // MARK: Wanted or not

    private var wanted: Bool {
        guard available, !turnedOffAfterCrash, !asleep else { return false }
        return testing || (engine?.isActive == true && (!bound.isEmpty || momentumWantsPad))
    }

    nonisolated private static func momentumWantsPad(_ config: AppConfig) -> Bool {
        let m = config.momentum(for: .trackpad)
        return m.cursor.enabled || m.scroll.enabled
    }

    /// The parts of the config that decide whether, and how, the pad is read.
    private struct PadInputs: Equatable {
        var bound: Set<TrackpadGesture>
        var settings: TrackpadGestureSettings
        var momentum: Bool
        init(_ config: AppConfig) {
            bound = config.boundTrackpadGestures
            settings = config.trackpadSettings
            momentum = TrackpadService.momentumWantsPad(config)
        }
    }

    /// Momentum's watchdog saw the pad go quiet while it was plainly in use (a reader that died in a long sleep): drop the pads and
    /// start again with a fresh list, through the same crash guard as any start.
    func rebuildReader() {
        guard wanted, monitor.isRunning else { return }
        Log.info("trackpad: contact frames went quiet while the pointer was in use; starting the pad again")
        monitor.stop()
        begin()
    }

    /// The Trackpad page is open: read the pad even if nothing is bound, so the Test strip works.
    func setTesting(_ on: Bool) {
        guard testing != on else { return }
        testing = on
        if on { refreshPresence() }
        update()
    }

    func tryAgain() {
        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
        turnedOffAfterCrash = false
        update()
    }

    /// Whether a trackpad is attached, for the Devices page.
    func refreshPresence() {
        let now = available && !MultitouchMonitor.availablePadIDs().isEmpty
        if now != present { present = now }
        if store?.trackpadPresent != now { store?.trackpadPresent = now }
    }

    private func update() {
        let paused = engine?.isActive == false
        if paused != actionsPaused { actionsPaused = paused }
        if let store { monitor.setSettings(store.config.trackpadSettings) }
        if wanted {
            if !monitor.isRunning { begin() }
            startTimer()
        } else {
            end()
        }
        store?.trackpadWatching = watching
    }

    private func begin() {
        UserDefaults.standard.set(true, forKey: Self.pendingKey)
        switch monitor.start() {
        case .started:
            watching = true
            problem = nil
            let work = DispatchWorkItem { UserDefaults.standard.removeObject(forKey: Self.pendingKey) }
            settleWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
        case .noPad:
            UserDefaults.standard.removeObject(forKey: Self.pendingKey)
            problem = "No trackpad found. Perch looks again every 30 seconds."
        case .unavailable:
            UserDefaults.standard.removeObject(forKey: Self.pendingKey)
            problem = "This Mac does not offer the interface Perch uses to read the trackpad."
        }
        store?.trackpadWatching = watching
    }

    private func end() {
        timer?.invalidate(); timer = nil
        settleWork?.cancel(); settleWork = nil
        if monitor.isRunning { monitor.stop() }
        UserDefaults.standard.removeObject(forKey: Self.pendingKey)
        watching = false
        fingers = 0
        largestSize = 0
        problem = nil
        store?.trackpadWatching = false
    }

    /// While the pad is wanted: see whether a pad has come or gone, and start again if none was found.
    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.wanted else { return }
                self.refreshPresence()
                if !self.monitor.isRunning { self.begin() }
                else if self.monitor.padsChanged() {
                    Log.info("trackpad: the set of pads changed; starting again")
                    self.monitor.stop()
                    self.begin()
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: Gestures

    private func recognised(_ gesture: TrackpadGesture) {
        guard monitor.isRunning else { return }
        last = (gesture, Date())
        engine?.trackpadGesture(gesture)
    }

    // MARK: macOS's own settings

    /// What macOS has set for its own trackpad gestures (read, never changed): each preference's value, the larger of the built-in
    /// trackpad's and the Bluetooth trackpad's.
    static func systemSettings() -> [String: Int] {
        var out: [String: Int] = [:]
        for key in TrackpadSystemGestures.preferenceKeys {
            for domain in TrackpadSystemGestures.domains {
                if let value = CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? NSNumber {
                    out[key] = max(out[key] ?? 0, value.intValue)
                }
            }
        }
        return out
    }
}
