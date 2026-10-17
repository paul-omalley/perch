import CUVC
import Foundation
import RemapperCore

/// The Insta360 Link over USB Video Class control requests: aim, zoom, focus and image settings. It never
/// touches the video stream, so any app can use the camera at the same time. The USB device is only held
/// open while requests are going out (and for a moment after), so Insta360's own app is not locked out.
final class CameraService: ObservableObject {
    static let shared = CameraService()
    static let vendorID = 0x2E1A
    static let productID = 0x4C01
    private static let controlInterface: UInt8 = 0
    private static let cameraTerminal: UInt8 = 1
    /// Insta360's vendor extension unit (GUID 2d67f1fa-...) and the control holding the camera's feature flags
    /// (a 16-bit word, seen as 0x03F0, with bit 2 set while HDR is on).
    private static let vendorUnit = LinkVendor.unit
    private static let featureFlags = LinkVendor.Selector.flags
    private static let hdrBit = LinkVendor.Flag.hdr

    // MARK: What the UI reads (main thread)

    @Published private(set) var connected = false
    @Published private(set) var pose = CameraPose()
    @Published private(set) var panRange = CameraRange(min: -522_000, max: 522_000, step: 3600, def: 0)
    @Published private(set) var tiltRange = CameraRange(min: -324_000, max: 360_000, step: 3600, def: 0)
    @Published private(set) var ranges: [CameraControl: CameraRange] = [:]
    @Published private(set) var values: [CameraControl: Int] = [:]
    @Published private(set) var problem: String?
    /// The camera's own HDR mode (nil until it has been read).
    @Published private(set) var hdr: Bool?
    /// Exposure: automatic or manual, and the manual ISO and shutter (1/N second). nil until read.
    @Published private(set) var autoExposure: Bool?
    @Published private(set) var iso: Int?
    @Published private(set) var shutter: Int?
    /// Gesture control, and whether the camera is following someone.
    @Published private(set) var gestures: Bool?
    @Published private(set) var tracking = false
    /// Set while a tracking start is looking for someone to follow.
    @Published private(set) var searching = false
    /// Set while a camera page is on screen: the camera is then read every couple of seconds.
    var viewing = false

    /// Called on the main thread when the camera appears (to put saved image settings back).
    var onConnected: (() -> Void)?

    // MARK: Queue and state (all on `queue`)

    private let queue = DispatchQueue(label: "perch.camera", qos: .userInitiated)
    private var device: OpaquePointer?
    private var idleClose: DispatchWorkItem?
    private var pendingPanTilt: (pan: Int, tilt: Int)?
    private var pendingValues: [CameraControl: Int] = [:]
    private var flushScheduled = false
    private var wasPresent = false
    private var timer: DispatchSourceTimer?
    private var ticks = 0

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.5, repeating: 1.0)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel(); timer = nil
        queue.async { [weak self] in self?.closeDevice() }
    }

    // MARK: Commands (any thread)

    /// Aim the camera. Pan and tilt are in 1/3600 of a degree.
    func setPanTilt(pan: Int, tilt: Int) {
        let p = panRange.clamp(pan), t = tiltRange.clamp(tilt)
        DispatchQueue.main.async { self.pose.pan = p; self.pose.tilt = t }
        queue.async { [self] in pendingPanTilt = (p, t); scheduleFlush() }
    }

    func setValue(_ control: CameraControl, _ value: Int) {
        let v = ranges[control]?.clamp(value) ?? value
        DispatchQueue.main.async {
            self.values[control] = v
            if control == .zoom { self.pose.zoom = v }
        }
        queue.async { [self] in pendingValues[control] = v; scheduleFlush() }
    }

    /// Move by an amount (degrees), from where it is now.
    func nudge(panDegrees: Double, tiltDegrees: Double) {
        setPanTilt(pan: pose.pan + CameraPose.arcseconds(degrees: panDegrees),
                   tilt: pose.tilt + CameraPose.arcseconds(degrees: tiltDegrees))
    }

    func go(to target: CameraPose) {
        setPanTilt(pan: target.pan, tilt: target.tilt)
        setValue(.zoom, target.zoom)
    }

    /// Turn the camera's HDR on or off: read the flags word, change the one bit, write it back.
    func setHDR(_ on: Bool) {
        DispatchQueue.main.async { self.hdr = on }
        queue.async { [self] in
            guard let dev = openDevice() else { return }
            defer { scheduleIdleClose() }
            guard let cur = read(dev, 0x81, unit: Self.vendorUnit, selector: Self.featureFlags, length: 2) else { report("Could not read the camera's HDR setting."); return }
            var word = UVCBytes.decode(cur, signed: false)
            if on { word |= Self.hdrBit } else { word &= ~Self.hdrBit }
            if !write(dev, unit: Self.vendorUnit, selector: Self.featureFlags, bytes: UVCBytes.encode(word, length: 2)) {
                report("The camera did not accept the HDR change.")
            }
        }
    }

    // MARK: Exposure, gestures, tracking (vendor controls)

    /// Automatic or manual exposure. Going manual does what Insta360's app does: ISO 100 and the current shutter first.
    func setAutoExposure(_ auto: Bool) {
        DispatchQueue.main.async { self.autoExposure = auto }
        queue.async { [self] in
            guard let dev = openDevice() else { return }
            defer { scheduleIdleClose() }
            let sel = LinkVendor.Selector.self
            if !auto {
                let shutterNow = read(dev, 0x81, unit: Self.vendorUnit, selector: sel.shutter, length: 2).map { UVCBytes.decode($0, signed: false) } ?? 60
                _ = write(dev, unit: Self.vendorUnit, selector: sel.iso, bytes: UVCBytes.encode(100, length: 2))
                _ = write(dev, unit: Self.vendorUnit, selector: sel.shutter, bytes: UVCBytes.encode(max(30, shutterNow), length: 2))
                DispatchQueue.main.async { self.iso = 100; self.shutter = max(30, shutterNow) }
            }
            if !write(dev, unit: Self.vendorUnit, selector: sel.exposureMode, bytes: [auto ? 2 : 1]) { report("The camera did not accept the exposure change.") }
        }
    }

    func setISO(_ value: Int) {
        let v = LinkVendor.nearest(value, in: LinkVendor.isoStops)
        DispatchQueue.main.async { self.iso = v }
        queue.async { [self] in
            guard let dev = openDevice() else { return }
            _ = write(dev, unit: Self.vendorUnit, selector: LinkVendor.Selector.iso, bytes: UVCBytes.encode(v, length: 2))
            scheduleIdleClose()
        }
    }

    func setShutter(_ value: Int) {
        let v = LinkVendor.nearest(value, in: LinkVendor.shutterStops)
        DispatchQueue.main.async { self.shutter = v }
        queue.async { [self] in
            guard let dev = openDevice() else { return }
            _ = write(dev, unit: Self.vendorUnit, selector: LinkVendor.Selector.shutter, bytes: UVCBytes.encode(v, length: 2))
            scheduleIdleClose()
        }
    }

    /// Gesture control on or off, as the app does it: the gesture bits, then the "gestures enabled" flag.
    func setGestures(_ on: Bool) {
        DispatchQueue.main.async { self.gestures = on }
        queue.async { [self] in
            guard let dev = openDevice() else { return }
            defer { scheduleIdleClose() }
            let cur = read(dev, 0x81, unit: Self.vendorUnit, selector: Self.featureFlags, length: 2).map { UVCBytes.decode($0, signed: false) } ?? 0x03F0
            var flags = cur
            if on { flags |= LinkVendor.Flag.gestures } else { flags &= ~LinkVendor.Flag.gestures }
            if on {
                _ = write(dev, unit: Self.vendorUnit, selector: Self.featureFlags, bytes: UVCBytes.encode(flags, length: 2))
                _ = write(dev, unit: Self.vendorUnit, selector: LinkVendor.Selector.gestures, bytes: [LinkVendor.gestureBits])
            } else {
                _ = write(dev, unit: Self.vendorUnit, selector: LinkVendor.Selector.gestures, bytes: [0])
                _ = write(dev, unit: Self.vendorUnit, selector: Self.featureFlags, bytes: UVCBytes.encode(flags, length: 2))
            }
        }
    }

    /// Start or stop the camera following a person. The camera does the following; Perch asks it who is in
    /// view, picks the biggest person, and tells it to track them.
    func setTracking(_ on: Bool) {
        DispatchQueue.main.async { self.searching = on }
        queue.async { [self] in
            guard let dev = openDevice() else { DispatchQueue.main.async { self.searching = false }; return }
            defer { scheduleIdleClose() }
            let sel = LinkVendor.Selector.self
            if on {
                var target: CGPoint?
                for _ in 0..<20 {
                    if let bytes = read(dev, 0x81, unit: Self.vendorUnit, selector: sel.people, length: 240),
                       let found = LinkVendor.trackingTarget(in: LinkVendor.people(from: bytes)) { target = found; break }
                    usleep(200_000)
                }
                guard let target else {
                    report("The camera can't see anyone to follow. Sit in view and try again.")
                    DispatchQueue.main.async { self.tracking = false; self.searching = false }
                    return
                }
                _ = write(dev, unit: Self.vendorUnit, selector: sel.target, bytes: LinkVendor.targetBytes(target))
                let ok = write(dev, unit: Self.vendorUnit, selector: sel.status, bytes: LinkVendor.modeBlock(LinkVendor.Mode.tracking))
                DispatchQueue.main.async { self.tracking = ok; self.searching = false }
            } else {
                _ = write(dev, unit: Self.vendorUnit, selector: sel.status, bytes: LinkVendor.modeBlock(LinkVendor.Mode.normal))
                DispatchQueue.main.async { self.tracking = false; self.searching = false }
            }
        }
    }

    func center() { go(to: CameraPose(pan: 0, tilt: 0, zoom: ranges[.zoom]?.def ?? 100)) }

    /// Put every image control back to the camera's own default.
    func resetImage() {
        for c in [CameraControl.brightness, .contrast, .hue, .saturation, .sharpness, .whiteBalance] {
            if let d = ranges[c]?.def { setValue(c, d) }
        }
        setValue(.whiteBalanceAuto, 1)
        setValue(.powerLine, ranges[.powerLine]?.def ?? 3)
    }

    func refresh() { queue.async { [self] in readAll(connectedNow: connected) } }

    // MARK: Queue work

    private func tick() {
        ticks += 1
        let present = cuvc_present(Int32(Self.vendorID), Int32(Self.productID)) != 0
        if present != wasPresent {
            wasPresent = present
            if present {
                readAll(connectedNow: false)
                DispatchQueue.main.async { self.onConnected?() }
            } else {
                closeDevice()
                DispatchQueue.main.async { self.connected = false; self.problem = nil }
            }
        } else if present, viewing, ticks % 2 == 0, pendingPanTilt == nil, pendingValues.isEmpty {
            readAll(connectedNow: true)
        }
    }

    private func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + 0.04) { [self] in flush() }
    }

    private func flush() {
        flushScheduled = false
        let pt = pendingPanTilt, values = pendingValues
        pendingPanTilt = nil; pendingValues = [:]
        guard pt != nil || !values.isEmpty else { return }
        guard let dev = openDevice() else { return }
        if let pt {
            let ok = write(dev, unit: Self.cameraTerminal, selector: 0x0D, bytes: UVCBytes.encodePanTilt(pan: pt.pan, tilt: pt.tilt))
            if !ok { report("The camera did not accept that move.") }
        }
        for (control, value) in values {
            let a = control.address
            if !write(dev, unit: a.unit, selector: a.selector, bytes: UVCBytes.encode(value, length: a.length)) {
                report("The camera did not accept \(control.title.lowercased()).")
            }
        }
        scheduleIdleClose()
    }

    /// Reads the position, every control's value, and (the first time) its range.
    private func readAll(connectedNow: Bool) {
        guard let dev = openDevice() else {
            DispatchQueue.main.async { self.connected = false }
            return
        }
        defer { scheduleIdleClose() }

        var newRanges = ranges, newValues: [CameraControl: Int] = [:]
        var pan = pose.pan, tilt = pose.tilt
        let needRanges = !connectedNow || ranges.isEmpty

        if let cur = read(dev, 0x81, unit: Self.cameraTerminal, selector: 0x0D, length: 8), let pt = UVCBytes.decodePanTilt(cur) {
            pan = pt.pan; tilt = pt.tilt
        }
        var newPan = panRange, newTilt = tiltRange
        if needRanges,
           let lo = read(dev, 0x82, unit: Self.cameraTerminal, selector: 0x0D, length: 8).flatMap(UVCBytes.decodePanTilt),
           let hi = read(dev, 0x83, unit: Self.cameraTerminal, selector: 0x0D, length: 8).flatMap(UVCBytes.decodePanTilt) {
            let res = read(dev, 0x84, unit: Self.cameraTerminal, selector: 0x0D, length: 8).flatMap(UVCBytes.decodePanTilt)
            newPan = CameraRange(min: lo.pan, max: hi.pan, step: max(1, res?.pan ?? 3600), def: 0)
            newTilt = CameraRange(min: lo.tilt, max: hi.tilt, step: max(1, res?.tilt ?? 3600), def: 0)
        }
        for control in CameraControl.allCases {
            let a = control.address
            guard let cur = read(dev, 0x81, unit: a.unit, selector: a.selector, length: a.length) else { continue }
            newValues[control] = UVCBytes.decode(cur, signed: a.signed)
            guard needRanges, a.length > 1 || control == .powerLine else { continue }
            if let lo = read(dev, 0x82, unit: a.unit, selector: a.selector, length: a.length),
               let hi = read(dev, 0x83, unit: a.unit, selector: a.selector, length: a.length),
               let def = read(dev, 0x87, unit: a.unit, selector: a.selector, length: a.length) {
                let res = read(dev, 0x84, unit: a.unit, selector: a.selector, length: a.length).map { UVCBytes.decode($0, signed: false) } ?? 1
                newRanges[control] = CameraRange(min: UVCBytes.decode(lo, signed: a.signed), max: UVCBytes.decode(hi, signed: a.signed),
                                                 step: max(1, res), def: UVCBytes.decode(def, signed: a.signed))
            }
        }
        let flagsNow = read(dev, 0x81, unit: Self.vendorUnit, selector: Self.featureFlags, length: 2).map { UVCBytes.decode($0, signed: false) }
        let hdrNow = flagsNow.map { $0 & Self.hdrBit != 0 }
        let sel = LinkVendor.Selector.self
        let exposureNow = read(dev, 0x81, unit: Self.vendorUnit, selector: sel.exposureMode, length: 1).map { $0[0] == 2 }
        let isoNow = read(dev, 0x81, unit: Self.vendorUnit, selector: sel.iso, length: 2).map { UVCBytes.decode($0, signed: false) }
        let shutterNow = read(dev, 0x81, unit: Self.vendorUnit, selector: sel.shutter, length: 2).map { UVCBytes.decode($0, signed: false) }
        let gestureBits = read(dev, 0x81, unit: Self.vendorUnit, selector: sel.gestures, length: 1)?.first
        let gesturesNow: Bool? = flagsNow.map { $0 & LinkVendor.Flag.gestures != 0 && (gestureBits ?? 0) != 0 }
        let modeNow = read(dev, 0x81, unit: Self.vendorUnit, selector: sel.status, length: 52)?.first
        let snapshot = (newRanges, newValues, newPan, newTilt, pan, tilt)
        DispatchQueue.main.async {
            if let hdrNow { self.hdr = hdrNow }
            if let exposureNow { self.autoExposure = exposureNow }
            if let isoNow, exposureNow == false { self.iso = isoNow }
            if let shutterNow, exposureNow == false { self.shutter = shutterNow }
            if let gesturesNow { self.gestures = gesturesNow }
            if let modeNow, !self.searching { self.tracking = modeNow == LinkVendor.Mode.tracking }
            self.ranges = snapshot.0; self.values = snapshot.1
            self.panRange = snapshot.2; self.tiltRange = snapshot.3
            self.pose = CameraPose(pan: snapshot.4, tilt: snapshot.5, zoom: snapshot.1[.zoom] ?? self.pose.zoom)
            self.connected = true; self.problem = nil
        }
    }

    // MARK: USB

    private func openDevice() -> OpaquePointer? {
        idleClose?.cancel()
        if let device { return device }
        var error: Int32 = 0
        guard let d = cuvc_open(Int32(Self.vendorID), Int32(Self.productID), &error) else {
            if error == Int32(bitPattern: 0xE00002C5) {
                report("Another app has the camera's controls open. Close Insta360 Link Controller and try again.")
            } else if error != Int32(bitPattern: 0xE00002C0) {   // not simply "no device"
                report(String(format: "Could not open the camera (0x%08X).", UInt32(bitPattern: error)))
            }
            return nil
        }
        device = d
        return d
    }

    private func scheduleIdleClose() {
        idleClose?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.closeDevice() }
        idleClose = work
        queue.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func closeDevice() {
        idleClose?.cancel()
        if let device { cuvc_close(device) }
        device = nil
    }

    private func read(_ dev: OpaquePointer, _ request: UInt8, unit: UInt8, selector: UInt8, length: Int) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: length)
        let rc = cuvc_control(dev, request, unit, selector, Self.controlInterface, &buffer, UInt16(length))
        return rc == 0 ? buffer : nil
    }

    private func write(_ dev: OpaquePointer, unit: UInt8, selector: UInt8, bytes: [UInt8]) -> Bool {
        var buffer = bytes
        return cuvc_control(dev, 0x01, unit, selector, Self.controlInterface, &buffer, UInt16(bytes.count)) == 0
    }

    private func report(_ message: String) {
        Log.info("camera: \(message)")
        DispatchQueue.main.async { self.problem = message }
    }
}
