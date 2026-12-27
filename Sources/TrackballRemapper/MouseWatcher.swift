import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// A mouse seen on USB or Bluetooth, as much as its HID descriptor says.
struct DetectedMouse: Equatable, Hashable {
    var vendorID: Int
    var productID: Int
    var name: String
    var maker: String
    var buttonCount: Int
    var hasScrollWheel: Bool
    var transport: String
    /// An ID other than the USB one (a Logitech device on a receiver is told apart by its name).
    var idOverride: DeviceKind?
    /// Where the details came from.
    var source = "USB"

    var kind: DeviceKind { idOverride ?? DeviceKind.custom(vendorID: vendorID, productID: productID) }

    var family: DeviceFamily {
        switch vendorID {
        case 0x046D: return .logitech
        case 0x056E: return .elecom
        default: return .other
        }
    }

    /// Traits to register this mouse with, from what the descriptor says.
    var traits: DeviceTraits {
        DeviceTraits(name: name, maker: maker, vendorID: vendorID, productID: productID, family: family,
                     buttonCount: buttonCount, hasScrollWheel: hasScrollWheel,
                     isTrackball: LinkedDevices.keyboard(of: kind) != nil, source: source)
    }
}

/// Finds every mouse that is plugged in, and reads the buttons of the ones Perch has registered
/// **without seizing them**, so macOS keeps working exactly as before. A press of button 4 on such a
/// mouse is just "button 4": this is how Perch learns it came from this mouse, so a binding for it can
/// be run and the original click swallowed. Movement is noted too, so the engine knows which mouse is
/// in use before a button goes down.
///
/// A gaming mouse can report 8000 times a second, so input is handled on its own queue and only what
/// the app thread needs is handed over: button changes, and "this mouse is moving" a few times a second.
/// (Handling every report on the main thread made the pointer stutter.)
///
/// Left alone on purpose: Apple's own trackpads and mice, virtual devices, and Logitech devices (the
/// Logitech code names those over HID++).
final class MouseWatcher {
    /// A mouse button (0 left, 1 right, 2 middle, 3 back, 4 forward) changed on a registered mouse.
    var onButton: ((DeviceKind, Int, Bool) -> Void)?
    /// A registered mouse moved: it is the one in use.
    var onActivity: ((DeviceKind) -> Void)?
    /// The list of mice on the Mac changed (main thread).
    var onMiceChanged: (([DetectedMouse]) -> Void)?

    private var manager: IOHIDManager?
    private let queue = DispatchQueue(label: "perch.mouse-watcher", qos: .userInteractive)
    private var present: [UnsafeMutableRawPointer: DetectedMouse] = [:]       // main thread
    private var lastActivity: [DeviceKind: TimeInterval] = [:]               // queue

    /// Which kinds to watch buttons of (those registered), set from the main thread.
    private let watchedLock = NSLock()
    private var watchedKinds: Set<DeviceKind> = []
    private var aliases: [Int: DeviceKind] = [:]
    func setWatched(_ kinds: Set<DeviceKind>) {
        watchedLock.lock(); watchedKinds = kinds; watchedLock.unlock()
    }
    /// A receiver or cable whose buttons belong to a mouse named some other way (a Logitech mouse
    /// found over HID++), by USB product ID.
    func setAliases(_ map: [Int: DeviceKind]) {
        watchedLock.lock(); aliases = map; watchedLock.unlock()
    }
    private func alias(for productID: Int) -> DeviceKind? {
        watchedLock.lock(); defer { watchedLock.unlock() }
        return aliases[productID]
    }
    private func isWatched(_ kind: DeviceKind) -> Bool {
        watchedLock.lock(); defer { watchedLock.unlock() }
        return watchedKinds.contains(kind)
    }

    func start() {
        guard manager == nil else { return }
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDPrimaryUsagePageKey: 0x01, kIOHIDPrimaryUsageKey: 0x02] as CFDictionary)
        // Buttons (page 9) and pointer movement (page 1, X and Y) only. (Debugging looks at everything.)
        if !Self.debug { IOHIDManagerSetInputValueMatchingMultiple(mgr, [
            [kIOHIDElementUsagePageKey: 0x09],
            [kIOHIDElementUsagePageKey: 0x01, kIOHIDElementUsageKey: 0x30],
            [kIOHIDElementUsagePageKey: 0x01, kIOHIDElementUsageKey: 0x31],
            [kIOHIDElementUsagePageKey: 0x01, kIOHIDElementUsageKey: 0x38],     // the wheel
        ] as CFArray) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { context, _, _, device in
            guard let context else { return }
            Unmanaged<MouseWatcher>.fromOpaque(context).takeUnretainedValue().deviceAdded(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { context, _, _, device in
            guard let context else { return }
            Unmanaged<MouseWatcher>.fromOpaque(context).takeUnretainedValue().deviceRemoved(device)
        }, context)
        IOHIDManagerRegisterInputValueCallback(mgr, { context, _, _, value in
            guard let context else { return }
            Unmanaged<MouseWatcher>.fromOpaque(context).takeUnretainedValue().handle(value)
        }, context)
        // Open first, then hand it to its queue and activate: the other way round trips an assertion.
        let result = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDispatchQueue(mgr, queue)
        IOHIDManagerActivate(mgr)
        Log.info(String(format: "mouse watcher: HID manager open -> 0x%08X", UInt32(bitPattern: result)))
        manager = mgr
    }

    func stop() {
        guard let mgr = manager else { return }
        IOHIDManagerCancel(mgr)
        IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
        present.removeAll()
    }

    // MARK: Which mice are there (callbacks arrive on `queue`; state is kept on the main thread)

    private func deviceAdded(_ device: IOHIDDevice) {
        guard let mouse = Self.describe(device) else { return }
        let key = Unmanaged.passUnretained(device).toOpaque()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.present[key] = mouse
            self.publish()
        }
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        let key = Unmanaged.passUnretained(device).toOpaque()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.present.removeValue(forKey: key) != nil else { return }
            self.publish()
            MainActor.assumeIsolated { MicService.shared.deviceLost() }
        }
    }

    private func publish() {
        // One physical mouse can show several HID interfaces: list each vendor/product once.
        var seen = Set<DeviceKind>(), list: [DetectedMouse] = []
        for m in present.values.sorted(by: { $0.name < $1.name }) where seen.insert(m.kind).inserted {
            if let existing = present.values.filter({ $0.kind == m.kind }).max(by: { $0.buttonCount < $1.buttonCount }) {
                list.append(existing)
            }
        }
        onMiceChanged?(list)
    }

    /// What a mouse's descriptor says about it, or nil for things that are not ordinary mice for Perch to
    /// manage (Apple's own, virtual devices, Logitech receivers, anything Perch already knows by heart).
    static func describe(_ device: IOHIDDevice) -> DetectedMouse? {
        func prop<T>(_ key: String) -> T? { IOHIDDeviceGetProperty(device, key as CFString) as? T }
        let vendor: Int = prop(kIOHIDVendorIDKey) ?? 0, product: Int = prop(kIOHIDProductIDKey) ?? 0
        let transport: String = prop(kIOHIDTransportKey) ?? ""
        guard vendor != 0, vendor != 0x05AC, transport != "Virtual", transport != "SPI", transport != "FIFO" else { return nil }
        // Logitech mice are named over HID++ by the Logitech code (a wired one has no receiver but is still
        // found that way), so the USB view leaves them alone.
        if vendor == 0x046D { return nil }
        if vendor == 0x056E, DeviceKind.from(productID: product) != nil { return nil }

        // Buttons and wheel from the elements the mouse declares.
        var maxButton = 0, wheel = false
        let elements = (IOHIDDeviceCopyMatchingElements(device, nil, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement]) ?? []
        for e in elements {
            let page = Int(IOHIDElementGetUsagePage(e)), usage = Int(IOHIDElementGetUsage(e))
            if page == 0x09 { maxButton = max(maxButton, usage) }
            if page == 0x01, usage == 0x38 { wheel = true }
            if page == 0x0C, usage == 0x238 { wheel = true }
        }
        guard maxButton >= 2 else { return nil }          // not a mouse with a left and right button
        let name: String = (prop(kIOHIDProductKey) ?? "").trimmingCharacters(in: .whitespaces)
        let maker: String = (prop(kIOHIDManufacturerKey) ?? "").trimmingCharacters(in: .whitespaces)
        // ELECOM's own app knows its mice: use its name, button count and wheel.
        if vendor == ElecomCatalog.vendorID, let known = ElecomCatalog.entry(productID: product) {
            var mouse = DetectedMouse(vendorID: vendor, productID: product, name: "ELECOM \(known.name)", maker: "ELECOM",
                                      buttonCount: known.buttons, hasScrollWheel: known.wheel, transport: transport)
            mouse.source = "ELECOM Mouse Assistant's catalogue"
            return mouse
        }
        return DetectedMouse(vendorID: vendor, productID: product,
                             name: name.isEmpty ? String(format: "Mouse %04X:%04X", vendor, product) : name,
                             maker: maker, buttonCount: min(maxButton, 16), hasScrollWheel: wheel, transport: transport)
    }

    // MARK: Buttons and movement (on `queue`, not the main thread)

    /// `PERCH_DEBUG_MICE=1`: log every button event this sees, and why one is passed over.
    private static let debug = ProcessInfo.processInfo.environment["PERCH_DEBUG_MICE"] != nil

    private func handle(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)
        func intProp(_ key: String) -> Int { (IOHIDDeviceGetProperty(device, key as CFString) as? Int) ?? 0 }
        let vendor = intProp(kIOHIDVendorIDKey), product = intProp(kIOHIDProductIDKey)
        let kind = (vendor == 0x046D ? alias(for: product) : nil) ?? DeviceKind.custom(vendorID: vendor, productID: product)
        let page = IOHIDElementGetUsagePage(element), usage = IOHIDElementGetUsage(element)
        if Self.debug, !(page == 0x01 && (usage == 0x30 || usage == 0x31)) {
            Log.info("mouse watcher: page 0x\(String(page, radix: 16)) usage 0x\(String(usage, radix: 16)) = \(IOHIDValueGetIntegerValue(value)) from \(kind.rawValue), watched=\(isWatched(kind))")
        }
        guard isWatched(kind) else { return }
        if page == 0x09 {
            guard (1...16).contains(Int(usage)) else { return }
            let button = Int(usage) - 1, down = IOHIDValueGetIntegerValue(value) != 0
            DispatchQueue.main.async { [weak self] in self?.onButton?(kind, button, down) }
        } else if IOHIDValueGetIntegerValue(value) != 0 {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - (lastActivity[kind] ?? 0) > 0.05 else { return }     // at most 20 a second
            lastActivity[kind] = now
            DispatchQueue.main.async { [weak self] in self?.onActivity?(kind) }
        }
    }
}
