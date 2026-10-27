import Foundation

/// One setting at one scope: the canonical key, and the device whose value it is (nil for the shared value, and for a per-computer key).
public struct SettingRef: Hashable, Sendable {
    public var key: String
    public var device: String?
    public init(_ key: String, device: String? = nil) { self.key = key; self.device = device }
}

/// What a setting holds now. `value` is null for a setting that is unset (nullable keys); a secret is never read. `isOwn` is false when a device has
/// no value of its own and shows the shared one.
public struct SettingReading: Equatable, Sendable {
    public var value: JSONValue
    public var isOwn: Bool
    public init(value: JSONValue, isOwn: Bool = true) { self.value = value; self.isOwn = isOwn }
}

/// One change of a batch. A null value unsets the key (or puts it back to its default).
public struct SettingChange: Equatable, Sendable {
    public var ref: SettingRef
    public var value: JSONValue
    public init(_ ref: SettingRef, _ value: JSONValue) { self.ref = ref; self.value = value }
}

public struct SettingApplied: Equatable, Sendable {
    public var ref: SettingRef
    public var previous: JSONValue
    public var value: JSONValue
    public var changed: Bool
    public init(ref: SettingRef, previous: JSONValue, value: JSONValue, changed: Bool) { self.ref = ref; self.previous = previous; self.value = value; self.changed = changed }
}

/// What the settings area needs from the app (docs/cli-api-v2.md section 15.1). The Mac app implements it over `SettingsStore.config`, the per-computer
/// preferences and the Keychain; tests use a fake. Every method may be called from any thread; the implementation hops to the main thread itself.
public protocol SettingsHost: AnyObject {
    /// True when the platform's own config observer bumps the revision and raises `setting.changed` for every config write (the Mac app does, whatever the
    /// source). False: the module does both after `apply`.
    var raisesConfigEvents: Bool { get }
    /// Whether `resetAll` exists on this platform (`wholeConfigReset`).
    var supportsResetAll: Bool { get }
    /// The devices a per-device value can be given for (configured, registered or connected), or nil when the host cannot tell.
    func deviceIds() -> [String]?
    /// The current values, in the same order. Nil when the main thread did not answer in time (`busy`). Keys of this computer are read as well.
    func read(_ refs: [SettingRef]) -> [SettingReading]?
    /// Whether a secret has a value (a saved password, the automation token).
    func isSet(_ key: String) -> Bool?
    /// Writes every change or none, in one store assignment (one undo step). Returns the previous and new value of each.
    func apply(_ changes: [SettingChange], source: String) -> Result<[SettingApplied], Failure>
    /// Saves a whole copy of the config before a destructive change (the app's own safety copy), and says where, or nil when the host keeps none.
    func saveSafetyCopy(label: String) -> String?
    /// Replaces everything with the defaults, after a safety copy. Mac only.
    func resetAll(source: String) -> Result<JSONValue, Failure>
}

extension SettingsHost {
    public var raisesConfigEvents: Bool { false }
    public var supportsResetAll: Bool { false }
    public func saveSafetyCopy(label: String) -> String? { nil }
    public func resetAll(source: String) -> Result<JSONValue, Failure> { .failure(Failure.unsupported(feature: "wholeConfigReset", platform: "this", reason: "Resetting everything is not available here.")) }
}
