import AppKit
import RemapperCore
import SwiftUI

/// A device's history: every snapshot Perch has kept, what each differs by from how the device is now, and a way back.
struct HistoryPage: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @ObservedObject private var history = ConfigHistory.shared
    @ObservedObject private var service = KeyboardService.shared
    @State private var selectedID: String?
    @State private var report: RestoreReport?
    @State private var working = false
    @State private var confirming = false

    private var snapshots: [DeviceSnapshot] { history.snapshots(for: kind) }
    private var selected: DeviceSnapshot? { snapshots.first { $0.id == selectedID } }
    private var current: DeviceSnapshot? { _ = service.boards.count; return history.current(for: kind) }

    /// What a snapshot differs by from the device as it is now (older state to the current one).
    private func changes(from snapshot: DeviceSnapshot) -> [SnapshotChange] {
        guard let now = current else { return [] }
        return SnapshotDiff.between(now, snapshot, naming: history.naming(for: kind))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("History").perchFont(.title2, .bold)
                    Spacer()
                    Button("Save a Snapshot…") { saveByHand() }.disabled(current == nil)
                }
                Text("Perch keeps a copy of \(kind.title)'s settings when it starts, before your first change and after you stop changing things. Pick one to see what is different from now, and put it back if you want. Everything stays on this Mac.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
                if snapshots.isEmpty {
                    Label("Nothing has been saved yet. The first snapshot appears a few seconds after \(kind.title) connects.", systemImage: "clock.arrow.circlepath")
                        .foregroundStyle(.perchSecondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(snapshots) { snapshot in
                            row(snapshot)
                            if snapshot.id != snapshots.last?.id { Divider() }
                        }
                    }
                    .perchCardSurface()
                }
                if let selected { detail(selected) }
                if let report { reportView(report) }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        .confirmationDialog("Put \(kind.title) back the way it was?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Restore", role: .destructive) { restoreSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Perch saves how it is now first, so you can undo this from here. It then reads everything back from the device to check.")
        }
    }

    private func row(_ snapshot: DeviceSnapshot) -> some View {
        let count = current == nil ? nil : changes(from: snapshot).count
        return Button { selectedID = selectedID == snapshot.id ? nil : snapshot.id; report = nil } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol(snapshot.reason)).frame(width: 22).foregroundStyle(snapshot.reason.isPinned ? Color.material(PerchRoles.accent) : .perchSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.date.formatted(date: .abbreviated, time: .shortened)).fontWeight(.medium)
                    Text([snapshot.reason.title, snapshot.note].compactMap { $0 }.joined(separator: " · ")).perchFont(.caption).foregroundStyle(.perchSecondary)
                }
                Spacer()
                if let count { Text(count == 0 ? "Same as now" : "\(count) different").perchFont(.caption).foregroundStyle(.perchSecondary) }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(snapshot.id == selectedID ? Color.material(PerchRoles.accent).opacity(0.12) : .clear)
            .contentShape(Rectangle())
        }
        .perchPress(radius: 0, scale: false)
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

    private func detail(_ snapshot: DeviceSnapshot) -> some View {
        let list = changes(from: snapshot)
        let grouped = Dictionary(grouping: list, by: \.area)
        return VStack(alignment: .leading, spacing: 10) {
            Text(snapshot.date.formatted(date: .complete, time: .shortened)).perchFont(.headline)
            if current == nil {
                Text(kind.isKeyboard ? "Plug the keyboard in by cable to compare this with how it is now and to restore it." : "Nothing to compare with yet.")
                    .foregroundStyle(.perchSecondary)
            } else if list.isEmpty {
                Text("Exactly how \(kind.title) is now.").foregroundStyle(.perchSecondary)
            } else {
                Text("Restoring this would change:").foregroundStyle(.perchSecondary)
                ForEach(grouped.keys.sorted(), id: \.self) { area in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(area).perchFont(.caption).foregroundStyle(.perchSecondary)
                        ForEach((grouped[area] ?? []).prefix(60)) { Text($0.text).font(.callout) }
                        if (grouped[area]?.count ?? 0) > 60 { Text("and \((grouped[area]?.count ?? 0) - 60) more").perchFont(.caption).foregroundStyle(.perchSecondary) }
                    }
                }
            }
            HStack {
                Button("Restore This…") { confirming = true }.disabled(working || current == nil || list.isEmpty)
                Button("Delete", role: .destructive) { history.delete(snapshot); selectedID = nil }.disabled(working)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([history.store.url(deviceID: snapshot.deviceID, id: snapshot.id)]) }
                if working { ProgressView().controlSize(.small) }
            }
        }
        .padding(14)
        .perchCardSurface()
    }

    private func reportView(_ r: RestoreReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(r.summary, systemImage: r.failure == nil && r.remaining.isEmpty ? "checkmark.seal" : "exclamationmark.triangle")
                .foregroundStyle(r.failure == nil && r.remaining.isEmpty ? Color.green : Color.orange)
            ForEach(r.remaining.prefix(20)) { Text($0.text).font(.callout).foregroundStyle(.perchSecondary) }
        }
    }

    private func restoreSelected() {
        guard let selected else { return }
        working = true; report = nil
        Task { @MainActor in
            report = await history.restore(selected, kind: kind)
            working = false
        }
    }

    private func saveByHand() {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "A name for it, if you like"
        let alert = NSAlert()
        alert.messageText = "Save a snapshot of \(kind.title)?"
        alert.informativeText = "It is kept until you delete it."
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        history.saveByHand(kind, note: field.stringValue)
    }
}
