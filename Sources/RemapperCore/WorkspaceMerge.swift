import CoreGraphics
import Foundation

// Changing a workspace from the windows that are open: which open windows are already in it, adding new ones, and the whole-workspace redesign
// (keep, refresh, drop, add). Items are matched the way a run finds a window: by bundle id, and the item's title rule. No system calls.

/// One line of the Add and Redesign sheets.
public struct WorkspaceEditRow: Equatable, Sendable, Identifiable {
    public enum State: Sendable {
        /// An item of the workspace, and the open window it matches.
        case inWorkspace
        /// An item of the workspace with no open window now.
        case notOpen
        /// An open window the workspace does not have.
        case newWindow
    }
    public var id: String
    public var state: State
    public var itemID: String?
    public var window: OpenWindow?
    public var appName: String
    /// The window's title, or the title the item looks for, or a note.
    public var detail: String

    /// Whether the Redesign sheet starts with it ticked: what the workspace has stays ticked, new windows start unticked.
    public var startsTicked: Bool { state != .newWindow }
}

public extension WorkspaceEdit {
    /// Whether an open window is what an item means: the same app (bundle id, case does not matter) and a title that fits the item's rule.
    static func matches(_ item: WorkspaceItem, _ window: OpenWindow) -> Bool {
        guard let want = item.mac?.bundleID, !want.isEmpty, let have = window.bundleID, have.lowercased() == want.lowercased() else { return false }
        return WorkspacePlan.titleMatches(window.title, item: item)
    }

    /// Every item of the workspace in its order (with the window it matches, or as not open), then the windows nothing matches. A window belongs to
    /// one item at most. Items that name a title are matched first, so a plain item for the same app does not take their window.
    static func rows(for workspace: Workspace, windows: [OpenWindow]) -> [WorkspaceEditRow] {
        var claimed: [String: OpenWindow] = [:]          // item id to window
        var taken = Set<Int>()                            // window ids
        func claim(_ item: WorkspaceItem) {
            if let w = windows.first(where: { !taken.contains($0.id) && matches(item, $0) }) { claimed[item.id] = w; taken.insert(w.id) }
        }
        for item in workspace.items where item.titleContains != nil { claim(item) }
        for item in workspace.items where item.titleContains == nil { claim(item) }

        var out: [WorkspaceEditRow] = workspace.items.map { item in
            let label = item.appName.isEmpty ? (item.mac?.bundleID ?? "An app") : item.appName
            if let w = claimed[item.id] {
                return WorkspaceEditRow(id: "item:\(item.id)", state: .inWorkspace, itemID: item.id, window: w, appName: label, detail: w.title == w.appName ? "" : w.title)
            }
            let note = item.mac == nil ? "Windows only" : (item.titleContains.map { "Looks for \u{201C}\($0)\u{201D}" } ?? "")
            return WorkspaceEditRow(id: "item:\(item.id)", state: .notOpen, itemID: item.id, window: nil, appName: label, detail: note)
        }
        for w in windows where !taken.contains(w.id) {
            out.append(WorkspaceEditRow(id: "window:\(w.id)", state: .newWindow, itemID: nil, window: w, appName: w.appName, detail: w.title == w.appName ? "" : w.title))
        }
        return out
    }

    /// The open windows the workspace does not have yet (what the Add sheet lists).
    static func windowsNotInWorkspace(_ workspace: Workspace, windows: [OpenWindow]) -> [OpenWindow] {
        rows(for: workspace, windows: windows).filter { $0.state == .newWindow }.compactMap(\.window)
    }

    /// Items for windows being added to a workspace that already has items. Like a fresh capture, but an app the workspace already has (or that
    /// several chosen windows share) gets each new window's title as its title rule, so every item finds its own window again.
    static func newItems(from chosen: [OpenWindow], into workspace: Workspace, displays: [DisplayInfo]) -> [WorkspaceItem] {
        func key(_ bundleID: String?, _ name: String) -> String { (bundleID ?? name).lowercased() }
        var perApp: [String: Int] = [:]
        for w in chosen { perApp[key(w.bundleID, w.appName), default: 0] += 1 }
        let had = Dictionary(grouping: workspace.items.compactMap { $0.mac?.bundleID.lowercased() }, by: { $0 }).mapValues(\.count)
        return chosen.map { w in
            let place = WorkspaceLayout.capture(w.frame, displays: displays)
            let k = key(w.bundleID, w.appName)
            let several = (perApp[k] ?? 1) + (had[k] ?? 0) > 1
            let title = w.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return WorkspaceItem(appName: w.appName, mac: w.bundleID.map { WorkspaceMacApp(bundleID: $0) }, titleContains: several && !title.isEmpty && title != w.appName ? title : nil,
                                 display: place?.display, frame: place?.frame, launchIfClosed: true)
        }
    }

    /// The workspace with the chosen windows appended as new items. Everything already in it is untouched.
    static func adding(_ chosen: [OpenWindow], to workspace: Workspace, displays: [DisplayInfo]) -> Workspace {
        var out = workspace
        out.items += newItems(from: chosen, into: workspace, displays: displays)
        return out
    }

    /// The items a redesign would drop: those whose row is not ticked. For the "are you sure" question.
    static func removals(rows: [WorkspaceEditRow], ticked: Set<String>, workspace: Workspace) -> [WorkspaceItem] {
        let dropped = Set(rows.filter { $0.itemID != nil && !ticked.contains($0.id) }.compactMap(\.itemID))
        return workspace.items.filter { dropped.contains($0.id) }
    }

    struct Redesign: Equatable, Sendable {
        public var workspace: Workspace
        public var refreshed: Int
        public var added: Int
        public var removed: [WorkspaceItem]
        /// "Updated 2, added 1, removed 1", or "Nothing changed".
        public var summary: String
    }

    /// The whole-workspace edit. A ticked row of an open item keeps the item and takes the window's display and place; a ticked row of a closed item
    /// is kept as it is; an unticked item is dropped; a ticked new window is appended. Items keep their order, new ones follow, and nothing else
    /// about an item changes (title rule, launch and minimise settings, the Windows entry and any field this build does not know).
    /// `name` renames the workspace when it is not blank (made unique among `all`).
    static func redesign(_ workspace: Workspace, rows: [WorkspaceEditRow], ticked: Set<String>, name: String? = nil, all: [Workspace] = [], displays: [DisplayInfo]) -> Redesign {
        var out = workspace
        var items: [WorkspaceItem] = []
        var refreshed = 0
        let byItem = Dictionary(rows.compactMap { r in r.itemID.map { ($0, r) } }, uniquingKeysWith: { a, _ in a })
        for item in workspace.items {
            guard let row = byItem[item.id] else { items.append(item); continue }       // a row that is not on the sheet is left alone
            guard ticked.contains(row.id) else { continue }
            var kept = item
            if row.state == .inWorkspace, let w = row.window, let place = WorkspaceLayout.capture(w.frame, displays: displays) {
                if kept.display != place.display || kept.frame != place.frame { refreshed += 1 }
                kept.display = place.display
                kept.frame = place.frame
            }
            items.append(kept)
        }
        let chosen = rows.filter { $0.state == .newWindow && ticked.contains($0.id) }.compactMap(\.window)
        var interim = workspace
        interim.items = items
        let fresh = newItems(from: chosen, into: interim, displays: displays)
        out.items = items + fresh
        var renamed = false
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let unique = WorkspaceNames.unique(name, existing: all, except: workspace.id)
            if unique != workspace.name { out.name = unique; renamed = true }
        }
        let removed = removals(rows: rows, ticked: ticked, workspace: workspace)
        var parts: [String] = []
        if refreshed > 0 { parts.append("Updated \(refreshed)") }
        if !fresh.isEmpty { parts.append("added \(fresh.count)") }
        if !removed.isEmpty { parts.append("removed \(removed.count)") }
        if renamed { parts.append("renamed") }
        var line = parts.joined(separator: ", ")
        line = line.isEmpty ? "Nothing changed" : line.prefix(1).uppercased() + line.dropFirst()
        return Redesign(workspace: out, refreshed: refreshed, added: fresh.count, removed: removed, summary: line)
    }
}
