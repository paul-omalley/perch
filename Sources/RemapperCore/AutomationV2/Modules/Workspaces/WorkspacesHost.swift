import CoreGraphics
import Foundation

// The workspaces area's view of the app (docs/cli-api-v2.md section 15.1): one narrow interface, implemented by the Mac app in
// `Automation/V2/HostBridge+Workspaces.swift` and by a fake in the tests. Everything the module decides (names, ids, plans, validation,
// import and export, results) is pure code in this folder; this interface is only what needs the system or the app's own services.

/// A display as the API names it: the contract's stable id (lower-case CGDisplay UUID) next to the layout code's `DisplayInfo`
/// (`info.index` is the 0-based position that workspace items store; the API shows it plus one).
public struct WorkspaceDisplay: Equatable, Sendable {
    public var id: String
    public var info: DisplayInfo
    public init(id: String, info: DisplayInfo) { self.id = id; self.info = info }
    public var name: String { info.name.isEmpty ? "Display \(info.index + 1)" : info.name }
}

/// An app a person can name when adding an item: what to call it and how this computer finds it again.
public struct WorkspaceAppInfo: Equatable, Sendable {
    public var name: String
    public var bundleID: String
    public init(name: String, bundleID: String) { self.name = name; self.bundleID = bundleID }
}

/// What happened to one item of a run (the job's `itemResult`, schema `job.schema.json`).
public struct WorkspaceRunItemResult: Equatable, Sendable {
    /// launched, moved, unchanged, skipped, failed or stopped.
    public var outcome: String
    public var note: String?
    /// Why it was skipped or failed, as a code (`WorkspaceReason`), so a script need not read the note.
    public var reason: String?
    public var errorCode: String?
    /// The window that was placed, as `w<number>`, when the platform knows it.
    public var windowId: String?
    /// The id of the display it went to.
    public var displayId: String?
    /// Where it went (points on the Mac, pixels on Windows).
    public var rect: CGRect?
    public init(outcome: String, note: String? = nil, reason: String? = nil, errorCode: String? = nil, windowId: String? = nil, displayId: String? = nil, rect: CGRect? = nil) {
        self.outcome = outcome; self.note = note; self.reason = reason; self.errorCode = errorCode; self.windowId = windowId; self.displayId = displayId; self.rect = rect
    }
}

/// What the host calls while it carries out a run, in this order: `begin`, then for each item `step` and `item`, then `end` (or `fail`).
/// `shouldCancel` is asked before each item and while waiting for a window (a cancel never undoes anything that was done).
public struct WorkspaceRunHooks: Sendable {
    public var shouldCancel: @Sendable () -> Bool
    public var begin: @Sendable (_ steps: Int) -> Void
    public var step: @Sendable (_ index: Int, _ label: String) -> Void
    public var item: @Sendable (_ index: Int, _ result: WorkspaceRunItemResult) -> Void
    public var end: @Sendable () -> Void
    public var fail: @Sendable (_ failure: Failure) -> Void
    public init(shouldCancel: @escaping @Sendable () -> Bool, begin: @escaping @Sendable (Int) -> Void, step: @escaping @Sendable (Int, String) -> Void,
                item: @escaping @Sendable (Int, WorkspaceRunItemResult) -> Void, end: @escaping @Sendable () -> Void, fail: @escaping @Sendable (Failure) -> Void) {
        self.shouldCancel = shouldCancel; self.begin = begin; self.step = step; self.item = item; self.end = end; self.fail = fail
    }
}

/// A workspace being run now, by anything (the app, a link, the CLI).
public struct WorkspaceRunState: Equatable, Sendable {
    public var id: String
    public var name: String
    public var step: Int
    public var of: Int
    public var label: String?
    public init(id: String, name: String, step: Int = 0, of: Int = 0, label: String? = nil) { self.id = id; self.name = name; self.step = step; self.of = of; self.label = label }
}

/// The result of editing the list.
public enum WorkspaceEditOutcome: Equatable, Sendable {
    /// Applied: the whole list now.
    case applied([Workspace])
    /// The change declined to run (for example the workspace vanished since it was read).
    case declined
    /// The app's main thread did not answer in time.
    case timedOut
}

public protocol WorkspacesHost: AnyObject {
    /// The workspaces now, in the order the app shows them.
    func workspaces() -> [Workspace]
    /// The displays now, with their ids.
    func displays() -> [WorkspaceDisplay]
    /// The apps that are running now (regular apps with a bundle id).
    func runningApps() -> [RunningAppInfo]
    /// Whether the app with this bundle id is installed. Nil when this host cannot tell.
    func isInstalled(bundleID: String) -> Bool?
    /// What a run needs that is missing now: `["accessibility"]` on a Mac without that permission, otherwise empty.
    func missingPermissions() -> [String]
    /// Replace the list through the app's own store (the same one the pages bind to), so the config revision, the sync item and `setting.changed`
    /// behave exactly as for an edit in the app. `change` runs on the main thread against the live list and returns the new one, or nil to decline.
    /// With `undo`, the app's own Undo (the toast, ten seconds) is offered with that text, as when a person deletes in the app.
    func edit(source: String, undo: String?, _ change: @escaping ([Workspace]) -> [Workspace]?) -> WorkspaceEditOutcome
    /// The windows `capture` may save (the app's own capture rules). Nil when the platform needs a permission first.
    func captureCandidates() -> [OpenWindow]?
    /// An app a person named: a bundle id, or the name of an open app. Nil when there is none.
    func resolveApp(_ text: String) -> WorkspaceAppInfo?
    /// 'Update from open windows': the workspace with each open item's display and place re-read, how many changed and the names of the apps that are not open.
    /// Nil when the platform needs a permission first.
    func updatedFromOpen(_ workspace: Workspace) -> (workspace: Workspace, updated: Int, missing: [String])?
    /// The run in progress, if any (started by anything).
    func currentRun() -> WorkspaceRunState?
    /// Start a run through the app's own code (`WorkspaceService`), reporting through `hooks`. Returns at once; a failure means it did not start.
    func startRun(_ workspace: Workspace, hooks: WorkspaceRunHooks) -> Failure?
    /// Ask the run in progress to stop before its next item. Returns whether there was one.
    @discardableResult func cancelCurrentRun() -> Bool
}
