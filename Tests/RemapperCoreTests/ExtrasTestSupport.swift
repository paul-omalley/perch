import Foundation
@testable import RemapperCore

/// A fake of the app's side of the extras area, built from the `extras` member of a conformance host fixture (docs/conformance/hosts/extras.json). Everything is in memory: it
/// never touches a file, a server, a device or the user's settings. Events the real app raises on its own (a backup file written, a sync state moving) are published through
/// `publish`, as the real host does. The Windows fake (`V2/FakeExtrasHost.cs`) must behave the same.
final class FakeExtrasHost: ExtrasHost, @unchecked Sendable {
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }

    var unavailable: [String: String]
    var awake: JSONValue
    var schedules: [KeepAwakeSchedule]
    var backup: JSONValue
    var files: [BackupFileInfo]
    var sync: JSONValue
    var syncState: SyncStatusInfo
    var history: JSONValue
    var healthList: [HealthInfo]
    var mirror: MirrorCamerasInfo
    var breakInfo: BreakStatusInfo
    var home: [String]
    var workspaces: [HomeWorkspaceInfo]
    var onChange: () -> Void = {}
    var publish: (String, JSONValue) -> Void = { _, _ in }
    var undoMessages: [String] = []
    var edits = 0
    var restored: [String] = []
    var created = 0
    var savedHistory: [(String, String?)] = []

    init(fixture: JSONValue) {
        unavailable = (fixture["unavailable"]?.asObject ?? [:]).compactMapValues { $0.asString }
        awake = fixture["keepAwake"] ?? [:]
        schedules = (awake["schedules"]?.asArray ?? []).compactMap { try? $0.decoded(KeepAwakeSchedule.self) }
        backup = fixture["backup"] ?? [:]
        files = (backup["files"]?.asArray ?? []).map { BackupFileInfo(name: $0["name"]?.asString ?? "", date: Self.date($0["date"]?.asString) ?? Date(timeIntervalSince1970: 0), size: $0["size"]?.asInt ?? 0, automatic: $0["automatic"]?.asBool ?? false) }
        sync = fixture["sync"] ?? [:]
        syncState = Self.syncInfo(sync["status"] ?? [:])
        history = fixture["history"] ?? [:]
        healthList = (fixture["health"]?.asArray ?? []).map { h in
            let k = h["keyUse"]
            return HealthInfo(deviceId: h["id"]?.asString ?? "", name: h["name"]?.asString ?? "", connected: h["connected"]?.asBool ?? false, batteryPercent: h["batteryPercent"]?.asInt,
                              charging: h["charging"]?.asBool ?? false, readings: h["readings"]?.asInt ?? 0, since: Self.date(h["since"]?.asString), lastReading: Self.date(h["lastReading"]?.asString),
                              hoursLeft: h["hoursLeft"]?.asDouble,
                              keyUse: k.map { KeyUseInfo(counting: $0["counting"]?.asBool ?? false, days: $0["days"]?.asInt ?? 0, presses: $0["presses"]?.asInt ?? 0, suspectedDoubleTypes: $0["suspectedDoubleTypes"]?.asInt ?? 0) })
        }
        let m = fixture["mirror"] ?? [:]
        mirror = MirrorCamerasInfo(cameras: (m["cameras"]?.asArray ?? []).map { MirrorCameraInfo(id: $0["id"]?.asString ?? "", name: $0["name"]?.asString ?? "") }, selected: m["selected"]?.asString, permission: m["permission"]?.asString ?? "unknown")
        let b = fixture["break"] ?? [:]
        breakInfo = BreakStatusInfo(phase: b["phase"]?.asString ?? "idle", secondsLeft: b["secondsLeft"]?.asInt, overSeconds: b["overSeconds"]?.asInt)
        let h = fixture["home"] ?? [:]
        home = (h["quickActions"]?.asArray ?? []).compactMap(\.asString)
        workspaces = (h["workspaces"]?.asArray ?? []).map { HomeWorkspaceInfo(id: $0["id"]?.asString ?? "", name: $0["name"]?.asString ?? "") }
    }

    static func syncInfo(_ j: JSONValue) -> SyncStatusInfo {
        SyncStatusInfo(enabled: j["enabled"]?.asBool ?? false, configured: j["configured"]?.asBool ?? false, state: j["state"]?.asString ?? "off", lastSynced: date(j["lastSynced"]?.asString),
                       detail: j["detail"]?.asString, error: j["error"]?.asString, conflicts: j["conflicts"]?.asInt ?? 0, host: j["host"]?.asString)
    }

    private func failure(_ j: JSONValue?) -> Failure? {
        guard let e = j?["error"], let code = ApiErrorCode(rawValue: e["code"]?.asString ?? "internal") else { return nil }
        return Failure(code, e["message"]?.asString ?? "Failed.")
    }

    // MARK: Keep Awake

    func keepAwakeStatus() -> KeepAwakeStatusInfo {
        let s = awake["status"] ?? [:]
        return KeepAwakeStatusInfo(on: s["on"]?.asBool ?? false, mode: s["mode"]?.asString, reason: s["reason"]?.asString, endsAt: Self.date(s["endsAt"]?.asString), defaultMinutes: s["defaultMinutes"]?.asInt)
    }
    func keepAwakeSchedules() -> [KeepAwakeSchedule] { schedules }
    func editKeepAwakeSchedules(source: String, undo: String?, _ change: @escaping ([KeepAwakeSchedule]) -> [KeepAwakeSchedule]?) -> ExtrasEdit {
        guard let new = change(schedules) else { return .declined }
        edits += 1
        if let undo { undoMessages.append(undo) }
        schedules = new; onChange()
        return .applied
    }

    // MARK: Backup

    func backupSettings() -> BackupSettingsInfo {
        let s = backup["settings"] ?? [:]
        return BackupSettingsInfo(path: s["path"]?.asString ?? "/test/backups", isDefault: s["isDefault"]?.asBool ?? false, exists: s["exists"]?.asBool ?? true, automatic: s["automatic"]?.asBool ?? false,
                                  keep: s["keep"]?.asInt ?? 14, includeMacros: s["includeMacros"]?.asBool ?? false, hasSavedPassphrase: s["hasSavedPassphrase"]?.asBool ?? false)
    }
    func backupFiles() -> [BackupFileInfo] { files }
    func backupInspect(name: String) -> Result<BackupInspectInfo, Failure> {
        guard let i = backup["inspections"]?[name] else { return .failure(Failure(.validationFailed, "That backup could not be read.")) }
        let changes = (i["changes"]?.asArray ?? []).map { BackupChange(item: $0["item"]?.asString ?? "", kind: $0["kind"]?.asString ?? "changed", details: ($0["details"]?.asArray ?? []).compactMap(\.asString)) }
        return .success(BackupInspectInfo(createdAt: Self.date(i["createdAt"]?.asString) ?? Date(), host: i["host"]?.asString, appVersion: i["appVersion"]?.asString, itemCount: i["itemCount"]?.asInt ?? 0,
                                          macros: i["macros"]?.asString ?? "none", changes: changes))
    }
    func backupCreate(done: @escaping (Result<BackupCreatedInfo, Failure>) -> Void) {
        let c = backup["create"] ?? [:]
        if let f = failure(c) { done(.failure(f)); return }
        created += 1
        let f = c["file"] ?? [:]
        let file = BackupFileInfo(name: f["name"]?.asString ?? "Perch new.perch", date: Self.date(f["date"]?.asString) ?? Date(), size: f["size"]?.asInt ?? 1, automatic: false)
        files.append(file)
        publish("backup.created", ["id": .string(file.name), "name": .string(file.name), "size": .num(file.size), "automatic": false, "source": "api"])
        done(.success(BackupCreatedInfo(file: file, notes: (c["notes"]?.asArray ?? []).compactMap(\.asString))))
    }
    func backupRestore(name: String, done: @escaping (Result<BackupRestoredInfo, Failure>) -> Void) {
        let r = backup["restore"] ?? [:]
        if let f = failure(r) { done(.failure(f)); return }
        restored.append(name)
        done(.success(BackupRestoredInfo(safetyCopy: r["safetyCopy"]?.asString, settingsChanged: r["settingsChanged"]?.asBool ?? true, names: r["names"]?.asInt ?? 0,
                                         keyboardsWaiting: (r["keyboardsWaiting"]?.asArray ?? []).compactMap(\.asString), macros: r["macros"]?.asString ?? "none", notes: (r["notes"]?.asArray ?? []).compactMap(\.asString))))
    }

    // MARK: Sync

    func syncStatus() -> SyncStatusInfo { syncState }
    func syncNow(done: @escaping (Result<SyncStatusInfo, Failure>) -> Void) {
        if let f = failure(sync) { done(.failure(f)); return }
        var syncing = syncState; syncing.state = "syncing"
        publish("sync.changed", ["state": "syncing"])
        syncState = Self.syncInfo(sync["after"] ?? sync["status"] ?? [:])
        publish("sync.changed", ["state": .string(syncState.state)])
        done(.success(syncState))
    }

    // MARK: History

    func historyDevices() -> [HistoryDeviceInfo] {
        (history["devices"]?.asArray ?? []).map { HistoryDeviceInfo(id: $0["id"]?.asString ?? "", name: $0["name"]?.asString ?? "", kind: $0["kind"]?.asString ?? "mouse", count: $0["count"]?.asInt ?? 0, latest: Self.date($0["latest"]?.asString)) }
    }
    func historySnapshots(device: String) -> [HistorySnapshotInfo] {
        (history["snapshots"]?[device]?.asArray ?? []).map { HistorySnapshotInfo(id: $0["id"]?.asString ?? "", date: Self.date($0["date"]?.asString) ?? Date(), reason: $0["reason"]?.asString ?? "manual", note: $0["note"]?.asString) }
    }
    func historyCompare(device: String, snapshot: String) -> HistoryComparison? {
        guard let c = history["compare"]?["\(device)/\(snapshot)"] else { return nil }
        return HistoryComparison(changes: (c["changes"]?.asArray ?? []).compactMap(\.asString), restorable: c["restorable"]?.asBool ?? true, restoreNote: c["restoreNote"]?.asString)
    }
    func historySave(device: String, note: String?) -> Result<HistorySnapshotInfo, Failure> {
        if let f = failure(history["save"]) { return .failure(f) }
        savedHistory.append((device, note))
        return .success(HistorySnapshotInfo(id: "snap-new", date: Self.date(history["save"]?["date"]?.asString) ?? Date(), reason: "manual", note: note))
    }
    func historyRestore(device: String, snapshot: String, done: @escaping (Result<HistoryRestoreInfo, Failure>) -> Void) {
        let r = history["restore"] ?? [:]
        if let f = failure(r) { done(.failure(f)); return }
        restored.append("\(device)/\(snapshot)")
        done(.success(HistoryRestoreInfo(changed: r["changed"]?.asInt ?? 0, remaining: (r["remaining"]?.asArray ?? []).compactMap(\.asString), notes: (r["notes"]?.asArray ?? []).compactMap(\.asString))))
    }

    // MARK: Health, Mirror, break

    func health() -> [HealthInfo] { healthList }
    func mirrorCameras() -> MirrorCamerasInfo { mirror }
    func breakStatus() -> BreakStatusInfo { breakInfo }

    // MARK: Home

    func homeQuickActions() -> [String] { home }
    func homeWorkspaces() -> [HomeWorkspaceInfo] { workspaces }
    func editHome(source: String, _ change: @escaping ([String]) -> [String]?) -> ExtrasEdit {
        guard let new = change(home) else { return .declined }
        edits += 1
        home = new; onChange()
        return .applied
    }
}

/// The facts the extra doctor checks and the log route read, from a `diagnostics` member of the fixture (docs/conformance/hosts/extras.json). Absent means "cannot tell".
extension FakeHost: DiagnosticsFacts {
    private var fx: JSONValue { diagnosticsFixture ?? [:] }
    func tokenFileFacts() -> TokenFileFacts? {
        guard let t = fx["tokenFile"] else { return nil }
        return TokenFileFacts(path: t["path"]?.asString, exists: t["exists"]?.asBool ?? true, ownerOnly: t["ownerOnly"]?.asBool, matchesRunning: t["matchesRunning"]?.asBool)
    }
    func inputEngineRunning() -> Bool? { fx["inputEngineRunning"]?.asBool }
    func deviceAccessProblems() -> [DeviceAccessProblem]? {
        fx["deviceAccessProblems"]?.asArray?.map { DeviceAccessProblem(name: $0["name"]?.asString ?? "", id: $0["id"]?.asString, cause: $0["cause"]?.asString, hint: $0["hint"]?.asString) }
    }
    func displayFacts() -> [DisplayFact]? {
        fx["displays"]?.asArray?.map { DisplayFact(index: $0["index"]?.asInt ?? 0, name: $0["name"]?.asString ?? "", x: $0["x"]?.asInt ?? 0, y: $0["y"]?.asInt ?? 0, width: $0["width"]?.asInt ?? 0, height: $0["height"]?.asInt ?? 0) }
    }
    func syncReachability() -> SyncReachabilityFact? {
        fx["syncReachability"].map { SyncReachabilityFact(state: $0["state"]?.asString ?? "off", host: $0["host"]?.asString, reason: $0["reason"]?.asString) }
    }
    func backupFolderFacts() -> BackupFolderFacts? {
        fx["backupFolder"].map { BackupFolderFacts(automatic: $0["automatic"]?.asBool ?? false, path: $0["path"]?.asString ?? "", exists: $0["exists"]?.asBool ?? false, writable: $0["writable"]?.asBool ?? false) }
    }
    func diskFacts() -> DiskFacts? {
        fx["disk"].map { DiskFacts(logPath: $0["logPath"]?.asString, logBytes: $0["logBytes"]?.asInt, freeBytes: $0["freeBytes"]?.asInt) }
    }
    func logPath() -> String? { fx["log"]?["path"]?.asString }
    func logLines(max: Int) -> [String]? {
        guard let lines = fx["log"]?["lines"]?.asArray?.compactMap(\.asString) else { return nil }
        return Array(lines.suffix(max))
    }
}
