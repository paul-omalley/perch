import Foundation

public enum PermissionState: String, Sendable, Codable { case granted, denied, unknown, notApplicable = "not-applicable" }

/// What the core needs from the platform app (docs/cli-api-v2.md section 15.1). The Mac app implements it in `HostBridge.swift`; tests use a fake.
/// Every method may be called from any thread; the implementation hops to the main thread itself when it must.
public protocol AutomationHost: AnyObject {
    var platform: String { get }
    var appVersion: String { get }
    /// The secret every /v2 call needs.
    var token: String { get }
    /// The port the server listens on (for the Host header check).
    var port: Int { get }
    var switches: AutomationSwitches { get }
    var clock: AutomationClock { get }

    /// Run `work` on the main thread and wait for it (at most 10 seconds). Nil when it did not start in time: report `busy`.
    func onMain<T>(_ work: @escaping () -> T) -> T?

    /// The OS permissions Perch uses, by name: accessibility, inputMonitoring, screenRecording (Mac); empty elsewhere.
    func permissions() -> [String: PermissionState]
    /// The /v1 state object (the Stream Deck plugin's view), or nil while the app is starting.
    func stateSnapshot() -> AutomationState?
    /// Extra members for /v2/state: `workspace`, `macros`, `breakTimer`.
    func stateExtras() -> [String: JSONValue]
    /// Run a legacy command through the one executor (hops to the main thread). Which channel asked decides what the app flashes and logs.
    /// `source` is where it came from for events: cli, api, link or shortcut.
    func run(_ invocation: AutomationInvocation, channel: AutomationChannel, source: String) -> Result<AutomationReply, AutomationError>
    /// For `doctor`: problems found in the saved config, how many displays and devices are connected. Nil means "cannot say" (the check is skipped).
    func configProblems() -> [String]?
    /// Where the config file is, for the doctor message. Nil when the host has none.
    func configPath() -> String?
    /// The path of an automation.json a Perch that has gone left behind, which this one replaced on start. Nil when there was none.
    func staleDiscoveryFile() -> String?
    func displayCount() -> Int?
    func connectedDeviceCount() -> Int?
    /// The text of a JSON Schema from the contract (`envelope`, `job`...), or nil when it is not available.
    func schema(named name: String) -> Data?
}

extension AutomationHost {
    /// Problems found in the saved config (for `doctor`), or nil when the host cannot say.
    public func configProblems() -> [String]? { nil }
    public func configPath() -> String? { nil }
    public func staleDiscoveryFile() -> String? { nil }
    public func displayCount() -> Int? { nil }
    public func connectedDeviceCount() -> Int? { nil }
    public func permissions() -> [String: PermissionState] { [:] }
    public func stateExtras() -> [String: JSONValue] { [:] }
    public func schema(named name: String) -> Data? { nil }
}

/// The shared services a module's handlers use (jobs, events, revision, idempotency).
public final class AutomationServices: @unchecked Sendable {
    public let host: AutomationHost
    public let clock: AutomationClock
    public let events: EventBus
    public let jobs: JobRegistry
    public let revision: RevisionCounter
    public let idempotency: IdempotencyStore
    public let requestId: () -> String
    /// Every registered module, set by the router. Core routes (capabilities, commands, doctor, schema) read it.
    public var modules: [ModuleDescriptor] = []

    public init(host: AutomationHost, events: EventBus? = nil, jobs: JobRegistry? = nil, revision: RevisionCounter? = nil, idempotency: IdempotencyStore? = nil, requestId: (() -> String)? = nil) {
        self.host = host
        self.clock = host.clock
        let rev = revision ?? RevisionCounter()
        let bus = events ?? EventBus(clock: host.clock, epoch: rev.epoch, revision: { rev.current })
        bus.setRevisionProvider { rev.current }
        self.revision = rev
        self.events = bus
        self.jobs = jobs ?? JobRegistry(clock: host.clock, events: bus)
        self.idempotency = idempotency ?? IdempotencyStore(clock: host.clock)
        self.requestId = requestId ?? { "r_" + (0..<6).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
    }

    /// A config change happened (whatever its source): bump the revision and tell the clients.
    @discardableResult
    public func configChanged(keys: [String] = [], scope: JSONValue = ["kind": "global"], source: String = "unknown") -> String {
        let rev = revision.bump()
        events.publish("setting.changed", ["keys": .array(keys.map { .string($0) }), "scope": scope, "revision": .string(rev), "source": .string(source)])
        return rev
    }
}
