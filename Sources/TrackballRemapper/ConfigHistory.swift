import Foundation
import RemapperCore

/// What a restore did: how many things it changed, and whatever still differs afterwards.
struct RestoreReport {
    var changed = 0
    var remaining: [SnapshotChange] = []
    var notes: [String] = []
    var failure: String?

    var summary: String {
        if let failure { return failure }
        let head = changed == 0 ? "Nothing needed changing." : "Restored \(changed) \(changed == 1 ? "change" : "changes")."
        if remaining.isEmpty { return head + " Read back from the device: it matches." + (notes.isEmpty ? "" : " " + notes.joined(separator: " ")) }
        return head + " \(remaining.count) \(remaining.count == 1 ? "difference remains" : "differences remain") after reading it back."
    }
}

/// Every device's history: snapshots taken when Perch starts, before the first change of a session, and shortly after
/// changes stop, plus the ones the person saves. Kept in plain JSON files under Application Support, never sent anywhere.
@MainActor
final class ConfigHistory: ObservableObject {
    static let shared = ConfigHistory()

    let store = SnapshotStore(directory: DeviceRegistryStore.folder.appendingPathComponent("history", isDirectory: true))
    /// Bumps whenever a snapshot is added or removed, so pages redraw.
    @Published private(set) var revision = 0

    private weak var settings: SettingsStore?
    private var mouseWork: DispatchWorkItem?

    func attach(_ settings: SettingsStore) { self.settings = settings }

    private func changed() { revision += 1 }

    // MARK: Looking at the history

    func snapshots(for kind: DeviceKind) -> [DeviceSnapshot] { _ = revision; return store.list(deviceID: kind.rawValue) }

    /// The device as it is right now, for comparing with a snapshot. Nil if it cannot be read (an unplugged keyboard).
    func current(for kind: DeviceKind) -> DeviceSnapshot? {
        if kind.isKeyboard {
            guard let board = KeyboardService.shared.board(for: kind), let state = board.currentState() else { return nil }
            return DeviceSnapshot(deviceID: kind.rawValue, deviceName: kind.title, reason: .manual, keyboard: state)
        }
        guard let config = settings?.config else { return nil }
        return DeviceSnapshot(deviceID: kind.rawValue, deviceName: kind.title, reason: .manual, mouse: MouseState(config: config, device: kind))
    }

    func naming(for kind: DeviceKind) -> SnapshotDiff.Naming {
        let board = kind.isKeyboard ? KeyboardService.shared.board(for: kind) : nil
        let definition = board?.definition ?? kind.traits.flatMap { KeyboardDefinitions.load(vendorID: $0.vendorID, productID: $0.productID) }
        let menuTitles = Dictionary((definition?.menus.flatMap(\.controls) ?? []).compactMap { c in c.address.map { ($0.name, c.label) } }, uniquingKeysWith: { first, _ in first })
        let layout = kind.isKeyboard ? nil : DeviceLayout.layout(for: kind)
        return SnapshotDiff.Naming(customKeycodes: (definition?.customKeycodes ?? []).map { $0.shortName ?? $0.name }, menuTitles: menuTitles,
                                   trigger: { trigger in layout?.controls.first { $0.trigger == trigger }?.name ?? SnapshotDiff.defaultTriggerName(trigger) })
    }

    // MARK: Taking snapshots

    @discardableResult
    func record(_ snapshot: DeviceSnapshot, force: Bool = false) -> URL? {
        do {
            let url = try store.record(snapshot, skipIfUnchanged: !force)
            store.prune(deviceID: snapshot.deviceID)
            if url != nil { changed() }
            return url ?? store.list(deviceID: snapshot.deviceID).first.map { store.url(deviceID: snapshot.deviceID, id: $0.id) }
        } catch {
            Log.info("history: could not save a snapshot for \(snapshot.deviceID): \(error.localizedDescription)")
            return nil
        }
    }

    @discardableResult
    func recordKeyboard(_ board: KeyboardBoard, reason: DeviceSnapshot.Reason, note: String? = nil, force: Bool = false) -> URL? {
        guard let state = board.currentState() else { return nil }
        return record(DeviceSnapshot(deviceID: board.kind.rawValue, deviceName: board.kind.title, reason: reason, note: note, keyboard: state), force: force)
    }

    /// Every mouse that has something configured. Quiet when nothing differs from its latest snapshot.
    func recordMice(reason: DeviceSnapshot.Reason) {
        guard let config = settings?.config else { return }
        for kind in DeviceKind.allCases where !kind.isKeyboard {
            let state = MouseState(config: config, device: kind)
            guard state.settings != nil || state.overrides != nil || !state.profiles.isEmpty else { continue }
            record(DeviceSnapshot(deviceID: kind.rawValue, deviceName: kind.title, reason: reason, mouse: state))
        }
    }

    /// Called after any settings change: a snapshot of the result is taken a little after the last edit.
    func configChanged() {
        mouseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.recordMice(reason: .afterChange) } }
        mouseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    func saveByHand(_ kind: DeviceKind, note: String?) {
        guard var snapshot = current(for: kind) else { return }
        snapshot.reason = .manual; snapshot.note = (note?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 }
        record(snapshot, force: true)
    }

    func delete(_ snapshot: DeviceSnapshot) { store.delete(deviceID: snapshot.deviceID, id: snapshot.id); changed() }

    // MARK: Restoring

    /// Put a device back the way a snapshot had it. The current state is saved first, so the restore can be undone.
    func restore(_ snapshot: DeviceSnapshot, kind: DeviceKind) async -> RestoreReport {
        if kind.isKeyboard {
            guard let board = KeyboardService.shared.board(for: kind) else {
                return RestoreReport(failure: "Plug the keyboard in by cable first: it has to be connected to be restored.")
            }
            guard let target = snapshot.keyboard else { return RestoreReport(failure: "That snapshot has no keyboard settings.") }
            recordKeyboard(board, reason: .beforeRestore, note: "Before restoring \(snapshot.date.formatted(date: .abbreviated, time: .shortened))", force: true)
            return await board.restore(to: target)
        }
        guard let settings, let target = snapshot.mouse else { return RestoreReport(failure: "That snapshot has no mouse settings.") }
        if let now = current(for: kind) { record(DeviceSnapshot(deviceID: kind.rawValue, deviceName: kind.title, reason: .beforeRestore, mouse: now.mouse), force: true) }
        let before = MouseState(config: settings.config, device: kind)
        var config = settings.config
        target.apply(to: &config, device: kind)
        settings.config = config
        let after = MouseState(config: settings.config, device: kind)
        let leftovers = after == target ? [] : SnapshotDiff.between(DeviceSnapshot(deviceID: kind.rawValue, deviceName: "", reason: .manual, mouse: after),
                                                                       DeviceSnapshot(deviceID: kind.rawValue, deviceName: "", reason: .manual, mouse: target))
        let count = SnapshotDiff.between(DeviceSnapshot(deviceID: kind.rawValue, deviceName: "", reason: .manual, mouse: before),
                                         DeviceSnapshot(deviceID: kind.rawValue, deviceName: "", reason: .manual, mouse: target), naming: naming(for: kind)).count
        return RestoreReport(changed: count, remaining: leftovers, notes: ["Perch applies these to the device as it connects, and now."])
    }
}
