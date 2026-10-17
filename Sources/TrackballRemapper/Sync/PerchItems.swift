import Foundation
import RemapperCore

/// A keyboard's settings that arrived from a backup or another Mac and are waiting for a decision. Perch never writes to a keyboard
/// by itself: the person applies it (through the verified restore path) or keeps what the keyboard has.
struct PendingKeyboard: Codable, Equatable {
    var state: KeyboardSyncState
    var macros: MacroBlob?
    var source: String
    var date: Date
}

@MainActor
final class PendingKeyboards: ObservableObject {
    static let shared = PendingKeyboards()
    @Published private(set) var items: [String: PendingKeyboard] = [:]

    private var file: URL { DeviceRegistryStore.folder.appendingPathComponent("sync/pending-keyboards.json") }

    private init() {
        guard let data = try? Data(contentsOf: file) else { return }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        items = (try? d.decode([String: PendingKeyboard].self, from: data)) ?? [:]
    }

    func set(_ id: String, _ pending: PendingKeyboard) { items[id] = pending; save() }
    func remove(_ id: String) { if items.removeValue(forKey: id) != nil { save() } }

    private func save() {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try e.encode(items).write(to: file, options: [.atomic])
        } catch { Log.info("sync: could not save the waiting keyboards: \(error.localizedDescription)") }
    }
}

/// What this Mac holds, as the items that backups and sync carry, and putting items from elsewhere onto this Mac.
@MainActor
enum PerchItems {
    static var keyboardKinds: [DeviceKind] { DeviceKind.allCases.filter(\.isKeyboard) }

    /// What the keyboard itself last showed (from its history). Nil if Perch has never read it.
    static func hardwareState(_ kind: DeviceKind) -> KeyboardSyncState? {
        ConfigHistory.shared.store.latest(deviceID: kind.rawValue)?.keyboard.map { KeyboardSyncState(name: kind.title, state: $0) }
    }

    /// Each keyboard's state for sync and backup: the one waiting for a decision if there is one, otherwise its last known state.
    /// A waiting copy counts as "mine" so that not deciding never sends the old state back over the newer one.
    static func keyboardStates() -> [String: KeyboardSyncState] {
        var out: [String: KeyboardSyncState] = [:]
        for kind in keyboardKinds {
            if let pending = PendingKeyboards.shared.items[kind.rawValue] { out[kind.rawValue] = pending.state }
            else if let state = hardwareState(kind) { out[kind.rawValue] = state }
        }
        for (id, pending) in PendingKeyboards.shared.items where out[id] == nil { out[id] = pending.state }
        return out
    }

    static func current(store: SettingsStore) -> [String: JSONValue] {
        SyncItems.items(config: store.config, registry: DeviceCatalog.shared.snapshot().entries, keyboards: keyboardStates())
    }

    /// Each keyboard's macros as last read. Only ever written to a backup that is sealed with a passphrase.
    static func keyboardMacros() -> [String: MacroBlob] {
        var out: [String: MacroBlob] = [:]
        for kind in keyboardKinds {
            if let pending = PendingKeyboards.shared.items[kind.rawValue], let m = pending.macros { out[kind.rawValue] = m; continue }
            if let s = ConfigHistory.shared.store.latest(deviceID: kind.rawValue)?.keyboard, let data = s.macros, !data.isEmpty {
                out[kind.rawValue] = MacroBlob(count: s.macroCount, data: data)
            }
        }
        return out
    }

    // MARK: Safety copies

    private static var safetyFolder: URL { DeviceRegistryStore.folder.appendingPathComponent("safety", isDirectory: true) }

    /// A whole copy of the settings, kept before anything from a backup or another Mac is applied, so it can always be put back.
    /// History only covers each device's own settings; this also covers the shared ones (effects, scroll, pointer speed).
    static func saveSafetyCopy(of config: AppConfig, label: String) -> URL? {
        let fm = FileManager.default
        let f = DateFormatter(); f.locale = Locale(identifier: "en_AU_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        do {
            try fm.createDirectory(at: safetyFolder, withIntermediateDirectories: true)
            let url = safetyFolder.appendingPathComponent("config-before-\(label)-\(f.string(from: Date())).json")
            try ConfigStore.encode(config).write(to: url, options: .atomic)
            let all = ((try? fm.contentsOfDirectory(at: safetyFolder, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix("config-before-") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            for old in all.dropFirst(10) { try? fm.removeItem(at: old) }          // the newest ten stay
            return url
        } catch {
            Log.info("safety copy: could not save: \(error.localizedDescription)")
            return nil
        }
    }

    /// Put the settings back the way a safety copy had them.
    @discardableResult
    static func undo(_ url: URL, store: SettingsStore) -> Bool {
        guard let data = try? Data(contentsOf: url), let config = try? ConfigStore.decode(data) else { return false }
        store.config = config
        SyncService.shared.configChanged()
        return true
    }

    struct Applied: Equatable {
        /// The copy of the settings taken just before, if it could be saved.
        var safetyCopy: URL?
        var settingsChanged = false
        var names = 0
        var keyboardsWaiting: [String] = []
        var isEmpty: Bool { !settingsChanged && names == 0 && keyboardsWaiting.isEmpty }
    }

    /// Put items from a backup or another Mac onto this Mac. Mouse settings and profiles are saved to history first, so it can be
    /// undone. Keyboards are only set aside for a decision.
    @discardableResult
    static func apply(_ items: [String: JSONValue], store: SettingsStore, source: String, macros: [String: MacroBlob] = [:]) -> Applied {
        var applied = Applied()
        ConfigHistory.shared.recordMice(reason: .beforeRestore)
        applied.safetyCopy = saveSafetyCopy(of: store.config, label: source.hasPrefix("the backup") ? "restore" : "sync")

        var config = store.config
        SyncItems.apply(items, to: &config)
        if config != store.config { store.config = config; applied.settingsChanged = true }

        for (id, remote) in SyncItems.registry(from: items).sorted(by: { $0.key < $1.key }) {
            let kind = DeviceKind(id)
            guard let local = DeviceCatalog.shared.traits(for: kind), local.name != remote.name || local.maker != remote.maker || local.buttonNames != remote.buttonNames else { continue }
            store.update(kind) { $0.name = remote.name; $0.maker = remote.maker; $0.buttonNames = remote.buttonNames }
            applied.names += 1
        }

        for (id, remote) in SyncItems.keyboards(from: items).sorted(by: { $0.key < $1.key }) {
            let kind = DeviceKind(id)
            let hardware = hardwareState(kind)
            if remote == hardware, macros[id] == nil { PendingKeyboards.shared.remove(id); continue }
            let existing = PendingKeyboards.shared.items[id]
            if existing?.state == remote, macros[id] == nil { continue }
            PendingKeyboards.shared.set(id, PendingKeyboard(state: remote, macros: macros[id] ?? existing?.macros, source: source, date: Date()))
            applied.keyboardsWaiting.append(id)
        }
        return applied
    }
}

extension JSONValue {
    /// A short, single-line look at a value for a list of conflicts. Macro text never appears (it never travels).
    func briefly(_ limit: Int = 100) -> String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        let text = (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "?"
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }
}
