import Foundation
import RemapperCore

/// The macros area bound to the app (docs/cli-api-v2.md section 15): reads and writes the macro list through the same `SettingsStore` the Macros page binds to (one undo step, the
/// revision and events follow from that), plays macros through the same `MacroPlayer` a bound button uses, and reads keyboard macros from the keyboard service. The
/// module itself (`MacrosModule.make`) is pure and lives in RemapperCore.
enum MacrosHostModule {
    @MainActor
    static func make(_ bridge: HostBridge) -> ModuleDescriptor { MacrosModule.make(host: MacrosHostAdapter(bridge: bridge)) }
}

final class MacrosHostAdapter: MacrosHost {
    private unowned let bridge: HostBridge
    init(bridge: HostBridge) { self.bridge = bridge }

    private static let busy = Failure(.busy, "Perch's main thread did not answer in time.", hint: "Try again in a moment.")

    // MARK: The saved macros

    func macros() -> Result<[JSONValue], Failure> {
        bridge.onMain { MainActor.assumeIsolated { .success(self.jsonList(self.bridge.store.config)) } } ?? .failure(Self.busy)
    }

    private func jsonList(_ config: AppConfig) -> [JSONValue] { config.macroList.compactMap { try? JSONValue.of($0) } }

    func bindingCounts() -> [String: Int] {
        bridge.onMain {
            MainActor.assumeIsolated {
                let config = self.bridge.store.config
                var out: [String: Int] = [:]
                for m in config.macroList { out[m.id.lowercased()] = config.bindingCount(forMacro: m.id) }
                return out
            }
        } ?? [:]
    }

    func newMacroId() -> String { PerchMacro.newID() }

    func edit(source: String, apply: Bool, _ body: ([JSONValue], [String: Int]) -> Result<MacroEdit, Failure>) -> Result<MacroEdit, Failure> {
        withoutActuallyEscaping(body) { body in
            bridge.onMain { MainActor.assumeIsolated { self.editOnMain(source: source, apply: apply, body) } } ?? .failure(Self.busy)
        }
    }

    @MainActor
    private func editOnMain(source: String, apply: Bool, _ body: ([JSONValue], [String: Int]) -> Result<MacroEdit, Failure>) -> Result<MacroEdit, Failure> {
        let store = bridge.store
        var counts: [String: Int] = [:]
        for m in store.config.macroList { counts[m.id.lowercased()] = store.config.bindingCount(forMacro: m.id) }
        let result = body(jsonList(store.config), counts)
        guard apply, case .success(let edit) = result, let list = edit.newList else { return result }
        var macros: [PerchMacro] = []
        for json in list {
            guard let m = try? json.decoded(PerchMacro.self) else { return .failure(.internalError("A macro could not be stored.")) }
            macros.append(m)
        }
        // A macro that is deleted or replaced stops playing first, as it does from the Macros page.
        for id in edit.stop { MacroPlayer.shared.stop(id) }
        MacroEventTracker.shared.beginAPI()
        defer { MacroEventTracker.shared.endAPI() }
        let (previous, _) = bridge.swapSource(source)
        defer { _ = bridge.swapSource(previous) }
        if let message = edit.undoMessage {
            store.undoable(message) { config in
                let undo = ConfigUndo.capture([.macros], from: config)
                config.macroList = macros
                return undo
            }
        } else {
            store.config.macroList = macros
        }
        return result
    }

    // MARK: Playing

    func runningIds() -> Set<String> { MacroPlayer.shared.runningNow }

    func startRun(macro: JSONValue, onStep: @escaping (Int, Int, String) -> Void, onEnd: @escaping (String, Int, Int) -> Void) -> MacroRunStart {
        guard let m = try? macro.decoded(PerchMacro.self) else { return .empty }
        let needsInput = MacroPlanner.pass(m).contains { if case .wait = $0 { return false } else { return true } }
        return bridge.onMain {
            MainActor.assumeIsolated {
                guard MacroPlayer.shared.canStart else { return MacroRunStart.paused }
                if needsInput, !Permissions.accessibility { return .needsPermission("accessibility") }
                let observer = MacroRunObserver(onStep: onStep, onEnd: { s in
                    onEnd(s.ending == .completed ? "completed" : (s.ending == .timeLimit ? "time-limit" : "stopped"), s.passes, s.durationMs)
                })
                switch MacroPlayer.shared.start(m, observer: observer) {
                case .started: return .started
                case .empty: return .empty
                default: return .busy
                }
            }
        } ?? .busy
    }

    @discardableResult
    func stopRun(id: String) -> Bool {
        let was = MacroPlayer.shared.runningNow.contains(id.lowercased())
        MacroPlayer.shared.stop(id)
        return was
    }

    @discardableResult
    func stopAllRuns() -> Int {
        let n = MacroPlayer.shared.runningNow.count
        MacroPlayer.shared.stopAll()
        return n
    }

    // MARK: Keyboard macros

    func keyboards() -> [KeyboardBoardInfo] {
        bridge.onMain {
            MainActor.assumeIsolated {
                KeyboardService.shared.boards.map { b in
                    let read = !b.loading && b.problem == nil && b.macroBufferSize > 0
                    let slots: [[KeyboardMacroAction]] = read ? b.macros.map { $0.map { Self.action($0, custom: b.customNames) } } : []
                    return KeyboardBoardInfo(id: b.kind.rawValue, name: b.definition.name, vendorId: b.vendorID, productId: b.productID, macrosRead: read,
                                             macroCount: read ? b.macroCount : nil, macroBufferSize: read ? b.macroBufferSize : nil, slots: slots)
                }
            }
        } ?? []
    }

    private static func action(_ a: MacroAction, custom: [String]) -> KeyboardMacroAction {
        switch a {
        case .text(let s): return KeyboardMacroAction(type: "text", text: s)
        case .tap(let k): return KeyboardMacroAction(type: "tap", keycode: Int(k), key: VIAKeycodeNames.name(for: k, custom: custom))
        case .down(let k): return KeyboardMacroAction(type: "down", keycode: Int(k), key: VIAKeycodeNames.name(for: k, custom: custom))
        case .up(let k): return KeyboardMacroAction(type: "up", keycode: Int(k), key: VIAKeycodeNames.name(for: k, custom: custom))
        case .delay(let ms): return KeyboardMacroAction(type: "delay", ms: ms)
        case .raw(let bytes): return KeyboardMacroAction(type: "raw", bytes: bytes.map { Int($0) })
        }
    }
}

/// Raises `macro.changed` for a change someone made in the Macros page (or sync, or undo): the app diffs the macro list on every config change. Changes the API makes itself
/// are published by the module with the source that made them, so they are skipped here. A burst of edits (typing a name) becomes one event per macro, a moment after the last.
final class MacroEventTracker: @unchecked Sendable {
    static let shared = MacroEventTracker()
    private let lock = NSLock()
    private var apiDepth = 0
    private var pending: [String: (action: String, name: String)] = [:]
    private var scheduled = false

    func beginAPI() { lock.lock(); apiDepth += 1; lock.unlock() }
    func endAPI() { lock.lock(); apiDepth -= 1; lock.unlock() }

    func configChanged(old: AppConfig, new: AppConfig, services: AutomationServices, source: String) {
        lock.lock(); let skip = apiDepth > 0; lock.unlock()
        guard !skip, old.macros != new.macros else { return }
        let changes = MacroChanges.diff(old: old.macroList, new: new.macroList)
        guard !changes.isEmpty else { return }
        lock.lock()
        for c in changes { pending[c.id] = MacroChanges.merge(pending[c.id].map { MacroChanges.Change(id: c.id, action: $0.action, name: $0.name) }, c).asPair }
        let needsFlush = !scheduled
        scheduled = true
        lock.unlock()
        guard needsFlush else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak services] in
            guard let self, let services else { return }
            self.lock.lock(); let batch = self.pending; self.pending = [:]; self.scheduled = false; self.lock.unlock()
            for (id, c) in batch.sorted(by: { $0.key < $1.key }) {
                services.events.publish("macro.changed", ["action": .string(c.action), "id": .string(id), "name": .string(c.name), "revision": .string(services.revision.current), "source": .string(source)])
            }
        }
    }
}

private extension MacroChanges.Change { var asPair: (action: String, name: String) { (action, name) } }
