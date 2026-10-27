import AppKit
import ApplicationServices
import RemapperCore

/// Workspaces on the Mac: lists the windows that can be captured, runs a workspace (launching what is closed and putting each window in its place
/// through the Accessibility API, off the main thread, since launching waits) and re-reads where windows are now. It never closes, quits or hides
/// anything, and moves only the windows a workspace names.
final class WorkspaceService: ObservableObject {
    static let shared = WorkspaceService()

    /// The id of the workspace being run, and where it has got to.
    @Published private(set) var runningID: String?
    @Published private(set) var progress: String?
    @Published private(set) var lastResult: String?

    /// Shows a message in the menu bar for a while. Set by the app.
    var flash: ((String, TimeInterval) -> Void)?

    var isRunning: Bool { runningID != nil }

    // MARK: Windows that can be captured

    /// The windows a person may add to a workspace now.
    func captureCandidates() -> [OpenWindow] {
        var windows = WindowList.current()
        if Permissions.accessibility { Self.markNonStandard(&windows) }
        return WorkspaceCapture.candidates(from: windows, ownPID: getpid(), ownBundleID: Bundle.main.bundleIdentifier, requireTitle: Permissions.screenRecording)
    }

    /// Asks each app (through Accessibility) what kind of window each is, and marks the dialogs, panels and tool windows so they are not offered.
    private static func markNonStandard(_ windows: inout [OpenWindow]) {
        var bySubrole: [Int32: [(frame: CGRect, title: String, standard: Bool)]] = [:]
        for pid in Set(windows.map(\.pid)) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            var list: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list) == .success, let items = list as? [AXUIElement] else { continue }
            bySubrole[pid] = items.compactMap { w in
                guard let frame = WindowManager.frame(of: w) else { return nil }
                let subrole = attribute(w, kAXSubroleAttribute) as? String
                return (frame, attribute(w, kAXTitleAttribute) as? String ?? "", subrole == nil || subrole == (kAXStandardWindowSubrole as String))
            }
        }
        for i in windows.indices {
            guard let known = bySubrole[windows[i].pid] else { continue }
            if let match = known.first(where: { abs($0.frame.minX - windows[i].frame.minX) < 3 && abs($0.frame.minY - windows[i].frame.minY) < 3 && abs($0.frame.width - windows[i].frame.width) < 3 }) {
                windows[i].isStandard = match.standard
            }
        }
    }

    // MARK: Running

    /// What a caller outside the app (the automation API's run job) can watch and steer while a run goes. The app's own Run buttons pass none.
    struct RunObserver {
        /// Asked before each item and while waiting for a window. A cancel never undoes what was done: apps already opened stay open.
        var shouldCancel: @Sendable () -> Bool = { false }
        var begin: @Sendable (_ steps: Int) -> Void = { _ in }
        var step: @Sendable (_ index: Int, _ label: String) -> Void = { _, _ in }
        var item: @Sendable (_ index: Int, _ outcome: WorkspaceOutcome) -> Void = { _, _ in }
        var end: @Sendable () -> Void = {}
    }

    enum RunStart: Equatable { case started, busy, noPermission, empty }

    /// Asks the run in progress to stop before its next item (the Run buttons and the API's job both honour it).
    private let cancelFlag = CancelFlag()
    func requestCancel() { cancelFlag.set() }

    /// The step the run in progress has reached, for the automation API's status.
    private(set) var stepNow: (step: Int, of: Int, label: String)?

    /// Run a workspace: returns at once, reports as it goes and says what it did at the end.
    func run(_ workspace: Workspace) {
        switch begin(workspace) {
        case .started: break
        case .busy: flash?("A workspace is already running", 2)
        case .noPermission:
            lastResult = "Workspaces needs Accessibility permission to move windows. Turn it on for Perch in System Settings, Privacy & Security."
            flash?("Workspaces needs Accessibility permission", 4)
        case .empty: lastResult = "\(workspace.name) has no apps yet"; flash?("\(workspace.name) has no apps yet", 3)
        }
    }

    /// The same run, with the answer to "did it start" and an observer for the API. `run` is this with no observer.
    func begin(_ workspace: Workspace, observer: RunObserver? = nil) -> RunStart {
        guard runningID == nil else { return .busy }
        guard Permissions.accessibility else { return .noPermission }
        guard !workspace.items.isEmpty else { return .empty }
        let displays = WindowList.displays()
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .map { RunningAppInfo(bundleID: $0.bundleIdentifier, name: $0.localizedName ?? "", pid: $0.processIdentifier) }
        let plan = WorkspacePlan.make(workspace: workspace, running: apps)
        runningID = workspace.id
        progress = "Starting"
        lastResult = nil
        stepNow = nil
        cancelFlag.reset()
        Log.info("workspace: running \(workspace.name) (\(plan.count) items)")
        let flag = cancelFlag
        let stop: @Sendable () -> Bool = { flag.isSet || (observer?.shouldCancel() ?? false) }
        observer?.begin(plan.count)
        Task.detached(priority: .userInitiated) { [weak self] in
            let outcomes = await Self.perform(plan: plan, displays: displays, progress: { n, label in
                await self?.say("\(workspace.name): \(n) of \(plan.count), \(label)", step: (n, plan.count, label))
                observer?.step(n - 1, label)
            }, shouldCancel: stop, completed: { index, outcome in observer?.item(index, outcome) })
            let summary = WorkspaceSummary.text(outcomes)
            Log.info("workspace: \(workspace.name): \(summary)")
            await self?.finish(workspace.name, outcomes.count < plan.count ? "\(summary). Stopped before the rest." : summary)
            observer?.end()
        }
        return .started
    }

    /// Carry out a plan, item by item, reporting before each one. Used by `run` and by the self check. Stops before an item when `shouldCancel` says so
    /// (the outcomes then cover only the items that ran). `completed` hears each item's outcome as it happens.
    static func perform(plan: [WorkspaceStep], displays: [DisplayInfo], progress: (Int, String) async -> Void = { _, _ in },
                        shouldCancel: @Sendable () -> Bool = { false }, completed: (Int, WorkspaceOutcome) async -> Void = { _, _ in }) async -> [WorkspaceOutcome] {
        var outcomes: [WorkspaceOutcome] = []
        for (n, step) in plan.enumerated() {
            if shouldCancel() { break }
            await progress(n + 1, step.item.appName.isEmpty ? "app" : step.item.appName)
            let outcome = await execute(step, displays: displays, shouldCancel: shouldCancel)
            outcomes.append(outcome)
            await completed(n, outcome)
        }
        return outcomes
    }

    @MainActor private func say(_ text: String, step: (Int, Int, String)? = nil) {
        progress = text
        if let step { stepNow = (step.0, step.1, step.2) }
        flash?(text, 1.5)
    }

    @MainActor private func finish(_ name: String, _ summary: String) {
        runningID = nil
        progress = nil
        stepNow = nil
        lastResult = "\(name): \(summary)"
        flash?("\(name): \(summary)", 5)
    }

    /// One step of the plan, off the main thread.
    private static func execute(_ step: WorkspaceStep, displays: [DisplayInfo], shouldCancel: @Sendable () -> Bool) async -> WorkspaceOutcome {
        let item = step.item
        let label = item.appName.isEmpty ? (item.mac?.bundleID ?? "An app") : item.appName
        switch step.action {
        case .skip(let why):
            let noMac = (item.mac?.bundleID ?? "").isEmpty
            return WorkspaceOutcome(itemName: label, kind: .skipped, note: why, reason: noMac ? WorkspaceReason.noTarget : WorkspaceReason.notRunningLaunchOff)
        case .move:
            guard let app = step.app else { return WorkspaceOutcome(itemName: label, kind: .skipped, note: "\(label) is not open", reason: WorkspaceReason.notRunningLaunchOff) }
            if let hidden = NSRunningApplication(processIdentifier: app.pid), hidden.isHidden { await MainActor.run { _ = hidden.unhide() } }
            guard item.frame != nil else { return WorkspaceOutcome(itemName: label, kind: .skipped, note: "\(label) has no saved place", reason: WorkspaceReason.noPlaceSaved) }
            return place(item, pid: app.pid, displays: displays, label: label, kind: .moved)
        case .launch:
            guard let bundleID = item.mac?.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return WorkspaceOutcome(itemName: label, kind: .skipped, note: "\(label) is not installed", reason: WorkspaceReason.notInstalled)
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            let opened: NSRunningApplication
            do { opened = try await NSWorkspace.shared.openApplication(at: url, configuration: config) } catch {
                return WorkspaceOutcome(itemName: label, kind: .failed, note: "\(label) could not be opened", reason: WorkspaceReason.launchFailed, errorCode: "internal")
            }
            guard item.frame != nil else { return WorkspaceOutcome(itemName: label, kind: .launched) }
            let deadline = Date().addingTimeInterval(item.launchTimeoutSeconds)
            while Date() < deadline {
                if findWindow(pid: opened.processIdentifier, item: item) != nil {
                    let result = place(item, pid: opened.processIdentifier, displays: displays, label: label, kind: .launched)
                    return result
                }
                // A cancel stops the wait, not the app that is already starting: it stays open, unplaced.
                if shouldCancel() { return WorkspaceOutcome(itemName: label, kind: .launched, note: "\(label) was opened, then the run was stopped before its window was placed") }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            return WorkspaceOutcome(itemName: label, kind: .failed, note: "\(label) opened but no window appeared in \(Int(item.launchTimeoutSeconds)) s", reason: WorkspaceReason.timedOut, errorCode: "timeout")
        }
    }

    /// Put an app's window where the item says (and minimise it afterwards if the item asks). Returns what happened, as `kind` when it worked.
    private static func place(_ item: WorkspaceItem, pid: Int32, displays: [DisplayInfo], label: String, kind: WorkspaceOutcome.Kind) -> WorkspaceOutcome {
        guard let placement = WorkspaceLayout.resolve(item: item, displays: displays) else { return WorkspaceOutcome(itemName: label, kind: .skipped, note: "\(label) has no display to go on", reason: WorkspaceReason.noDisplays) }
        guard let window = findWindow(pid: pid, item: item) else { return WorkspaceOutcome(itemName: label, kind: .failed, note: "\(label) has no window to move", reason: WorkspaceReason.noWindow, errorCode: "not-found") }
        if (attribute(window, "AXFullScreen") as? Bool) == true { return WorkspaceOutcome(itemName: label, kind: .skipped, note: "\(label) is full screen", reason: WorkspaceReason.fullScreen) }
        if (attribute(window, kAXMinimizedAttribute) as? Bool) == true { AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        WindowManager.set(window, to: placement.rect)
        if item.minimised { AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
        return WorkspaceOutcome(itemName: label, kind: kind, frame: placement.rect, displayIndex: placement.display.index)
    }

    // MARK: Finding a window

    /// An app's window that the item means: a standard window whose title fits `titleContains`, the main one when there is no title to go by.
    static func findWindow(pid: Int32, item: WorkspaceItem) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
        var list: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list) == .success, let windows = list as? [AXUIElement] else { return nil }
        let standard = windows.filter { w in
            let subrole = attribute(w, kAXSubroleAttribute) as? String
            return subrole == nil || subrole == (kAXStandardWindowSubrole as String)
        }
        let matching = standard.filter { WorkspacePlan.titleMatches(attribute($0, kAXTitleAttribute) as? String ?? "", item: item) }
        if item.titleContains != nil { return matching.first }
        return matching.first { (attribute($0, kAXMainAttribute) as? Bool) == true } ?? matching.first
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> Any? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    // MARK: Updating from the open windows

    /// Where the windows of a workspace's open apps are now, as the workspace's items would store them. Items whose app is closed (or has no window) keep
    /// what they had. Off the main thread.
    func updatedFromOpenWindows(_ workspace: Workspace) async -> (workspace: Workspace, updated: Int, missing: [String]) {
        guard Permissions.accessibility else { return (workspace, 0, []) }
        let displays = WindowList.displays()
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        return await Task.detached(priority: .userInitiated) {
            var result = workspace
            var updated = 0
            var missing: [String] = []
            for (i, item) in workspace.items.enumerated() {
                let label = item.appName.isEmpty ? "An app" : item.appName
                guard let bundle = item.mac?.bundleID, let app = apps.first(where: { $0.bundleIdentifier?.lowercased() == bundle.lowercased() }),
                      let window = Self.findWindow(pid: app.processIdentifier, item: item), let frame = WindowManager.frame(of: window),
                      let captured = WorkspaceLayout.capture(frame, displays: displays) else { missing.append(label); continue }
                result.items[i].display = captured.display
                result.items[i].frame = captured.frame
                updated += 1
            }
            return (result, updated, missing)
        }.value
    }
}

/// A flag one thread sets and another reads (a run's cancel request).
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
    func reset() { lock.lock(); value = false; lock.unlock() }
}
