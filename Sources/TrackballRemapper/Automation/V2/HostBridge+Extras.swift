import AppKit
import AVFoundation
import Combine
import IOKit.hid
import RemapperCore

/// The Mac app's side of the extras area (docs/cli-api-v2.md section 9.1): what `ExtrasHost` needs, answered by the services the pages use (`SettingsStore`,
/// `KeepAwakeService`, `BackupService`, `SyncService`, `ConfigHistory`, `HealthService`, `MirrorService`, `ZoomToolsService`). Edits go through the same store and the same
/// Undo as the pages. Events for what happens in the app (a Home edit, a sync state, a backup file written) are raised here whoever caused them.
final class MacExtrasHost: ExtrasHost {
    private unowned let bridge: HostBridge
    private let lock = NSLock()
    private var applyingHome = 0
    private var lastHome: [String] = []
    private var lastSyncState = ""
    private var cancellables: Set<AnyCancellable> = []

    init(bridge: HostBridge) { self.bridge = bridge }

    private var store: SettingsStore { bridge.store }
    private func main<T>(_ work: @escaping @MainActor () -> T) -> T? { bridge.onMain { MainActor.assumeIsolated { work() } } }
    private static let busy = Failure(.busy, "Perch's main thread did not answer in time.", hint: "Try again in a moment.")

    var unavailable: [String: String] { [:] }

    // MARK: Events

    @MainActor
    func start() {
        lastHome = store.config.home.quickActions
        store.$config.sink { [weak self] new in self?.homeWillChange(new.home.quickActions) }.store(in: &cancellables)
        lastSyncState = Self.state(of: SyncService.shared)
        SyncService.shared.$status.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.syncMoved() }
        }.store(in: &cancellables)
        BackupService.shared.onWritten = { [weak self] url, automatic in self?.backupWritten(url, automatic) }
    }

    private func homeWillChange(_ now: [String]) {
        lock.lock(); let before = lastHome; lastHome = now; let quiet = applyingHome > 0; lock.unlock()
        guard !quiet, before != now else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let s = self.bridge.services else { return }
            s.events.publish("home.changed", ["ids": .array(now.map { .string($0) }), "revision": .string(s.revision.current), "source": "ui"])
        }
    }

    @MainActor
    private func syncMoved() {
        let state = Self.state(of: SyncService.shared)
        guard state != lastSyncState else { return }
        lastSyncState = state
        var d: [String: JSONValue] = ["state": .string(state)]
        if let t = SyncService.shared.lastSynced, let s = bridge.services { d["lastSynced"] = .string(s.clock.iso(t)) }
        if let detail = SyncService.shared.detail, !detail.isEmpty { d["detail"] = .string(SecretFilter.redact(detail).text) }
        bridge.services?.events.publish("sync.changed", .object(d))
    }

    private func backupWritten(_ url: URL, _ automatic: Bool) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let name = url.lastPathComponent
        bridge.services?.events.publish("backup.created", ["id": .string(name), "name": .string(name), "size": .num(size), "automatic": .bool(automatic), "source": .string(automatic ? "automatic" : bridge.currentSource)])
    }

    @MainActor
    static func state(of s: SyncService) -> String {
        if !s.settings.enabled { return "off" }
        switch s.status {
        case .off: return "off"
        case .idle, .upToDate: return "idle"
        case .syncing: return "syncing"
        case .failed: return "error"
        case .needsChoice: return "needs-choice"
        case .conflicts: return "conflicts"
        }
    }

    // MARK: Keep Awake

    func keepAwakeStatus() -> KeepAwakeStatusInfo {
        main {
            let s = KeepAwakeService.shared
            return KeepAwakeStatusInfo(on: s.isOn, mode: s.isOn ? s.modeWord : nil, reason: s.reason, endsAt: s.endsAt, defaultMinutes: self.store.config.keepAwake.defaultMinutes)
        } ?? KeepAwakeStatusInfo(on: false)
    }

    func keepAwakeSchedules() -> [KeepAwakeSchedule] { main { self.store.config.keepAwake.schedules } ?? [] }

    func editKeepAwakeSchedules(source: String, undo: String?, _ change: @escaping ([KeepAwakeSchedule]) -> [KeepAwakeSchedule]?) -> ExtrasEdit {
        main {
            guard let new = change(self.store.config.keepAwake.schedules) else { return ExtrasEdit.declined }
            let (previous, _) = self.bridge.swapSource(source)
            defer { _ = self.bridge.swapSource(previous) }
            if let undo {
                self.store.undoable(undo) { config in
                    let u = ConfigUndo.capture([.keepAwakeSchedules], from: config)
                    config.keepAwake.schedules = new
                    return u
                }
            } else { self.store.config.keepAwake.schedules = new }
            return .applied
        } ?? .timedOut
    }

    // MARK: Backup

    func backupSettings() -> BackupSettingsInfo {
        main {
            let b = BackupService.shared
            return BackupSettingsInfo(path: b.folder.path, isDefault: b.folderIsDefault, exists: b.folderExists, automatic: b.settings.automatic, keep: b.settings.keep,
                                      includeMacros: b.settings.includeMacros, hasSavedPassphrase: b.hasSavedPassphrase)
        } ?? BackupSettingsInfo(path: "", isDefault: true, exists: false, automatic: false, keep: 14, includeMacros: false, hasSavedPassphrase: false)
    }

    func backupFiles() -> [BackupFileInfo] {
        main { BackupService.shared.refresh(); return BackupService.shared.files.map { BackupFileInfo(name: $0.name, date: $0.date, size: $0.size, automatic: $0.isAutomatic) } } ?? []
    }

    func backupInspect(name: String) -> Result<BackupInspectInfo, Failure> {
        main { () -> Result<BackupInspectInfo, Failure> in
            guard let file = BackupService.shared.files.first(where: { $0.name == name }) else { return .failure(.notFound(kind: "backup", ref: name)) }
            do {
                let i = try BackupService.shared.inspect(file.url)
                let access = BackupService.shared.macroAccess(for: i.bundle)
                let macros = access == .none ? "none" : (access == .openedWithSavedPassphrase ? "sealed-openable" : "sealed-needs-passphrase")
                let changes = i.preview.entries.map { e in
                    BackupChange(item: SyncItems.title(e.key, deviceName: { DeviceKind($0).title }), kind: e.kind.rawValue, details: e.details.map { "\($0.area): \($0.text)" })
                }
                return .success(BackupInspectInfo(createdAt: i.bundle.createdAt, host: i.bundle.host, appVersion: i.bundle.appVersion, itemCount: i.bundle.items.count, macros: macros, changes: changes))
            } catch { return .failure(Failure(.validationFailed, (error as? LocalizedError)?.errorDescription ?? "That backup could not be read.")) }
        } ?? .failure(Self.busy)
    }

    func backupCreate(done: @escaping (Result<BackupCreatedInfo, Failure>) -> Void) {
        let source = bridge.currentSource
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let (previous, _) = self.bridge.swapSource(source)
                defer { _ = self.bridge.swapSource(previous) }
                do {
                    let url = try BackupService.shared.backUp()
                    let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    let note = BackupService.shared.lastError
                    done(.success(BackupCreatedInfo(file: BackupFileInfo(name: url.lastPathComponent, date: v?.contentModificationDate ?? Date(), size: v?.fileSize ?? 0, automatic: false), notes: note.map { [$0] } ?? [])))
                } catch { done(.failure(Failure(.validationFailed, (error as? LocalizedError)?.errorDescription ?? "The backup could not be written."))) }
            }
        }
    }

    func backupRestore(name: String, done: @escaping (Result<BackupRestoredInfo, Failure>) -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let file = BackupService.shared.files.first(where: { $0.name == name }) else { done(.failure(.notFound(kind: "backup", ref: name))); return }
                do {
                    let inspection = try BackupService.shared.inspect(file.url)
                    let access = BackupService.shared.macroAccess(for: inspection.bundle)
                    let (previous, _) = self.bridge.swapSource("api")
                    defer { _ = self.bridge.swapSource(previous) }
                    let applied = try BackupService.shared.restore(inspection, passphrase: nil)
                    let macros = access == .none ? "none" : (access == .openedWithSavedPassphrase ? "restored" : "left-out")
                    done(.success(BackupRestoredInfo(safetyCopy: applied.safetyCopy?.path, settingsChanged: applied.settingsChanged, names: applied.names, keyboardsWaiting: applied.keyboardsWaiting, macros: macros,
                                                     notes: macros == "left-out" ? ["Sealed macros were left out: no passphrase saved on this computer opens them."] : [])))
                } catch { done(.failure(Failure(.validationFailed, (error as? LocalizedError)?.errorDescription ?? "That backup could not be restored."))) }
            }
        }
    }

    // MARK: Sync

    func syncStatus() -> SyncStatusInfo {
        main {
            let s = SyncService.shared
            var error: String?
            if case .failed(let m) = s.status { error = m }
            let conflictCount = s.conflicts.count
            return SyncStatusInfo(enabled: s.settings.enabled, configured: s.isConfigured, state: Self.state(of: s), lastSynced: s.lastSynced, detail: s.detail, error: error, conflicts: conflictCount,
                                  host: s.settings.folder.isEmpty ? nil : SecretFilter.hostOnly(s.settings.folder))
        } ?? SyncStatusInfo(enabled: false, configured: false, state: "off")
    }

    func syncNow(done: @escaping (Result<SyncStatusInfo, Failure>) -> Void) {
        Task { @MainActor in
            await SyncService.shared.syncNow()
            done(.success(self.syncStatus()))
        }
    }

    // MARK: History

    private func kind(_ id: String) -> DeviceKind { DeviceKind(id) }

    func historyDevices() -> [HistoryDeviceInfo] {
        main {
            self.store.knownDevices.filter { $0 != .trackpad }.map { k in
                let list = ConfigHistory.shared.snapshots(for: k)
                return HistoryDeviceInfo(id: k.rawValue, name: k.title, kind: k.isKeyboard ? "keyboard" : "mouse", count: list.count, latest: list.first?.date)
            }
        } ?? []
    }

    func historySnapshots(device: String) -> [HistorySnapshotInfo] {
        main { ConfigHistory.shared.snapshots(for: self.kind(device)).map { HistorySnapshotInfo(id: $0.id, date: $0.date, reason: $0.reason.rawValue, note: $0.note) } } ?? []
    }

    func historyCompare(device: String, snapshot: String) -> HistoryComparison? {
        main { () -> HistoryComparison? in
            let k = self.kind(device)
            guard let snap = ConfigHistory.shared.snapshots(for: k).first(where: { $0.id == snapshot }) else { return nil }
            let naming = ConfigHistory.shared.naming(for: k)
            var changes: [String] = []
            if let now = ConfigHistory.shared.current(for: k) { changes = SnapshotDiff.between(now, snap, naming: naming).map { "\($0.area): \($0.text)" } }
            if k.isKeyboard, KeyboardService.shared.board(for: k) == nil {
                return HistoryComparison(changes: changes, restorable: false, restoreNote: "Plug the keyboard in by cable first: it has to be connected to be restored.")
            }
            return HistoryComparison(changes: changes)
        } ?? nil
    }

    func historySave(device: String, note: String?) -> Result<HistorySnapshotInfo, Failure> {
        main { () -> Result<HistorySnapshotInfo, Failure> in
            let k = self.kind(device)
            ConfigHistory.shared.saveByHand(k, note: note)
            guard let s = ConfigHistory.shared.snapshots(for: k).first(where: { $0.reason == .manual }) else {
                return .failure(Failure(.validationFailed, k.isKeyboard ? "The keyboard cannot be read right now: plug it in by cable." : "Nothing could be saved for that device."))
            }
            return .success(HistorySnapshotInfo(id: s.id, date: s.date, reason: s.reason.rawValue, note: s.note))
        } ?? .failure(Self.busy)
    }

    func historyRestore(device: String, snapshot: String, done: @escaping (Result<HistoryRestoreInfo, Failure>) -> Void) {
        Task { @MainActor in
            let k = self.kind(device)
            guard let snap = ConfigHistory.shared.snapshots(for: k).first(where: { $0.id == snapshot }) else { done(.failure(.notFound(kind: "snapshot", ref: snapshot))); return }
            let report = await ConfigHistory.shared.restore(snap, kind: k)
            if let f = report.failure { done(.failure(Failure(.validationFailed, f))); return }
            done(.success(HistoryRestoreInfo(changed: report.changed, remaining: report.remaining.map { "\($0.area): \($0.text)" }, notes: report.notes)))
        }
    }

    // MARK: Health, Mirror, break

    func health() -> [HealthInfo] {
        main {
            self.store.knownDevices.filter { $0 != .trackpad }.map { k in
                let samples = HealthService.shared.batterySamples(for: k)
                let last = samples.last
                var keyUse: KeyUseInfo?
                if k.isKeyboard {
                    if HealthService.shared.keyActivityEnabled(k) {
                        let log = HealthService.shared.keyLog(for: k)
                        let totals = log.totals()
                        keyUse = KeyUseInfo(counting: true, days: log.days.count, presses: totals.presses.values.reduce(0, +), suspectedDoubleTypes: totals.chatter.values.reduce(0, +))
                    } else { keyUse = KeyUseInfo(counting: false) }
                }
                return HealthInfo(deviceId: k.rawValue, name: k.title, connected: self.store.connectedDevices.contains(k), batteryPercent: last?.percent, charging: last?.charging ?? false,
                                  readings: samples.count, since: samples.first?.date, lastReading: last?.date, hoursLeft: BatteryTrend.estimate(from: samples)?.hoursLeft, keyUse: keyUse)
            }
        } ?? []
    }

    func mirrorCameras() -> MirrorCamerasInfo {
        main {
            MirrorService.shared.refreshCameras()
            let permission: String
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: permission = "granted"
            case .denied, .restricted: permission = "denied"
            case .notDetermined: permission = "not-determined"
            @unknown default: permission = "unknown"
            }
            return MirrorCamerasInfo(cameras: MirrorService.shared.cameras.map { MirrorCameraInfo(id: $0.id, name: $0.name) }, selected: self.store.config.mirror.cameraID, permission: permission)
        } ?? MirrorCamerasInfo(cameras: [])
    }

    func breakStatus() -> BreakStatusInfo {
        main { () -> BreakStatusInfo in
            guard let b = ZoomToolsService.shared.currentBreak else { return BreakStatusInfo(phase: "idle") }
            let now = ProcessInfo.processInfo.systemUptime
            switch b.timer.phase {
            case .idle: return BreakStatusInfo(phase: "idle")
            case .running: return BreakStatusInfo(phase: "running", secondsLeft: b.timer.remainingSeconds(at: now))
            case .expired: return BreakStatusInfo(phase: "expired", overSeconds: b.timer.elapsedSeconds(at: now))
            }
        } ?? BreakStatusInfo(phase: "idle")
    }

    // MARK: Home

    func homeQuickActions() -> [String] { main { self.store.config.home.quickActions } ?? [] }
    func homeWorkspaces() -> [HomeWorkspaceInfo] { main { self.store.config.workspaces.map { HomeWorkspaceInfo(id: $0.id, name: $0.name) } } ?? [] }

    func editHome(source: String, _ change: @escaping ([String]) -> [String]?) -> ExtrasEdit {
        main {
            guard let new = change(self.store.config.home.quickActions) else { return ExtrasEdit.declined }
            self.lock.lock(); self.applyingHome += 1; self.lock.unlock()
            let (previous, _) = self.bridge.swapSource(source)
            self.store.config.home.quickActions = new
            _ = self.bridge.swapSource(previous)
            self.lock.lock(); self.applyingHome -= 1; self.lastHome = new; self.lock.unlock()
            return .applied
        } ?? .timedOut
    }
}

// MARK: - Facts for the extra doctor checks and the log route

extension HostBridge: DiagnosticsFacts {
    func tokenFileFacts() -> TokenFileFacts? {
        let url = AutomationService.shared.tokenURL
        guard FileManager.default.fileExists(atPath: url.path) else { return TokenFileFacts(path: url.path, exists: false) }
        let text = (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mode = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? nil
        return TokenFileFacts(path: url.path, exists: true, ownerOnly: mode.map { $0 & 0o077 == 0 }, matchesRunning: text.map { $0 == token })
    }

    func inputEngineRunning() -> Bool? {
        onMain { MainActor.assumeIsolated { () -> Bool? in
            guard self.engine.isActive, let app = NSApp.delegate as? AppDelegate else { return nil }
            return app.tap.isRunning
        } } ?? nil
    }

    func deviceAccessProblems() -> [DeviceAccessProblem]? {
        // The Mac does not log a refused open; what stops a connected device being read is Input Monitoring.
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeDenied else { return [] }
        let kinds = onMain { self.store.connectedDevices.sorted { $0.title < $1.title } } ?? []
        return kinds.map { DeviceAccessProblem(name: $0.title, id: $0.rawValue, cause: "Input Monitoring is off", hint: "Allow Perch in Privacy and Security, Input Monitoring, then unplug and replug the device.") }
    }

    func displayFacts() -> [DisplayFact]? {
        onMain {
            NSScreen.screens.enumerated().map { i, s in
                DisplayFact(index: i + 1, name: s.localizedName, x: Int(s.frame.origin.x), y: Int(s.frame.origin.y), width: Int(s.frame.width), height: Int(s.frame.height))
            }
        }
    }

    func syncReachability() -> SyncReachabilityFact? {
        guard let info = onMain({ MainActor.assumeIsolated { (SyncService.shared.settings.enabled, SyncService.shared.isConfigured, SyncService.shared.settings.folder) } }) else { return nil }
        if !info.0 { return SyncReachabilityFact(state: "off") }
        if !info.1 { return SyncReachabilityFact(state: "not-configured") }
        let host = SecretFilter.hostOnly(info.2)
        guard let url = URL(string: info.2), url.host != nil else { return SyncReachabilityFact(state: "unreachable", host: host, reason: "the address is not a web address") }
        // A bounded HEAD with no credentials: any answer at all (even 401) means the server is there.
        var request = URLRequest(url: URL(string: "\(url.scheme ?? "https")://\(url.host!)\(url.port.map { ":\($0)" } ?? "")/")!, timeoutInterval: 3)
        request.httpMethod = "HEAD"
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var failure: String?
        session.dataTask(with: request) { _, response, error in
            if response == nil { failure = (error as? URLError)?.code == .timedOut ? "timed out" : "no answer" }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 4)
        return failure == nil ? SyncReachabilityFact(state: "reachable", host: host) : SyncReachabilityFact(state: "unreachable", host: host, reason: failure)
    }

    func backupFolderFacts() -> BackupFolderFacts? {
        onMain {
            MainActor.assumeIsolated {
                let b = BackupService.shared
                return BackupFolderFacts(automatic: b.settings.automatic, path: b.folder.path, exists: b.folderExists, writable: FileManager.default.isWritableFile(atPath: b.folder.path))
            }
        }
    }

    func diskFacts() -> DiskFacts? {
        let log = Log.directory.appendingPathComponent("app.log")
        let size = (try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int) ?? nil
        let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage).flatMap { Int($0) }
        return DiskFacts(logPath: log.path, logBytes: size, freeBytes: free)
    }

    func logPath() -> String? { Log.directory.appendingPathComponent("app.log").path }

    func logLines(max: Int) -> [String]? {
        let url = Log.directory.appendingPathComponent("app.log")
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let window = min(size, UInt64(max * 400))          // about 400 bytes a line is plenty for the last `max`
        try? h.seek(toOffset: size - window)
        let text = String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
        var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        if window < size, !lines.isEmpty { lines.removeFirst() }       // the first line may be cut
        return Array(lines.suffix(max))
    }
}
