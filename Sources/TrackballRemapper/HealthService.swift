import UserNotifications
import Carbon.HIToolbox
import Combine
import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// What the polling-rate probe heard from one mouse.
struct PollingProbeResult: Identifiable {
    let id = UUID()
    let name: String
    let transport: String
    let result: PollingResult?
    let reports: Int
}

/// Device health, all of it local: battery history, a polling-rate test, and (only if switched on for a keyboard) counts
/// of how often each key is pressed. Nothing here records what was typed, and nothing leaves the Mac.
@MainActor
final class HealthService: ObservableObject {
    static let shared = HealthService()

    let directory = DeviceRegistryStore.folder.appendingPathComponent("health", isDirectory: true)
    let batteryStore: BatteryStore
    /// Bumps when new data arrives, so pages redraw.
    @Published private(set) var revision = 0
    @Published private(set) var probe: ProbeState = .idle

    enum ProbeState { case idle, listening(Double), done([PollingProbeResult]), failed(String) }

    private var cancellables = Set<AnyCancellable>()
    private var bluetoothTimer: Timer?
    private weak var settings: SettingsStore?

    private init() { batteryStore = BatteryStore(directory: DeviceRegistryStore.folder.appendingPathComponent("health", isDirectory: true)) }

    func attach(_ settings: SettingsStore) {
        self.settings = settings
        settings.$logitechStatuses.receive(on: DispatchQueue.main).sink { [weak self] statuses in
            MainActor.assumeIsolated {
                // One per kind: two mice of one model share a history and a notice.
                var seen: Set<DeviceKind> = []
                for s in statuses { if let kind = s.kind, let pct = s.batteryPercent, seen.insert(kind).inserted { self?.logBattery(kind, pct, charging: s.charging) } }
            }
        }.store(in: &cancellables)
        // Bluetooth devices macOS reads the battery of itself (Magic devices and most Bluetooth keyboards and mice).
        bluetoothTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.readBluetoothBatteries() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { MainActor.assumeIsolated { self.readBluetoothBatteries() } }
        applyKeyActivityChoices()
    }

    // MARK: Battery

    func logBattery(_ kind: DeviceKind, _ percent: Int, charging: Bool) {
        noteLowBattery(kind, percent, charging: charging)
        if batteryStore.record(BatterySample(date: Date(), percent: percent, charging: charging), deviceID: kind.rawValue) { revision += 1 }
    }

    static let lowBatteryKey = "lowBatteryNotices"

    private func noteLowBattery(_ kind: DeviceKind, _ percent: Int, charging: Bool) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.lowBatteryKey) else { return }
        let key = "lowBatteryWarned.\(kind.rawValue)"
        let before = defaults.integer(forKey: key)
        let next = LowBatteryAlerts.next(warned: before, percent: percent, charging: charging)
        guard next.notify else { if next.warned != before { defaults.set(next.warned, forKey: key) }; return }
        let title = kind.title
        let center = UNUserNotificationCenter.current()
        center.delegate = ForegroundNotices.shared          // or nothing shows while Perch is in front
        center.getNotificationSettings { settings in
            // Not remembered as said unless it can be shown, so allowing notices later still tells.
            guard settings.authorizationStatus == .authorized else { return }
            UserDefaults.standard.set(next.warned, forKey: key)
            let content = UNMutableNotificationContent()
            content.title = "Low battery"
            content.body = "\(title) is at \(percent)%."
            center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
        }
    }

    func forgetLowBatteryWarnings() {
        for kind in DeviceKind.allCases { UserDefaults.standard.removeObject(forKey: "lowBatteryWarned.\(kind.rawValue)") }
    }

    func batterySamples(for kind: DeviceKind) -> [BatterySample] { _ = revision; return batteryStore.samples(deviceID: kind.rawValue) }

    /// What macOS itself knows of Bluetooth batteries, matched to the devices Perch knows. Silent when there are none.
    private func readBluetoothBatteries() {
        for reading in BluetoothBattery.readings() {
            guard let kind = DeviceKind.allCases.first(where: { k in k.traits.map { $0.vendorID == reading.vendorID && $0.productID == reading.productID } ?? false }) else { continue }
            logBattery(kind, reading.percent, charging: false)
        }
    }

    // MARK: Polling rate

    /// Listen to every mouse on the Mac for a few seconds while it is moved, and report each one's report rate as the Mac receives it.
    func startPollingTest(seconds: Double = 6) {
        guard case .idle = probe else { if case .listening = probe { return }; probe = .idle; return startPollingTest(seconds: seconds) }
        probe = .listening(seconds)
        let collector = PollingCollector()
        collector.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            let heard = collector.finish()
            let seen = collector.devicesSeen
            MainActor.assumeIsolated {
                self?.probe = heard.isEmpty
                    ? .failed("Perch can see \(seen) mouse interface\(seen == 1 ? "" : "s"), but none sent anything. Move the mouse you want to test the whole time the test runs.")
                    : .done(heard)
            }
        }
    }

    func resetPollingTest() { probe = .idle }

    // MARK: Key activity (opt-in, counts only)

    private static func enabledKey(_ kind: DeviceKind) -> String { "perch.keyActivity.\(kind.rawValue)" }
    func keyActivityEnabled(_ kind: DeviceKind) -> Bool { UserDefaults.standard.bool(forKey: Self.enabledKey(kind)) }

    func setKeyActivity(_ kind: DeviceKind, enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey(kind))
        applyKeyActivityChoices(); revision += 1
    }

    private let monitor = KeyActivityMonitor()

    private func applyKeyActivityChoices() {
        let enabled = Set(DeviceKind.allCases.filter { $0.isKeyboard && keyActivityEnabled($0) }.map(\.rawValue))
        monitor.setEnabled(enabled, directory: directory)
    }

    /// Test aid: count one keyboard's presses for a while with a throwaway counter that saves nothing, and say only the totals.
    func testKeyCounting(_ kind: DeviceKind, seconds: Double) async -> (presses: Int, chatter: Int, distinct: Int) {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("perch-keytest-\(UUID().uuidString)", isDirectory: true)
        let test = KeyActivityMonitor()
        test.setEnabled([kind.rawValue], directory: scratch)
        try? await Task.sleep(for: .seconds(seconds))
        let result = test.totals(for: kind.rawValue, directory: scratch)
        test.setEnabled([], directory: scratch)
        try? FileManager.default.removeItem(at: scratch)
        return result
    }

    func keyLog(for kind: DeviceKind) -> KeyActivityLog { _ = revision; return monitor.log(for: kind.rawValue, directory: directory) }
    func flush() { monitor.flush(directory: directory) }
    /// Counting stops while macOS's secure input is on (a password field), so nothing is counted then.
    var secureInputIsOn: Bool { IsSecureEventInputEnabled() }
    func refresh() { revision += 1 }
}

// MARK: - Bluetooth battery from the registry

enum BluetoothBattery {
    struct Reading { let vendorID: Int; let productID: Int; let name: String; let percent: Int }

    /// The classes macOS keeps a `BatteryPercent` on for Bluetooth mice, keyboards and trackpads.
    private static let classes = ["AppleDeviceManagementHIDEventService", "BNBMouseDevice", "BNBTrackpadDevice", "AppleBluetoothHIDKeyboard", "AppleHSBluetoothDevice"]

    static func readings() -> [Reading] {
        var out: [Reading] = []
        for name in classes {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }
            while case let entry = IOIteratorNext(iterator), entry != 0 {
                defer { IOObjectRelease(entry) }
                func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
                if let percent = value("BatteryPercent") as? Int, (0...100).contains(percent) {
                    out.append(Reading(vendorID: value("VendorID") as? Int ?? 0, productID: value("ProductID") as? Int ?? 0, name: value("Product") as? String ?? "", percent: percent))
                }
            }
        }
        return out
    }
}

// MARK: - Polling-rate probe

/// Opens every mouse's report stream (without taking it over) and notes when each report arrives.
private final class PollingCollector {
    private let queue = DispatchQueue(label: "perch.health.polling", qos: .userInteractive)
    private var manager: IOHIDManager?
    private var arrivals: [UnsafeMutableRawPointer: [UInt64]] = [:]
    /// How many mice the Mac showed the probe, whether or not they moved.
    private(set) var devicesSeen = 0
    private var names: [UnsafeMutableRawPointer: (String, String)] = [:]
    private let lock = NSLock()
    private static let timebase: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()

    private static func nanoseconds() -> UInt64 { mach_absolute_time() * UInt64(timebase.numer) / UInt64(timebase.denom) }

    func start() {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x02] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, _ in
            guard let context else { return }
            let me = Unmanaged<PollingCollector>.fromOpaque(context).takeUnretainedValue()
            me.lock.lock(); me.devicesSeen += 1; me.lock.unlock()
        }, context)
        IOHIDManagerRegisterInputReportCallback(mgr, { context, _, sender, _, _, _, _ in
            guard let context, let sender else { return }
            Unmanaged<PollingCollector>.fromOpaque(context).takeUnretainedValue().heard(sender)
        }, context)
        _ = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDispatchQueue(mgr, queue)
        IOHIDManagerActivate(mgr)
        manager = mgr
    }

    private func heard(_ sender: UnsafeMutableRawPointer) {
        let now = Self.nanoseconds()
        lock.lock(); defer { lock.unlock() }
        arrivals[sender, default: []].append(now)
        if names[sender] == nil {
            let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Mouse"
            let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String ?? ""
            names[sender] = (name, transport)
        }
    }

    func finish() -> [PollingProbeResult] {
        if let manager { IOHIDManagerCancel(manager) }
        manager = nil
        lock.lock(); defer { lock.unlock() }
        return arrivals.filter { $0.value.count >= 10 }.sorted { $0.value.count > $1.value.count }.prefix(3).map { sender, times in
            PollingProbeResult(name: names[sender]?.0 ?? "Mouse", transport: names[sender]?.1 ?? "", result: PollingStats.analyse(arrivals: times), reports: times.count)
        }
    }
}

// MARK: - Key counting

/// Watches the keyboards the person chose and counts presses by key, never keeping order or text. Needs Input Monitoring.
/// A keyboard another tool has taken over completely (Karabiner-Elements) shows nothing here.
final class KeyActivityMonitor {
    private let queue = DispatchQueue(label: "perch.health.keys", qos: .utility)
    private var manager: IOHIDManager?
    private let lock = NSLock()
    private var logs: [String: KeyActivityLog] = [:]
    private var detectors: [String: ChatterDetector] = [:]
    private var decoder = KeyEventDecoder()
    private var enabled: Set<String> = []
    private var dirty = false
    private var flushTimer: DispatchSourceTimer?
    private static let timebase: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()

    private func file(_ id: String, _ directory: URL) -> URL { directory.appendingPathComponent("keys-\(id).json") }

    func setEnabled(_ ids: Set<String>, directory: URL) {
        lock.lock(); enabled = ids; lock.unlock()
        for id in ids { _ = log(for: id, directory: directory) }            // load what was counted before
        if ids.isEmpty { stop(directory: directory) } else { start(directory: directory) }
    }

    func log(for id: String, directory: URL) -> KeyActivityLog {
        lock.lock(); defer { lock.unlock() }
        if let cached = logs[id] { return cached }
        let loaded = (try? Data(contentsOf: file(id, directory))).flatMap { try? JSONDecoder().decode(KeyActivityLog.self, from: $0) } ?? KeyActivityLog()
        logs[id] = loaded
        return loaded
    }

    private func start(directory: URL) {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x06] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(mgr, { context, _, _, value in
            guard let context else { return }
            Unmanaged<KeyActivityMonitor>.fromOpaque(context).takeUnretainedValue().handle(value)
        }, context)
        _ = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDispatchQueue(mgr, queue)
        IOHIDManagerActivate(mgr)
        manager = mgr
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 60, repeating: 60)
        timer.setEventHandler { [weak self] in self?.flush(directory: directory) }
        timer.resume()
        flushTimer = timer
    }

    private func stop(directory: URL) {
        if let manager { IOHIDManagerCancel(manager) }
        manager = nil
        flushTimer?.cancel(); flushTimer = nil
        flush(directory: directory)
    }

    /// Totals only, for a test: how many presses, how many looked like bounces, and how many different keys were pressed.
    func totals(for id: String, directory: URL) -> (presses: Int, chatter: Int, distinct: Int) {
        let t = log(for: id, directory: directory).totals()
        return (t.presses.values.reduce(0, +), t.chatter.values.reduce(0, +), t.presses.count)
    }

    func flush(directory: URL) {
        lock.lock()
        let snapshot = dirty ? logs : [:]
        dirty = false
        lock.unlock()
        guard !snapshot.isEmpty else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        for (id, var log) in snapshot {
            log.prune()
            if let data = try? encoder.encode(log) { try? data.write(to: file(id, directory), options: .atomic) }
        }
    }

    private func handle(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        guard IOHIDElementGetUsagePage(element) == 0x07 else { return }
        // Not while a password field has the keyboard: nothing is counted then.
        guard !IsSecureEventInputEnabled() else { return }
        let device = IOHIDElementGetDevice(element)
        let vendor = IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int ?? 0
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
        let id = DeviceKind.keyboard(vendorID: vendor, productID: product).rawValue
        lock.lock(); defer { lock.unlock() }
        guard enabled.contains(id) else { return }
        let time = IOHIDValueGetTimeStamp(value) * UInt64(Self.timebase.numer) / UInt64(Self.timebase.denom)
        let reading = IOHIDValueGetIntegerValue(value)
        guard let (usage, down) = decoder.decode(slot: "\(id)#\(IOHIDElementGetCookie(element))", isArray: IOHIDElementIsArray(element),
                                                 usage: Int(IOHIDElementGetUsage(element)), reading: reading) else { return }
        var detector = detectors[id] ?? ChatterDetector()
        let bounced = detector.process(usage: usage, down: down, at: time)
        detectors[id] = detector
        if down {
            var log = logs[id] ?? KeyActivityLog()
            log.record(usage: usage, chatter: bounced)
            logs[id] = log
            dirty = true
        }
    }
}

private final class ForegroundNotices: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = ForegroundNotices()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
