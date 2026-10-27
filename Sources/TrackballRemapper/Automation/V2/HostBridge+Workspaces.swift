import AppKit
import ApplicationServices
import Combine
import RemapperCore

/// The Mac app's side of the workspaces area: what `WorkspacesHost` needs, answered by the services the pages use (`SettingsStore`, `WorkspaceService`,
/// `WindowList`). Edits go through the same store and the same Undo as an edit in the app, so the config revision, the sync item and the events behave
/// the same. Edits made in the app (or by sync or Undo) are noticed here and become `workspace.changed` events.
final class MacWorkspacesHost: WorkspacesHost {
    private unowned let bridge: HostBridge
    private let lock = NSLock()
    private var applying = 0
    private var last: [Workspace] = []
    private var cancellables: Set<AnyCancellable> = []

    init(bridge: HostBridge) { self.bridge = bridge }

    private var store: SettingsStore { bridge.store }

    /// Run on the main thread (the shortest time) and wait.
    private func main<T>(_ work: @escaping @MainActor () -> T) -> T? { bridge.onMain { MainActor.assumeIsolated { work() } } }

    // MARK: Events for what happens in the app

    @MainActor
    func start() {
        last = store.config.workspaces
        // `$config` publishes just before the value changes, with the new value; the revision is bumped just after, so the event is sent on the next turn.
        store.$config.sink { [weak self] new in self?.configWillChange(new.workspaces) }.store(in: &cancellables)
    }

    private func configWillChange(_ now: [Workspace]) {
        lock.lock()
        let before = last
        last = now
        let quiet = applying > 0
        lock.unlock()
        guard !quiet, before != now else { return }
        let changes = WorkspaceChangeEvents.diff(old: before, new: now)
        guard !changes.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let services = self.bridge.services else { return }
            for c in changes {
                services.events.publish("workspace.changed", ["action": .string(c.action), "id": .string(c.id), "name": .string(c.name), "revision": .string(services.revision.current), "source": "ui"])
            }
        }
    }

    // MARK: Reading

    func workspaces() -> [Workspace] { main { self.store.config.workspaces } ?? [] }

    func displays() -> [WorkspaceDisplay] {
        main {
            let infos = WindowList.displays()
            return zip(NSScreen.screens, infos).map { WorkspaceDisplay(id: Self.displayID($0.0), info: $0.1) }
        } ?? []
    }

    /// The contract's display id: the lower-case CGDisplay UUID.
    static func displayID(_ screen: NSScreen) -> String {
        if let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
           let uuid = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue(), let s = CFUUIDCreateString(nil, uuid) as String? { return s.lowercased() }
        return "display-\(screen.localizedName.lowercased())"
    }

    func runningApps() -> [RunningAppInfo] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .map { RunningAppInfo(bundleID: $0.bundleIdentifier, name: $0.localizedName ?? "", pid: $0.processIdentifier) }
    }

    func isInstalled(bundleID: String) -> Bool? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }

    func missingPermissions() -> [String] { Permissions.accessibility ? [] : ["accessibility"] }

    // MARK: Editing

    func edit(source: String, undo: String?, _ change: @escaping ([Workspace]) -> [Workspace]?) -> WorkspaceEditOutcome {
        let outcome: WorkspaceEditOutcome? = main {
            let live = self.store.config.workspaces
            guard let new = change(live) else { return .declined }
            if new == live { return .applied(live) }
            self.lock.lock(); self.applying += 1; self.lock.unlock()
            defer { self.lock.lock(); self.applying -= 1; self.last = self.store.config.workspaces; self.lock.unlock() }
            if let undo {
                self.store.undoable(undo) { config in
                    let u = ConfigUndo.capture([.workspaces], from: config)
                    config.workspaces = new
                    return u
                }
            } else {
                self.store.config.workspaces = new
            }
            return .applied(new)
        }
        return outcome ?? .timedOut
    }

    // MARK: Capture and windows

    func captureCandidates() -> [OpenWindow]? {
        guard Permissions.accessibility else { return nil }
        return main { WorkspaceService.shared.captureCandidates() }
    }

    func resolveApp(_ text: String) -> WorkspaceAppInfo? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        func name(for url: URL) -> String {
            let b = Bundle(url: url)
            return (b?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? (b?.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
        }
        if t.contains("."), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: t) {
            let bundle = Bundle(url: url)?.bundleIdentifier ?? t
            return WorkspaceAppInfo(name: name(for: url), bundleID: bundle)
        }
        let running = runningApps().filter { $0.bundleID != nil && !$0.name.isEmpty }
        let lower = t.lowercased()
        if let exact = running.first(where: { $0.name.lowercased() == lower }) { return WorkspaceAppInfo(name: exact.name, bundleID: exact.bundleID!) }
        let prefix = running.filter { $0.name.lowercased().hasPrefix(lower) }
        if prefix.count == 1 { return WorkspaceAppInfo(name: prefix[0].name, bundleID: prefix[0].bundleID!) }
        return nil
    }

    func updatedFromOpen(_ workspace: Workspace) -> (workspace: Workspace, updated: Int, missing: [String])? {
        guard Permissions.accessibility else { return nil }
        nonisolated(unsafe) var out: (workspace: Workspace, updated: Int, missing: [String])?
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let r = await WorkspaceService.shared.updatedFromOpenWindows(workspace)
            out = (r.workspace, r.updated, r.missing)
            done.signal()
        }
        _ = done.wait(timeout: .now() + 20)
        return out
    }

    // MARK: Running

    func currentRun() -> WorkspaceRunState? {
        main {
            let service = WorkspaceService.shared
            guard let id = service.runningID else { return nil }
            let name = self.store.config.workspaces.first { $0.id == id }?.name ?? ""
            let s = service.stepNow
            return WorkspaceRunState(id: id, name: name, step: s?.step ?? 0, of: s?.of ?? 0, label: s?.label)
        } ?? nil
    }

    func startRun(_ workspace: Workspace, hooks: WorkspaceRunHooks) -> Failure? {
        let displays = self.displays()
        let observer = WorkspaceService.RunObserver(
            shouldCancel: hooks.shouldCancel,
            begin: hooks.begin,
            step: hooks.step,
            item: { index, outcome in hooks.item(index, WorkspaceRunResults.from(outcome, displays: displays)) },
            end: hooks.end)
        let start: WorkspaceService.RunStart? = main { WorkspaceService.shared.begin(workspace, observer: observer) }
        switch start {
        case .started: return nil
        case .busy: return .busy("A workspace is already running.")
        case .noPermission: return Failure.permission("accessibility", message: "Workspaces needs Accessibility permission to move windows.", pane: "macos:Privacy_Accessibility")
        case .empty: return .validation("\(workspace.name) has no apps yet.", problems: [Failure.problem(path: "items", code: "empty", message: "The workspace has no apps to run.")])
        case nil: return .busy("Perch's main thread did not answer in time.")
        }
    }

    @discardableResult
    func cancelCurrentRun() -> Bool {
        main {
            let service = WorkspaceService.shared
            guard service.isRunning else { return false }
            service.requestCancel()
            return true
        } ?? false
    }
}
