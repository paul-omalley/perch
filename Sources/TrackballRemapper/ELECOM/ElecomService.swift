import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// What the Devices page shows about the IST Pro's resolution stages.
struct ElecomStatus: Equatable {
    /// Ways to reach the mouse right now: "wired", "dongle".
    var routes: [String] = []
    /// The stages last sent to the mouse and confirmed by it (the mouse cannot be asked for them).
    var lastSent: [Int]?
    var lastSentAt: Date?
    var message: String?
}

/// Sets the IST Pro's three resolution stages, the way ELECOM Mouse Assistant does (see
/// `ElecomIstPro`). It reaches the mouse by whichever of its two HID interfaces are present: the
/// mouse's own over a cable, and the Bridge G1000 dongle's. Each message is a feature report that the
/// mouse answers; a stage only counts as set when its answer matches.
@MainActor
final class ElecomService {
    var settingsFor: (DeviceKind) -> DeviceSettings = { _ in DeviceSettings() }
    var onStatusChanged: ((ElecomStatus) -> Void)?
    var echo: ((String) -> Void)?

    private(set) var status = ElecomStatus() { didSet { if status != oldValue { onStatusChanged?(status) } } }

    private struct Route {
        let device: IOHIDDevice
        let name: String
        let bridged: Bool
    }

    private static let vendorID = 0x056E
    private static let wiredMouse = 0x018A
    private static let bridge = 0x01A9

    private var manager: IOHIDManager?
    private var routes: [Route] = []
    /// What each route last had confirmed, so an unchanged setting is not sent again.
    private var confirmed: [String: [Int]] = [:]
    private let queue = DispatchQueue(label: "perch.elecom", qos: .userInitiated)
    private func log(_ s: String) { Log.info("elecom: \(s)"); echo?(s) }

    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [[String: Any]] = [Self.wiredMouse, Self.bridge].map {
            [kIOHIDVendorIDKey: Self.vendorID, kIOHIDProductIDKey: $0]
        }
        IOHIDManagerSetDeviceMatchingMultiple(mgr, match as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, device in
            guard let context else { return }
            let service = Unmanaged<ElecomService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.added(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { context, _, _, device in
            guard let context else { return }
            let service = Unmanaged<ElecomService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.removed(device) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        log(String(format: "HID manager open -> 0x%08X", UInt32(bitPattern: result)))
        manager = mgr
    }

    func stop() {
        guard let mgr = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        routes.removeAll()
        status.routes = []
    }

    // MARK: Devices

    private func added(_ device: IOHIDDevice) {
        func prop(_ k: String) -> Int { (IOHIDDeviceGetProperty(device, k as CFString) as? Int) ?? 0 }
        // Only the interface that carries 64-byte feature reports is the one that takes these messages.
        guard prop(kIOHIDMaxFeatureReportSizeKey) >= ElecomIstPro.reportLength else { return }
        let bridged = prop(kIOHIDProductIDKey) == Self.bridge
        routes.append(Route(device: device, name: bridged ? "dongle" : "wired", bridged: bridged))
        status.routes = routes.map(\.name)
        log("IST Pro reachable \(bridged ? "through the dongle" : "by cable")")
        // A mouse that has just appeared has forgotten nothing, but it may not have ours: send after it settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.apply(force: true) }
    }

    private func removed(_ device: IOHIDDevice) {
        routes.removeAll { $0.device == device }
        confirmed = confirmed.filter { key, _ in routes.contains { $0.name == key } }
        status.routes = routes.map(\.name)
    }

    // MARK: Sending

    /// Send the stages the user has chosen, to every route that is there. Does nothing if none are chosen.
    func apply(force: Bool = false) {
        guard let chosen = settingsFor(.istPro).cpiStages, !routes.isEmpty else { return }
        let stages = (0..<ElecomIstPro.stageCount).map { ElecomIstPro.clamped($0 < chosen.count ? chosen[$0] : ElecomIstPro.defaultStages[$0]) }
        let targets = routes.filter { force || confirmed[$0.name] != stages }
        guard !targets.isEmpty else { return }

        let work = targets.map { ($0.name, $0.device, $0.bridged) }
        queue.async { [weak self] in
            var results: [(String, Bool, String)] = []
            for (name, device, bridged) in work {
                let (ok, why) = Self.send(stages: stages, to: device, bridged: bridged)
                results.append((name, ok, why))
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finished(stages: stages, results: results) }
            }
        }
    }

    private func finished(stages: [Int], results: [(String, Bool, String)]) {
        for (name, ok, why) in results {
            if ok { confirmed[name] = stages }
            log("\(name): resolution stages \(stages) \(ok ? "confirmed by the mouse" : "NOT confirmed (\(why))")")
        }
        let good = results.filter(\.1).map(\.0)
        if good.isEmpty {
            status.message = "The mouse did not confirm the change (\(results.first?.2 ?? "no answer"))."
        } else {
            status.lastSent = stages
            status.lastSentAt = Date()
            status.message = nil
        }
    }

    /// One route: each message is sent, then its answer read until it matches. Runs off the main thread.
    private nonisolated static func send(stages: [Int], to device: IOHIDDevice, bridged: Bool) -> (Bool, String) {
        for request in ElecomIstPro.sequence(stages: stages, bridged: bridged) {
            var out = request
            let sent = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, CFIndex(ElecomIstPro.reportID), &out, out.count)
            guard sent == kIOReturnSuccess else { return (false, String(format: "write refused 0x%08X", UInt32(bitPattern: sent))) }

            var matched = false
            for _ in 0..<8 where !matched {
                usleep(12_000)
                var buffer = [UInt8](repeating: 0, count: ElecomIstPro.reportLength)
                var length = buffer.count
                let got = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, CFIndex(ElecomIstPro.reportID), &buffer, &length)
                if got == kIOReturnSuccess, ElecomIstPro.answers(buffer, request: request, bridged: bridged) { matched = true }
            }
            if !matched { return (false, "no matching answer") }
        }
        return (true, "")
    }
}
