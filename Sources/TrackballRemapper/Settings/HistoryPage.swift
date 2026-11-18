import AppKit
import RemapperCore
import SwiftUI

// A device's history: every snapshot Perch has kept, what each differs by from how the device is now, and a way back (Task 13 part 3: Material).
// The snapshots, the comparison and the restore did not change (Restore asks first, as before, and Perch saves how it is now before it puts anything
// back). What changed is the look: a calm summary with the page's one primary action (Save a Snapshot), the entries as a list whose chosen one goes
// secondary container with a chip saying how many things differ, and the detail of the chosen one below it.

/// What the History page shows, as plain values: from the live history in the app, made up in the pictures and the accessibility check.
struct HistoryModel {
    struct Entry: Identifiable, Equatable {
        var id: String
        var date: Date
        var reasonTitle: String
        var note: String?
        var symbol: String
        var pinned: Bool
        /// What restoring it would change, or nil when there is nothing to compare with (the keyboard is not on a cable).
        var changes: [SnapshotChange]?
    }
    var kindTitle: String
    var isKeyboard: Bool
    /// Whether the device can be read now (to compare with, and to save a snapshot of).
    var canCompare: Bool
    var entries: [Entry]
    /// For pictures and the check only: the entry that is chosen when the page opens, and the report of a restore already done.
    var initiallySelected: String?
    var initialReport: RestoreReport?
    /// For pictures only: an entry drawn as if the keyboard focus were on it.
    var pictureFocus: String?
}

/// What the page's buttons do. In the app they drive the history; in the pictures and the check they only write a line down.
@MainActor
struct HistoryActions {
    var save: () -> Void
    var restore: (String) async -> RestoreReport
    var delete: (String) -> Void
    var reveal: (String) -> Void

    static var recording: HistoryActions {
        HistoryActions(save: { SystemPagesPictures.record("history.save") },
                       restore: { id in SystemPagesPictures.record("history.restore \(id)"); return RestoreReport(changed: 2, remaining: [], notes: []) },
                       delete: { SystemPagesPictures.record("history.delete \($0)") },
                       reveal: { SystemPagesPictures.record("history.reveal \($0)") })
    }
}

struct HistoryPage: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @ObservedObject private var history = ConfigHistory.shared
    @ObservedObject private var service = KeyboardService.shared

    private var current: DeviceSnapshot? { _ = service.boards.count; return history.current(for: kind) }

    var body: some View {
        if let demo = SystemPagesPictures.history {
            // Pictures and the accessibility check: made-up snapshots; nothing is restored, deleted or saved.
            HistoryContent(model: demo, actions: .recording)
        } else {
            HistoryContent(model: model, actions: actions)
        }
    }

    /// What a snapshot differs by from the device as it is now (older state to the current one).
    private func changes(from snapshot: DeviceSnapshot, now: DeviceSnapshot) -> [SnapshotChange] {
        SnapshotDiff.between(now, snapshot, naming: history.naming(for: kind))
    }

    private func symbol(_ reason: DeviceSnapshot.Reason) -> String {
        switch reason {
        case .connected: return "powerplug"
        case .beforeChange: return "arrow.uturn.backward.circle"
        case .afterChange: return "checkmark.circle"
        case .manual: return "bookmark.fill"
        case .beforeRestore: return "arrow.counterclockwise.circle"
        }
    }

    private var model: HistoryModel {
        let now = current
        let entries = history.snapshots(for: kind).map { s in
            HistoryModel.Entry(id: s.id, date: s.date, reasonTitle: s.reason.title, note: s.note, symbol: symbol(s.reason), pinned: s.reason.isPinned,
                               changes: now.map { changes(from: s, now: $0) })
        }
        return HistoryModel(kindTitle: kind.title, isKeyboard: kind.isKeyboard, canCompare: now != nil, entries: entries)
    }

    private var actions: HistoryActions {
        HistoryActions(
            save: { saveByHand() },
            restore: { id in
                guard let snapshot = history.snapshots(for: kind).first(where: { $0.id == id }) else { return RestoreReport(failure: "That snapshot is gone.") }
                return await history.restore(snapshot, kind: kind)
            },
            delete: { id in if let snapshot = history.snapshots(for: kind).first(where: { $0.id == id }) { history.delete(snapshot) } },
            reveal: { id in
                if let snapshot = history.snapshots(for: kind).first(where: { $0.id == id }) {
                    NSWorkspace.shared.activateFileViewerSelecting([history.store.url(deviceID: snapshot.deviceID, id: snapshot.id)])
                }
            })
    }

    private func saveByHand() {
        let field = MaterialAlertField(label: "Name", placeholder: "A name for it, if you like")
        let spec = MaterialDialogSpec.confirmation("Save a snapshot of \(kind.title)?", message: "It is kept until you delete it.", confirmTitle: "Save") {}
        guard MaterialAlert.run(spec, field: field) else { return }
        history.saveByHand(kind, note: field.text)
    }
}

// MARK: - The page

struct HistoryContent: View {
    let model: HistoryModel
    let actions: HistoryActions
    @State private var selectedID: String?
    @State private var report: RestoreReport?
    @State private var working = false
    @State private var confirming = false
    /// The snapshot list is ONE Tab stop (the last one focused, else the chosen one, else the first): Up, Down, Home and End move focus along it; Space and
    /// Return choose (or put away) the focused one.
    @State private var roving: String?
    @State private var requestFocus: String?
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    init(model: HistoryModel, actions: HistoryActions) {
        self.model = model; self.actions = actions
        _selectedID = State(initialValue: model.initiallySelected)
        _report = State(initialValue: model.initialReport)
    }

    private var selected: HistoryModel.Entry? { model.entries.first { $0.id == selectedID } }

    private var tabStop: String? {
        let ids = model.entries.map(\.id)
        if let roving, ids.contains(roving) { return roving }
        if let selectedID, ids.contains(selectedID) { return selectedID }
        return ids.first
    }

    private var explanation: String {
        "Perch keeps a copy of \(model.kindTitle)'s settings when it starts, before your first change and after you stop changing things. Pick one to see what is different from now, and put it back if you want. Everything stays on this Mac."
    }

    var body: some View {
        MaterialSettingsPage {
            summary
            if !model.entries.isEmpty {
                MaterialSettingsSection("Snapshots") {
                    ForEach(model.entries) { entry in row(entry) }
                }
                .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { press in
                    let ids = model.entries.map(\.id)
                    guard let from = roving.flatMap({ ids.firstIndex(of: $0) }), !ids.isEmpty else { return .ignored }
                    let to: Int
                    switch press.key {
                    case .upArrow: to = max(from - 1, 0)
                    case .downArrow: to = min(from + 1, ids.count - 1)
                    case .home: to = 0
                    default: to = ids.count - 1
                    }
                    roving = ids[to]
                    DispatchQueue.main.async { requestFocus = ids[to] }       // after the new stop has been drawn as one
                    return .handled
                }
            }
            if let selected { detail(selected) }
            if let report { reportView(report) }
        }
        .onChange(of: model.entries.map(\.id)) { _, ids in if let selectedID, !ids.contains(selectedID) { self.selectedID = nil } }
        .materialNativeDialog(isPresented: $confirming, .confirmation(
            "Put \(model.kindTitle) back the way it was?",
            message: "Perch saves how it is now first, so you can undo this from here. It then reads everything back from the device to check.",
            confirmTitle: "Restore", isDestructive: true) { restoreSelected() })
    }

    // MARK: Summary and the one primary action

    @ViewBuilder private var summary: some View {
        if model.entries.isEmpty {
            SystemStatusCard(tone: .quiet, symbol: "clock.arrow.circlepath", title: "Nothing has been saved yet",
                             message: "The first snapshot appears a few seconds after \(model.kindTitle) connects.", detail: [explanation]) {
                MaterialButton(title: "Save a Snapshot…", systemImage: "bookmark", style: .filled) { actions.save() }.disabled(!model.canCompare)
            }
        } else {
            SystemHero(symbol: "clock.arrow.circlepath") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(model.entries.count) snapshot\(model.entries.count == 1 ? "" : "s") kept")
                        .font(interfaceFont.materialFont(.titleLarge, emphasised: true)).foregroundStyle(material.color(.onSurface))
                        .accessibilityAddTraits(.isHeader)
                    Text(explanation).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(material.color(.onSurfaceVariant)).fixedSize(horizontal: false, vertical: true)
                }
                HStack { MaterialButton(title: "Save a Snapshot…", systemImage: "bookmark", style: .filled) { actions.save() }.disabled(!model.canCompare) }
                    .padding(.top, 4)
            }
        }
    }

    // MARK: The entries

    private func row(_ entry: HistoryModel.Entry) -> some View {
        HistoryRow(entry: entry, isSelected: entry.id == selectedID, isStop: entry.id == tabStop, pictureFocus: entry.id == model.pictureFocus, request: $requestFocus,
                   onFocus: { roving = $0 }, choose: { selectedID = entry.id == selectedID ? nil : entry.id; report = nil })
    }

    // MARK: The chosen one

    private func detail(_ entry: HistoryModel.Entry) -> some View {
        let list = entry.changes ?? []
        let grouped = Dictionary(grouping: list, by: \.area)
        return MaterialSettingsSection(entry.date.formatted(date: .complete, time: .shortened)) {
            if entry.changes == nil {
                MaterialNoteItem(text: model.isKeyboard ? "Plug the keyboard in by cable to compare this with how it is now and to restore it." : "Nothing to compare with yet.")
            } else if list.isEmpty {
                MaterialNoteItem(text: "Exactly how \(model.kindTitle) is now.")
            } else {
                MaterialListBlock(spacing: 12) {
                    Text("Restoring this would change:").foregroundStyle(material.color(.onSurfaceVariant))
                    ForEach(grouped.keys.sorted(), id: \.self) { area in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(area).font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(material.color(.onSurfaceVariant)).accessibilityAddTraits(.isHeader)
                            ForEach((grouped[area] ?? []).prefix(60)) { Text($0.text).font(interfaceFont.materialFont(.bodyMedium)).fixedSize(horizontal: false, vertical: true) }
                            if (grouped[area]?.count ?? 0) > 60 {
                                Text("and \((grouped[area]?.count ?? 0) - 60) more").font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(material.color(.onSurfaceVariant))
                            }
                        }
                    }
                }
            }
            SystemActionsBlock {
                MaterialButton(title: "Restore This…", systemImage: "arrow.counterclockwise", style: .filled) { confirming = true }
                    .disabled(working || entry.changes == nil || list.isEmpty)
                MaterialButton(title: "Delete", systemImage: "trash", style: .text, isDestructive: true) { actions.delete(entry.id); selectedID = nil }.disabled(working)
                MaterialButton(title: "Show in Finder", systemImage: "folder", style: .text) { actions.reveal(entry.id) }
                if working { MaterialCircularProgress(label: "Restoring") }
            }
        }
    }

    private func reportView(_ r: RestoreReport) -> some View {
        let clean = r.failure == nil && r.remaining.isEmpty
        return SystemStatusCard(tone: clean ? .good : (r.failure != nil ? .problem : .attention), symbol: clean ? "checkmark.seal" : "exclamationmark.triangle",
                                title: clean ? "Restored" : (r.failure != nil ? "That did not work" : "Restored, with differences"), message: r.summary, detail: r.remaining.prefix(20).map(\.text))
    }

    private func restoreSelected() {
        guard let selected else { return }
        working = true; report = nil
        Task { @MainActor in
            report = await actions.restore(selected.id)
            working = false
        }
    }
}

/// An entry's leading mark: a snapshot Perch keeps for good (saved by you, or taken before a restore) sits in a tonal circle; the rest are a plain symbol.
private struct HistoryEntryIcon: View {
    let symbol: String
    let pinned: Bool
    @Environment(\.material) private var material

    var body: some View {
        ZStack {
            if pinned { Circle().fill(material.color(SystemPagesMetrics.iconShapeContainer)) }
            if pinned { Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(material.color(SystemPagesMetrics.iconShapeContent)) }
            else { Image(systemName: symbol).font(.system(size: 20)) }       // the item's own icon colour
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }
}

/// One snapshot in the list: a list item that is a member of a roving list (see `MaterialListItem.rovingFocus`). It tells its page when it takes focus, and
/// takes focus when the page asks (the arrow keys), because a row cannot be given focus from outside while the item owns its own focus state.
private struct HistoryRow: View {
    let entry: HistoryModel.Entry
    let isSelected: Bool
    let isStop: Bool
    let pictureFocus: Bool
    @Binding var request: String?
    let onFocus: (String) -> Void
    let choose: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let count = entry.changes?.count
        let supporting = [entry.reasonTitle, entry.note].compactMap { $0 }.joined(separator: " · ")
        let spoken = count.map { $0 == 0 ? "\(supporting). Same as now" : "\(supporting). \($0) different from now" } ?? supporting
        MaterialListItem(headline: entry.date.formatted(date: .abbreviated, time: .shortened), supporting: supporting, isSelected: isSelected, action: choose,
                         forcedState: pictureFocus ? .focus : nil, leading: {
            HistoryEntryIcon(symbol: entry.symbol, pinned: entry.pinned)
        }, trailing: {
            if let count {
                SystemChip(text: count == 0 ? "Same as now" : "\(count) different", systemImage: count == 0 ? "equal.circle" : "arrow.left.arrow.right",
                           tone: SystemPagesMetrics.historyChipTone(differences: count, chosen: isSelected))
            }
        })
        .spokenValue(spoken)
        .rovingFocus($focused, isStop: isStop)
        .onChange(of: focused) { _, now in if now { onFocus(entry.id) } }
        .onChange(of: request) { _, id in if id == entry.id { focused = true; request = nil } }
    }
}
