import Darwin
import Foundation
import os
import RemapperCore

/// The functions Perch uses from Apple's private MultitouchSupport framework, looked up by name when asked. Nothing is linked, so a
/// Mac without the framework, or a macOS update that renames or removes one of these, leaves `shared` nil and the trackpad
/// feature off, rather than crashing or failing to launch.
final class MultitouchAPI {
    typealias DeviceRef = UnsafeMutableRawPointer
    /// (device, touches, touch count, timestamp, frame number) -> 0. The touches are raw bytes: the struct cannot be declared here.
    typealias ContactCallback = @convention(c) (DeviceRef?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (DeviceRef, ContactCallback) -> Void
    private typealias Start = @convention(c) (DeviceRef, Int32) -> Void
    private typealias Stop = @convention(c) (DeviceRef) -> Void
    private typealias IsBuiltIn = @convention(c) (DeviceRef) -> Bool
    private typealias GetID = @convention(c) (DeviceRef, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias GetDimensions = @convention(c) (DeviceRef, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32

    static let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
    /// Nil if the framework or a function Perch needs is missing, or `PERCH_NO_TRACKPAD=1` is set.
    static let shared: MultitouchAPI? = ProcessInfo.processInfo.environment["PERCH_NO_TRACKPAD"] == "1" ? nil : MultitouchAPI()
    /// The functions Perch needs and the ones it can do without.
    static let requiredSymbols = ["MTDeviceCreateList", "MTRegisterContactFrameCallback", "MTDeviceStart", "MTDeviceStop", "MTDeviceIsBuiltIn"]
    static let optionalSymbols = ["MTUnregisterContactFrameCallback", "MTDeviceGetDeviceID", "MTDeviceGetSensorSurfaceDimensions"]

    private let createList: CreateList
    private let register: Register
    private let start: Start
    private let stop: Stop
    private let isBuiltIn: IsBuiltIn
    private let unregister: Register?
    private let getID: GetID?
    private let getDimensions: GetDimensions?

    /// One pad that can be read.
    struct Pad {
        let ref: DeviceRef
        /// The driver's ID for it, or its address when the driver will not say.
        let id: UInt64
        let builtIn: Bool
    }

    private init?() {
        guard let lib = dlopen(Self.path, RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: type) } }
        guard let createList = symbol("MTDeviceCreateList", CreateList.self),
              let register = symbol("MTRegisterContactFrameCallback", Register.self),
              let start = symbol("MTDeviceStart", Start.self),
              let stop = symbol("MTDeviceStop", Stop.self),
              let isBuiltIn = symbol("MTDeviceIsBuiltIn", IsBuiltIn.self) else { return nil }
        self.createList = createList; self.register = register; self.start = start; self.stop = stop; self.isBuiltIn = isBuiltIn
        unregister = symbol("MTUnregisterContactFrameCallback", Register.self)
        getID = symbol("MTDeviceGetDeviceID", GetID.self)
        getDimensions = symbol("MTDeviceGetSensorSurfaceDimensions", GetDimensions.self)
    }

    /// The multitouch devices Perch reads: the built-in trackpad, and any other that is wider than it is tall (a Magic Trackpad,
    /// not a Magic Mouse). The array has to stay alive for as long as the devices are in use; it is returned with them.
    func trackpads() -> (list: CFArray, pads: [Pad])? {
        guard let list = createList()?.takeRetainedValue() else { return nil }
        var pads: [Pad] = []
        for object in list as [AnyObject] {
            let ref = Unmanaged.passUnretained(object).toOpaque()
            var id = UInt64(UInt(bitPattern: ref))
            if let getID { var value: UInt64 = 0; if getID(ref, &value) == 0, value != 0 { id = value } }
            let builtIn = isBuiltIn(ref)
            if !builtIn {
                var w: Int32 = 0, h: Int32 = 0
                guard let getDimensions, getDimensions(ref, &w, &h) == 0, w > 0, h > 0, w >= h else { continue }
            }
            pads.append(Pad(ref: ref, id: id, builtIn: builtIn))
        }
        return (list, pads)
    }

    func startReading(_ pad: Pad, _ callback: ContactCallback) {
        register(pad.ref, callback)
        start(pad.ref, 0)
    }

    func stopReading(_ pad: Pad, _ callback: ContactCallback) {
        unregister?(pad.ref, callback)
        stop(pad.ref)
    }
}

/// Reads frames from the trackpads and says which gestures happened. It only watches: it posts no events and blocks nothing, so
/// macOS's own gestures carry on exactly as before.
///
/// The framework calls back on its own thread, many times a second while a finger is down. The callback only copies the touches
/// into plain values and hands them to a serial queue, where each pad's recogniser runs. Recognised gestures hop to the main
/// thread. Start and stop are for the main thread.
final class MultitouchMonitor {
    static let shared = MultitouchMonitor()

    /// A gesture was recognised (main thread).
    var onGesture: ((TrackpadGesture) -> Void)?
    /// How many fingers are on the pad and how big the biggest contact is, at most every 50 ms and whenever the count changes (main thread).
    var onReadout: ((Int, Double) -> Void)?
    /// Every frame: the fingers touching all the pads being read, and the frame's own time. Called on the multitouch queue, not the
    /// main thread, so the momentum brake lands at once. Whatever is set here must be tiny: no blocking, no allocation, no posting.
    /// Nothing is called while it is nil.
    var onContact: ((_ fingers: Int, _ time: Double) -> Void)? {
        get { contactSink.withLock { $0 }?.call }
        set { let box = newValue.map(ContactCallback.init); contactSink.withLock { $0 = box } }
    }

    /// The contact callback in a box. Held in the lock as a bare closure, every read re-wrapped it in another reabstraction thunk
    /// (the lock is generic), one more layer per pad frame, until the call overflowed the multitouch queue's stack and Perch crashed.
    private final class ContactCallback: Sendable {
        nonisolated(unsafe) let call: (_ fingers: Int, _ time: Double) -> Void
        init(_ call: @escaping (_ fingers: Int, _ time: Double) -> Void) { self.call = call }
    }

    private(set) var padCount = 0
    var isRunning: Bool { running.withLock { $0 } }

    private let running = OSAllocatedUnfairLock(initialState: false)
    private let contactSink = OSAllocatedUnfairLock<ContactCallback?>(initialState: nil)
    private let queue = DispatchQueue(label: "perch.multitouch", qos: .userInteractive)
    private var started: [MultitouchAPI.Pad] = []
    private var list: CFArray?
    // Only touched on `queue`.
    private var recognisers: [Int: TrackpadGestureRecognizer] = [:]
    private var settings = TrackpadGestureSettings()
    private var lastReadout = 0.0
    private var lastCount = -1

    /// What to do with each frame. A closure with no captures, as a C callback must be.
    private static let callback: MultitouchAPI.ContactCallback = { device, touches, count, timestamp, _ in
        MultitouchMonitor.shared.receive(device: device, touches: touches, count: count, time: timestamp)
        return 0
    }

    // MARK: Start and stop

    enum StartResult: Equatable { case started(pads: Int), noPad, unavailable }

    func start() -> StartResult {
        guard !isRunning else { return .started(pads: padCount) }
        guard let api = MultitouchAPI.shared else { return .unavailable }
        guard let found = api.trackpads(), !found.pads.isEmpty else { return .noPad }
        running.withLock { $0 = true }
        list = found.list
        started = found.pads
        padCount = found.pads.count
        queue.async { [self] in recognisers.removeAll(); lastCount = -1 }
        for pad in found.pads { api.startReading(pad, Self.callback) }
        Log.info("trackpad: reading \(found.pads.count) pad\(found.pads.count == 1 ? "" : "s")")
        return .started(pads: found.pads.count)
    }

    func stop() {
        guard isRunning else { return }
        running.withLock { $0 = false }
        if let api = MultitouchAPI.shared { for pad in started { api.stopReading(pad, Self.callback) } }
        started = []
        list = nil
        padCount = 0
        queue.async { [self] in recognisers.removeAll() }
        Log.info("trackpad: stopped reading")
    }

    /// The pads that can be read now, without starting them. For the Devices page, and to notice a pad coming or going.
    static func availablePadIDs() -> Set<UInt64> {
        Set(MultitouchAPI.shared?.trackpads()?.pads.map(\.id) ?? [])
    }

    /// Whether the pads being read are still the ones that are there. A Magic Trackpad connecting or leaving is only noticed this way.
    func padsChanged() -> Bool {
        guard isRunning else { return false }
        return Set(started.map(\.id)) != Self.availablePadIDs()
    }

    func setSettings(_ new: TrackpadGestureSettings) {
        queue.async { [self] in
            settings = new
            for key in recognisers.keys { recognisers[key]?.settings = new }
        }
    }

    // MARK: Frames

    /// Called by the framework on its own thread. Nothing here may block or post input.
    private func receive(device: MultitouchAPI.DeviceRef?, touches: UnsafeMutableRawPointer?, count: Int32, time: Double) {
        guard isRunning, let device else { return }
        let n = Int(count)
        guard n >= 0, n <= 20, time.isFinite else { return }
        var fingers: [TrackpadFinger] = []
        fingers.reserveCapacity(n)
        if n > 0, let touches {
            // One touch is 96 bytes: the identifier at 16, the state at 20, the position (x, y as floats, 0 to 1 from the
            // bottom left) at 32 and the size at 48. Read as bytes because the struct cannot be declared for a C callback.
            for i in 0..<n {
                let base = UnsafeRawPointer(touches) + i * 96
                let x = base.load(fromByteOffset: 32, as: Float.self), y = base.load(fromByteOffset: 36, as: Float.self)
                let size = base.load(fromByteOffset: 48, as: Float.self)
                guard x.isFinite, y.isFinite, size.isFinite else { continue }
                fingers.append(TrackpadFinger(id: Int(base.load(fromByteOffset: 16, as: Int32.self)), x: Double(x), y: Double(y),
                                              state: Int(base.load(fromByteOffset: 20, as: Int32.self)), size: Double(size)))
            }
        }
        let frame = TrackpadFrame(time: time, fingers: fingers)
        let key = Int(bitPattern: device)
        queue.async { [self] in handle(frame, from: key) }
    }

    private func handle(_ frame: TrackpadFrame, from key: Int) {
        guard isRunning else { return }
        var recogniser = recognisers[key] ?? TrackpadGestureRecognizer(settings: settings)
        let events = recogniser.process(frame)
        recognisers[key] = recogniser
        if let sink = contactSink.withLock({ $0 })?.call {
            var touching = 0
            for r in recognisers.values { touching += r.fingerCount }
            sink(touching, frame.time)
        }

        let count = recogniser.fingerCount, largest = recogniser.largestSize
        if count != lastCount || frame.time - lastReadout >= 0.05 {
            lastCount = count; lastReadout = frame.time
            DispatchQueue.main.async { [weak self] in self?.onReadout?(count, largest) }
        }
        for event in events {
            DispatchQueue.main.async { [weak self] in self?.onGesture?(event.gesture) }
        }
    }
}
