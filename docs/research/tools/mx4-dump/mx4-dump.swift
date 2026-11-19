// mx4-dump: a strictly read-only HID++ 2.0 dump of a Logitech MX Master 4.
//
// Build:  swiftc -O -o /tmp/mx4-dump mx4-dump.swift      (any output path outside the repo)
// Run:    /tmp/mx4-dump [--self-test] [--out dump.txt] [--slot N]
//
// Every request goes through `send(feature:function:params:)`, which refuses any
// (feature ID, function) pair that is not on `readOnlyWhitelist`. The whitelist holds getters only.
// See README.md for the full list and why each entry is a getter.

import Foundation
import IOKit
import IOKit.hid

// MARK: - The whitelist (getters only)

/// Feature ID -> HID++ 2.0 function numbers that are known getters. Nothing else can be sent.
let readOnlyWhitelist: [UInt16: Set<UInt8>] = [
    0x0000: [0, 1],          // IRoot: GetFeature(featureID), GetProtocolVersion (ping)
    0x0001: [0, 1],          // IFeatureSet: GetCount, GetFeatureID(index)
    0x0003: [0, 1],          // DeviceFwInfo: GetDeviceInfo, GetFwInfo(entity). fn2 (serial) deliberately left out
    0x0005: [0, 1, 2],       // DeviceNameType: GetNameLength, GetName(offset), GetType
    0x1004: [0, 1],          // UnifiedBattery: GetCapabilities, GetStatus
    0x1001: [0],             // BatteryVoltage: GetBatteryVoltage (only if 0x1004 is absent)
    0x1814: [0, 4],          // ChangeHost: GetHostInfo, GetCapabilities. fn1 SetCurrentHost and fn3 SetCookie never
    0x1815: [0, 1, 3],       // HostsInfo: GetFeatureInfos, GetHostInfos(host), GetHostFriendlyName(host, offset)
    0x19B0: [0, 1, 3, 6],    // HapticFeedback: getCapabilities, getHapticConfig, getHapticInfo, getPlayingWaveForm (fn6 answered "invalid function"; Perch's policy never sends it)
    0x19C0: [0, 1, 2, 5],    // ForceSensingButton: getCapabilities, getButtonCapabilities, getButtonConfig, getLayerConfig (fn5 answered "invalid function"; Perch's policy never sends it)
    0x1B04: [0, 1, 2],       // ReprogControlsV4: GetCount, GetCtrlIdInfo(i), GetCtrlIdReporting(cid)
    0x2110: [0],             // SmartShift (3S style): GetRatchetControlMode
    0x2111: [0, 1],          // SmartShiftWithTunableTorque: GetCapabilities, GetRatchetControlMode
    0x2121: [0, 1],          // HiResWheel: GetWheelCapability, GetWheelMode
    0x2150: [0, 1],          // Thumbwheel: GetThumbwheelInfo, GetThumbwheelStatus. fn2 is a set: never
    0x2201: [0, 1, 2],       // AdjustableDPI: GetSensorCount, GetSensorDpiList, GetSensorDpi
]

enum DumpError: Error, CustomStringConvertible {
    case refused(UInt16, UInt8)
    case unknownFeature(UInt16)
    case noAnswer(String)
    case sendFailed(String)
    var description: String {
        switch self {
        case let .refused(f, fn): return String(format: "REFUSED: feature 0x%04X fn%d is not on the read-only whitelist", f, fn)
        case let .unknownFeature(f): return String(format: "feature 0x%04X has no index on this device", f)
        case let .noAnswer(s): return "no answer: \(s)"
        case let .sendFailed(s): return "send failed: \(s)"
        }
    }
}

/// The single gate. Throws for anything not explicitly whitelisted.
func checkWhitelist(feature: UInt16, function: UInt8) throws {
    guard let allowed = readOnlyWhitelist[feature], allowed.contains(function) else {
        throw DumpError.refused(feature, function)
    }
}

/// Proves the gate rejects known writes and accepts known reads. Runs before any device is opened.
func selfTest() -> Bool {
    let mustRefuse: [(UInt16, UInt8, String)] = [
        (0x19B0, 2, "setHapticConfig"), (0x19B0, 4, "playHapticWaveForm"), (0x19B0, 5, "stopHapticWaveForm"),
        (0x19C0, 3, "setButtonConfig"), (0x19C0, 4, "resetButtonConfig"), (0x19C0, 6, "setLayerConfig"),
        (0x2111, 2, "SetRatchetControlMode"), (0x2110, 1, "SetRatchetControlMode (0x2110)"),
        (0x2121, 2, "SetWheelMode"), (0x2150, 2, "SetThumbwheelReporting"),
        (0x2201, 3, "SetSensorDpi"), (0x1B04, 3, "SetCtrlIdReporting"),
        (0x1814, 1, "SetCurrentHost"), (0x1814, 3, "SetCookie"), (0x1815, 4, "SetHostFriendlyName"),
        (0x0003, 2, "GetSerialNumber (left out on purpose)"), (0x00D1, 0, "DFU"), (0x00C3, 0, "DFU (older)"),
        (0x1D4B, 0, "WirelessStatus (not needed)"), (0x0020, 0, "ConfigChange"), (0x8100, 1, "OnboardProfiles set mode"),
    ]
    let mustAllow: [(UInt16, UInt8)] = [(0x0000, 0), (0x0001, 1), (0x19B0, 1), (0x2111, 1), (0x19C0, 1), (0x1B04, 2)]
    var ok = true
    for (f, fn, name) in mustRefuse {
        do { try checkWhitelist(feature: f, function: fn); print(String(format: "SELF-TEST FAIL: 0x%04X fn%d (%@) was allowed", f, fn, name)); ok = false }
        catch { print(String(format: "self-test ok: 0x%04X fn%d %@ refused", f, fn, name)) }
    }
    for (f, fn) in mustAllow {
        do { try checkWhitelist(feature: f, function: fn) }
        catch { print(String(format: "SELF-TEST FAIL: 0x%04X fn%d was refused", f, fn)); ok = false }
    }
    // The function nibble of the wire byte can only come from a whitelisted number.
    for (f, fns) in readOnlyWhitelist { for fn in fns where fn > 0x0F { print(String(format: "SELF-TEST FAIL: 0x%04X fn%d out of range", f, fn)); ok = false } }
    print(ok ? "self-test: PASS (whitelist refuses every set/play/stop/divert/host/DFU function tested)" : "self-test: FAIL")
    return ok
}

// MARK: - Transport

/// Software ID for every request. Perch cycles 1 to 15, so no nibble is exclusive; 0x0B is used and
/// replies are matched on device index, feature index, function and software ID together.
let swID: UInt8 = 0x0B
let timeout: TimeInterval = 0.5
let maxRetries = 2

final class Transport {
    let device: IOHIDDevice
    var replies: [[UInt8]] = []
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    var log: [String] = []
    var sent = 0

    init(device: IOHIDDevice) {
        self.device = device
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, { ctx, _, _, _, reportID, report, length in
            guard let ctx else { return }
            let t = Unmanaged<Transport>.fromOpaque(ctx).takeUnretainedValue()
            var bytes = Array(UnsafeBufferPointer(start: report, count: length))
            if bytes.first != UInt8(truncatingIfNeeded: reportID) { bytes.insert(UInt8(truncatingIfNeeded: reportID), at: 0) }
            t.replies.append(bytes)
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    }

    enum Outcome { case ok([UInt8]), hidppError(UInt8), timedOut }

    /// One request, one in flight, 500 ms timeout, at most 2 retries on silence.
    /// `featureID` is used only for the whitelist check; `featureIndex` goes on the wire.
    func send(deviceIndex: UInt8, featureID: UInt16, featureIndex: UInt8, function: UInt8, params: [UInt8]) throws -> Outcome {
        try checkWhitelist(feature: featureID, function: function)
        var out = [UInt8](repeating: 0, count: 20)
        out[0] = 0x11; out[1] = deviceIndex; out[2] = featureIndex; out[3] = (function << 4) | swID
        for (i, p) in params.enumerated() where 4 + i < 20 { out[4 + i] = p }
        let fnsw = out[3]
        for _ in 0...maxRetries {
            replies.removeAll()
            sent += 1
            let rc = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0x11, out, 20)
            if rc != kIOReturnSuccess { throw DumpError.sendFailed(String(format: "IOHIDDeviceSetReport 0x%08X", UInt32(bitPattern: rc))) }
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                CFRunLoopRunInMode(.defaultMode, 0.005, false)
                for r in replies where r.count >= 7 && r[1] == deviceIndex {
                    // HID++ 2.0 answer for exactly this request.
                    if (r[0] == 0x11 || r[0] == 0x12), r[2] == featureIndex, r[3] == fnsw { return .ok(r) }
                    // HID++ 2.0 error: [11, idx, FF, featureIndex, fn|sw, code]
                    if (r[0] == 0x11 || r[0] == 0x12), r[2] == 0xFF, r[3] == featureIndex, r[4] == fnsw { return .hidppError(r[5]) }
                    // HID++ 1.0 error from the receiver: [10, idx, 8F, featureIndex, fn|sw, code]
                    if r[0] == 0x10, r[2] == 0x8F, r[3] == featureIndex, r[4] == fnsw { return .hidppError(r[5]) }
                }
            }
        }
        return .timedOut
    }
}

func hex(_ b: ArraySlice<UInt8>) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }
func hex(_ b: [UInt8]) -> String { hex(b[...]) }

// MARK: - Session

final class Session {
    let t: Transport
    let index: UInt8
    var features: [UInt16: (index: UInt8, version: UInt8)] = [:]
    var lines: [String] = []

    init(_ t: Transport, index: UInt8) { self.t = t; self.index = index }

    func record(_ s: String) { lines.append(s); print(s) }

    /// Send a whitelisted getter and record it. `redact` blanks reply payload bytes (offsets into
    /// the payload after the function byte) before anything is printed or saved.
    @discardableResult
    func get(_ featureID: UInt16, _ fn: UInt8, _ params: [UInt8] = [], label: String, redact: Set<Int> = []) throws -> [UInt8]? {
        let idx: UInt8
        if featureID == 0x0000 { idx = 0 }
        else if let known = features[featureID] { idx = known.index }
        else { throw DumpError.unknownFeature(featureID) }
        let req = String(format: "0x%04X[%02X] fn%d", featureID, idx, fn) + (params.isEmpty ? "" : " params \(hex(params))")
        switch try t.send(deviceIndex: index, featureID: featureID, featureIndex: idx, function: fn, params: params) {
        case .ok(let r):
            var payload = Array(r[4...])
            for i in redact where i < payload.count { payload[i] = 0 }
            let shown = redact.isEmpty ? hex(payload) : hex(payload) + "   (bytes \(redact.sorted().map(String.init).joined(separator: ",")) REDACTED as 00)"
            record("\(req) -> \(shown)   ; \(label)")
            return Array(r[0..<4]) + payload
        case .hidppError(let code):
            record("\(req) -> ERROR 0x\(String(format: "%02X", code)) (\(errName(code)))   ; \(label)")
            return nil
        case .timedOut:
            record("\(req) -> NO ANSWER after \(maxRetries + 1) tries   ; \(label)")
            throw DumpError.noAnswer(req)
        }
    }

    func errName(_ c: UInt8) -> String {
        ["no error", "unknown", "invalid argument", "out of range", "hardware error", "logitech internal",
         "invalid feature index", "invalid function", "busy", "unsupported"][safe: Int(c)] ?? "other"
    }

    func run() throws {
        record(String(format: "# device index 0x%02X, software ID 0x%X, timeout %.0f ms, retries %d", index, swID, timeout * 1000, maxRetries))
        // Ping (IRoot fn1 GetProtocolVersion; byte 3 is echoed ping data).
        try get(0x0000, 1, [0, 0, 0x5A], label: "IRoot GetProtocolVersion / ping")

        // Feature table via IFeatureSet.
        guard let fs = try get(0x0000, 0, [0x00, 0x01], label: "IRoot GetFeature(0x0001)"), fs[4] != 0 else { return }
        features[0x0001] = (fs[4], fs[6])
        guard let c = try get(0x0001, 0, label: "IFeatureSet GetCount") else { return }
        let count = c[4]
        var table: [(i: UInt8, id: UInt16, type: UInt8, ver: UInt8)] = []
        record("## IFeatureSet table")
        for i in UInt8(1)...count {
            guard let r = try get(0x0001, 1, [i], label: "IFeatureSet GetFeatureID(\(i))") else { continue }
            let id = UInt16(r[4]) << 8 | UInt16(r[5])
            table.append((i, id, r[6], r[7]))
        }

        // Resolve every listed ID through IRoot too, plus the ones that should be absent.
        record("## IRoot GetFeature for every feature")
        var ids = table.map(\.id)
        for extra: UInt16 in [0x1001, 0x1000, 0x2110, 0x2250, 0x2251, 0x8100] where !ids.contains(extra) { ids.append(extra) }
        for id in ids {
            guard let r = try get(0x0000, 0, [UInt8(id >> 8), UInt8(id & 0xFF)], label: String(format: "IRoot GetFeature(0x%04X)", id)) else { continue }
            if r[4] != 0 { features[id] = (r[4], r[6]) }
        }
        record("## Feature table summary (index: ID type version)")
        for e in table { record(String(format: "  %02X: 0x%04X type 0x%02X v%d", e.i, e.id, e.type, e.ver)) }

        func has(_ id: UInt16) -> Bool { features[id] != nil }

        if has(0x0003) {
            record("## 0x0003 DeviceFwInfo")
            // fn0: [entityCount, unitId(4), transport(2), modelIds(6), extModel, caps...]. Unit ID redacted.
            if let r = try get(0x0003, 0, label: "GetDeviceInfo", redact: [1, 2, 3, 4]) {
                for e in 0..<r[4] { try get(0x0003, 1, [e], label: "GetFwInfo(entity \(e))") }
            }
        }
        if has(0x0005) {
            record("## 0x0005 DeviceNameType")
            if let r = try get(0x0005, 0, label: "GetNameLength") {
                var off: UInt8 = 0
                while off < r[4] { try get(0x0005, 1, [off], label: "GetName(\(off))"); off += 16 }
            }
            try get(0x0005, 2, label: "GetType")
        }
        if has(0x2111) {
            record("## 0x2111 SmartShiftWithTunableTorque")
            try get(0x2111, 0, label: "GetCapabilities")
            try get(0x2111, 1, label: "GetRatchetControlMode")
        }
        if has(0x2110) { record("## 0x2110 SmartShift"); try get(0x2110, 0, label: "GetRatchetControlMode") }
        if has(0x2121) {
            record("## 0x2121 HiResWheel")
            try get(0x2121, 0, label: "GetWheelCapability")
            try get(0x2121, 1, label: "GetWheelMode")
        }
        if has(0x19B0) {
            record("## 0x19B0 HapticFeedback")
            try get(0x19B0, 0, label: "getCapabilities")
            try get(0x19B0, 1, label: "getHapticConfig")
            try get(0x19B0, 3, label: "getHapticInfo")
            try get(0x19B0, 6, label: "getPlayingWaveForm")
        }
        if has(0x19C0) {
            record("## 0x19C0 ForceSensingButton")
            let n = try get(0x19C0, 0, label: "getCapabilities")?[4] ?? 0
            for b in 0..<n {
                try get(0x19C0, 1, [b], label: "getButtonCapabilities(\(b))")
                try get(0x19C0, 2, [b], label: "getButtonConfig(\(b))")
                try get(0x19C0, 5, [b], label: "getLayerConfig(\(b))")
            }
        }
        if has(0x2150) {
            record("## 0x2150 Thumbwheel")
            try get(0x2150, 0, label: "GetThumbwheelInfo")
            try get(0x2150, 1, label: "GetThumbwheelStatus")
        }
        if has(0x1004) {
            record("## 0x1004 UnifiedBattery")
            try get(0x1004, 0, label: "GetCapabilities")
            try get(0x1004, 1, label: "GetStatus")
        } else if has(0x1001) {
            record("## 0x1001 BatteryVoltage"); try get(0x1001, 0, label: "GetBatteryVoltage")
        }
        if has(0x1814) {
            record("## 0x1814 ChangeHost")
            try get(0x1814, 0, label: "GetHostInfo")
            try get(0x1814, 4, label: "GetCapabilities")
        }
        if has(0x1815) {
            record("## 0x1815 HostsInfo (friendly name bytes redacted)")
            if let r = try get(0x1815, 0, label: "GetFeatureInfos") {
                for h in 0..<r[6] {
                    guard let hi = try get(0x1815, 1, [h], label: "GetHostInfos(\(h))") else { continue }
                    let nameLen = Int(hi[8])
                    var off = 0
                    while off < nameLen {
                        // Reply [host, offset, up to 14 name bytes]: redact every name byte.
                        try get(0x1815, 3, [h, UInt8(off)], label: "GetHostFriendlyName(\(h), \(off))", redact: Set(2..<16))
                        off += 14
                    }
                }
            }
        }
        if has(0x2201) {
            record("## 0x2201 AdjustableDPI")
            let n = try get(0x2201, 0, label: "GetSensorCount")?[4] ?? 0
            for s in 0..<max(n, 1) {
                for page in UInt8(0)..<4 {
                    guard let r = try get(0x2201, 1, [s, 0, page], label: "GetSensorDpiList(sensor \(s), page \(page))") else { break }
                    // The list ends in a 0x0000 entry.
                    let words = stride(from: 5, to: 19, by: 2).map { UInt16(r[$0]) << 8 | UInt16(r[$0 + 1]) }
                    if words.contains(0) { break }
                }
                try get(0x2201, 2, [s], label: "GetSensorDpi(\(s))")
            }
        }
        if has(0x1B04) {
            record("## 0x1B04 ReprogControlsV4")
            let n = try get(0x1B04, 0, label: "GetCount")?[4] ?? 0
            var cids: [UInt16] = []
            for i in 0..<n {
                if let r = try get(0x1B04, 1, [i], label: "GetCtrlIdInfo(\(i))") { cids.append(UInt16(r[4]) << 8 | UInt16(r[5])) }
            }
            for cid in cids { try get(0x1B04, 2, [UInt8(cid >> 8), UInt8(cid & 0xFF)], label: String(format: "GetCtrlIdReporting(0x%04X)", cid)) }
        }
        record("# done: \(t.sent) reports sent")
    }
}

extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

// MARK: - Main

var args = Array(CommandLine.arguments.dropFirst())
let onlySelfTest = args.contains("--self-test")
var outPath: String?
if let i = args.firstIndex(of: "--out"), i + 1 < args.count { outPath = args[i + 1] }
var preferredSlot: UInt8 = 1
if let i = args.firstIndex(of: "--slot"), i + 1 < args.count, let n = UInt8(args[i + 1]) { preferredSlot = n }

guard selfTest() else { exit(2) }
if onlySelfTest { exit(0) }

let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
// Only the Logitech vendor HID++ interfaces, as Perch matches them (page 0xFF00 receivers, 0xFF43
// Bluetooth). The interface must take 20-byte long reports (report 0x11, collection usage 0x0002).
IOHIDManagerSetDeviceMatchingMultiple(mgr, [
    [kIOHIDVendorIDKey: 0x046D, kIOHIDPrimaryUsagePageKey: 0xFF00],
    [kIOHIDVendorIDKey: 0x046D, kIOHIDPrimaryUsagePageKey: 0xFF43],
] as CFArray)
let openRC = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))   // shared, never seize
print(String(format: "IOHIDManagerOpen -> 0x%08X", UInt32(bitPattern: openRC)))
if openRC != kIOReturnSuccess {
    print(openRC == kIOReturnNotPermitted
          ? "BLOCKED: macOS refused access (kIOReturnNotPermitted). Grant Input Monitoring to the app running this tool."
          : "BLOCKED: could not open the HID manager.")
    exit(3)
}
let devs = (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? []
func prop(_ d: IOHIDDevice, _ k: String) -> Any? { IOHIDDeviceGetProperty(d, k as CFString) }
var chosen: IOHIDDevice?
for d in devs {
    let pid = (prop(d, kIOHIDProductIDKey) as? Int) ?? 0
    let name = (prop(d, kIOHIDProductKey) as? String) ?? "?"
    let page = (prop(d, kIOHIDPrimaryUsagePageKey) as? Int) ?? 0
    let usage = (prop(d, kIOHIDPrimaryUsageKey) as? Int) ?? 0
    let maxOut = (prop(d, kIOHIDMaxOutputReportSizeKey) as? Int) ?? 0
    print(String(format: "found: %@ PID 0x%04X page 0x%04X usage 0x%04X max output %d", name, pid, page, usage, maxOut))
    if maxOut >= 19, chosen == nil || pid == 0xC548 { chosen = d }
}
guard let dev = chosen else { print("BLOCKED: no Logitech HID++ long-report interface found (is the Bolt receiver plugged in?)"); exit(4) }
let isReceiver = ((prop(dev, kIOHIDPrimaryUsagePageKey) as? Int) ?? 0) == 0xFF00
let t = Transport(device: dev)

// Find the slot: try the preferred one first, stop at the first that answers with a HID++ 2.0 ping.
var slot: UInt8?
let candidates: [UInt8] = isReceiver ? [preferredSlot] + (1...6).filter { $0 != preferredSlot } : [0xFF]
for c in candidates {
    if case .ok(let r)? = try? t.send(deviceIndex: c, featureID: 0x0000, featureIndex: 0, function: 1, params: [0, 0, 0x5A]), r[6] == 0x5A {
        print(String(format: "slot 0x%02X answered: HID++ %d.%d", c, r[4], r[5])); slot = c; break
    } else { print(String(format: "slot 0x%02X: no HID++ 2.0 device", c)) }
}
guard let slot else { print("STOPPED: no paired device answered a ping. Wake the mouse (move it) and try again."); exit(5) }

let s = Session(t, index: slot)
let started = ISO8601DateFormatter().string(from: Date())
var failure: String?
do { try s.run() } catch { failure = "\(error)"; s.record("# STOPPED: \(error)") }

if let outPath {
    var header = [
        "# mx4-dump read-only HID++ 2.0 dump",
        "# run at \(started) (UTC)",
        "# transport: \(isReceiver ? "Bolt receiver 046D:C548, usage page 0xFF00 (primary usage 0x0001), long report 0x11" : "Bluetooth, usage page 0xFF43")",
        "# format: featureID[index] fnN params -> reply payload (bytes after the function byte) ; label",
        "# redacted: 0x0003 fn0 unit ID bytes 1-4; 0x1815 fn3 host friendly name bytes. 0x0003 fn2 (serial) was never sent.",
    ]
    if let failure { header.append("# run stopped early: \(failure)") }
    try? (header + s.lines).joined(separator: "\n").appending("\n").write(toFile: outPath, atomically: true, encoding: .utf8)
    print("written: \(outPath)")
}
exit(failure == nil ? 0 : 6)
