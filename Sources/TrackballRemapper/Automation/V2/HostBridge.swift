import AppKit
import Combine
import IOKit.hid
import RemapperCore

/// The Mac app's side of the API v2 core: implements `AutomationHost` against the real services and turns what happens in the app (a feature
/// toggled, a config change, a device coming or going) into events, whoever caused it. Area modules add `HostBridge+<Area>.swift`.
final class HostBridge: AutomationHost {
    let store: SettingsStore
    let executor: AutomationExecutor
    let engine: Engine
    let clock = AutomationClock()
    /// Set once by `AutomationV2.configure`.
    var services: AutomationServices!

    private let lock = NSLock()
    private var _source = "ui"
    private var lastFeatures: [String: String] = [:]
    private var lastConnected: Set<DeviceKind> = []
    private var pendingKeys: Set<String> = []
    private var pendingSource = "ui"
    private var pendingWork: DispatchWorkItem?
    private var timer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    init(store: SettingsStore, executor: AutomationExecutor, engine: Engine) { self.store = store; self.executor = executor; self.engine = engine }

    // MARK: AutomationHost

    var platform: String { "mac" }
    var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    var token: String { AutomationService.shared.token }
    var port: Int { Int(AutomationService.shared.port) }
    var switches: AutomationSwitches { AutomationSwitches(enabled: AutomationService.enabled, links: AutomationService.linksAllowed, linksAny: AutomationService.linksMayRunAnything) }

    func onMain<T>(_ work: @escaping () -> T) -> T? {
        if Thread.isMainThread { return work() }
        nonisolated(unsafe) var result: T?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { result = work(); done.signal() }
        return done.wait(timeout: .now() + AutomationAPI.mainThreadTimeout) == .success ? result : nil
    }

    func permissions() -> [String: PermissionState] {
        func io(_ a: IOHIDAccessType) -> PermissionState { a == kIOHIDAccessTypeGranted ? .granted : (a == kIOHIDAccessTypeDenied ? .denied : .unknown) }
        return ["accessibility": Permissions.accessibility ? .granted : .denied, "inputMonitoring": io(Permissions.inputMonitoring), "screenRecording": Permissions.screenRecording ? .granted : .denied]
    }

    func stateSnapshot() -> AutomationState? { onMain { MainActor.assumeIsolated { self.executor.state() } } }

    func stateExtras() -> [String: JSONValue] {
        onMain {
            MainActor.assumeIsolated {
                var out: [String: JSONValue] = [:]
                let workspaceId = WorkspaceService.shared.runningID
                var ws: [String: JSONValue] = ["running": .bool(workspaceId != nil)]
                if let id = workspaceId, let w = self.store.config.workspaces.first(where: { $0.id == id }) { ws["id"] = .string(id); ws["name"] = .string(w.name) }
                out["workspace"] = .object(ws)
                out["macros"] = ["running": .array(MacroPlayer.shared.running.sorted().map { .string($0) })]
                out["breakTimer"] = ["on": .bool(ZoomToolsService.shared.isBreakRunning)]
                // The teleprompter (Mac): showing, running, the mode and the open script's title. Never its text.
                let t = TeleprompterService.shared
                out["teleprompter"] = TeleprompterAutomation.stateFeature(showing: t.isShowing, running: t.isRunning, mode: t.mode, script: t.currentScript?.title)
                // Additive detail for /v2/state (docs/cli-api-v2.md section 9.1): how the tools are set, and whether the first-run window has been seen.
                let c = self.store.config
                var mirror: [String: JSONValue] = [:]
                if let cam = c.mirror.cameraID { mirror["camera"] = .string(cam) }
                out["details"] = ["mirror": .object(mirror), "keystrokes": ["keys": .bool(c.keystrokes.showKeys), "sound": .bool(c.keystrokes.soundEnabled)],
                                  "focusDim": ["mode": .string(c.desktop.dimMode == .activeWindow ? "activeWindow" : "allWindows"), "strength": .number(c.desktop.dimStrength)], "hideDesktop": [:],
                                  "zoom": ["showing": .bool(ZoomToolsService.shared.isZoomShowing)], "draw": ["showing": .bool(ZoomToolsService.shared.isDrawShowing)]]
                out["firstRun"] = ["welcomeShown": .bool(UserDefaults.standard.bool(forKey: "welcomeShown"))]
                return out
            }
        } ?? [:]
    }

    func run(_ invocation: AutomationInvocation, channel: AutomationChannel, source: String) -> Result<AutomationReply, AutomationError> {
        // Desk KVM waits for the monitor or device to answer, so a caller learns whether it really worked.
        if TeleprompterAutomation.runsInBackground(invocation) || invocation.command.hasPrefix("desk-kvm."), !Thread.isMainThread { return runAndWait(invocation, source: source) }
        return onMain { MainActor.assumeIsolated { self.runLocal(invocation, source: source) } } ?? .failure(AutomationError("Perch's main thread did not answer in time.", kind: .busy))
    }

    /// How long a caller waits for a teleprompter script to open or a file to be read (under the perch tool's own 15 second wait).
    static let backgroundWait: TimeInterval = 12

    /// `desk-kvm.*`, `teleprompter.open` and `teleprompter.load --file` from the server: the work starts on the main thread and runs in the background, and this
    /// (server) thread waits for the answer, so the main thread is never blocked. When the wait runs out the work carries on, and its outcome is
    /// shown on screen instead.
    private func runAndWait(_ invocation: AutomationInvocation, source: String) -> Result<AutomationReply, AutomationError> {
        let waiter = BackgroundReply()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let (previous, _) = self.swapSource(source)
                defer { _ = self.swapSource(previous) }
                let flash = self.executor.flash
                self.executor.runInBackground(invocation) { result in
                    if !waiter.deliver(result), case .failure(let e) = result { flash(e.message) }
                }
            }
        }
        if let result = waiter.wait(seconds: Self.backgroundWait) { return result }
        let message = invocation.command.hasPrefix("desk-kvm.")
            ? "Perch is still working on it. A failure shows on screen."
            : "Perch is still working on it. The script shows in the teleprompter when it is ready."
        return .failure(AutomationError(message, kind: .busy))
    }

    func schema(named name: String) -> Data? {
        var dirs: [URL] = []
        if let env = ProcessInfo.processInfo.environment["PERCH_SCHEMA_DIR"], !env.isEmpty { dirs.append(URL(fileURLWithPath: env, isDirectory: true)) }
        if let res = Bundle.main.resourceURL { dirs.append(res.appendingPathComponent("schemas", isDirectory: true)) }
        for d in dirs { if let data = try? Data(contentsOf: d.appendingPathComponent("\(name).schema.json")) { return data } }
        return nil
    }

    /// Problems in the saved config file (an unreadable file, a version this Perch does not know, a value out of range). Reads the file; nothing is changed.
    func configProblems() -> [String]? {
        guard let url = onMain({ MainActor.assumeIsolated { AppDelegate.configURL } }) else { return nil }
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let data = try? Data(contentsOf: url) else { return ["The config file could not be read: it cannot be opened."] }
        return ConfigHealth.problems(in: data)
    }
    func staleDiscoveryFile() -> String? { AutomationV2.staleDiscoveryFile }
    func configPath() -> String? { onMain { MainActor.assumeIsolated { AppDelegate.configURL.path } } }
    func displayCount() -> Int? { onMain { NSScreen.screens.count } }
    func connectedDeviceCount() -> Int? { onMain { self.store.connectedDevices.count } }

    // MARK: Running on the main thread

    /// Run a command on the main thread (the caller is there already) with `source` noted for the events it causes.
    @MainActor
    func runLocal(_ invocation: AutomationInvocation, source: String) -> Result<AutomationReply, AutomationError> {
        let (previous, _) = swapSource(source)
        defer { _ = swapSource(previous) }
        let result = executor.run(invocation)
        checkFeatures()
        return result
    }

    func swapSource(_ new: String) -> (String, Void) { lock.lock(); defer { lock.unlock() }; let old = _source; _source = new; return (old, ()) }
    var currentSource: String { lock.lock(); defer { lock.unlock() }; return _source }

    // MARK: Events from what happens in the app

    @MainActor
    func start() {
        lastFeatures = featureSnapshot()
        lastConnected = store.connectedDevices
        store.onConfigDidChange = { [weak self] old, new in self?.configChanged(old: old, new: new) }
        store.$connectedDevices.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] now in self?.devicesChanged(now) }.store(in: &cancellables)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.checkFeatures() } }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @MainActor
    private func featureSnapshot() -> [String: String] {
        guard let json = try? JSONValue.of(executor.state()), let features = json["features"]?.asObject else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in features { out[k] = "\(v["on"]?.asBool ?? false)|\(v["endsAt"]?.asString ?? "")" }
        return out
    }

    /// Compare the features with the last look and publish `feature.changed` for each that switched (or whose end time moved).
    @MainActor
    func checkFeatures() {
        guard let json = try? JSONValue.of(executor.state()), let features = json["features"]?.asObject else { return }
        for (key, v) in features.sorted(by: { $0.key < $1.key }) {
            let signature = "\(v["on"]?.asBool ?? false)|\(v["endsAt"]?.asString ?? "")"
            if let before = lastFeatures[key], before != signature {
                var d: [String: JSONValue] = ["feature": .string(key), "on": .bool(v["on"]?.asBool ?? false)]
                if let detail = v["detail"]?.asString, !detail.isEmpty { d["detail"] = .string(detail) }
                if let ends = v["endsAt"]?.asString { d["endsAt"] = .string(ends) }
                services.events.publish("feature.changed", .object(d))
            }
            lastFeatures[key] = signature
        }
    }

    private func configChanged(old: AppConfig, new: AppConfig) {
        services.revision.bump()
        MacroEventTracker.shared.configChanged(old: old, new: new, services: services, source: currentSource)
        BindingEventTracker.shared.configChanged(old: old, new: new, services: services, source: currentSource)
        var keys = Set<String>()
        keys.formUnion(ConfigSettings.changedKeys(old: old, new: new))       // the settings registry says which keys moved (docs/cli-api-v2.md section 8)
        lock.lock(); pendingKeys.formUnion(keys); pendingSource = _source; lock.unlock()
        // One event for a burst of edits (a slider drag): publish a quarter of a second after the last one.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lock.lock(); let k = self.pendingKeys.sorted(); let src = self.pendingSource; self.pendingKeys = []; self.lock.unlock()
                self.services.events.publish("setting.changed", ["keys": .array(k.map { .string($0) }), "scope": ["kind": "global"], "revision": .string(self.services.revision.current), "source": .string(src)])
                MainActor.assumeIsolated { self.checkFeatures() }
            }
            self.pendingWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
    }

    private func devicesChanged(_ now: Set<DeviceKind>) {
        for kind in now.subtracting(lastConnected).sorted(by: { $0.rawValue < $1.rawValue }) { services.events.publish("device.connected", ["device": DeviceRecords.eventDevice(id: kind.rawValue, name: kind.title, family: DevicesHostAdapter.eventFamily(kind))]) }
        for kind in lastConnected.subtracting(now).sorted(by: { $0.rawValue < $1.rawValue }) { services.events.publish("device.disconnected", ["device": DeviceRecords.eventDevice(id: kind.rawValue, name: kind.title, family: DevicesHostAdapter.eventFamily(kind))]) }
        lastConnected = now
    }
}

/// One answer handed from the main thread to a waiting server thread. `deliver` is false when the waiter has already given up.
private final class BackgroundReply: @unchecked Sendable {
    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var result: Result<AutomationReply, AutomationError>?
    private var abandoned = false

    func deliver(_ r: Result<AutomationReply, AutomationError>) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !abandoned else { return false }
        result = r
        done.signal()
        return true
    }

    func wait(seconds: TimeInterval) -> Result<AutomationReply, AutomationError>? {
        if done.wait(timeout: .now() + seconds) == .success { lock.lock(); defer { lock.unlock() }; return result }
        lock.lock(); defer { lock.unlock() }
        if let result { return result }       // delivered just as the wait ran out
        abandoned = true
        return nil
    }
}

/// The facade AppDelegate and the transport use.
enum AutomationV2 {
    nonisolated(unsafe) static var bridge: HostBridge?
    nonisolated(unsafe) static var router: V2Router?
    nonisolated(unsafe) static var v1: V1Handler?
    /// Set when the server starts and finds an automation.json whose Perch has gone (doctor says so).
    nonisolated(unsafe) static var staleDiscoveryFile: String?

    @MainActor
    static func configure(store: SettingsStore, executor: AutomationExecutor, engine: Engine) {
        let b = HostBridge(store: store, executor: executor, engine: engine)
        let services = AutomationServices(host: b)
        b.services = services
        let r = V2Router(services: services, modules: AutomationModules.all(b))
        v1 = V1Handler(services: services)
        router = r
        bridge = b
        b.start()
    }

    static func shutdown() { bridge?.services.events.closeAll() }
}
