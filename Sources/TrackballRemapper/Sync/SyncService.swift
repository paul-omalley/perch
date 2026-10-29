import AppKit
import Foundation
import RemapperCore

/// Where the synced copy lives and who is asking. The password is not here: it is in the Keychain.
struct SyncSettings: Codable, Equatable {
    var enabled = false
    /// The folder on the WebDAV server, for example `https://sync.example.com/perch-sync`.
    var folder = ""
    var username = ""
    /// Extra request headers, one `Name: value` per line, for a proxy in front of the server.
    var headers = ""
    /// Whether the server refuses a write over a copy that changed (found by "Test connection").
    var conditionalWrites = true
    /// Names this Mac in the synced copy. Made once.
    var hostID = UUID().uuidString
}

/// The saved password exists but macOS did not let Perch read it (the permission prompt was declined).
struct KeychainBlocked: LocalizedError {
    var errorDescription: String? { "Perch is not allowed to read the saved password. Press Sync now and choose Always Allow when macOS asks." }
}

enum SyncStatus: Equatable {
    case off
    case idle
    case syncing
    case upToDate(Date)
    case failed(String)
    /// This Mac has never synced and a copy already exists: someone has to choose.
    case needsChoice
    /// The same item changed on both Macs.
    case conflicts
}

/// Keeps this Mac's settings in step with a synced copy on the person's own WebDAV server. See `SyncEngine` for the rules: it
/// reads before it writes, never overwrites a copy it has not read, merges item by item, and asks about real conflicts.
@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()

    @Published private(set) var settings: SyncSettings
    @Published private(set) var status: SyncStatus = .off
    @Published private(set) var lastSynced: Date?
    /// What the last round did, in a sentence.
    @Published private(set) var detail: String?
    @Published private(set) var firstSync: (local: Int, remote: SyncSummary)?
    @Published private(set) var conflicts: [SyncConflict] = []

    private weak var store: SettingsStore?
    private var base: SyncBase?
    private var running = false
    private var runAgain = false
    private var failures = 0
    private var blockedUntil: Date?
    private var applying = false
    /// The answer to "which copy?" kept until the first round completes, so a conflict part-way through never asks it twice.
    private var firstChoice: FirstSyncChoice?
    private var debounce: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?

    private static var folder: URL { DeviceRegistryStore.folder.appendingPathComponent("sync", isDirectory: true) }
    private static var settingsFile: URL { folder.appendingPathComponent("settings.json") }
    private static var baseFile: URL { folder.appendingPathComponent("base.json") }
    private static let passwordAccount = "sync-webdav"

    /// False for test, demo and scratch runs: they never read the saved sync settings or reach the server (see `SyncGuard`).
    let allowed = SyncGuard.isAllowed(environment: ProcessInfo.processInfo.environment, arguments: CommandLine.arguments)

    private init() {
        if !allowed {
            settings = SyncSettings()
            status = .off
            Log.info("sync: off for this run (a test, demo or scratch run never syncs)")
            return
        }
        if let data = try? Data(contentsOf: Self.settingsFile), let s = try? JSONDecoder().decode(SyncSettings.self, from: data) { settings = s }
        else { settings = SyncSettings() }
        if let data = try? Data(contentsOf: Self.baseFile) {
            let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
            base = try? d.decode(SyncBase.self, from: data)
            lastSynced = base?.syncedAt
        }
        status = settings.enabled ? (lastSynced.map(SyncStatus.upToDate) ?? .idle) : .off
    }

    var hostName: String { Host.current().localizedName ?? "this Mac" }
    /// Whether a password is saved (from the item's attributes: this never asks for permission, so it is safe to call while drawing a page).
    var hasSavedPassword: Bool { Keychain.exists(Self.passwordAccount) }
    var isConfigured: Bool { !settings.folder.isEmpty && !settings.username.isEmpty && (hasSavedPassword || ProcessInfo.processInfo.environment["PERCH_SYNC_PASSWORD"] != nil) }

    // MARK: Settings

    /// The password: the Keychain's, or `PERCH_SYNC_PASSWORD` for tests that must not touch it.
    func password() -> String? {
        if let env = ProcessInfo.processInfo.environment["PERCH_SYNC_PASSWORD"], !env.isEmpty { return env }
        return Keychain.read(Self.passwordAccount)
    }

    /// The address, login and (if given) password the person entered. The password is only changed when one is given.
    func saveConnection(folder: String, username: String, headers: String, password newPassword: String?, conditionalWrites: Bool) {
        var s = settings
        s.folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        s.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        s.headers = headers
        s.conditionalWrites = conditionalWrites
        if allowed, let newPassword, !newPassword.isEmpty { Keychain.write(newPassword, account: Self.passwordAccount) }
        update(s)
    }

    func setEnabled(_ on: Bool, runNow: Bool = true) {
        var s = settings; s.enabled = on
        update(s)
        if on {
            status = lastSynced.map(SyncStatus.upToDate) ?? .idle
            if runNow { Task { await syncNow() }; startBackground() }
        }
        else { status = .off; stopBackground(); firstSync = nil; conflicts = [] }
    }

    /// Forget the server, the password and the record of what was last agreed. The synced copy on the server is left alone.
    func disconnect() {
        guard allowed else { return }
        Keychain.delete(Self.passwordAccount)
        var s = settings; s.enabled = false; s.folder = ""; s.username = ""; s.headers = ""
        update(s)
        base = nil; lastSynced = nil; detail = nil; firstSync = nil; conflicts = []; firstChoice = nil
        try? FileManager.default.removeItem(at: Self.baseFile)
        stopBackground()
        status = .off
    }

    private func update(_ new: SyncSettings) {
        settings = new
        guard allowed else { return }
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(new).write(to: Self.settingsFile, options: .atomic)
        } catch { Log.info("sync: could not save settings: \(error.localizedDescription)") }
    }

    // MARK: The server

    private func client(address: String? = nil, user: String? = nil, password: String? = nil, headers: String? = nil) throws -> WebDAVClient {
        guard let url = URL(string: (address ?? settings.folder).trimmingCharacters(in: .whitespaces)), url.scheme != nil, url.host != nil else { throw WebDAVError.badAddress }
        let config = WebDAVConfig(folder: url, username: user ?? settings.username, password: password ?? self.password() ?? "",
                                  headers: WebDAVConfig.parseHeaders(headers ?? settings.headers))
        return try WebDAVClient(config: config)
    }

    /// Try the address and login the person typed, before saving anything.
    func test(address: String, user: String, password typed: String, headers: String) async -> WebDAVClient.TestReport {
        let pass = typed.isEmpty ? (self.password() ?? "") : typed
        do { return await (try client(address: address, user: user, password: pass, headers: headers)).test(createFolder: true) }
        catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return WebDAVClient.TestReport(steps: [], ok: false, supportsConditionalWrites: false, folderWasMissing: false, summary: message, diagnostics: message)
        }
    }

    // MARK: Syncing

    func attach(_ store: SettingsStore) {
        guard allowed else { return }
        self.store = store
        if settings.enabled { startBackground(); schedule(after: 6) }
    }

    /// Called after any settings edit: sent a little after the last one, not on every slider tick.
    func configChanged() {
        guard allowed, settings.enabled, !applying else { return }
        schedule(after: 25)
    }

    private func schedule(after seconds: TimeInterval) {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.syncNow(manual: false)
        }
    }

    private func startBackground() {
        guard poll == nil else { return }
        // A conditional request every few minutes: an unchanged copy costs next to nothing.
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5 * 60 * 1_000_000_000)
                await self?.syncNow(manual: false)
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule(after: 8) }
        }
    }

    private func stopBackground() {
        poll?.cancel(); poll = nil
        debounce?.cancel(); debounce = nil
        if let o = wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(o); wakeObserver = nil }
    }

    /// One round. Automatic rounds hold back after a failure (1 minute, doubling to 30); a person's click never does.
    func syncNow(manual: Bool = true, choice: FirstSyncChoice? = nil, resolutions: [String: SyncChoice] = [:]) async {
        guard allowed, settings.enabled, let store else { return }
        if !manual, let until = blockedUntil, Date() < until { return }
        if running { runAgain = true; return }
        running = true; status = .syncing
        defer { running = false }
        do {
            if password() == nil { throw hasSavedPassword ? KeychainBlocked() as Error : WebDAVError.unauthorized }
            let engine = SyncEngine(client: try client(), hostID: settings.hostID, hostName: hostName, conditionalWrites: settings.conditionalWrites)
            let local = PerchItems.current(store: store)
            if let choice { firstChoice = choice }
            let result = try await engine.sync(local: local, base: base, choice: choice ?? firstChoice, resolutions: resolutions)
            try finish(result, local: local, store: store)
            failures = 0; blockedUntil = nil
        } catch let blocked as KeychainBlocked {
            // Asking again would only repeat the permission prompt. Wait for the person: Sync now tries again at once.
            blockedUntil = .distantFuture
            status = .failed(blocked.localizedDescription)
            detail = nil
            Log.info("sync: the Keychain refused the saved password; automatic tries are paused until you press Sync now")
        } catch {
            failures += 1
            let wait = min(1800.0, 60.0 * pow(2.0, Double(failures - 1)))
            blockedUntil = Date().addingTimeInterval(wait)
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Log.info("sync: failed (\(message)); next automatic try in \(Int(wait)) s")
            status = .failed(message)
            detail = nil
        }
        if runAgain { runAgain = false; schedule(after: 3) }
    }

    private func finish(_ result: SyncResult, local: [String: JSONValue], store: SettingsStore) throws {
        switch result.kind {
        case .needsChoice(let l, let r):
            firstSync = (l, r); conflicts = []; status = .needsChoice
            return
        case .conflicts(let list):
            conflicts = list; firstSync = nil; status = .conflicts
            return
        default: break
        }
        firstSync = nil; conflicts = []
        var applied = PerchItems.Applied()
        if result.items != local {
            applying = true
            applied = PerchItems.apply(result.items, store: store, source: "the synced copy")
            DispatchQueue.main.async { [weak self] in self?.applying = false }
        }
        base = result.base
        firstChoice = nil
        saveBase()
        let when = result.base?.syncedAt ?? Date()
        lastSynced = when
        status = .upToDate(when)
        detail = Self.sentence(for: result, applied: applied)
        if let detail, !(result.kind == .upToDate) { Log.info("sync: \(detail)") }
        if !applied.isEmpty {
            if let copy = applied.safetyCopy, applied.settingsChanged {
                ToastCenter.shared.show("Synced: \(detail ?? "settings updated")", symbol: "arrow.triangle.2.circlepath", actionTitle: "Undo") {
                    if PerchItems.undo(copy, store: store) { ToastCenter.shared.show("Put back the way it was", symbol: "arrow.uturn.backward") }
                }
            } else { ToastCenter.shared.show("Synced: \(detail ?? "settings updated")", symbol: "arrow.triangle.2.circlepath") }
        }
    }

    private static func sentence(for result: SyncResult, applied: PerchItems.Applied) -> String {
        func n(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }
        var parts: [String] = []
        switch result.kind {
        case .upToDate: return "Already up to date."
        case .created: return "Started the synced copy from this Mac (\(n(result.sent.count, "item")))."
        case .pushed: parts.append("sent \(n(result.sent.count, "change"))")
        case .pulled: parts.append("received \(n(result.fromRemote.count, "change"))")
        case .merged: parts.append("sent \(n(result.sent.count, "change")) and received \(n(result.fromRemote.count, "change"))")
        default: break
        }
        if !applied.keyboardsWaiting.isEmpty { parts.append("\(n(applied.keyboardsWaiting.count, "keyboard")) waiting for you to apply") }
        let text = parts.joined(separator: ", ")
        return text.isEmpty ? "Done." : text.prefix(1).uppercased() + text.dropFirst() + "."
    }

    private func saveBase() {
        guard allowed, let base else { return }
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try e.encode(base).write(to: Self.baseFile, options: .atomic)
        } catch { Log.info("sync: could not save the sync record: \(error.localizedDescription)") }
    }

    // MARK: Decisions

    func chooseFirst(_ choice: FirstSyncChoice) { Task { await syncNow(choice: choice) } }

    func resolve(_ choices: [String: SyncChoice]) { Task { await syncNow(resolutions: choices) } }

    // MARK: Keyboards that arrived

    /// Write a waiting keyboard to the keyboard itself, through the same read-back-verified path History uses.
    func applyWaiting(_ id: String) async -> RestoreReport {
        let kind = DeviceKind(id)
        guard let pending = PendingKeyboards.shared.items[id] else { return RestoreReport(failure: "Nothing is waiting for that keyboard.") }
        let state = pending.state.state(macros: pending.macros?.data, macroCount: pending.macros?.count ?? 0)
        let snapshot = DeviceSnapshot(deviceID: id, deviceName: pending.state.name, reason: .manual, keyboard: state)
        let report = await ConfigHistory.shared.restore(snapshot, kind: kind)
        if report.failure == nil, report.remaining.isEmpty {
            PendingKeyboards.shared.remove(id)
            if let board = KeyboardService.shared.board(for: kind) { ConfigHistory.shared.recordKeyboard(board, reason: .afterChange, force: true) }
            schedule(after: 5)
        }
        return report
    }

    /// Keep what the keyboard has, and let that be what syncs.
    func keepKeyboard(_ id: String) {
        PendingKeyboards.shared.remove(id)
        schedule(after: 5)
    }
}
