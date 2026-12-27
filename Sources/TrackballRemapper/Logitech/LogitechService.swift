import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// Talks HID++ 2.0 to Logitech devices, through a Bolt/Unifying receiver or over Bluetooth.
///
/// It does three jobs:
/// 1. finds the devices and learns what each one is and which controls it has,
/// 2. "diverts" the controls that have a binding, which makes the device report them to
///    us instead of doing its own thing (the rest are left strictly alone), and
/// 3. turns the reports into presses and releases of `Trigger(.control, cid)`, which the
///    engine treats like any other button.
///
/// A receiver is addressed by device index 1 to 6. A Bluetooth device is the device itself,
/// at index 0xFF. Everything runs on the main run loop.
@MainActor
final class LogitechService {
    // MARK: Interface

    /// What to take over for a model: control ID to "also report raw movement while held"
    /// (a gesture button needs the ball or mouse movement while it is down).
    var wanted: (DeviceKind) -> [Int: Bool] = { _ in [:] }
    /// A control went down or up.
    var onControl: ((DeviceKind, Int, Bool) -> Void)?
    /// A held control is about to be let go because its device went away, not because the button came up: called before
    /// that release, so what the press was choosing (an Actions Ring slot) is cancelled rather than run.
    var onControlInterrupted: ((DeviceKind, Int) -> Void)?
    /// Raw movement reported while a gesture control is held.
    var onMotion: ((DeviceKind, Double, Double) -> Void)?
    var onConnectionsChanged: ((Set<DeviceKind>) -> Void)?
    /// Mice and trackballs found that Perch has no built-in support for: offered for set-up (main thread).
    var onUnknownMice: (([DetectedMouse]) -> Void)?
    /// The device settings the user has chosen (empty means leave the device alone).
    var settingsFor: (DeviceKind) -> DeviceSettings = { _ in DeviceSettings() }
    /// Battery, resolution and so on changed, for the Devices page.
    var onStatusChanged: (([LogitechDeviceStatus]) -> Void)?
    /// Testing: take over every control that can be taken over, and report all events.
    var divertEverything = false
    var echo: ((String) -> Void)?

    private(set) var connectedKinds: Set<DeviceKind> = []
    var statuses: [LogitechDeviceStatus] { devices.values.filter(\.ready).map(\.status).sorted { $0.name < $1.name } }
    /// One line per device found, for the settings window.
    var summaries: [String] { devices.values.filter(\.ready).map { "\($0.name) (\($0.link.label))" }.sorted() }

    // MARK: State

    private final class Link {
        let device: IOHIDDevice
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        let label: String
        let isReceiver: Bool
        let productID: Int
        /// Numbered in the order the links arrive, never reused, so a slot claim cannot outlive its link.
        let number: Int
        /// The receiver this interface belongs to. Nil over Bluetooth: a Bluetooth link is its own device, so it always
        /// claims its one slot.
        let identity: HIDPPReceiverIdentity?
        init(device: IOHIDDevice, label: String, isReceiver: Bool, productID: Int, number: Int, identity: HIDPPReceiverIdentity?) {
            self.device = device; self.label = label; self.isReceiver = isReceiver; self.productID = productID
            self.number = number; self.identity = identity
        }

        /// How to say it on the Devices page.
        var connectionName: String {
            guard isReceiver else { return "Bluetooth" }
            switch productID {
            case 0xC54D, 0xC547: return "Lightspeed receiver"
            case 0xC52B, 0xC534: return "Unifying receiver"
            default: return "Bolt receiver"
            }
        }
        deinit { buffer.deallocate() }
    }

    private final class Dev {
        let link: Link
        let index: UInt8
        var name = ""
        var kind: DeviceKind?
        /// What the device says it is: 3 mouse, 5 trackball, 6 presenter and so on.
        var deviceType: UInt8?
        /// The model ID the device reports (0x0003 fn0): the same over a receiver and over Bluetooth.
        var modelID: Int?
        var features: [UInt16: UInt8] = [:]
        var controls: [Int: HIDPPKeyInfo] = [:]
        var down: Set<Int> = []
        var applied: [Int: Bool] = [:]      // control ID -> raw movement requested
        var cleared: Set<Int> = []          // controls already checked for a stale takeover
        var status: LogitechDeviceStatus
        var thumbDiverted = false
        /// Perch switched this gaming mouse to host mode, so it must put it back on the way out.
        var hostModeByPerch = false
        /// The profile a gaming mouse runs on its own: which sector, and which resolution step it starts on.
        var onboardProfile: (sector: Int, defaultStep: Int)?
        var thumbAccumulator = 0
        /// Patterns this device lacks that the log has already said so for. An Actions Ring asks at pointer speed, so the
        /// skip is logged once per pattern until the device's list is read again.
        var skippedWaveforms: Set<Int> = []
        var ready = false
        var discovering = false
        init(link: Link, index: UInt8) {
            self.link = link; self.index = index
            status = LogitechDeviceStatus(id: "\(index)", kind: nil, name: "", connection: link.connectionName)
        }
    }

    private struct Key: Hashable { let link: ObjectIdentifier; let index: UInt8; let feature: UInt8; let sw: UInt8 }
    private var pending: [Key: CheckedContinuation<[UInt8]?, Never>] = [:]
    private var links: [Link] = []
    private var devices: [String: Dev] = [:]          // "<link>:<index>"
    private var discoveringKeys: Set<String> = []     // slots being looked at right now
    /// Which interface looks after each receiver slot. A Bolt receiver can show two HID++ interfaces, and a device
    /// handled through both would have every control taken over twice and every press reported twice.
    private var slotClaims = HIDPPSlotClaims()
    private var linkCount = 0
    /// Slots already logged as handled through the other interface ("<link number>:<index>"), so it is said once.
    private var deferredSlots: Set<String> = []
    private var manager: IOHIDManager?
    private var swID: UInt8 = 0
    private var syncReplies: [[UInt8]] = []
    private var collectingSync = false
    private var rescanTimer: DispatchSourceTimer?
    private var batteryTimer: DispatchSourceTimer?

    private func devKey(_ link: Link, _ index: UInt8) -> String { "\(ObjectIdentifier(link).hashValue):\(index)" }
    private func log(_ s: String) { Log.info("logitech: \(s)"); echo?(s) }

    /// What the policy has refused so far, so each refusal is logged once and not on every poll.
    private var refusals: Set<String> = []
    private func logRefusal(_ message: String) {
        if refusals.insert(message).inserted { log("refused: \(message)") }
    }

    // MARK: Start and stop

    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // Only the vendor interfaces that carry HID++, never the keyboard or mouse ones, which
        // the system keeps exclusive.
        let match: [[String: Any]] = [
            [kIOHIDVendorIDKey: 0x046D, kIOHIDPrimaryUsagePageKey: 0xFF00],   // receivers
            [kIOHIDVendorIDKey: 0x046D, kIOHIDPrimaryUsagePageKey: 0xFF43],   // Bluetooth devices
        ]
        IOHIDManagerSetDeviceMatchingMultiple(mgr, match as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, device in
            guard let context else { return }
            let service = Unmanaged<LogitechService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.interfaceAdded(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { context, _, _, device in
            guard let context else { return }
            let service = Unmanaged<LogitechService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.interfaceRemoved(device) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        Log.info(String(format: "logitech: HID manager open -> 0x%08X", UInt32(bitPattern: result)))
        manager = mgr

        // Safety net: a device that was asleep when we looked is found when it next answers.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 8, repeating: 10)
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.rescan() } }
        timer.resume()
        rescanTimer = timer

        // Batteries change slowly: look every couple of minutes.
        let battery = DispatchSource.makeTimerSource(queue: .main)
        battery.schedule(deadline: .now() + 120, repeating: 120)
        battery.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.refreshAll() } }
        battery.resume()
        batteryTimer = battery
    }

    func stop() {
        rescanTimer?.cancel(); rescanTimer = nil
        batteryTimer?.cancel(); batteryTimer = nil
        // Hand every control back before going away. This is plain writes with no waiting for
        // answers, so it works even when called from inside a main-thread callback (a quit
        // signal), where nothing asynchronous could run.
        releaseNow()
        if let mgr = manager {
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
    }

    /// Give back everything taken over, synchronously, and wait for the device to acknowledge
    /// each one (retrying if it does not). It spins the run loop itself instead of using
    /// anything asynchronous, so it works even when called from inside a main-thread callback
    /// such as a quit signal.
    func releaseNow() {
        syncReplies.removeAll()
        collectingSync = true
        defer { collectingSync = false }
        for dev in devices.values {
            for (cid, raw) in dev.applied {
                guard let rIdx = dev.features[0x1B04] else { break }
                var flags: UInt8 = 0x02
                if raw { flags |= 0x20 }
                var out = [UInt8](repeating: 0, count: 20)
                out[0] = 0x11; out[1] = dev.index; out[2] = rIdx; out[3] = (3 << 4) | 0x0E
                out[4] = UInt8(cid >> 8); out[5] = UInt8(cid & 0xFF); out[6] = flags
                out[7] = UInt8(cid >> 8); out[8] = UInt8(cid & 0xFF)
                var acknowledged = false
                for _ in 0..<5 where !acknowledged {
                    syncReplies.removeAll()
                    IOHIDDeviceSetReport(dev.link.device, kIOHIDReportTypeOutput, 0x11, out, 20)
                    let deadline = Date().addingTimeInterval(0.25)
                    while Date() < deadline, !acknowledged {
                        CFRunLoopRunInMode(.defaultMode, 0.01, false)
                        acknowledged = syncReplies.contains {
                            $0.count > 5 && $0[1] == dev.index && $0[2] == rIdx && $0[3] & 0x0F == 0x0E
                        }
                    }
                }
                if !acknowledged { Log.info(String(format: "logitech: %@ did not confirm handing back control 0x%04X", dev.name, cid)) }
            }
            dev.applied.removeAll()
            if dev.hostModeByPerch, let oIdx = dev.features[0x8100] {
                // A gaming mouse Perch put in host mode goes back to running its own profile.
                var out = [UInt8](repeating: 0, count: 20)
                out[0] = 0x11; out[1] = dev.index; out[2] = oIdx; out[3] = (1 << 4) | 0x0E; out[4] = 1
                var acknowledged = false
                for _ in 0..<5 where !acknowledged {
                    syncReplies.removeAll()
                    IOHIDDeviceSetReport(dev.link.device, kIOHIDReportTypeOutput, 0x11, out, 20)
                    let deadline = Date().addingTimeInterval(0.25)
                    while Date() < deadline, !acknowledged {
                        CFRunLoopRunInMode(.defaultMode, 0.01, false)
                        acknowledged = syncReplies.contains { $0.count > 5 && $0[1] == dev.index && $0[2] == oIdx && $0[3] & 0x0F == 0x0E }
                    }
                }
                dev.hostModeByPerch = false
                // Back on its own profile: load it, and start from its default resolution step.
                if let info = dev.onboardProfile {
                    for (function, params) in [(UInt8(3), [UInt8(info.sector >> 8), UInt8(info.sector & 0xFF)]), (UInt8(0xC), [UInt8(info.defaultStep)])] {
                        var load = [UInt8](repeating: 0, count: 20)
                        load[0] = 0x11; load[1] = dev.index; load[2] = oIdx; load[3] = (function << 4) | 0x0E
                        for (n, b) in params.enumerated() { load[4 + n] = b }
                        var done = false
                        for _ in 0..<4 where !done {
                            syncReplies.removeAll()
                            IOHIDDeviceSetReport(dev.link.device, kIOHIDReportTypeOutput, 0x11, load, 20)
                            let deadline = Date().addingTimeInterval(0.25)
                            while Date() < deadline, !done {
                                CFRunLoopRunInMode(.defaultMode, 0.01, false)
                                done = syncReplies.contains { $0.count > 5 && $0[1] == dev.index && $0[2] == oIdx && $0[3] & 0x0F == 0x0E }
                            }
                        }
                    }
                }
            }
            if dev.thumbDiverted, let tIdx = dev.features[0x2150] {
                var out = [UInt8](repeating: 0, count: 20)
                out[0] = 0x11; out[1] = dev.index; out[2] = tIdx; out[3] = (2 << 4) | 0x0E
                out[4] = 0; out[5] = (dev.status.invertThumbWheel ?? false) ? 1 : 0
                var acknowledged = false
                for _ in 0..<5 where !acknowledged {
                    syncReplies.removeAll()
                    IOHIDDeviceSetReport(dev.link.device, kIOHIDReportTypeOutput, 0x11, out, 20)
                    let deadline = Date().addingTimeInterval(0.25)
                    while Date() < deadline, !acknowledged {
                        CFRunLoopRunInMode(.defaultMode, 0.01, false)
                        acknowledged = syncReplies.contains { $0.count > 5 && $0[1] == dev.index && $0[2] == tIdx && $0[3] & 0x0F == 0x0E }
                    }
                }
                dev.thumbDiverted = false
            }
        }
    }

    /// The set of bindings changed: take over or hand back controls to match.
    func reapply() {
        for dev in devices.values where dev.ready { Task { await self.applyDiverts(dev) } }
    }

    // MARK: Interfaces

    private func interfaceAdded(_ device: IOHIDDevice) {
        func prop(_ k: String) -> Int { (IOHIDDeviceGetProperty(device, k as CFString) as? Int) ?? 0 }
        let name = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String) ?? "Logitech"
        let page = prop(kIOHIDPrimaryUsagePageKey)
        guard prop(kIOHIDMaxOutputReportSizeKey) >= 19 else { return }
        let isReceiver = page == 0xFF00
        let serial = (IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String).flatMap { $0.isEmpty ? nil : $0 }
        let identity = isReceiver
            ? HIDPPReceiverIdentity(locationID: prop(kIOHIDLocationIDKey), productID: prop(kIOHIDProductIDKey), serial: serial)
            : nil
        linkCount += 1
        let link = Link(device: device, label: name, isReceiver: isReceiver, productID: prop(kIOHIDProductIDKey),
                        number: linkCount, identity: identity)
        links.append(link)
        IOHIDDeviceRegisterInputReportCallback(device, link.buffer, 64, { context, _, sender, _, reportID, report, length in
            guard let context else { return }
            let service = Unmanaged<LogitechService>.fromOpaque(context).takeUnretainedValue()
            var bytes = Array(UnsafeBufferPointer(start: report, count: length))
            if bytes.first != UInt8(truncatingIfNeeded: reportID) { bytes.insert(UInt8(truncatingIfNeeded: reportID), at: 0) }
            MainActor.assumeIsolated { service.handleReport(from: sender, bytes) }
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        log("HID++ interface: \(name) (\(link.isReceiver ? "receiver" : "Bluetooth"))")
        Task { await self.scan(link) }
    }

    private func interfaceRemoved(_ device: IOHIDDevice) {
        guard let link = links.first(where: { $0.device == device }) else { return }
        links.removeAll { $0 === link }
        for (key, dev) in devices where dev.link === link {
            releaseHeld(dev)
            devices.removeValue(forKey: key)
        }
        log("HID++ interface removed: \(link.label)")
        // The slots it looked after go to the other interface of the same receiver, if that one is still here.
        for (receiver, index) in slotClaims.release(link: link.number) {
            for other in links where other.identity?.isSameReceiver(as: receiver) == true {
                Task { await self.discover(other, index) }
            }
        }
        publishConnections()
    }

    /// The slot is looked after through another interface of the same receiver.
    private func heldElsewhere(_ link: Link, _ index: UInt8) -> Bool {
        guard let identity = link.identity, let owner = slotClaims.owner(identity, index: index) else { return false }
        return owner != link.number
    }

    private func link(for sender: UnsafeMutableRawPointer?) -> Link? {
        links.first { Unmanaged.passUnretained($0.device).toOpaque() == sender }
    }

    /// Built-in models by model ID, then by name, or one Perch has registered.
    private static func kind(modelID: Int?, name: String) -> DeviceKind? {
        DeviceKind.resolveLogitech(modelID: modelID, name: name) { DeviceCatalog.shared.traits(for: $0) != nil }
    }

    /// The registry changed: devices already found take up (or lose) their registered identity.
    func refreshKinds() {
        for dev in devices.values where dev.ready {
            let kind = Self.kind(modelID: dev.modelID, name: dev.name)
            guard kind != dev.kind else { continue }
            dev.kind = kind
            dev.status.kind = kind
        }
        publishConnections(force: true)
        reapplySettings()
    }

    /// Product IDs of the receivers or cables whose standard mouse buttons belong to one registered device.
    func buttonAliases() -> [Int: DeviceKind] {
        var perLink: [Int: Set<DeviceKind>] = [:]
        for dev in devices.values where dev.ready {
            guard let kind = dev.kind, !kind.isBuiltIn else { continue }
            perLink[dev.link.productID, default: []].insert(kind)
        }
        // A receiver holding two registered mice cannot tell their buttons apart: leave it out.
        return perLink.compactMapValues { $0.count == 1 ? $0.first : nil }
    }

    private func publishConnections(force: Bool = false) {
        let kinds = Set(devices.values.filter(\.ready).compactMap(\.kind))
        let unknown: [DetectedMouse] = devices.values.filter { $0.ready && $0.kind == nil && [3, 4, 5].contains($0.deviceType ?? 0) }.map {
            DetectedMouse(vendorID: 0x046D, productID: $0.link.productID, name: $0.name, maker: "Logitech",
                          buttonCount: 5, hasScrollWheel: true, transport: $0.link.connectionName,
                          idOverride: DeviceKind.custom(logitechName: $0.name))
        }
        onUnknownMice?(unknown)
        guard force || kinds != connectedKinds else { return }
        connectedKinds = kinds
        onConnectionsChanged?(kinds)
        DispatchQueue.main.async { MainActor.assumeIsolated { MicService.shared.deviceLost() } }
    }

    // MARK: Requests

    /// Send one request and wait for its answer (nil on an error or no answer).
    private func request(_ link: Link, _ index: UInt8, feature: UInt8, function: UInt8,
                         params: [UInt8] = [], timeout: TimeInterval = 1.0) async -> [UInt8]? {
        swID = HIDPPPolicy.nextSoftwareID(after: swID)      // skips 0x0A, 0x0B and 0x0E: the probe, the dump tool and releaseNow use them
        let sw = swID
        var out = [UInt8](repeating: 0, count: 20)
        out[0] = 0x11; out[1] = index; out[2] = feature; out[3] = (function << 4) | sw
        for (i, p) in params.enumerated() where 4 + i < 20 { out[4 + i] = p }
        let key = Key(link: ObjectIdentifier(link), index: index, feature: feature, sw: sw)
        return await withCheckedContinuation { cont in
            pending[key] = cont
            if IOHIDDeviceSetReport(link.device, kIOHIDReportTypeOutput, 0x11, out, 20) != kIOReturnSuccess {
                pending.removeValue(forKey: key)?.resume(returning: nil)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                MainActor.assumeIsolated { self?.pending.removeValue(forKey: key)?.resume(returning: nil) }
            }
        }
    }

    private func featureIndex(_ dev: Dev, _ id: UInt16) async -> UInt8? {
        // Nothing is sent for a feature the policy forbids, not even the IRoot lookup.
        guard HIDPPPolicy.mayLookUp(id) else {
            logRefusal("feature 0x\(String(id, radix: 16, uppercase: true)) is on the never-look-up list; nothing was sent")
            return nil
        }
        if let known = dev.features[id] { return known }
        guard let r = await request(dev.link, dev.index, feature: 0, function: 0, params: [UInt8(id >> 8), UInt8(id & 0xFF)]),
              r[4] != 0 else { return nil }
        dev.features[id] = r[4]
        return r[4]
    }

    // MARK: Reports in

    private func handleReport(from sender: UnsafeMutableRawPointer?, _ r: [UInt8]) {
        guard let link = link(for: sender), r.count >= 5 else { return }
        if collectingSync { syncReplies.append(r) }
        let index = r[1]

        // HID++ 1.0 notification from a receiver: a device has connected or dropped.
        if r[0] == 0x10, r[2] == 0x41, link.isReceiver {
            let lost = r.count > 4 && r[4] & 0x40 != 0
            if lost {
                if let dev = devices[devKey(link, index)] { releaseHeld(dev) }
            } else {
                Task { await self.discover(link, index) }
            }
            return
        }
        guard r[0] == 0x11 || r[0] == 0x12 else { return }
        let feature = r[2], sw = r[3] & 0x0F

        // An error answer: [.., 0xFF, feature, function|sw, code]
        if feature == 0xFF, r.count > 5 {
            let key = Key(link: ObjectIdentifier(link), index: index, feature: r[3], sw: r[4] & 0x0F)
            pending.removeValue(forKey: key)?.resume(returning: nil)
            return
        }
        if sw != 0 {
            let key = Key(link: ObjectIdentifier(link), index: index, feature: feature, sw: sw)
            pending.removeValue(forKey: key)?.resume(returning: r)
            return
        }

        // A notification the device sent by itself.
        guard let dev = devices[devKey(link, index)], dev.ready else {
            // Something we have not met yet: the device has woken or just arrived.
            if link.isReceiver, (1...6).contains(index) { Task { await self.discover(link, index) } }
            else if !link.isReceiver { Task { await self.discover(link, index) } }
            return
        }
        let function = r[3] >> 4
        if feature == dev.features[0x1B04] {
            switch function {
            case 0: diverted(dev, r)
            case 1: rawMotion(dev, r)
            default: break
            }
        } else if feature == dev.features[0x2150], function == 0 {
            thumbRotated(dev, r)
        } else if feature == dev.features[0x1D4B] {
            // Wireless status: the device has (re)connected and has forgotten what we asked.
            log("\(dev.name) reconnected")
            dev.applied.removeAll()
            dev.cleared.removeAll()
            Task { await self.applyDiverts(dev); await self.applySettings(dev); await self.readStatus(dev); await self.readHosts(dev); self.publishStatus() }
        }
    }

    /// The controls currently held, up to four at a time, two bytes each.
    private func diverted(_ dev: Dev, _ r: [UInt8]) {
        var now: Set<Int> = []
        var i = 4
        while i + 1 < r.count, now.count < 4 {
            let cid = Int(r[i]) << 8 | Int(r[i + 1])
            if cid == 0 { break }
            now.insert(cid); i += 2
        }
        guard let kind = dev.kind else { return }
        for cid in now.subtracting(dev.down).sorted() {
            echo?(String(format: "  %@: control 0x%04X DOWN", dev.name, cid))
            onControl?(kind, cid, true)
        }
        for cid in dev.down.subtracting(now).sorted() {
            echo?(String(format: "  %@: control 0x%04X up", dev.name, cid))
            onControl?(kind, cid, false)
        }
        dev.down = now
    }

    private func rawMotion(_ dev: Dev, _ r: [UInt8]) {
        guard let kind = dev.kind, r.count >= 8 else { return }
        let dx = Double(Int16(bitPattern: UInt16(r[4]) << 8 | UInt16(r[5])))
        let dy = Double(Int16(bitPattern: UInt16(r[6]) << 8 | UInt16(r[7])))
        onMotion?(kind, dx, dy)
    }

    /// The thumb wheel reports small rotation amounts; every `notch` of them is one step left or right.
    private static let thumbNotch = 14

    private func thumbRotated(_ dev: Dev, _ r: [UInt8]) {
        let rotation = Int(Int16(bitPattern: UInt16(r[4]) << 8 | UInt16(r[5])))
        echo?("  \(dev.name): thumb wheel rotation \(rotation)")
        guard let kind = dev.kind, rotation != 0 else { return }
        if (dev.thumbAccumulator > 0) != (rotation > 0) { dev.thumbAccumulator = 0 }     // turned the other way
        dev.thumbAccumulator += rotation
        while abs(dev.thumbAccumulator) >= LogitechService.thumbNotch {
            let right = dev.thumbAccumulator > 0
            dev.thumbAccumulator += right ? -LogitechService.thumbNotch : LogitechService.thumbNotch
            let cid = right ? LogitechControls.thumbRight : LogitechControls.thumbLeft
            onControl?(kind, cid, true)
            onControl?(kind, cid, false)
        }
    }

    /// A device went away or slept mid-press: let everything go so nothing sticks down.
    private func releaseHeld(_ dev: Dev) {
        guard let kind = dev.kind else { return }
        for cid in dev.down {
            onControlInterrupted?(kind, cid)
            onControl?(kind, cid, false)
        }
        dev.down.removeAll()
    }

    // MARK: Discovery

    private func scan(_ link: Link) async {
        if link.isReceiver {
            // All six slots at once: an empty one takes its full timeout to give up.
            await withTaskGroup(of: Void.self) { group in
                for index in UInt8(1)...6 { group.addTask { @MainActor in await self.discover(link, index) } }
            }
        } else {
            await discover(link, 0xFF)
        }
    }

    private func rescan() {
        for link in links {
            for index in (link.isReceiver ? Array(UInt8(1)...6) : [0xFF]) {
                let known = devices[devKey(link, index)]
                if known?.ready != true { Task { await self.discover(link, index) } }
            }
        }
    }

    private func discover(_ link: Link, _ index: UInt8) async {
        let key = devKey(link, index)
        // One look at a time per slot. Two at once interleave their name reads and leave a
        // half-read name ("PRO X2 SUPERSTRI") that matches no model.
        guard !discoveringKeys.contains(key) else { return }
        if devices[key]?.ready == true { return }
        // The other interface has this slot: nothing is sent to it from here.
        if heldElsewhere(link, index) { return }
        discoveringKeys.insert(key)
        defer { discoveringKeys.remove(key) }
        let dev = devices[key] ?? Dev(link: link, index: index)

        // IRoot.GetProtocolVersion doubles as a ping.
        guard await request(link, index, feature: 0, function: 1, params: [0, 0, 0x5A], timeout: 1.5) != nil else { return }

        guard let nameIdx = await featureIndex(dev, 0x0005),
              let count = await request(link, index, feature: nameIdx, function: 0)?[4], count > 0 else { return }
        var name = [UInt8]()
        while name.count < Int(count) {
            guard let r = await request(link, index, feature: nameIdx, function: 1, params: [UInt8(name.count)]) else { break }
            let chunk = r[4...].prefix { $0 != 0 }
            if chunk.isEmpty { break }
            name += chunk
        }
        // A half-read name is not a device we know: try again on the next look.
        guard name.count >= Int(count) else {
            Log.info("logitech: slot \(index) answered but its name was incomplete (\(name.count) of \(count) characters); will look again")
            return
        }
        // Both interfaces of a receiver may have got this far at once: the first to claim the slot keeps it.
        // No await between here and recording the device, so nothing can come in between.
        guard links.contains(where: { $0 === link }) else { return }     // the interface went away while we asked
        if let identity = link.identity, !slotClaims.claim(identity, index: index, link: link.number) {
            if deferredSlots.insert("\(link.number):\(index)").inserted {
                log("slot \(index) is already handled through the other interface (\(link.label))")
            }
            return
        }
        devices[key] = dev
        dev.name = String(decoding: name.prefix(Int(count)), as: UTF8.self)
        dev.deviceType = await request(link, index, feature: nameIdx, function: 2)?[4]
        // The model ID (0x0003 fn0) names the mouse the same way over a receiver and over Bluetooth. A device without the
        // feature, or one that does not answer, is known by its name alone.
        if let r = await call(dev, 0x0003, 0), let info = HIDPPModelInfo(payload: HIDPP.payload(r)) { dev.modelID = info.primaryModelID }
        dev.kind = Self.kind(modelID: dev.modelID, name: dev.name)

        _ = await featureIndex(dev, 0x1D4B)
        if let rIdx = await featureIndex(dev, 0x1B04),
           let n = await request(link, index, feature: rIdx, function: 0)?[4] {
            for i in 0..<n {
                guard let r = await request(link, index, feature: rIdx, function: 1, params: [i]) else { continue }
                guard let key = HIDPPKeyInfo(payload: HIDPP.payload(r)) else { continue }
                dev.controls[key.cid] = key
            }
        }
        dev.ready = true
        dev.status.name = dev.name
        dev.status.kind = dev.kind
        dev.status.modelID = dev.modelID
        dev.status.id = key
        let modelText = dev.modelID.map { String(format: "model 0x%04X", $0) } ?? "no model ID"
        log("\(dev.name) found on \(link.connectionName), slot \(index) (\(dev.kind?.title ?? "not a supported model"), \(modelText), \(dev.controls.count) controls)")
        publishConnections()
        await readStatus(dev)           // first, so the takeover knows what the device has
        await readHosts(dev)
        await applyDiverts(dev)
        await applySettings(dev)
        publishStatus()
    }

    // MARK: Taking controls over

    private func applyDiverts(_ dev: Dev) async {
        guard dev.ready, let rIdx = dev.features[0x1B04] else { return }
        var target: [Int: Bool] = [:]
        var wantedPlan: [Int: Bool] = [:]
        if let kind = dev.kind { wantedPlan = wanted(kind) }
        if divertEverything {
            for c in dev.controls.values where LogitechControls.mayTakeOver(c) { target[c.cid] = (c.cid == LogitechControls.gestureButton) }
        } else if let kind = dev.kind {
            for (cid, raw) in wanted(kind) where dev.controls[cid].map(LogitechControls.mayTakeOver) == true { target[cid] = raw }
        }
        // The thumb wheel is taken over only while a direction of it is bound.
        let wantsThumb = dev.status.hasThumbWheel
            && (divertEverything || [LogitechControls.thumbLeft, LogitechControls.thumbRight].contains { wantedPlan[$0] != nil })
        if wantsThumb != dev.thumbDiverted {
            await setThumbWheel(dev, divert: wantsThumb, invert: settingsFor(dev.kind ?? .mxMaster3S).invertThumbWheel)
        }

        // Perch replaces the vendor's app, so a control left taken over by it (it keeps its
        // settings on the device) is cleared unless it is wanted. Skipped while Options+ is
        // running, since it would only take them again.
        if !divertEverything, !Self.optionsPlusRunning() {
            for c in dev.controls.values where LogitechControls.mayTakeOver(c) && target[c.cid] == nil && dev.applied[c.cid] == nil && !dev.cleared.contains(c.cid) {
                dev.cleared.insert(c.cid)
                let state = await request(dev.link, dev.index, feature: rIdx, function: 2, params: [UInt8(c.cid >> 8), UInt8(c.cid & 0xFF)])
                if (state?[6] ?? 0) & 0x01 != 0, await setReporting(dev, rIdx, c.cid, divert: false, raw: false) {
                    log(String(format: "%@: control 0x%04X was taken over by another program; cleared", dev.name, c.cid))
                }
            }
        }
        // Hand back what is no longer wanted.
        for (cid, raw) in dev.applied where target[cid] == nil {
            if await setReporting(dev, rIdx, cid, divert: false, raw: raw) { dev.applied.removeValue(forKey: cid) }
        }
        for (cid, raw) in target where dev.applied[cid] != raw {
            if await setReporting(dev, rIdx, cid, divert: true, raw: raw) {
                dev.applied[cid] = raw
                // Read it back, so the log shows the device really accepted it.
                let check = await request(dev.link, dev.index, feature: rIdx, function: 2, params: [UInt8(cid >> 8), UInt8(cid & 0xFF)])
                let on = (check?[6] ?? 0) & 0x01 != 0
                log(String(format: "%@: control 0x%04X taken over%@ (%@)", dev.name, cid, raw ? " with movement" : "", on ? "confirmed" : "NOT confirmed"))
            } else {
                log(String(format: "%@: could not take over control 0x%04X", dev.name, cid))
            }
        }
    }

    nonisolated static func optionsPlusRunning() -> Bool { processRunning("logioptionsplus_agent") }

    /// Logitech G HUB, which manages gaming mice the way Options+ manages the rest.
    nonisolated static func gHubRunning() -> Bool { processRunning("lghub_agent") }

    nonisolated private static func processRunning(_ name: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-x", name]
        p.standardOutput = Pipe()
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private func release(_ dev: Dev) async {
        guard let rIdx = dev.features[0x1B04] else { return }
        for (cid, raw) in dev.applied {
            _ = await setReporting(dev, rIdx, cid, divert: false, raw: raw)
            let check = await request(dev.link, dev.index, feature: rIdx, function: 2, params: [UInt8(cid >> 8), UInt8(cid & 0xFF)])
            let still = (check?[6] ?? 0) & 0x01 != 0
            log(String(format: "%@: control 0x%04X handed back (%@)", dev.name, cid, still ? "STILL TAKEN OVER" : "confirmed"))
        }
        dev.applied.removeAll()
    }

    /// REPROG_CONTROLS_V4 setControlReporting: flags bit 0 is "divert", bit 1 "apply that",
    /// bit 4 is "also report raw movement", bit 5 "apply that".
    private func setReporting(_ dev: Dev, _ rIdx: UInt8, _ cid: Int, divert: Bool, raw: Bool) async -> Bool {
        var flags: UInt8 = 0x02 | (divert ? 0x01 : 0)
        if raw { flags |= 0x20 | (divert ? 0x10 : 0) }
        let r = await request(dev.link, dev.index, feature: rIdx, function: 3,
                              params: [UInt8(cid >> 8), UInt8(cid & 0xFF), flags, UInt8(cid >> 8), UInt8(cid & 0xFF)])
        return r != nil
    }

    // MARK: Device settings and status

    private func publishStatus() { onStatusChanged?(statuses) }

    /// One call to a feature by its ID.
    private func call(_ dev: Dev, _ feature: UInt16, _ function: UInt8, _ params: [UInt8] = []) async -> [UInt8]? {
        guard HIDPPPolicy.mayCall(HIDPPCall(feature: feature, function: function)) else {
            logRefusal("0x\(String(feature, radix: 16, uppercase: true)) fn\(function) is not a documented getter or setter; nothing was sent")
            return nil
        }
        guard let idx = await featureIndex(dev, feature) else { return nil }
        return await request(dev.link, dev.index, feature: idx, function: function, params: params)
    }

    /// SmartShift as the wheel reports it now: the tunable-torque feature (0x2111 fn1) where it has one, else the basic one (0x2110 fn0).
    private func readSmartShift(_ dev: Dev) async -> (state: HIDPPSmartShiftState, enhanced: Bool)? {
        if let r = await call(dev, 0x2111, 1), let ss = HIDPPSmartShiftState(enhanced: HIDPP.payload(r)) { return (ss, true) }
        if let r = await call(dev, 0x2110, 0), let ss = HIDPPSmartShiftState(basic: HIDPP.payload(r)) { return (ss, false) }
        return nil
    }

    /// Read what the device reports: battery, resolution, wheel behaviour, haptics.
    private func readStatus(_ dev: Dev) async {
        var st = dev.status
        if let r = await call(dev, 0x1004, 1), let b = HIDPPBatteryStatus(payload: HIDPP.payload(r)) {   // unified battery
            st.batteryPercent = b.percent
            st.charging = b.charging
        }
        if await featureIndex(dev, 0x2201) != nil {
            st.hasDPI = true
            if let r = await call(dev, 0x2201, 2, [0]), let d = HIDPPCurrentDPI(payload: HIDPP.payload(r)) { st.dpi = d.dpi }
            st.dpiChoices = await readDPIChoices(dev, feature: 0x2201, function: 1, skipping: 1)
            if let lo = st.dpiChoices.first, let hi = st.dpiChoices.last {
                st.dpiMin = lo; st.dpiMax = hi
                st.dpiStep = zip(st.dpiChoices, st.dpiChoices.dropFirst()).map { $1 - $0 }.min() ?? 50
                log("\(dev.name): supports \(st.dpiChoices.count) resolutions, \(lo) to \(hi) DPI")
            }
        }
        if let (ss, enhanced) = await readSmartShift(dev) {      // SmartShift: 0x2111 where the wheel has it, else 0x2110
            st.hasSmartShift = true
            st.smartShiftEnhanced = enhanced
            st.wheelMode = ss.mode
            st.smartShiftThreshold = ss.autoDisengage
            st.scrollForce = ss.torque
            if enhanced, st.smartShiftDefaults == nil, let r = await call(dev, 0x2111, 0),
               let caps = HIDPPSmartShiftCapabilities(payload: HIDPP.payload(r)) {
                st.smartShiftDefaults = caps
                st.hasTunableTorque = caps.tunableTorque
                log("\(dev.name): SmartShift has \(caps.tunableTorque ? "tunable" : "fixed") scroll force, defaults threshold \(caps.defaultAutoDisengage), force \(caps.defaultTorque)")
            }
        }
        if let r = await call(dev, 0x2121, 1), let w = HIDPPWheelMode(payload: HIDPP.payload(r)) {   // hi-res wheel mode
            st.hasHiResWheel = true
            st.invertScroll = w.inverted
        }
        if let r = await call(dev, 0x2150, 1), let t = HIDPPThumbWheelStatus(payload: HIDPP.payload(r)) {  // thumb wheel: [reporting, flags]
            st.hasThumbWheel = true
            st.invertThumbWheel = t.inverted
        }
        if let r = await call(dev, 0x19B0, 1), let h = HIDPPHapticConfig(payload: HIDPP.payload(r)) {  // haptics: [flags, level]
            st.hasHaptics = true
            st.hapticsEnabled = h.enabled
            st.hapticPowerSave = h.powerSave
            st.hapticLevel = h.level
            if st.hapticCapabilities == nil, let r0 = await call(dev, 0x19B0, 0),        // what it can do: read once per device
               let caps = HIDPPHapticCapabilities(payload: HIDPP.payload(r0)) {
                st.hapticCapabilities = caps
                dev.skippedWaveforms.removeAll()        // a fresh list: say again what it lacks
                let mask = caps.waveformMask.map { String($0, radix: 16, uppercase: true) } ?? "not given"
                log("\(dev.name): haptics \(caps.powerSaveSupported ? "can" : "cannot") save battery, \(caps.levelsFormat == .allLevels ? "any level" : "set levels"), default \(caps.defaultLevel), patterns \(mask)")
            }
        }
        if st.forceButton == nil, let r0 = await call(dev, 0x19C0, 0), let count = HIDPP.payload(r0).first, count >= 1,      // the haptic panel's force range: read once per device
           let r1 = await call(dev, 0x19C0, 1, [0]), let caps = HIDPPForceButtonCapabilities(payload: HIDPP.payload(r1)) {
            st.forceButton = caps
            log("\(dev.name): panel press \(caps.minForce) to \(caps.maxForce), default \(caps.defaultForce), force \(caps.canChangeForce ? "can" : "cannot") be changed")
        }
        if let caps = st.forceButton, let config = await readPanelForce(dev) {
            st.panelForce = config.force
            st.panelPress = PanelPressLevel(force: config.force, caps: caps)
        }
        await readGamingStatus(dev, &st)
        st.easySwitch = dev.status.easySwitch      // the Easy-Switch read may have finished while this was waiting
        dev.status = st
    }

    /// Which Easy-Switch channel the mouse is on, and what each channel holds. Getters only: ChangeHost fn0 and HostsInfo
    /// fn0, fn1 and fn3. There is no function here that switches channel or writes a host. Asked when the device is found and
    /// when it reconnects, not on the periodic refresh, since the channels only change with the mouse's own button.
    private func readHosts(_ dev: Dev) async {
        guard let r = await call(dev, 0x1814, 0), let summary = HIDPPHostSummary(payload: HIDPP.payload(r)) else { return }
        var entries: [HIDPPHostEntry] = []
        var names: [Int: String] = [:]
        if await call(dev, 0x1815, 0) != nil {                      // the feature answers: names are optional without it
            for host in 0..<min(summary.count, 8) {
                guard let r1 = await call(dev, 0x1815, 1, [UInt8(host)]),
                      let entry = HIDPPHostEntry(payload: HIDPP.payload(r1)) else { continue }
                entries.append(entry)
                guard entry.paired else { continue }
                var pages: [[UInt8]] = []
                for offset in EasySwitchStatus.nameOffsets(length: entry.nameLength) {
                    guard let r3 = await call(dev, 0x1815, 3, [UInt8(host), UInt8(offset)]) else { break }
                    pages.append(HIDPP.payload(r3))
                }
                if let name = HIDPPHostName.assemble(pages: pages, length: entry.nameLength) { names[host] = name }
            }
        }
        let status = EasySwitchStatus.make(summary: summary, entries: entries, names: names)
        dev.status.easySwitch = status
        log("\(dev.name): Easy-Switch \(status.summary), \(status.hosts.filter(\.paired).count) paired")    // names are not logged
    }

    /// The haptic panel's force as the mouse reports it now (0x19C0 fn2, button 0). A getter only.
    private func readPanelForce(_ dev: Dev) async -> HIDPPForceButtonConfig? {
        guard let r = await call(dev, 0x19C0, 2, [0]) else { return nil }
        return HIDPPForceButtonConfig(payload: HIDPP.payload(r))
    }

    /// "100 to 1000 by 50, 1000 to 44000 by 100": the steps between a list of values, for the log.
    private static func describeSteps(_ list: [Int]) -> String {
        guard list.count > 1 else { return list.map(String.init).joined(separator: ", ") }
        var parts: [String] = []
        var start = list[0], step = list[1] - list[0]
        for (a, b) in zip(list.dropFirst(), list.dropFirst(2)) where b - a != step {
            parts.append("\(start) to \(a) by \(step)"); start = a; step = b - a
        }
        parts.append("\(start) to \(list[list.count - 1]) by \(step)")
        return parts.joined(separator: ", ")
    }

    /// The resolutions a mouse supports, read from the mouse. It describes them over several replies
    /// (pages), each asked for as sensor, direction (0 is x), page number; the description ends in zero.
    private func readDPIChoices(_ dev: Dev, feature: UInt16, function: UInt8, skipping: Int) async -> [Int] {
        var bytes: [UInt8] = []
        for page in 0..<32 {
            guard let r = await call(dev, feature, function, [0, 0, UInt8(page)]), r.count > 4 + skipping else { break }
            bytes += r[(4 + skipping)...]
            if bytes.count >= 2, bytes[bytes.count - 2] == 0, bytes[bytes.count - 1] == 0 { break }
        }
        let list = DPIList.values(fromBytes: bytes)
        return list.count > 20_000 ? [] : list     // an absurd answer is not a list
    }

    /// The features of Logitech gaming mice: extended resolution, report rate, adjustable triggers,
    /// and the onboard profile memory.
    private func readGamingStatus(_ dev: Dev, _ st: inout LogitechDeviceStatus) async {
        if await featureIndex(dev, 0x2202) != nil {
            // Reply: sensor, x (current, default), y (current, default), lift-off distance.
            st.hasDPI = true; st.usesExtendedDPI = true
            st.dpiMin = 100; st.dpiMax = 32000; st.dpiStep = 50
            st.dpiChoices = await readDPIChoices(dev, feature: 0x2202, function: 2, skipping: 3)
            if let lo = st.dpiChoices.first, let hi = st.dpiChoices.last {
                st.dpiMin = lo; st.dpiMax = hi
                st.dpiStep = zip(st.dpiChoices, st.dpiChoices.dropFirst()).map { $1 - $0 }.min() ?? 50
                log("\(dev.name): supports \(st.dpiChoices.count) resolutions, \(lo) to \(hi) DPI (\(Self.describeSteps(st.dpiChoices)))")
            }
            if let r = await call(dev, 0x2202, 5, [0]), r.count >= 14 {
                st.dpi = Int(r[5]) << 8 | Int(r[6])
                st.lod = Int(r[13])
            }
        }
        if await featureIndex(dev, 0x8061) != nil {
            st.hasReportRate = true
            if let r = await call(dev, 0x8061, 1) {
                let flags = Int(r[4]) << 8 | Int(r[5])
                st.reportRateChoices = (0..<7).filter { flags >> $0 & 1 == 1 }
            }
            if let r = await call(dev, 0x8061, 2) { st.reportRateIndex = Int(r[4]) }
        }
        if await featureIndex(dev, 0x1B0C) != nil, let caps = await call(dev, 0x1B0C, 0), caps.count >= 9 {
            // Capabilities: flags, button count, then the largest actuation, rapid-trigger and haptics values, each times 4.
            st.hasAnalogButtons = true
            st.analogMax = .init(actuation: Int(caps[6]) >> 2, rapidTrigger: Int(caps[7]) >> 2, haptics: Int(caps[8]) >> 2)
            st.analogButtons = []
            for i in 0..<min(Int(caps[5]), 2) {         // the firmware reports three; only left and right are the user's
                if let r = await call(dev, 0x1B0C, 2, [UInt8(i)]), r.count >= 8 {
                    st.analogButtons.append(.init(actuation: Int(r[5]) >> 2, rapidTrigger: Int(r[6]) >> 2, haptics: Int(r[7]) >> 2))
                }
            }
        }
        if await featureIndex(dev, 0x8100) != nil {
            st.hasOnboardProfiles = true
            if let r = await call(dev, 0x8100, 2) { st.runsOnboard = r[4] == 1 }      // 1 onboard, 2 host
            if let r = await call(dev, 0x8100, 0) { st.onboardFormat = Int(r[5]) }
            if st.onboardFormat == 8, dev.onboardProfile == nil, let feature = dev.features[0x8100] {
                dev.onboardProfile = await onboardProfileInfo(dev, feature)
            }
        }
    }

    /// Write the settings the user has chosen, and read each back so the log shows what stuck.
    private func applySettings(_ dev: Dev) async {
        guard let kind = dev.kind else { return }
        let s = settingsFor(kind)
        guard !s.isEmpty else { return }
        await applyGamingSettings(dev, s)

        if let dpi = s.dpi, dev.status.hasDPI, !dev.status.usesExtendedDPI {
            let clamped = DPIList.nearest(to: dpi, in: dev.status.dpiChoices) ?? min(max(dpi, dev.status.dpiMin), dev.status.dpiMax)
            _ = await call(dev, 0x2201, 3, [0, UInt8(clamped >> 8), UInt8(clamped & 0xFF)])
            if let r = await call(dev, 0x2201, 2, [0]), let d = HIDPPCurrentDPI(payload: HIDPP.payload(r)) {
                dev.status.dpi = d.dpi
                log("\(dev.name): resolution set to \(clamped), reads back \(dev.status.dpi ?? 0)")
            }
        }
        let wantsScrollForce = s.scrollForce != nil && dev.status.hasTunableTorque      // only a tunable ratchet has a scroll force
        if dev.status.hasSmartShift, s.wheelMode != nil || s.smartShift != nil || s.smartShiftThreshold != nil || wantsScrollForce {
            // Read the wheel as it is now (not as it was when last read: a mouse that reconnected may have forgotten its settings).
            if let (current, enhanced) = await readSmartShift(dev) {
                let writes = SmartShiftWrite.plan(enhanced ? .enhanced : .basic, current: current, settings: s, capabilities: dev.status.smartShiftDefaults)
                for write in writes {
                    if enhanced { _ = await call(dev, 0x2111, 2, write) }
                    else { _ = await call(dev, 0x2110, 1, write) }
                }
                if let last = writes.last, let (back, _) = await readSmartShift(dev) {
                    dev.status.wheelMode = back.mode
                    dev.status.smartShiftThreshold = back.autoDisengage
                    dev.status.scrollForce = back.torque
                    let force = enhanced ? " force \(last[2])" : ""
                    let backForce = back.torque.map { " force \($0)" } ?? ""
                    log("\(dev.name): wheel set to \(last[0] == 1 ? "free spin" : "ratchet") / \(last[1])\(force), reads back \(back.mode == .freeSpin ? "free spin" : "ratchet") / \(back.autoDisengage)\(backForce)")
                }
            } else {
                log("\(dev.name): could not read SmartShift, so the wheel was left as it is")
            }
        }
        // The wheel's direction: a chosen direction is worked out against macOS's setting (so it stays right if
        // that changes); otherwise the plain "reverse" switch.
        var wantInvert = s.invertScroll
        if let preference = s.scrollDirection, preference != .followSystem {
            wantInvert = preference.needsFlip(systemIsNatural: SystemScrolling.isNaturalNow)
        }
        if let invert = wantInvert, dev.status.hasHiResWheel, let r = await call(dev, 0x2121, 1),
           let current = HIDPPWheelMode(payload: HIDPP.payload(r)) {
            let mode = invert ? (current.raw | 0x04) : (current.raw & ~0x04)
            _ = await call(dev, 0x2121, 2, [mode])
            if let r2 = await call(dev, 0x2121, 1), let back = HIDPPWheelMode(payload: HIDPP.payload(r2)) {
                dev.status.invertScroll = back.inverted
                log("\(dev.name): scroll direction inverted = \(invert), reads back \(back.inverted)")
            }
        }
        if let invert = s.invertThumbWheel, dev.status.hasThumbWheel {
            await setThumbWheel(dev, divert: dev.thumbDiverted, invert: invert)
        }
        // Battery saving is only changed on a mouse that can switch it; on any other the bit stays as the mouse has it.
        let canSavePower = dev.status.hapticCapabilities?.powerSaveSupported == true
        if dev.status.hasHaptics, s.hapticsEnabled != nil || s.hapticLevel != nil || (s.hapticPowerSave != nil && canSavePower) {
            let enabled = s.hapticsEnabled ?? dev.status.hapticsEnabled ?? true
            let level = min(max(s.hapticLevel ?? dev.status.hapticLevel ?? 60, 0), 100)
            let powerSave = canSavePower ? (s.hapticPowerSave ?? dev.status.hapticPowerSave ?? false) : (dev.status.hapticPowerSave ?? false)
            _ = await call(dev, 0x19B0, 2, HIDPPHapticConfig.writeParams(enabled: enabled, powerSave: powerSave, level: level))
            if let r = await call(dev, 0x19B0, 1), let h = HIDPPHapticConfig(payload: HIDPP.payload(r)) {
                dev.status.hapticsEnabled = h.enabled
                dev.status.hapticPowerSave = h.powerSave
                dev.status.hapticLevel = h.level
                log("\(dev.name): haptics \(enabled ? "on" : "off") level \(level)\(canSavePower ? ", battery saving \(powerSave ? "on" : "off")" : ""), reads back \(h.enabled ? "on" : "off") / \(h.level)\(h.powerSave ? " (battery saving)" : "")")
            }
        }
        // Panel press: written only to a mouse that has said its force can change, and only when the chosen level is not where the
        // panel already is (read now, not as last read). Nothing is written on a read, and the force is read back to show what stuck.
        if let want = s.panelPress, let caps = dev.status.forceButton, PanelPress.mayWrite(dev.status.forceButton) {
            if let current = await readPanelForce(dev) {
                let currentLevel = PanelPressLevel(force: current.force, caps: caps)
                if want != currentLevel {
                    let force = want.force(caps)
                    _ = await call(dev, 0x19C0, 3, PanelPress.writeParams(button: caps.button, force: force))
                    if let back = await readPanelForce(dev) {
                        dev.status.panelForce = back.force
                        dev.status.panelPress = PanelPressLevel(force: back.force, caps: caps)
                        log("\(dev.name): panel press set to \(want.title) (\(force)), reads back \(back.force)\(dev.status.panelPress.map { " (\($0.title))" } ?? "")")
                    }
                }
            } else {
                log("\(dev.name): could not read the panel press, so it was left as it is")
            }
        }
    }

    /// Settings for gaming mice. The mode comes first: while a mouse runs its own stored profile, the
    /// host-side settings below would be ignored (or fight it), so they are left alone.
    private func applyGamingSettings(_ dev: Dev, _ s: DeviceSettings) async {
        let st = dev.status
        // Mode first. A gaming mouse in onboard mode ignores the host's resolution, rate and trigger
        // settings (they snap back), so Perch switches it to host mode before applying them.
        if st.hasOnboardProfiles, let onMouse = s.runOnMouse {
            let want: UInt8 = onMouse ? 1 : 2
            if dev.status.runsOnboard != onMouse {
                _ = await call(dev, 0x8100, 1, [want])
                try? await Task.sleep(for: .milliseconds(300))
            }
            if let r = await call(dev, 0x8100, 2) {
                dev.status.runsOnboard = r[4] == 1
                dev.hostModeByPerch = r[4] != 1
                log("\(dev.name): mode \(onMouse ? "onboard (its own profile)" : "host (Perch)"), reads back \(r[4] == 1 ? "onboard" : "host")")
            }
        }
        if dev.status.runsOnboard == true, s.runOnMouse == true { await activateOnboardProfile(dev) }
        if s.runOnMouse == true || dev.status.runsOnboard == true { return }

        if st.usesExtendedDPI, s.dpi != nil || s.liftOffDistance != nil {
            let wanted = s.dpi ?? st.dpi ?? 800
            let x = DPIList.nearest(to: wanted, in: st.dpiChoices) ?? min(max(wanted, 100), 32000)
            let lod = UInt8(clamping: s.liftOffDistance ?? st.lod ?? 2)
            _ = await call(dev, 0x2202, 6, [0, UInt8(x >> 8), UInt8(x & 0xFF), UInt8(x >> 8), UInt8(x & 0xFF), lod])
            if let r = await call(dev, 0x2202, 5, [0]), r.count >= 14 {
                dev.status.dpi = Int(r[5]) << 8 | Int(r[6]); dev.status.lod = Int(r[13])
                log("\(dev.name): resolution set to \(x), reads back \(dev.status.dpi ?? 0)")
            }
        }
        if let rate = s.reportRate, st.hasReportRate, st.reportRateChoices.contains(rate) {
            _ = await call(dev, 0x8061, 3, [UInt8(rate)])
            if let r = await call(dev, 0x8061, 2) {
                dev.status.reportRateIndex = Int(r[4])
                log("\(dev.name): report rate set to \(SettingsText.hertz(rate)), reads back \(SettingsText.hertz(Int(r[4])))")
            }
        }
        if st.hasAnalogButtons {
            for i in 0..<min(st.analogButtons.count, 2) {
                let act = s.triggerActuation.flatMap { $0.indices.contains(i) ? $0[i] : nil }
                let rt = s.triggerRapid.flatMap { $0.indices.contains(i) ? $0[i] : nil }
                let hap = s.triggerHaptics.flatMap { $0.indices.contains(i) ? $0[i] : nil }
                guard act != nil || rt != nil || hap != nil,
                      let cur = await call(dev, 0x1B0C, 2, [UInt8(i)]), cur.count >= 8 else { continue }
                // Values are held in the top six bits; the low bit of the rapid-trigger byte belongs to the
                // firmware and is kept as it is.
                let wireAct = act.map { UInt8(min(max($0, 1), st.analogMax.actuation) << 2) } ?? cur[5]
                let wireRT = rt.map { UInt8(min(max($0, 1), st.analogMax.rapidTrigger) << 2) | (cur[6] & 0x01) } ?? cur[6]
                let wireHap = hap.map { UInt8(min(max($0, 0), st.analogMax.haptics) << 2) } ?? cur[7]
                _ = await call(dev, 0x1B0C, 1, [UInt8(i), wireAct, wireRT, wireHap])
                if let back = await call(dev, 0x1B0C, 2, [UInt8(i)]), back.count >= 8 {
                    dev.status.analogButtons[i] = .init(actuation: Int(back[5]) >> 2, rapidTrigger: Int(back[6]) >> 2, haptics: Int(back[7]) >> 2)
                    log("\(dev.name): \(i == 0 ? "left" : "right") button actuation \(Int(back[5]) >> 2), rapid trigger \(Int(back[6]) >> 2), haptics \(Int(back[7]) >> 2)")
                }
            }
        }
    }

    /// The thumb wheel: whether Perch gets its rotation (so it can be bound), and its direction.
    private func setThumbWheel(_ dev: Dev, divert: Bool, invert: Bool?) async {
        let currentInvert = invert ?? dev.status.invertThumbWheel ?? false
        _ = await call(dev, 0x2150, 2, [divert ? 1 : 0, currentInvert ? 1 : 0])
        if let r = await call(dev, 0x2150, 1), let t = HIDPPThumbWheelStatus(payload: HIDPP.payload(r)) {
            dev.thumbDiverted = t.diverted
            dev.status.invertThumbWheel = t.inverted
            log("\(dev.name): thumb wheel diverted=\(divert) invert=\(currentInvert), reads back \(r[4]) / \(r[5])")
        }
    }

    /// Re-read and re-apply, after the user changes a setting or a device wakes.
    /// Send the chosen settings to the devices, or only to the given ones (a change to one mouse must not rewrite another's wheel,
    /// haptics or ratchet).
    func reapplySettings(only kinds: Set<DeviceKind>? = nil) {
        for dev in devices.values where dev.ready {
            if let kinds, let kind = dev.kind, !kinds.contains(kind) { continue }
            Task { await self.applySettings(dev); await self.readStatus(dev); self.publishStatus() }
        }
    }

    /// Refresh batteries and so on (called every couple of minutes).
    func refreshAll() {
        for dev in devices.values where dev.ready {
            Task { await self.readStatus(dev); self.publishStatus() }
        }
    }

    /// HapticFeedback function that plays a waveform (fn4, `[waveform, 0]`; fn3 is a harmless query that answers with zeros).
    /// A constant: fn5 stops a waveform and fn6 is not a function on the MX Master 4, so nothing may choose another one.
    nonisolated static let hapticPlayFunction: UInt8 = 4

    /// Play a haptic pattern on every device that can.
    func playHaptic(_ waveform: Int) { playHaptic(waveform, on: nil) }

    /// A Haptic pulse action: its own pattern on every device, or, when it left the pattern to Perch (nil), the pattern each kind of device starts on
    /// among the ones it can play (Light tap on an MX Master 4, which has no 17). Each kind is played once.
    func playHapticAction(_ waveform: Int?) {
        if let waveform { playHaptic(waveform); return }
        var played = Set<DeviceKind>()
        for dev in devices.values where dev.ready && dev.status.hasHaptics {
            guard let kind = dev.kind, played.insert(kind).inserted else { continue }
            playHaptic(HapticPattern.playable(nil, capabilities: dev.status.hapticCapabilities), on: kind)
        }
    }

    /// Whether at least one ready device of the given kind (or any kind when nil) supports haptics.
    func hasHaptics(on kind: DeviceKind?) -> Bool {
        devices.values.contains { dev in
            dev.ready && dev.status.hasHaptics && (kind == nil || dev.kind == kind)
        }
    }

    /// Play a haptic pattern on the devices of one kind (every kind when nil) that have haptics and list the pattern as one
    /// they can play. A device whose list lacks it is skipped and the log says so; a device that did not give a list is tried.
    func playHaptic(_ waveform: Int, on kind: DeviceKind?) {
        for dev in devices.values where dev.ready && dev.status.hasHaptics {
            if let kind, dev.kind != kind { continue }
            if let caps = dev.status.hapticCapabilities, !caps.supports(waveform) {
                if dev.skippedWaveforms.insert(waveform).inserted {
                    log("\(dev.name): haptic pattern \(waveform) is not in its list, so it was skipped (said once)")
                }
                continue
            }
            Task {
                let r = await self.call(dev, 0x19B0, Self.hapticPlayFunction, [UInt8(clamping: waveform), 0])
                self.log("\(dev.name): haptic pattern \(waveform) \(r == nil ? "was refused" : "played")")
            }
        }
    }

    // MARK: Desk KVM Easy-Switch (opt-in)

    /// Ready Logitech devices that report Easy-Switch channels.
    func easySwitchDevices() -> [DeskKvmEasySwitchDevice] {
        devices.values
            .compactMap { dev -> DeskKvmEasySwitchDevice? in
                guard dev.ready, let es = dev.status.easySwitch else { return nil }
                let hosts = es.hosts.map { DeskKvmEasySwitchHost(index: $0.index, paired: $0.paired, busTitle: $0.busTitle, name: $0.name) }
                return DeskKvmEasySwitchDevice(kind: dev.kind?.rawValue ?? "", name: dev.name, count: es.count, current: es.current, hosts: hosts)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func sendHostSwitch(_ dev: Dev, hostIndex: Int, allowed: Bool) async -> Bool {
        guard allowed, HIDPPPolicy.mayCall(HIDPPPolicy.optInHostSwitch, allowHostSwitch: true) else {
            logRefusal("0x1814 fn1 (host switch not enabled)")
            return false
        }
        guard let idx = await featureIndex(dev, 0x1814) else { return false }
        _ = await request(dev.link, dev.index, feature: idx, function: 1, params: [UInt8(hostIndex)], timeout: 0.8)
        log("\(dev.name): switched to Easy-Switch channel \(hostIndex + 1)")
        return true
    }

    /// Opt-in Desk KVM Easy-Switch host switch (1-based channel 1...3). Always refuses when disabled or unpaired.
    func switchEasySwitchHost(to channel: Int, deviceKind: String? = nil, allowed: Bool) async -> Result<String, AutomationError> {
        guard allowed else {
            return .failure(AutomationError("Easy-Switch host switching is turned off in Desk KVM settings.", kind: .validation))
        }
        let candidates = devices.values.filter { $0.ready && $0.status.easySwitch != nil }
        let target: Dev?
        if let raw = deviceKind?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            target = candidates.first { $0.kind?.rawValue.caseInsensitiveCompare(raw) == .orderedSame }
                ?? candidates.first { $0.name.localizedCaseInsensitiveContains(raw) }
        } else {
            target = candidates.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.first
        }
        guard let dev = target, let es = dev.status.easySwitch else {
            let msg = (deviceKind?.isEmpty == false)
                ? "No connected Easy-Switch device matched \"\(deviceKind!)\"."
                : "No Logitech Easy-Switch device is connected."
            return .failure(AutomationError(msg, kind: .notFound))
        }
        let hostIndex = channel - 1
        guard hostIndex >= 0, hostIndex < es.count else {
            return .failure(AutomationError("Channel \(channel) is out of range on \(dev.name) (valid channels: 1 to \(es.count)).", kind: .validation))
        }
        guard let host = es.hosts.first(where: { $0.index == hostIndex }), host.paired else {
            return .failure(AutomationError("Channel \(channel) is not paired on \(dev.name).", kind: .validation))
        }
        if es.current == hostIndex {
            return .success("\(dev.name) is already on channel \(channel).")
        }
        let ok = await sendHostSwitch(dev, hostIndex: hostIndex, allowed: allowed)
        return ok
            ? .success("Switched \(dev.name) to channel \(channel).")
            : .failure(AutomationError("\(dev.name) does not support Easy-Switch host switching.", kind: .invalid))
    }

    // MARK: Onboard profiles (gaming mice)

    /// Which sector holds the enabled profile and which resolution step it starts on.
    private func onboardProfileInfo(_ dev: Dev, _ feature: UInt8) async -> (sector: Int, defaultStep: Int)? {
        guard let directory = await readOnboardSector(dev, feature, 0),
              UInt16(directory[253]) << 8 | UInt16(directory[254]) == CRC16.ccitt(Array(directory.dropLast(2))) else { return nil }
        var i = 0
        while i + 3 < directory.count, !(directory[i] == 0xFF && directory[i + 1] == 0xFF) {
            if directory[i + 2] != 0 {
                let sector = Int(directory[i]) << 8 | Int(directory[i + 1])
                guard let bytes = await readOnboardSector(dev, feature, sector), let profile = OnboardProfileV8(sector: bytes) else { return nil }
                return (sector, profile.defaultStep)
            }
            i += 4
        }
        return nil
    }

    /// Writing a profile to a mouse does not make it use it: a mouse keeps running the resolution step
    /// it had selected. So select the stored profile, then its default step, so what was saved takes effect now.
    private func activateOnboardProfile(_ dev: Dev) async {
        guard let feature = dev.features[0x8100] else { return }
        if let info = await onboardProfileInfo(dev, feature) { dev.onboardProfile = info }
        guard let info = dev.onboardProfile else { return }
        _ = await requestWithRetry(dev, feature, 3, [UInt8(info.sector >> 8), UInt8(info.sector & 0xFF)])
        _ = await requestWithRetry(dev, feature, 0xC, [UInt8(info.defaultStep)])
        if let r = await call(dev, 0x2202, 5, [0]), r.count >= 14 {
            dev.status.dpi = Int(r[5]) << 8 | Int(r[6])
            log("\(dev.name): loaded its stored profile (sector \(info.sector)), resolution step \(info.defaultStep), now \(dev.status.dpi ?? 0) DPI")
        }
    }

    /// What happened when a profile was written to a mouse, for the Devices page and the log.
    struct OnboardOutcome {
        var succeeded: Bool
        var lines: [String]
    }

    private func requestWithRetry(_ dev: Dev, _ feature: UInt8, _ function: UInt8, _ params: [UInt8], tries: Int = 3) async -> [UInt8]? {
        for _ in 0..<tries {
            if let r = await request(dev.link, dev.index, feature: feature, function: function, params: params, timeout: 1.5) { return r }
        }
        return nil
    }

    /// One 255-byte sector of the mouse's onboard memory, or nil if any part of it could not be read.
    private func readOnboardSector(_ dev: Dev, _ feature: UInt8, _ sector: Int) async -> [UInt8]? {
        var out: [UInt8] = []
        for offset in stride(from: 0, to: 240, by: 16) {
            guard let r = await requestWithRetry(dev, feature, 5, [UInt8(sector >> 8), UInt8(sector & 0xFF), UInt8(offset >> 8), UInt8(offset & 0xFF)])
            else { return nil }
            out += r[4..<20]
        }
        // The last chunk starts at 239 so that it ends on the final byte.
        guard let r = await requestWithRetry(dev, feature, 5, [UInt8(sector >> 8), UInt8(sector & 0xFF), 0, 239]) else { return nil }
        out += r[4..<20].suffix(15)
        return out.count == OnboardProfileV8.sectorSize ? out : nil
    }

    /// Write one sector: announce it, send it sixteen bytes at a time, then say it is finished.
    private func writeOnboardSector(_ dev: Dev, _ feature: UInt8, _ sector: Int, _ bytes: [UInt8]) async -> Bool {
        let length = bytes.count
        guard await requestWithRetry(dev, feature, 6, [UInt8(sector >> 8), UInt8(sector & 0xFF), 0, 0, UInt8(length >> 8), UInt8(length & 0xFF)]) != nil
        else { return false }
        var offset = 0
        while offset < length {
            guard await requestWithRetry(dev, feature, 7, Array(bytes[offset..<min(offset + 16, length)])) != nil else { return false }
            offset += 16
        }
        return await requestWithRetry(dev, feature, 8, []) != nil
    }

    private static var backupFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("TrackballRemapper/backups", isDirectory: true)
    }

    /// Change the profile a gaming mouse runs on its own. Everything that could go wrong is
    /// checked first: the mouse must answer, the profile sector must be one we understand (its
    /// checksum must match), a copy of it is saved before anything is written, and afterwards the
    /// sector is read back and compared. If the read-back differs, the original is written back.
    /// `modify` changes the profile in place; leaving it alone is a harmless "write what is there".
    func updateOnboardProfile(for kind: DeviceKind, dryRun: Bool = false, force: Bool = false,
                              _ modify: (inout OnboardProfileV8) -> Void) async -> OnboardOutcome {
        var lines: [String] = []
        func fail(_ text: String) -> OnboardOutcome { lines.append(text); log("onboard: \(text)"); return OnboardOutcome(succeeded: false, lines: lines) }

        guard let dev = devices.values.first(where: { $0.kind == kind && $0.ready }), let feature = dev.features[0x8100] else {
            return fail("\(kind.title) is not connected or did not answer. Move the mouse to wake it and try again.")
        }
        guard let directory = await readOnboardSector(dev, feature, 0) else { return fail("Could not read the mouse's profile list.") }
        guard UInt16(directory[253]) << 8 | UInt16(directory[254]) == CRC16.ccitt(Array(directory.dropLast(2))) else {
            return fail("The mouse's profile list failed its checksum, so nothing was written.")
        }
        // Entries of four bytes: sector (2), enabled (1), spare (1); FFFF ends the list.
        var enabled: [Int] = []
        var i = 0
        while i + 3 < directory.count, !(directory[i] == 0xFF && directory[i + 1] == 0xFF) {
            if directory[i + 2] != 0 { enabled.append(Int(directory[i]) << 8 | Int(directory[i + 1])) }
            i += 4
        }
        guard !enabled.isEmpty else { return fail("The mouse has no enabled profile.") }

        var originals: [(sector: Int, bytes: [UInt8], profile: OnboardProfileV8)] = []
        for sector in enabled {
            guard let bytes = await readOnboardSector(dev, feature, sector) else { return fail("Could not read profile sector \(sector).") }
            guard let profile = OnboardProfileV8(sector: bytes) else {
                return fail("Profile sector \(sector) is not in a format Perch understands (its checksum does not match), so nothing was written.")
            }
            originals.append((sector, bytes, profile))
        }

        // A copy of everything about to be changed, before anything is.
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backup = Self.backupFolder.appendingPathComponent("\(kind.rawValue)-before-write-\(stamp).txt")
        let text = ([(0, directory)] + originals.map { ($0.sector, $0.bytes) })
            .map { String(format: "%04X ", $0.0) + $0.1.map { String(format: "%02X", $0) }.joined() }.joined(separator: "\n") + "\n"
        do {
            try FileManager.default.createDirectory(at: Self.backupFolder, withIntermediateDirectories: true)
            try text.write(to: backup, atomically: true, encoding: .utf8)
            lines.append("Saved a copy of the mouse's current profile to \(backup.path).")
        } catch {
            return fail("Could not save a backup copy first (\(error.localizedDescription)), so nothing was written.")
        }

        var wrote = 0
        for original in originals {
            var edited = original.profile
            modify(&edited)
            let new = edited.serialised()
            if new == original.bytes, !force { lines.append("Profile sector \(original.sector) already matches."); continue }
            if dryRun { lines.append("Would write profile sector \(original.sector) (\(zip(new, original.bytes).filter { $0 != $1 }.count) bytes differ)."); continue }

            var ok = await writeOnboardSector(dev, feature, original.sector, new)
            if ok, let back = await readOnboardSector(dev, feature, original.sector) { ok = back == new } else { ok = false }
            if ok {
                wrote += 1
                lines.append("Wrote profile sector \(original.sector) and read it back: it matches.")
            } else {
                _ = await writeOnboardSector(dev, feature, original.sector, original.bytes)
                let restored = await readOnboardSector(dev, feature, original.sector) == original.bytes
                return fail("Writing sector \(original.sector) did not verify. " + (restored ? "The original profile was put back." : "The original could not be confirmed back: restore from \(backup.lastPathComponent)."))
            }
        }
        if wrote > 0 || force {
            // Make the mouse pick it up now, if it is running its own profile.
            if let mode = await call(dev, 0x8100, 2), mode[4] == 1 {
                await activateOnboardProfile(dev)
                lines.append("The mouse loaded the new profile (it is running its own profile).")
            } else {
                dev.onboardProfile = await onboardProfileInfo(dev, feature)
                lines.append("Saved. The mouse will use it when it next runs its own profile (turn on \"Run from the mouse's own memory\").")
            }
        }
        log("onboard: \(kind.title): \(lines.joined(separator: " "))")
        return OnboardOutcome(succeeded: true, lines: lines)
    }
}
