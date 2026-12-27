import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// Reads raw HID input reports from ELECOM devices **without seizing them**
/// (`kIOHIDOptionsTypeNone`), so macOS and every other client keep working.
///
/// This is how the vendor's own agent learns *which* device and *which* physical
/// button fired, and it is the only way to see the HUGE's Fn1 to Fn3 buttons,
/// which sit in bits the HUGE's report descriptor does not declare and which
/// macOS therefore discards.
final class HIDInput {
    /// A button bit changed: (bit, isDown, productID).
    var onButton: ((Int, Bool, Int) -> Void)?
    /// Raw movement counts: (dx, dy, productID).
    var onMotion: ((Double, Double, Int) -> Void)?
    /// A wheel or tilt notch: (direction, productID). Called once per notch.
    var onWheel: ((WheelDirection, Int) -> Void)?
    /// Which of the known mice are plugged in or paired changed.
    var onConnectionsChanged: ((Set<DeviceKind>) -> Void)?
    /// Every report, for the probe: (productID, deviceName, reportID, bytes).
    var onReport: ((Int, String, UInt8, [UInt8]) -> Void)?

    private(set) var openResult: IOReturn = kIOReturnNotReady
    var isOpen: Bool { openResult == kIOReturnSuccess }
    var deviceCount: Int { states.count }
    /// The known mice that are connected right now.
    var connectedKinds: Set<DeviceKind> { Set(states.values.compactMap { DeviceKind.from(productID: $0.productID) }) }
    var deviceSummaries: [String] {
        states.values.map { String(format: "%@ (0x%04X)", $0.name, $0.productID) }.sorted()
    }

    private var manager: IOHIDManager?
    private var states: [UnsafeMutableRawPointer: DeviceState] = [:]

    private final class DeviceState {
        let productID: Int
        let name: String
        let layout: ReportLayout?
        var tracker = ButtonEdgeTracker()
        let buffer: UnsafeMutablePointer<UInt8>
        static let bufferSize = 64
        var lastMotionLog: TimeInterval = 0
        var lastButtons: UInt8 = 0

        init(productID: Int, name: String, layout: ReportLayout?) {
            self.productID = productID
            self.name = name
            self.layout = layout
            self.buffer = .allocate(capacity: DeviceState.bufferSize)
            self.buffer.initialize(repeating: 0, count: DeviceState.bufferSize)
        }
        deinit { buffer.deallocate() }
    }

    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [kIOHIDVendorIDKey: ElecomDevices.vendorID]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, device in
            guard let context else { return }
            Unmanaged<HIDInput>.fromOpaque(context).takeUnretainedValue().deviceAdded(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { context, _, _, device in
            guard let context else { return }
            Unmanaged<HIDInput>.fromOpaque(context).takeUnretainedValue().deviceRemoved(device)
        }, context)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        // Non-seizing. If Input Monitoring is not granted this returns
        // kIOReturnNotPermitted and the health timer retries.
        openResult = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = mgr
        Log.info(String(format: "HID manager open -> 0x%08X (%@)", UInt32(bitPattern: openResult),
                        isOpen ? "ok" : "not open"))
    }

    func stop() {
        guard let mgr = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        states.removeAll()
        openResult = kIOReturnNotReady
        onConnectionsChanged?([])
    }

    /// Recreate the manager, used when the first open was refused.
    func restart() {
        stop()
        start()
    }

    // MARK: Devices

    private func deviceAdded(_ device: IOHIDDevice) {
        func prop<T>(_ key: String) -> T? { IOHIDDeviceGetProperty(device, key as CFString) as? T }
        let pid: Int = prop(kIOHIDProductIDKey) ?? 0
        let name: String = prop(kIOHIDProductKey) ?? ElecomDevices.name(productID: pid)
        let usagePage: Int = prop(kIOHIDPrimaryUsagePageKey) ?? 0
        let usage: Int = prop(kIOHIDPrimaryUsageKey) ?? 0
        let layout = ElecomDevices.layout(productID: pid)

        let key = Unmanaged.passUnretained(device).toOpaque()
        let state = DeviceState(productID: pid, name: name, layout: layout)
        states[key] = state

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(
            device, state.buffer, DeviceState.bufferSize,
            { context, _, sender, _, reportID, report, length in
                guard let context, let sender else { return }
                Unmanaged<HIDInput>.fromOpaque(context).takeUnretainedValue()
                    .handleReport(sender: sender, reportID: UInt8(truncatingIfNeeded: reportID),
                                  report: report, length: length)
            }, context)
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)

        Log.info(String(format: "HID device added: %@ pid=0x%04X usagePage=0x%X usage=0x%X layout=%@",
                        name, pid, usagePage, usage, layout == nil ? "none (logged only)" : "known"))
        onConnectionsChanged?(connectedKinds)
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        let key = Unmanaged.passUnretained(device).toOpaque()
        if let state = states.removeValue(forKey: key) {
            Log.info(String(format: "HID device removed: %@ pid=0x%04X", state.name, state.productID))
            onConnectionsChanged?(connectedKinds)
            DispatchQueue.main.async { MainActor.assumeIsolated { MicService.shared.deviceLost() } }
        }
    }

    // MARK: Reports

    private func handleReport(sender: UnsafeMutableRawPointer, reportID: UInt8,
                              report: UnsafeMutablePointer<UInt8>, length: CFIndex) {
        guard let state = states[sender] else { return }
        let bytes = Array(UnsafeBufferPointer(start: report, count: length))

        if let onReport {
            // Throttle pure-motion reports so a probe log stays readable. Always
            // log when the button byte (second byte after the ID) changes.
            let buttonByte = bytes.count > 1 ? bytes[1] : 0
            let now = ProcessInfo.processInfo.systemUptime
            if buttonByte != state.lastButtons || now - state.lastMotionLog > 0.1 {
                state.lastButtons = buttonByte
                state.lastMotionLog = now
                onReport(state.productID, state.name, reportID, bytes)
            }
        }

        guard let layout = state.layout,
              let parsed = ReportParser.parse(reportID: reportID, bytes: bytes, layout: layout) else { return }

        for edge in state.tracker.edges(for: parsed.buttons) {
            onButton?(edge.bit, edge.down, state.productID)
        }
        for direction in WheelDirection.from(wheel: parsed.wheel, pan: parsed.pan) {
            onWheel?(direction, state.productID)
        }
        if parsed.dx != 0 || parsed.dy != 0 {
            onMotion?(Double(parsed.dx), Double(parsed.dy), state.productID)
        }
    }
}
