import AppKit
import Combine
import RemapperCore

/// The devices area bound to the app (docs/cli-api-v2.md section 15): devices as the Devices page lists them, bindings read and written through the same `SettingsStore.config` the Buttons page binds to
/// (one config change, so the file, sync, the revision and the events follow), rename and forget through the Devices page's own services (forget keeps its Undo), and keymaps from the keyboard service.
/// The module itself (`DevicesModule.make`) is pure and lives in RemapperCore.
enum DevicesHostModule {
    @MainActor
    static func make(_ bridge: HostBridge) -> ModuleDescriptor {
        let adapter = DevicesHostAdapter(bridge: bridge)
        DeviceChangeTracker.shared.start(store: bridge.store, bridge: bridge)
        return DevicesModule.make(host: adapter)
    }
}

final class DevicesHostAdapter: DevicesHost {
    private unowned let bridge: HostBridge
    init(bridge: HostBridge) { self.bridge = bridge }

    private static let busy = Failure(.busy, "Perch's main thread did not answer in time.", hint: "Try again in a moment.")

    // MARK: Devices

    private static func family(_ kind: DeviceKind) -> String {
        if kind.isTrackpad { return "trackpad" }
        if kind.isKeyboard { return "keyboard" }
        return kind.isTrackball ? "trackball" : "mouse"
    }

    static func eventFamily(_ kind: DeviceKind) -> String { family(kind) }

    @MainActor
    private func facts() -> [DeviceFact] {
        let store = bridge.store, config = store.config
        var kinds: [DeviceKind] = DeviceKind.allCases
        if !kinds.contains(.trackpad) { kinds.append(.trackpad) }
        for b in KeyboardService.shared.boards where !kinds.contains(b.kind) { kinds.append(b.kind) }
        func fact(_ kind: DeviceKind, detected: DetectedMouse? = nil) -> DeviceFact {
            let traits = kind.traits
            let status = store.logitechStatuses.first { $0.kind == kind }
            let layout = DeviceLayout.layout(for: kind)
            let family = Self.family(kind)
            let controls: [ControlFact] = kind.isKeyboard ? [] : layout.controls.map { ControlFact(kind: $0.trigger.kind.rawValue, value: $0.trigger.value, name: $0.name) }
            let maker: String = traits?.maker ?? (kind.isElecom ? "ELECOM" : (kind.isLogitech ? "Logitech" : (kind.isTrackpad ? "Apple" : "")))
            var transport: String? = nil
            if kind.isTrackpad { transport = "built-in" }
            else if let c = status?.connection, !c.isEmpty { transport = c.lowercased() }
            else if let d = detected { transport = d.transport.lowercased() }
            else if traits?.source == "USB" { transport = "usb" }
            let pages: [String] = kind.isKeyboard ? ["keys", "health"] : (kind.isTrackpad ? ["buttons", "device"] : ["buttons", "pointer", "effects", "device"])
            let registered = detected == nil
            let editable = registered && !kind.isBuiltIn && !kind.isKeyboard
            return DeviceFact(id: kind.rawValue, name: detected?.name ?? kind.title, maker: detected?.maker ?? maker, family: family, connected: detected != nil || store.isConnected(kind), transport: transport,
                              registered: registered, builtIn: kind.isBuiltIn, renamable: editable, forgettable: editable && LinkedDevices.keyboard(of: kind) == nil,
                              vendorId: traits?.vendorID ?? detected?.vendorID, productId: traits?.productID ?? detected?.productID, batteryPercent: status?.batteryPercent,
                              charging: status?.batteryPercent == nil ? nil : status?.charging, firmware: nil, pages: pages, controls: controls,
                              hasOwnSettings: !config.deviceSettings(for: kind).isEmpty || config.deviceOverrides[kind.rawValue] != nil,
                              notes: LinkedDevices.keyboard(of: kind) != nil ? ["This is the trackball of a keyboard: it is set up with the keyboard."] : [])
        }
        var out = kinds.map { fact($0) }
        for m in store.detectedMice where !out.contains(where: { $0.id == m.kind.rawValue }) { out.append(fact(m.kind, detected: m)) }
        return out
    }

    func devices() -> Result<[DeviceFact], Failure> {
        bridge.onMain { MainActor.assumeIsolated { .success(self.facts()) } } ?? .failure(Self.busy)
    }

    // MARK: Bindings

    @MainActor
    private func snapshot(_ config: AppConfig) -> BindingSnapshot {
        BindingSnapshot(base: config.bindings.compactMap { try? JSONValue.of($0) }, profiles: config.profiles.compactMap { try? JSONValue.of($0) })
    }

    func bindings() -> Result<BindingSnapshot, Failure> {
        bridge.onMain { MainActor.assumeIsolated { .success(self.snapshot(self.bridge.store.config)) } } ?? .failure(Self.busy)
    }

    func macros() -> [(id: String, name: String)] {
        bridge.onMain { MainActor.assumeIsolated { self.bridge.store.config.macroList.map { (id: $0.id, name: $0.name) } } } ?? []
    }

    func editBindings(source: String, apply: Bool, _ body: (BindingSnapshot) -> Result<BindingEdit, Failure>) -> Result<BindingEdit, Failure> {
        withoutActuallyEscaping(body) { body in
            bridge.onMain { MainActor.assumeIsolated { self.editOnMain(source: source, apply: apply, body) } } ?? .failure(Self.busy)
        }
    }

    @MainActor
    private func editOnMain(source: String, apply: Bool, _ body: (BindingSnapshot) -> Result<BindingEdit, Failure>) -> Result<BindingEdit, Failure> {
        let store = bridge.store
        let result = body(snapshot(store.config))
        guard apply, case .success(let edit) = result, edit.writes else { return result }
        var base = store.config.bindings, profiles = store.config.profiles
        do {
            if let b = edit.newBase { base = try b.map { try $0.decoded(ButtonBinding.self) } }
            if let p = edit.newProfiles { profiles = try p.map { try $0.decoded(BindingProfile.self) } }
        } catch { return .failure(.internalError("A binding could not be stored.")) }
        let before = (store.config.bindings, store.config.profiles)
        BindingEventTracker.shared.beginAPI()
        defer { BindingEventTracker.shared.endAPI() }
        let (previous, _) = bridge.swapSource(source)
        defer { _ = bridge.swapSource(previous) }
        var config = store.config
        config.bindings = base; config.profiles = profiles
        store.config = config
        if let message = edit.undoMessage {
            ToastCenter.shared.offerUndo(message) { [weak store] in
                guard let store else { return }
                var restored = store.config
                restored.bindings = before.0; restored.profiles = before.1
                store.config = restored
            }
        }
        return result
    }

    // MARK: Rename and forget

    func renameDevice(id: String, name: String, source: String, apply: Bool) -> Result<Void, Failure> {
        let r: Result<Void, Failure>? = bridge.onMain {
            MainActor.assumeIsolated {
                let kind = DeviceKind(id)
                guard !kind.isBuiltIn, kind.traits != nil else { return .failure(.unsupported(feature: "deviceRename", platform: "mac", reason: "Only a mouse you set up yourself can be renamed.")) }
                guard apply else { return .success(()) }
                DeviceChangeTracker.shared.beginAPI(); defer { DeviceChangeTracker.shared.endAPI() }
                self.bridge.store.update(kind) { $0.name = name }
                return .success(())
            }
        }
        return r ?? .failure(Self.busy)
    }

    func forgetDevice(id: String, source: String, apply: Bool) -> Result<ForgetOutcome, Failure> {
        let r: Result<ForgetOutcome, Failure>? = bridge.onMain {
            MainActor.assumeIsolated {
                let store = self.bridge.store, kind = DeviceKind(id)
                guard !kind.isBuiltIn, kind.traits != nil else { return .failure(.unsupported(feature: "deviceForget", platform: "mac", reason: "Only a mouse you set up yourself can be forgotten.")) }
                let config = store.config
                let mine = config.profiles.filter { $0.device == kind }
                let outcome = ForgetOutcome(name: kind.title, removedSettings: !config.deviceSettings(for: kind).isEmpty || config.deviceOverrides[id] != nil,
                                            removedBindings: mine.reduce(0) { $0 + $1.bindings.count }, removedProfiles: mine.filter { $0.app != nil }.count)
                guard apply else { return .success(outcome) }
                DeviceChangeTracker.shared.beginAPI(); defer { DeviceChangeTracker.shared.endAPI() }
                let (previous, _) = self.bridge.swapSource(source)
                defer { _ = self.bridge.swapSource(previous) }
                store.forgetWithUndo(kind)          // the registry, the photo, the config parts and the Undo, exactly as the Devices page does it
                return .success(outcome)
            }
        }
        return r ?? .failure(Self.busy)
    }

    // MARK: Shortcuts and actions

    func parseShortcut(_ text: String) -> [String: JSONValue]? { MacChord.stored(text) }
    func describeShortcut(_ action: JSONValue) -> String? { MacChord.describe(stored: action) }
    func actionSupport(_ action: JSONValue) -> String? { nil }          // every action in the catalogue runs on the Mac

    // MARK: What applies now

    func activeContext() -> ActiveContext {
        bridge.onMain {
            MainActor.assumeIsolated {
                let app = self.bridge.engine.frontmostApp
                return ActiveContext(app: app, appName: app.map { self.bridge.store.appName($0) }, device: self.bridge.engine.activeDevice?.rawValue, paused: !self.bridge.engine.enabled)
            }
        } ?? ActiveContext()
    }

    // MARK: Keymaps

    func keymap(board id: String) -> KeymapResult {
        bridge.onMain {
            MainActor.assumeIsolated {
                guard let b = KeyboardService.shared.boards.first(where: { $0.kind.rawValue == id }) else {
                    return DeviceCatalog.shared.traits(for: DeviceKind(id))?.family == .keyboard ? KeymapResult.notAvailable("This keyboard is not connected, so its keymap has not been read.") : .unknownBoard
                }
                guard let map = b.keymap, !b.loading, b.problem == nil else {
                    return .notAvailable(b.problem ?? (b.loading ? "The keyboard's keymap is still being read." : "The keymap has not been read from this keyboard."))
                }
                var layers: [[[String?]]] = []
                for l in 0..<map.layers {
                    layers.append((0..<map.rows).map { r in (0..<map.cols).map { c in map.code(layer: l, row: r, col: c).map { b.label($0, layer: l).main } } })
                }
                return .keymap(KeymapInfo(board: id, name: b.definition.name, layers: map.layers, rows: map.rows, columns: map.cols, keys: layers))
            }
        } ?? .notAvailable("Perch's main thread did not answer in time.")
    }

    func keymapSupport() -> String? { nil }

    // MARK: Apps

    func normaliseApp(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.lowercased().hasSuffix(".exe"), t.range(of: "^[A-Za-z0-9-]+(\\.[A-Za-z0-9_-]+)+$", options: .regularExpression) != nil else { return nil }
        return t
    }

    var appExample: String { "com.apple.Safari" }
}

/// Raises `binding.changed` for a change someone made in the Buttons page (or sync, or undo): the app diffs the bindings on every config change. Changes the API makes itself are published by the
/// module with the source that made them, so they are skipped here. A burst of edits becomes one event per binding, a moment after the last.
final class BindingEventTracker: @unchecked Sendable {
    static let shared = BindingEventTracker()
    private let lock = NSLock()
    private var apiDepth = 0
    private var pending: [String: BindingPorts.Change] = [:]
    private var scheduled = false

    func beginAPI() { lock.lock(); apiDepth += 1; lock.unlock() }
    func endAPI() { lock.lock(); apiDepth -= 1; lock.unlock() }

    func configChanged(old: AppConfig, new: AppConfig, services: AutomationServices, source: String) {
        lock.lock(); let skip = apiDepth > 0; lock.unlock()
        guard !skip, old.bindings != new.bindings || old.profiles != new.profiles else { return }
        func snap(_ c: AppConfig) -> BindingSnapshot { BindingSnapshot(base: c.bindings.compactMap { try? JSONValue.of($0) }, profiles: c.profiles.compactMap { try? JSONValue.of($0) }) }
        let changes = BindingPorts.diff(old: snap(old), new: snap(new))
        guard !changes.isEmpty else { return }
        lock.lock()
        for c in changes {
            // A create that is then edited stays a create; a delete wins.
            if let was = pending[c.id], was.action == "create", c.action == "update" || c.action == "move" { continue }
            pending[c.id] = c
        }
        let needsFlush = !scheduled
        scheduled = true
        lock.unlock()
        guard needsFlush else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak services] in
            guard let self, let services else { return }
            self.lock.lock(); let batch = self.pending; self.pending = [:]; self.scheduled = false; self.lock.unlock()
            for (_, c) in batch.sorted(by: { $0.key < $1.key }) {
                services.events.publish("binding.changed", ["action": .string(c.action), "id": .string(c.id), "device": .opt(c.device), "app": .opt(c.app), "revision": .string(services.revision.current), "source": .string(source)])
            }
        }
    }
}

/// Raises `device.changed` when the Devices page registers, renames or forgets a mouse (the registry changes, whoever made the change). The API raises its own for what it does.
@MainActor
final class DeviceChangeTracker {
    static let shared = DeviceChangeTracker()
    private var apiDepth = 0
    private var known: [String: String] = [:]
    private var cancellable: AnyCancellable?

    func beginAPI() { apiDepth += 1 }
    func endAPI() { apiDepth -= 1 }

    private func snapshot(_ store: SettingsStore) -> [String: String] {
        var out: [String: String] = [:]
        for k in DeviceCatalog.shared.registeredKinds { out[k.rawValue] = k.title }
        return out
    }

    func start(store: SettingsStore, bridge: HostBridge) {
        guard cancellable == nil else { return }
        known = snapshot(store)
        cancellable = store.$registryRevision.dropFirst().receive(on: DispatchQueue.main).sink { [weak self, weak store, weak bridge] _ in
            MainActor.assumeIsolated {
                guard let self, let store, let bridge, let services = bridge.services else { return }
                let now = self.snapshot(store)
                defer { self.known = now }
                guard self.apiDepth == 0 else { return }
                func publish(_ action: String, _ id: String, _ name: String) {
                    services.events.publish("device.changed", ["action": .string(action), "device": DeviceRecords.eventDevice(id: id, name: name, family: DevicesHostAdapter.eventFamily(DeviceKind(id))),
                                                               "revision": .string(services.revision.current), "source": .string(bridge.currentSource)])
                }
                for (id, name) in now.sorted(by: { $0.key < $1.key }) {
                    if let was = self.known[id] { if was != name { publish("rename", id, name) } } else { publish("register", id, name) }
                }
                for (id, name) in self.known.sorted(by: { $0.key < $1.key }) where now[id] == nil { publish("forget", id, name) }
            }
        }
    }
}
