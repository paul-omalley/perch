import Foundation
import RemapperCore

struct BackupFile: Identifiable, Equatable {
    let url: URL
    let date: Date
    let size: Int
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var isAutomatic: Bool { BackupFiles.isAutomatic(name) }
}

/// A backup file read from disk, with what restoring it would change.
struct BackupInspection {
    let file: URL
    let bundle: PerchBundle
    let preview: RestorePreview
}

/// Backup files: plain `.perch` JSON, kept in a folder the person chooses (by default a Perch folder inside their Google Drive
/// "Apps" folder, next to the other apps' backups). Macros are only ever written when the person gives a passphrase to seal them.
@MainActor
final class BackupService: ObservableObject {
    static let shared = BackupService()

    struct Settings: Codable, Equatable {
        var folderPath: String?
        var automatic = false
        var keep = 14
        /// Seal the macros into backups (by hand and automatic). Needs a passphrase: the one saved in the Keychain, or one typed
        /// for a backup by hand.
        var includeMacros = false

        init() {}
        // Files from before `includeMacros` existed must still load, folder choice and all.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            folderPath = try c.decodeIfPresent(String.self, forKey: .folderPath)
            automatic = try c.decodeIfPresent(Bool.self, forKey: .automatic) ?? false
            keep = try c.decodeIfPresent(Int.self, forKey: .keep) ?? 14
            includeMacros = try c.decodeIfPresent(Bool.self, forKey: .includeMacros) ?? false
        }
    }

    @Published private(set) var settings: Settings
    @Published private(set) var files: [BackupFile] = []
    @Published private(set) var lastError: String?
    /// A passphrase for sealing macros is kept in this Mac's Keychain.
    @Published private(set) var hasSavedPassphrase = false
    private weak var store: SettingsStore?
    /// Told when a backup file has been written (by the button, the daily backup or the API): the file and whether it was automatic.
    var onWritten: ((URL, Bool) -> Void)?
    private var timer: Task<Void, Never>?

    private static var settingsFile: URL { DeviceRegistryStore.folder.appendingPathComponent("sync/backup-settings.json") }

    private init() {
        if let data = try? Data(contentsOf: Self.settingsFile), let s = try? JSONDecoder().decode(Settings.self, from: data) { settings = s }
        else { settings = Settings() }
        hasSavedPassphrase = Keychain.exists(Self.passphraseAccount)       // attributes only: never asks for permission
    }

    // MARK: The passphrase

    private static let passphraseAccount = "backup-passphrase"

    private var savedPassphrase: String? { Keychain.read(Self.passphraseAccount) }

    /// Keep the passphrase in the Keychain so backups (including the daily one) can seal macros without asking. It is never written
    /// to a file or into a backup, and stays on this Mac. The login keychain stays open while you are logged in (even with the screen
    /// locked), so a backup in the small hours can still read it.
    @discardableResult
    func savePassphrase(_ passphrase: String) -> Bool {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let ok = Keychain.write(trimmed, account: Self.passphraseAccount)
        hasSavedPassphrase = ok || hasSavedPassphrase
        return ok
    }

    /// Forget the saved passphrase. Backups made without one leave macros out.
    func forgetPassphrase() {
        Keychain.delete(Self.passphraseAccount)
        hasSavedPassphrase = false
    }

    func setIncludeMacros(_ on: Bool) { var s = settings; s.includeMacros = on; update(s) }

    // MARK: Where they go

    /// `…/GoogleDrive-<account>/My Drive/Apps/Perch` for the Drive account that has an Apps folder, else Documents.
    static var suggestedFolder: URL {
        let fm = FileManager.default
        let storage = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        let drives = ((try? fm.contentsOfDirectory(atPath: storage.path)) ?? []).filter { $0.hasPrefix("GoogleDrive-") }.sorted()
        for drive in drives {
            let apps = storage.appendingPathComponent(drive).appendingPathComponent("My Drive/Apps", isDirectory: true)
            if fm.fileExists(atPath: apps.path) { return apps.appendingPathComponent("Perch", isDirectory: true) }
        }
        return fm.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Perch Backups", isDirectory: true)
    }

    var folder: URL { settings.folderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.suggestedFolder }
    var folderIsDefault: Bool { settings.folderPath == nil }
    var folderExists: Bool { FileManager.default.fileExists(atPath: folder.path) }

    func setFolder(_ url: URL?) { var s = settings; s.folderPath = url?.path; update(s); refresh() }
    func setAutomatic(_ on: Bool) { var s = settings; s.automatic = on; update(s); if on { runAutomaticIfDue() } }
    func setKeep(_ n: Int) { var s = settings; s.keep = max(1, min(n, 365)); update(s) }

    private func update(_ new: Settings) {
        settings = new
        do {
            try FileManager.default.createDirectory(at: Self.settingsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(new).write(to: Self.settingsFile, options: .atomic)
        } catch { Log.info("backup: could not save settings: \(error.localizedDescription)") }
    }

    func attach(_ store: SettingsStore) {
        self.store = store
        refresh()
        runAutomaticIfDue()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3600 * 1_000_000_000)
                self?.runAutomaticIfDue()
            }
        }
    }

    // MARK: Listing

    func refresh() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        files = urls.filter { $0.pathExtension == BackupFiles.fileExtension }.compactMap { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return BackupFile(url: url, date: values?.contentModificationDate ?? .distantPast, size: values?.fileSize ?? 0)
        }.sorted { $0.date > $1.date }
    }

    var lastBackup: Date? { files.first?.date }

    // MARK: Making

    private var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }

    /// Write a backup now. Macros go in only when "include macros" is on and there is a passphrase to seal them with: the one given
    /// for this backup, or else the one saved in the Keychain. With none, they are left out and `lastError` says so.
    @discardableResult
    func backUp(passphrase typed: String? = nil, automatic: Bool = false) throws -> URL {
        guard let store else { throw BackupError.damaged("Perch is not ready yet") }
        let host = Host.current().localizedName ?? "Mac"
        var phrase: String?
        var note: String?
        if settings.includeMacros {
            phrase = [typed, savedPassphrase].compactMap { $0 }.first { !$0.isEmpty }
            if phrase == nil { note = "Macros were left out of that backup because no passphrase is saved. Save one in Backup and Sync." }
        }
        let bundle = try PerchBundle.make(items: PerchItems.current(store: store), macros: PerchItems.keyboardMacros(), passphrase: phrase,
                                          appVersion: appVersion, host: host)
        let data = try bundle.data()
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = BackupFiles.unique(BackupFiles.name(automatic: automatic, date: Date(), host: host)) { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        lastError = note
        refresh()
        onWritten?(url, automatic)
        Log.info("backup: wrote \(url.lastPathComponent) (\(data.count) bytes, \(bundle.items.count) items, macros \(bundle.hasMacros ? "sealed" : "left out"))")
        return url
    }

    /// One automatic backup a day, when switched on. Macros go in only if "include macros" is on and a passphrase is saved in the
    /// Keychain, because nothing can ask for one unattended.
    func runAutomaticIfDue() {
        guard settings.automatic, store != nil else { return }
        let listing = files.map { (name: $0.name, date: $0.date) }
        guard !BackupFiles.hasAutomatic(on: Date(), among: listing) else { return }
        do {
            try backUp(automatic: true)
            let after = files.map { (name: $0.name, date: $0.date) }
            for name in BackupFiles.toDelete(after, keep: settings.keep) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            refresh()
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.info("backup: automatic backup failed: \(error.localizedDescription)")
        }
    }

    // MARK: Restoring

    func inspect(_ url: URL) throws -> BackupInspection {
        guard let store else { throw BackupError.damaged("Perch is not ready yet") }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= PerchBundle.maximumBytes else { throw BackupError.tooLarge }
        let bundle = try PerchBundle.read(try Data(contentsOf: url))
        let preview = BackupRestore.preview(incoming: bundle.items, current: PerchItems.current(store: store),
                                            naming: { id in ConfigHistory.shared.naming(for: DeviceKind(id)) })
        return BackupInspection(file: url, bundle: bundle, preview: preview)
    }

    /// Put a backup onto this Mac. Mice and profiles are saved to history first. Keyboards are set aside, not written.
    /// Whether a backup's sealed macros can be opened without asking: yes if the passphrase saved on this Mac opens them.
    enum MacroAccess: Equatable { case none, openedWithSavedPassphrase, needsPassphrase }

    func macroAccess(for bundle: PerchBundle) -> MacroAccess {
        guard bundle.hasMacros else { return .none }
        if let saved = savedPassphrase, (try? bundle.macros(passphrase: saved)) != nil { return .openedWithSavedPassphrase }
        return .needsPassphrase
    }

    /// Put a backup onto this Mac. Mice and profiles are saved to history first. Keyboards are set aside, not written.
    @discardableResult
    func restore(_ inspection: BackupInspection, passphrase typed: String?) throws -> PerchItems.Applied {
        guard let store else { throw BackupError.damaged("Perch is not ready yet") }
        var macros: [String: MacroBlob] = [:]
        if inspection.bundle.hasMacros {
            // The passphrase typed for this restore first, then the one saved on this Mac.
            for phrase in [typed, savedPassphrase].compactMap({ $0 }) where !phrase.isEmpty {
                if let opened = try? inspection.bundle.macros(passphrase: phrase) { macros = opened; break }
            }
            if macros.isEmpty, let typed, !typed.isEmpty { throw BackupError.wrongPassphrase }     // they typed one, and it was wrong
        }
        let applied = PerchItems.apply(inspection.bundle.items, store: store, source: "the backup of \(inspection.bundle.createdAt.formatted(date: .abbreviated, time: .omitted))", macros: macros)
        Log.info("backup: restored \(inspection.file.lastPathComponent) (settings changed \(applied.settingsChanged), \(applied.keyboardsWaiting.count) keyboards waiting, macros \(macros.isEmpty ? "not included" : "included"))")
        SyncService.shared.configChanged()
        return applied
    }
}
