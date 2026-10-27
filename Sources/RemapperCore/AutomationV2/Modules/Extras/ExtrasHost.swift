import Foundation

// What the extras area needs from the app (docs/cli-api-v2.md section 9.1): one interface, implemented by the Mac app in
// `Automation/V2/HostBridge+Extras.swift` and by a fake in the tests. The module decides every shape, name, rule and message that does
// not need the system; this interface is only what does. Every method may be called from any thread; the app's implementation hops to the
// main thread itself. A job's work (`backupCreate`, `backupRestore`, `syncNow`, `historyRestore`) reports through `done`, once, on any thread.

/// The result of editing a list through the app's store.
public enum ExtrasEdit: Equatable, Sendable {
    /// Applied.
    case applied
    /// The change declined to run (the list was not what the caller read).
    case declined
    /// The app's main thread did not answer in time.
    case timedOut
}

// MARK: - Keep Awake

public struct KeepAwakeStatusInfo: Equatable, Sendable {
    public var on: Bool
    /// `manual`, `app` or `schedule`, when it is on.
    public var mode: String?
    public var reason: String?
    public var endsAt: Date?
    public var defaultMinutes: Int?
    public init(on: Bool, mode: String? = nil, reason: String? = nil, endsAt: Date? = nil, defaultMinutes: Int? = nil) {
        self.on = on; self.mode = mode; self.reason = reason; self.endsAt = endsAt; self.defaultMinutes = defaultMinutes
    }
}

// MARK: - Backup and sync

public struct BackupSettingsInfo: Equatable, Sendable {
    public var path: String
    public var isDefault: Bool
    public var exists: Bool
    public var automatic: Bool
    public var keep: Int
    public var includeMacros: Bool
    public var hasSavedPassphrase: Bool
    public init(path: String, isDefault: Bool, exists: Bool, automatic: Bool, keep: Int, includeMacros: Bool, hasSavedPassphrase: Bool) {
        self.path = path; self.isDefault = isDefault; self.exists = exists; self.automatic = automatic; self.keep = keep; self.includeMacros = includeMacros; self.hasSavedPassphrase = hasSavedPassphrase
    }
}

public struct BackupFileInfo: Equatable, Sendable {
    public var name: String
    public var date: Date
    public var size: Int
    public var automatic: Bool
    public init(name: String, date: Date, size: Int, automatic: Bool) { self.name = name; self.date = date; self.size = size; self.automatic = automatic }
}

/// What restoring one item would do, as the app's preview says it.
public struct BackupChange: Equatable, Sendable {
    public var item: String
    /// `changed`, `added` or `removed`.
    public var kind: String
    public var details: [String]
    public init(item: String, kind: String, details: [String] = []) { self.item = item; self.kind = kind; self.details = details }
}

public struct BackupInspectInfo: Equatable, Sendable {
    public var createdAt: Date
    public var host: String?
    public var appVersion: String?
    public var itemCount: Int
    /// `none`, `sealed-openable` or `sealed-needs-passphrase`.
    public var macros: String
    public var changes: [BackupChange]
    public init(createdAt: Date, host: String? = nil, appVersion: String? = nil, itemCount: Int, macros: String, changes: [BackupChange]) {
        self.createdAt = createdAt; self.host = host; self.appVersion = appVersion; self.itemCount = itemCount; self.macros = macros; self.changes = changes
    }
}

public struct BackupCreatedInfo: Equatable, Sendable {
    public var file: BackupFileInfo
    public var notes: [String]
    public init(file: BackupFileInfo, notes: [String] = []) { self.file = file; self.notes = notes }
}

public struct BackupRestoredInfo: Equatable, Sendable {
    public var safetyCopy: String?
    public var settingsChanged: Bool
    public var names: Int
    public var keyboardsWaiting: [String]
    /// `restored`, `left-out` or `none`.
    public var macros: String
    public var notes: [String]
    public init(safetyCopy: String? = nil, settingsChanged: Bool, names: Int = 0, keyboardsWaiting: [String] = [], macros: String = "none", notes: [String] = []) {
        self.safetyCopy = safetyCopy; self.settingsChanged = settingsChanged; self.names = names; self.keyboardsWaiting = keyboardsWaiting; self.macros = macros; self.notes = notes
    }
}

public struct SyncStatusInfo: Equatable, Sendable {
    public var enabled: Bool
    public var configured: Bool
    /// `off`, `idle`, `syncing`, `error`, `conflicts` or `needs-choice`.
    public var state: String
    public var lastSynced: Date?
    public var detail: String?
    public var error: String?
    public var conflicts: Int
    /// The server's host name only.
    public var host: String?
    public init(enabled: Bool, configured: Bool, state: String, lastSynced: Date? = nil, detail: String? = nil, error: String? = nil, conflicts: Int = 0, host: String? = nil) {
        self.enabled = enabled; self.configured = configured; self.state = state; self.lastSynced = lastSynced; self.detail = detail; self.error = error; self.conflicts = conflicts; self.host = host
    }
}

// MARK: - History

public struct HistoryDeviceInfo: Equatable, Sendable {
    public var id: String
    public var name: String
    /// `mouse` or `keyboard`.
    public var kind: String
    public var count: Int
    public var latest: Date?
    public init(id: String, name: String, kind: String, count: Int, latest: Date? = nil) { self.id = id; self.name = name; self.kind = kind; self.count = count; self.latest = latest }
}

public struct HistorySnapshotInfo: Equatable, Sendable {
    public var id: String
    public var date: Date
    public var reason: String
    public var note: String?
    public init(id: String, date: Date, reason: String, note: String? = nil) { self.id = id; self.date = date; self.reason = reason; self.note = note }
}

/// A snapshot compared with the device now.
public struct HistoryComparison: Equatable, Sendable {
    public var changes: [String]
    public var restorable: Bool
    public var restoreNote: String?
    public init(changes: [String], restorable: Bool = true, restoreNote: String? = nil) { self.changes = changes; self.restorable = restorable; self.restoreNote = restoreNote }
}

public struct HistoryRestoreInfo: Equatable, Sendable {
    public var changed: Int
    public var remaining: [String]
    public var notes: [String]
    public init(changed: Int, remaining: [String] = [], notes: [String] = []) { self.changed = changed; self.remaining = remaining; self.notes = notes }
}

// MARK: - Health, Mirror, break

public struct HealthInfo: Equatable, Sendable {
    public var deviceId: String
    public var name: String
    public var connected: Bool
    public var batteryPercent: Int?
    public var charging: Bool
    public var readings: Int
    public var since: Date?
    public var lastReading: Date?
    public var hoursLeft: Double?
    /// Present only for a keyboard whose owner switched key counting on.
    public var keyUse: KeyUseInfo?
    public init(deviceId: String, name: String, connected: Bool, batteryPercent: Int? = nil, charging: Bool = false, readings: Int = 0, since: Date? = nil, lastReading: Date? = nil,
                hoursLeft: Double? = nil, keyUse: KeyUseInfo? = nil) {
        self.deviceId = deviceId; self.name = name; self.connected = connected; self.batteryPercent = batteryPercent; self.charging = charging; self.readings = readings
        self.since = since; self.lastReading = lastReading; self.hoursLeft = hoursLeft; self.keyUse = keyUse
    }
}

/// Totals only: never a key, never what was typed.
public struct KeyUseInfo: Equatable, Sendable {
    public var counting: Bool
    public var days: Int
    public var presses: Int
    public var suspectedDoubleTypes: Int
    public init(counting: Bool, days: Int = 0, presses: Int = 0, suspectedDoubleTypes: Int = 0) { self.counting = counting; self.days = days; self.presses = presses; self.suspectedDoubleTypes = suspectedDoubleTypes }
}

public struct MirrorCameraInfo: Equatable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct MirrorCamerasInfo: Equatable, Sendable {
    public var cameras: [MirrorCameraInfo]
    public var selected: String?
    /// `granted`, `denied`, `not-determined` or `unknown`.
    public var permission: String
    public init(cameras: [MirrorCameraInfo], selected: String? = nil, permission: String = "unknown") { self.cameras = cameras; self.selected = selected; self.permission = permission }
}

public struct BreakStatusInfo: Equatable, Sendable {
    /// `idle`, `running` or `expired`.
    public var phase: String
    public var secondsLeft: Int?
    public var overSeconds: Int?
    public init(phase: String, secondsLeft: Int? = nil, overSeconds: Int? = nil) { self.phase = phase; self.secondsLeft = secondsLeft; self.overSeconds = overSeconds }
}

/// A workspace as Home needs to know it.
public struct HomeWorkspaceInfo: Equatable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public protocol ExtrasHost: AnyObject {
    /// Features this build does not have, by feature (`keepAwake`, `backup`, `sync`, `history`, `health`, `home`, `mirror`, `breakTimer`) and why.
    var unavailable: [String: String] { get }

    // Keep Awake
    func keepAwakeStatus() -> KeepAwakeStatusInfo
    func keepAwakeSchedules() -> [KeepAwakeSchedule]
    /// Replace the schedule list through the store the Keep Awake page binds to (one undo step, the revision bump and sync follow). `change` runs on the main thread
    /// against the live list and returns the new one, or nil to decline. With `undo`, the app's own Undo is offered with that text.
    func editKeepAwakeSchedules(source: String, undo: String?, _ change: @escaping ([KeepAwakeSchedule]) -> [KeepAwakeSchedule]?) -> ExtrasEdit

    // Backup
    func backupSettings() -> BackupSettingsInfo
    func backupFiles() -> [BackupFileInfo]
    func backupInspect(name: String) -> Result<BackupInspectInfo, Failure>
    func backupCreate(done: @escaping (Result<BackupCreatedInfo, Failure>) -> Void)
    func backupRestore(name: String, done: @escaping (Result<BackupRestoredInfo, Failure>) -> Void)

    // Sync
    func syncStatus() -> SyncStatusInfo
    func syncNow(done: @escaping (Result<SyncStatusInfo, Failure>) -> Void)

    // History
    func historyDevices() -> [HistoryDeviceInfo]
    func historySnapshots(device: String) -> [HistorySnapshotInfo]
    func historyCompare(device: String, snapshot: String) -> HistoryComparison?
    func historySave(device: String, note: String?) -> Result<HistorySnapshotInfo, Failure>
    func historyRestore(device: String, snapshot: String, done: @escaping (Result<HistoryRestoreInfo, Failure>) -> Void)

    // Health, Mirror, break timer
    func health() -> [HealthInfo]
    func mirrorCameras() -> MirrorCamerasInfo
    func breakStatus() -> BreakStatusInfo

    // Home
    func homeQuickActions() -> [String]
    func homeWorkspaces() -> [HomeWorkspaceInfo]
    /// Replace the Home list through the app's store. `change` runs on the main thread against the live list and returns the new one, or nil to decline.
    func editHome(source: String, _ change: @escaping ([String]) -> [String]?) -> ExtrasEdit
}
