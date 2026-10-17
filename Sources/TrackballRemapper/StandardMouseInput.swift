import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// Reads the ordinary mouse buttons of gaming mice (the PRO X2 SUPERSTRIKE and friends) from
/// their HID interface **without seizing it**, so macOS keeps working exactly as before. A press
/// of button 4 on such a mouse is just "button 4": this is how Perch learns it came from this
/// mouse, so a binding for it can be run and the original click swallowed.
///
/// It also notes movement, so the engine knows which mouse is in use before a button goes down.
///
/// A gaming mouse can report 8000 times a second, so this runs on its own queue and only hands the
/// app thread what it needs: button changes, and "this mouse is moving" a few times a second.
/// (Handling every report on the main thread made the pointer stutter.)
final class StandardMouseInput {
    /// A mouse button (0 left, 1 right, 2 middle, 3 back, 4 forward) changed.
    var onButton: ((DeviceKind, Int, Bool) -> Void)?
    /// The mouse moved: it is the one in use.
    var onActivity: ((DeviceKind) -> Void)?

    /// Lightspeed receivers. A receiver can in principle hold several mice; only one gaming model is
    /// supported so far, so what comes through one is attributed to it.
    private static let receiverProductIDs = [0xC54D, 0xC547]
    private let kind: DeviceKind
    private var manager: IOHIDManager?
    private var lastActivity: TimeInterval = 0
    private let queue = DispatchQueue(label: "perch.standard-mouse-input", qos: .userInteractive)

    init(kind: DeviceKind) { self.kind = kind }

    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [[String: Any]] = Self.receiverProductIDs.map {
            [kIOHIDVendorIDKey: 0x046D, kIOHIDProductIDKey: $0,
             kIOHIDPrimaryUsagePageKey: 0x01, kIOHIDPrimaryUsageKey: 0x02]      // generic desktop, mouse
        }
        IOHIDManagerSetDeviceMatchingMultiple(mgr, match as CFArray)
        // Buttons (page 9) and pointer movement (page 1, X and Y) only.
        IOHIDManagerSetInputValueMatchingMultiple(mgr, [
            [kIOHIDElementUsagePageKey: 0x09],
            [kIOHIDElementUsagePageKey: 0x01, kIOHIDElementUsageKey: 0x30],
            [kIOHIDElementUsagePageKey: 0x01, kIOHIDElementUsageKey: 0x31],
            [kIOHIDElementUsagePageKey: 0x01, kIOHIDElementUsageKey: 0x38],     // the wheel
        ] as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(mgr, { context, _, _, value in
            guard let context else { return }
            Unmanaged<StandardMouseInput>.fromOpaque(context).takeUnretainedValue().handle(value)
        }, context)
        // Open first, then hand it to its queue and activate: the other way round trips an assertion.
        let result = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDispatchQueue(mgr, queue)
        IOHIDManagerActivate(mgr)
        Log.info(String(format: "standard mouse input: HID manager open -> 0x%08X", UInt32(bitPattern: result)))
        manager = mgr
    }

    func stop() {
        guard let mgr = manager else { return }
        IOHIDManagerCancel(mgr)
        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
    }

    /// Runs on `queue`, not the main thread.
    private func handle(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(element), usage = IOHIDElementGetUsage(element)
        let kind = self.kind
        if page == 0x09 {
            guard (1...5).contains(Int(usage)) else { return }
            let button = Int(usage) - 1, down = IOHIDValueGetIntegerValue(value) != 0
            DispatchQueue.main.async { [weak self] in self?.onButton?(kind, button, down) }
        } else if IOHIDValueGetIntegerValue(value) != 0 {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastActivity > 0.05 else { return }     // at most 20 a second
            lastActivity = now
            DispatchQueue.main.async { [weak self] in self?.onActivity?(kind) }
        }
    }
}
