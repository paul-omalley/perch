import Foundation
import IOKit
import IOKit.hid
import RemapperCore

/// A read-only look at what Logitech devices on this Mac can do, using HID++ 2.0 over the
/// receiver's vendor interface. It asks each paired device for its name, type and feature list
/// and changes nothing on the device. Run with `--hidpp-probe`.
///
/// HID++ 2.0 in one paragraph: every request is a 20-byte "long" report
/// `[0x11, deviceIndex, featureIndex, function<<4 | softwareID, params...]`. Feature index 0
/// is IRoot, which maps a 16-bit feature ID (such as 0x1B04, button remapping) to the index
/// that particular device uses for it.
final class HIDPPProbe {
    private final class Link {
        let device: IOHIDDevice
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        let label: String
        init(device: IOHIDDevice, label: String) { self.device = device; self.label = label }
    }

    private var links: [Link] = []
    private var inbox: [(Link, [UInt8])] = []
    /// Reserved in HIDPPPolicy.reservedSoftwareIDs, so the app's own requests never use it and cannot be mixed up with the probe's.
    private let softwareID: UInt8 = 0x0A

    static let featureNames: [UInt16: String] = [
        0x0000: "Root", 0x0001: "FeatureSet", 0x0003: "DeviceFirmwareVersion", 0x0005: "DeviceName",
        0x0007: "DeviceFriendlyName", 0x1000: "BatteryStatus", 0x1004: "UnifiedBattery",
        0x1814: "ChangeHost", 0x1815: "HostsInfo", 0x1B04: "ReprogControlsV4 (button remapping)",
        0x1D4B: "WirelessDeviceStatus", 0x2110: "SmartShift", 0x2111: "SmartShiftEnhanced",
        0x2121: "HiResWheel", 0x2150: "ThumbWheel", 0x2201: "AdjustableDPI",
        0x0011: "PropertyAccess", 0x1701: "UserActivityMonitoring", 0x19B0: "HapticFeedback",
        0x19C0: "ForceSensingButton", 0x1A01: "3DSensor", 0x2205: "PointerMotionScaling",
        0x2250: "AnalysisMode", 0x0020: "ConfigChange", 0x0021: "CryptoIdentifier",
    ]
    /// Control IDs worth naming; the rest are shown as numbers.
    static let controlNames: [UInt16: String] = [
        0x50: "Left click", 0x51: "Right click", 0x52: "Middle click", 0x53: "Back", 0x56: "Forward",
        0xC3: "Gesture button", 0xC4: "SmartShift button", 0xD7: "Virtual gesture button", 0x1A0: "Haptic panel",
    ]
    static let deviceTypes = ["keyboard", "remote control", "numpad", "mouse", "trackpad", "trackball",
                              "presenter", "receiver", "headset", "webcam", "steering wheel", "joystick",
                              "gamepad", "dock", "speaker", "microphone", "illumination light", "programmable controller"]

    func run() {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: 0x046D] as CFDictionary)
        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let opened = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        print(String(format: "HID manager open -> 0x%08X", UInt32(bitPattern: opened)))
        spin(0.5)

        let devices = (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? []
        for d in devices {
            func prop(_ k: String) -> Int { (IOHIDDeviceGetProperty(d, k as CFString) as? Int) ?? 0 }
            let name = (IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String) ?? "?"
            let page = prop(kIOHIDPrimaryUsagePageKey), usage = prop(kIOHIDPrimaryUsageKey)
            let transport = (IOHIDDeviceGetProperty(d, kIOHIDTransportKey as CFString) as? String) ?? "?"
            print(String(format: "interface: %@ pid=0x%04X %@ page=0x%X usage=0x%X maxOut=%d", name, prop(kIOHIDProductIDKey), transport,
                         page, usage, prop(kIOHIDMaxOutputReportSizeKey)))
            // HID++ lives on a vendor page: 0xFF00 on receivers, 0xFF43 on Bluetooth devices.
            guard page == 0xFF00 || page == 0xFF43, prop(kIOHIDMaxOutputReportSizeKey) >= 19 else { continue }
            guard IOHIDDeviceOpen(d, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
                print("  could not open (Input Monitoring?)"); continue
            }
            let link = Link(device: d, label: name)
            IOHIDDeviceRegisterInputReportCallback(d, link.buffer, 64, { context, _, sender, _, reportID, report, length in
                guard let context else { return }
                let probe = Unmanaged<HIDPPProbe>.fromOpaque(context).takeUnretainedValue()
                var bytes = Array(UnsafeBufferPointer(start: report, count: length))
                if bytes.first != UInt8(truncatingIfNeeded: reportID) { bytes.insert(UInt8(truncatingIfNeeded: reportID), at: 0) }
                if let link = probe.links.first(where: { Unmanaged.passUnretained($0.device).toOpaque() == sender }) {
                    probe.inbox.append((link, bytes))
                }
            }, Unmanaged.passUnretained(self).toOpaque())
            IOHIDDeviceScheduleWithRunLoop(d, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            links.append(link)
        }

        for link in links {
            print("\n== HID++ interface on \(link.label)")
            let candidates: [UInt8] = [0xFF, 1, 2, 3, 4, 5, 6]   // 0xFF: the device itself (Bluetooth); 1-6: receiver slots
            for index in candidates { describe(link, index: index) }
        }
        if links.isEmpty { print("no HID++ interface found") }
    }

    // MARK: Protocol

    private var lastErrorCode: UInt8 = 0
    private func spin(_ seconds: TimeInterval) { CFRunLoopRunInMode(.defaultMode, seconds, false) }

    /// Send one request and wait for its answer. Returns the report, or nil on error/timeout.
    private func request(_ link: Link, index: UInt8, feature: UInt8, function: UInt8, params: [UInt8] = [],
                         timeout: TimeInterval = 0.8) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: 20)
        out[0] = 0x11; out[1] = index; out[2] = feature; out[3] = (function << 4) | softwareID
        for (i, p) in params.enumerated() where 4 + i < 20 { out[4 + i] = p }
        inbox.removeAll()
        guard IOHIDDeviceSetReport(link.device, kIOHIDReportTypeOutput, 0x11, out, 20) == kIOReturnSuccess else { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            spin(0.02)
            for (l, r) in inbox where l === link && r.count >= 6 && r[1] == index {
                if r[2] == 0xFF && r[3] == feature { lastErrorCode = r[5]; return nil }                       // HID++ 2.0 error
                if r[2] == feature && (r[3] & 0x0F) == softwareID { return r }
            }
        }
        return nil
    }

    private func featureIndex(_ link: Link, _ index: UInt8, _ id: UInt16) -> UInt8? {
        // Never a lookup for a feature the policy forbids (the hidden engineering ones and DFU), not even an IRoot request.
        guard HIDPPPolicy.mayLookUp(id) else { print(String(format: "   (refused to look up feature 0x%04X)", id)); return nil }
        guard let r = request(link, index: index, feature: 0, function: 0, params: [UInt8(id >> 8), UInt8(id & 0xFF)]),
              r[4] != 0 else { return nil }
        return r[4]
    }

    private func describe(_ link: Link, index: UInt8) {
        // IRoot.GetProtocolVersion doubles as a ping.
        guard let ping = request(link, index: index, feature: 0, function: 1, params: [0, 0, 0x5A], timeout: 1.2) else { return }
        print(String(format: "\n-- device index 0x%02X answers: HID++ %d.%d", index, ping[4], ping[5]))

        var type = "?"
        if let nameIdx = featureIndex(link, index, 0x0005) {
            if let count = request(link, index: index, feature: nameIdx, function: 0)?[4] {
                var name = [UInt8]()
                while name.count < Int(count) {
                    guard let r = request(link, index: index, feature: nameIdx, function: 1, params: [UInt8(name.count)]) else { break }
                    let chunk = r[4...].prefix { $0 != 0 }
                    if chunk.isEmpty { break }
                    name += chunk
                }
                print("   name: \(String(decoding: name.prefix(Int(count)), as: UTF8.self))")
            }
            if let t = request(link, index: index, feature: nameIdx, function: 2)?[4] {
                type = Int(t) < HIDPPProbe.deviceTypes.count ? HIDPPProbe.deviceTypes[Int(t)] : "type \(t)"
                print("   type: \(type)")
            }
        }

        guard let fsIdx = featureIndex(link, index, 0x0001),
              let count = request(link, index: index, feature: fsIdx, function: 0)?[4] else {
            print("   (no feature set)"); return
        }
        print("   features (\(count)):")
        for i in 0...count {
            guard let r = request(link, index: index, feature: fsIdx, function: 1, params: [i]) else { continue }
            let id = UInt16(r[4]) << 8 | UInt16(r[5])
            let flags = r[6]
            // Hidden and engineering features (and DFU) are listed by ID only: no name, no lookup, nothing sent to them.
            if HIDPPPolicy.isHiddenOrEngineering(typeByte: flags) || !HIDPPPolicy.mayLookUp(id) {
                print(String(format: "     index %2d  0x%04X  [hidden or engineering: listed only, never called]", i, id))
                continue
            }
            let name = HIDPPProbe.featureNames[id].map { "  \($0)" } ?? ""
            print(String(format: "     index %2d  0x%04X%@", i, id, name))
        }

        // Raw readings of the features Perch can configure. Read-only: show() sends only functions that
        // HIDPPPolicy lists as getters, so a function that writes (or plays, or stops) cannot be asked for here.
        if ProcessInfo.processInfo.environment["HIDPP_STATE"] != nil {
            func show(_ label: String, _ feature: UInt16, _ function: UInt8, _ params: [UInt8] = []) {
                guard HIDPPPolicy.getters.contains(HIDPPCall(feature: feature, function: function)),
                      let idx = featureIndex(link, index, feature) else { return }
                let r = request(link, index: index, feature: idx, function: function, params: params)
                print("   \(label): " + (r.map { $0.dropFirst(4).prefix(12).map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "no answer / error"))
            }
            show("battery status (0x1004 fn1)", 0x1004, 1)
            show("battery capabilities (0x1004 fn0)", 0x1004, 0)
            show("DPI sensor count (0x2201 fn0)", 0x2201, 0)
            show("DPI list (0x2201 fn1)", 0x2201, 1, [0])
            show("DPI now (0x2201 fn2)", 0x2201, 2, [0])
            show("SmartShift (0x2110 fn0)", 0x2110, 0)
            show("SmartShift with torque capabilities (0x2111 fn0)", 0x2111, 0)
            show("SmartShift with torque mode (0x2111 fn1)", 0x2111, 1)
            show("wheel capabilities (0x2121 fn0)", 0x2121, 0)
            show("wheel mode (0x2121 fn1)", 0x2121, 1)
            show("thumb wheel info (0x2150 fn0)", 0x2150, 0)
            show("thumb wheel status (0x2150 fn1)", 0x2150, 1)
            show("haptics capabilities (0x19B0 fn0)", 0x19B0, 0)
            show("haptics config (0x19B0 fn1)", 0x19B0, 1)
            show("haptics info (0x19B0 fn3)", 0x19B0, 3)
            show("force sensing capabilities (0x19C0 fn0)", 0x19C0, 0)
            show("force sensing button capabilities (0x19C0 fn1)", 0x19C0, 1, [0])
            show("force sensing button config (0x19C0 fn2)", 0x19C0, 2, [0])
            show("change host (0x1814 fn0)", 0x1814, 0)
            show("hosts info (0x1815 fn0)", 0x1815, 0)
        }

        // HIDPP_TRY_DPI=<n>: set the resolution to n (host mode, held in the mouse's memory only), read it
        // back, then put it back as it was. Settles which bytes of the reply are the current value.
        if let trial = ProcessInfo.processInfo.environment["HIDPP_TRY_DPI"].flatMap(Int.init),
           featureIndex(link, index, 0x8100) != nil, let idx = featureIndex(link, index, 0x2202) {
            func read() -> [UInt8]? { request(link, index: index, feature: idx, function: 5, params: [0]).map { Array($0[4..<16]) } }
            func fmt(_ b: [UInt8]?) -> String { b.map { $0.map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "none" }
            let before = read()
            print("   resolution before: \(fmt(before))")
            func write(_ x: Int, _ y: Int, _ lod: UInt8) {
                _ = request(link, index: index, feature: idx, function: 6, params: [0, UInt8(x >> 8), UInt8(x & 0xFF), UInt8(y >> 8), UInt8(y & 0xFF), lod])
            }
            // Reply: sensor, then x (current, default), y (current, default), lift-off distance.
            if let b = before, b.count >= 10 {
                let x = Int(b[1]) << 8 | Int(b[2]), y = Int(b[5]) << 8 | Int(b[6]), lod = b[9]
                write(trial, trial, lod)
                print("   after setting \(trial): \(fmt(read()))")
                write(x, y, lod)
                print("   restored to x=\(x) y=\(y): \(fmt(read()))")
            }
        }

        // HIDPP_TRY_HOST=1: put a gaming mouse in host mode, change resolution and the left trigger, read each
        // back, then put every one of them (and the mode) back as it was. Nothing here touches the mouse's
        // stored profile; host-mode values live in the mouse's memory only.
        if ProcessInfo.processInfo.environment["HIDPP_TRY_HOST"] != nil,
           let ob = featureIndex(link, index, 0x8100), let dpi = featureIndex(link, index, 0x2202),
           let analog = featureIndex(link, index, 0x1B0C) {
            func hex(_ r: [UInt8]?) -> String { r.map { $0[4..<16].map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "none" }
            func mode() -> [UInt8]? { request(link, index: index, feature: ob, function: 2) }
            func dpiNow() -> [UInt8]? { request(link, index: index, feature: dpi, function: 5, params: [0]) }
            func trigNow() -> [UInt8]? { request(link, index: index, feature: analog, function: 2, params: [0]) }
            let m0 = mode(), d0 = dpiNow(), t0 = trigNow()
            print("   BEFORE  mode \(hex(m0))  dpi \(hex(d0))  trigger \(hex(t0))")
            _ = request(link, index: index, feature: ob, function: 1, params: [2])               // host mode
            spin(0.3)
            _ = request(link, index: index, feature: dpi, function: 6, params: [0, 0x06, 0x40, 0x06, 0x40, 0x02])   // 1600
            if let t = t0 { _ = request(link, index: index, feature: analog, function: 1, params: [0, 0x08, t[6], t[7]]) } // actuation 2
            spin(0.3)
            print("   CHANGED mode \(hex(mode()))  dpi \(hex(dpiNow()))  trigger \(hex(trigNow()))")
            if let d = d0 { _ = request(link, index: index, feature: dpi, function: 6, params: [0, d[5], d[6], d[9], d[10], d[13]]) }
            if let t = t0 { _ = request(link, index: index, feature: analog, function: 1, params: [0, t[5], t[6], t[7]]) }
            if let m = m0 { _ = request(link, index: index, feature: ob, function: 1, params: [m[4]]) }
            spin(0.3)
            print("   RESTORED mode \(hex(mode()))  dpi \(hex(dpiNow()))  trigger \(hex(trigNow()))")
        }

        // HIDPP_TRY_RATE=1: in host mode, write one report rate, watch the read-back for a few seconds, then
        // put the rate and the mode back.
        if ProcessInfo.processInfo.environment["HIDPP_TRY_RATE"] != nil,
           let ob = featureIndex(link, index, 0x8100), let rate = featureIndex(link, index, 0x8061) {
            func hex(_ r: [UInt8]?) -> String { r.map { $0[4..<12].map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "none/error" }
            let m0 = request(link, index: index, feature: ob, function: 2)
            let r0 = request(link, index: index, feature: rate, function: 2)
            _ = request(link, index: index, feature: ob, function: 1, params: [2]); spin(0.3)
            let reply = request(link, index: index, feature: rate, function: 3, params: [UInt8(ProcessInfo.processInfo.environment["HIDPP_RATE"].flatMap(Int.init) ?? 4)], timeout: 2.0)
            print("   rate write: reply \(hex(reply)) (error \(lastErrorCode))")
            if ProcessInfo.processInfo.environment["HIDPP_COMPLETE"] != nil, let cc = featureIndex(link, index, 0x0020) {
                let ack = request(link, index: index, feature: cc, function: 1, params: [0x12, 0x34], timeout: 2.0)
                print("   configuration complete: reply \(hex(ack)) (error \(lastErrorCode))")
            }
            for wait in [0.5, 1.5, 3.0] {
                spin(wait)
                let now = request(link, index: index, feature: rate, function: 2, timeout: 2.0)
                print("   after \(wait)s: read back \(hex(now)) (error \(lastErrorCode))")
            }
            if let r = r0 { _ = request(link, index: index, feature: rate, function: 3, params: [r[4]]) }
            if let m = m0 { _ = request(link, index: index, feature: ob, function: 1, params: [m[4]]) }
            spin(0.5)
            print("   restored: mode \(hex(request(link, index: index, feature: ob, function: 2)))  rate \(hex(request(link, index: index, feature: rate, function: 2)))")
        }

        // HIDPP_RELOAD=1: tell a mouse in onboard mode to load its stored profile (current profile = sector 1) and
        // select its default resolution step, then show what it is running. Changes only live state, not the stored profile.
        if ProcessInfo.processInfo.environment["HIDPP_RELOAD"] != nil,
           let ob = featureIndex(link, index, 0x8100), let dpi = featureIndex(link, index, 0x2202) {
            func hex(_ r: [UInt8]?) -> String { r.map { $0[4..<12].map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "none/error" }
            print("   before: profile \(hex(request(link, index: index, feature: ob, function: 4)))  dpi index \(hex(request(link, index: index, feature: ob, function: 0xB)))  dpi \(hex(request(link, index: index, feature: dpi, function: 5, params: [0])))")
            let setProfile = request(link, index: index, feature: ob, function: 3, params: [0x00, 0x01], timeout: 2.0)
            print("   set current profile: \(hex(setProfile)) (error \(lastErrorCode))")
            spin(0.5)
            if let step = ProcessInfo.processInfo.environment["HIDPP_STEP"].flatMap(UInt8.init) {
                let r = request(link, index: index, feature: ob, function: 0xC, params: [step], timeout: 2.0)
                print("   set dpi step \(step): \(hex(r)) (error \(lastErrorCode))")
                spin(0.5)
            }
            print("   after profile: profile \(hex(request(link, index: index, feature: ob, function: 4)))  dpi index \(hex(request(link, index: index, feature: ob, function: 0xB)))  dpi \(hex(request(link, index: index, feature: dpi, function: 5, params: [0])))")
        }

        // Gaming mice keep their buttons, DPI steps and report rate in onboard profiles (0x8100).
        // HIDPP_ONBOARD=1 reads them out. Every call here only reads, and only on a device that has 0x8100 (an MX Master
        // 4 does not), and show() sends only what HIDPPPolicy lists as a getter.
        if ProcessInfo.processInfo.environment["HIDPP_ONBOARD"] != nil, featureIndex(link, index, 0x8100) != nil {
            func hex(_ r: [UInt8]?, from: Int = 4, count: Int = 16) -> String {
                r.map { $0.dropFirst(from).prefix(count).map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "no answer / error"
            }
            func show(_ label: String, _ feature: UInt16, _ function: UInt8, _ params: [UInt8] = []) {
                guard HIDPPPolicy.getters.contains(HIDPPCall(feature: feature, function: function)),
                      let idx = featureIndex(link, index, feature) else { return }
                print("   \(label): " + hex(request(link, index: index, feature: idx, function: function, params: params)))
            }
            show("analogue triggers fn0 (0x1B0C)", 0x1B0C, 0)
            show("report rate fn1", 0x8061, 1)
            show("report rate fn2", 0x8061, 2)
            show("extended DPI fn1 [sensor 0]", 0x2202, 1, [0])
            show("extended DPI fn5 [sensor 0]", 0x2202, 5, [0])
            // HIDPP_ONBOARD_DUMP=<file>: save every readable sector (read-only) as a backup, one hex line each.
            if let path = ProcessInfo.processInfo.environment["HIDPP_ONBOARD_DUMP"], let ob = featureIndex(link, index, 0x8100) {
                var lines: [String] = []
                for sector in Array(0..<16) + Array(0x100..<0x106) {
                    var bytes: [UInt8] = []
                    var ok = true
                    for offset in stride(from: 0, to: 240, by: 16) {
                        guard let r = request(link, index: index, feature: ob, function: 5,
                                              params: [UInt8(sector >> 8), UInt8(sector & 0xFF), UInt8(offset >> 8), UInt8(offset & 0xFF)])
                        else { ok = false; break }
                        bytes += r[4..<20]
                    }
                    // The last chunk starts at 239 so it ends on the sector's final byte (size 255).
                    if ok, let r = request(link, index: index, feature: ob, function: 5,
                                           params: [UInt8(sector >> 8), UInt8(sector & 0xFF), 0, 239]) {
                        bytes += r[4..<20].suffix(15)
                    } else { ok = false }
                    lines.append(String(format: "%04X ", sector) + (ok ? bytes.map { String(format: "%02X", $0) }.joined() : "unreadable"))
                }
                try? (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
                print("   onboard memory saved to \(path)")
            }
            if let ob = featureIndex(link, index, 0x8100) {
                show("onboard describe (fn0)", 0x8100, 0)
                show("onboard mode (fn2): 1 onboard, 2 host", 0x8100, 2)
                show("onboard current profile (fn4)", 0x8100, 4)
                show("onboard current DPI index (fnB)", 0x8100, 0xB)
                // The description tells how big a sector is. Read sector 0 (the profile directory)
                // and the first profile sector, sixteen bytes per request.
                if let d = request(link, index: index, feature: ob, function: 0), d.count >= 16 {
                    let sectorSize = Int(d[11]) << 8 | Int(d[12])
                    print("   onboard sector size (from description): \(sectorSize)")
                    for sector in 0...2 {
                        print("   -- sector \(sector)")
                        var offset = 0
                        while offset < min(sectorSize, 256) {
                            let r = request(link, index: index, feature: ob, function: 5,
                                            params: [UInt8(sector >> 8), UInt8(sector & 0xFF), UInt8(offset >> 8), UInt8(offset & 0xFF)])
                            print(String(format: "      %03X: ", offset) + hex(r))
                            offset += 16
                        }
                    }
                }
            }
        }

        // The remappable controls (REPROG_CONTROLS_V4): what each button is and whether the
        // software can take it over ("divert") to get its raw presses.
        if let rIdx = featureIndex(link, index, 0x1B04), let n = request(link, index: index, feature: rIdx, function: 0)?[4] {
            print("   controls (\(n)):")
            for i in 0..<n {
                guard let r = request(link, index: index, feature: rIdx, function: 1, params: [i]) else { continue }
                let cid = UInt16(r[4]) << 8 | UInt16(r[5]), tid = UInt16(r[6]) << 8 | UInt16(r[7])
                let flags = UInt16(r[12]) << 8 | UInt16(r[8])        // extended flags in the high byte
                let label = HIDPPProbe.controlNames[cid] ?? ""
                // Is the control currently taken over by some software? (Should be no unless Perch is running.)
                let state = request(link, index: index, feature: rIdx, function: 2, params: [r[4], r[5]])
                let taken = (state?[6] ?? 0) & 0x01 != 0
                if ProcessInfo.processInfo.environment["HIDPP_RAW"] != nil {
                    print("       reporting reply: " + (state?.prefix(12).map { String(format: "%02X", $0) }.joined(separator: " ") ?? "none"))
                }
                print(String(format: "     control %2d  CID 0x%04X  task 0x%04X  flags 0x%04X  %@%@%@%@", i, cid, tid, flags, label,
                             r[8] & 0x10 != 0 ? " [reprogrammable]" : "", r[8] & 0x20 != 0 ? " [divertable]" : "",
                             taken ? "  ** TAKEN OVER **" : ""))
            }
        }
    }
}
