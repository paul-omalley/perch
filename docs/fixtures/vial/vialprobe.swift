import IOKit.hid
import Foundation
// Read-only Vial probe for one keyboard. Sends only get commands. usage: vialprobe <vid-hex> <pid-hex> <out-prefix> [rows cols]
let a = CommandLine.arguments
let vid = Int(a[1], radix: 16)!, pid = Int(a[2], radix: 16)!, prefix = a[3]
let rows = a.count > 5 ? Int(a[4])! : 0, cols = a.count > 5 ? Int(a[5])! : 0

let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: vid, kIOHIDProductIDKey: pid, kIOHIDPrimaryUsagePageKey: 0xFF60, kIOHIDPrimaryUsageKey: 0x61] as CFDictionary)
IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
guard let dev = (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>)?.first else { print("no raw-HID interface for \(a[1]):\(a[2])"); exit(2) }
guard IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { print("could not open the device (Input Monitoring?)"); exit(3) }

var reply: [UInt8]? = nil
let inbuf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
IOHIDDeviceScheduleWithRunLoop(dev, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
IOHIDDeviceRegisterInputReportCallback(dev, inbuf, 64, { _, _, _, _, _, report, length in
    reply = Array(UnsafeBufferPointer(start: report, count: length))
}, nil)

func send(_ bytes: [UInt8], timeout: Double = 1.5) -> [UInt8]? {
    var out = [UInt8](repeating: 0, count: 32)
    for (i, b) in bytes.enumerated() { out[i] = b }
    reply = nil
    let r = IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, out, 32)
    if r != kIOReturnSuccess { print("  write failed \(r)"); return nil }
    let end = Date().addingTimeInterval(timeout)
    while reply == nil && Date() < end { CFRunLoopRunInMode(.defaultMode, 0.02, false) }
    return reply
}
func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined(separator: " ") }

if let r = send([0x01]) { print("VIA protocol version: \(Int(r[1]) << 8 | Int(r[2]))") } else { print("no reply to protocol version") }
if let r = send([0xFE, 0x00]) {
    let proto = UInt32(r[0]) | UInt32(r[1]) << 8 | UInt32(r[2]) << 16 | UInt32(r[3]) << 24
    var id: UInt64 = 0; for i in 0..<8 { id |= UInt64(r[4 + i]) << (8 * UInt64(i)) }
    print("Vial protocol: \(proto), keyboard id: \(String(id, radix: 16))")
}
var size = 0
if let r = send([0xFE, 0x01]) { size = Int(UInt32(r[0]) | UInt32(r[1]) << 8 | UInt32(r[2]) << 16 | UInt32(r[3]) << 24); print("definition (xz) size: \(size) bytes") }
if size > 0 && size < 2_000_000 {
    var payload = [UInt8](); var block: UInt32 = 0
    while payload.count < size {
        guard let r = send([0xFE, 0x02, UInt8(block & 0xFF), UInt8(block >> 8 & 0xFF), UInt8(block >> 16 & 0xFF), UInt8(block >> 24 & 0xFF)]) else { print("definition block \(block) timed out"); break }
        payload += r.prefix(min(32, size - payload.count)); block += 1
    }
    try? Data(payload).write(to: URL(fileURLWithPath: prefix + "-definition.xz"))
    print("definition: read \(payload.count) of \(size) bytes in \(block) blocks")
}
if let r = send([0xFE, 0x05]) {
    let keys = stride(from: 2, to: 32, by: 2).compactMap { r[$0] == 0xFF ? nil : "(\(r[$0]),\(r[$0 + 1]))" }
    print("Vial unlock: unlocked=\(r[0] == 1) in_progress=\(r[1] == 1) unlock keys=\(keys.joined())")
}
if let r = send([0xFE, 0x0D, 0x00]) { print("dynamic entries: tap dance \(r[0]), combos \(r[1]), key overrides \(r[2]), alt repeat \(r[3]), feature bits \(r[4])") }
if let r = send([0x11]) { print("layer count: \(r[1])") }
if let r = send([0x02, 0x02]) { print("layout options value: \(hex(Array(r[2..<6])))") }
if let r = send([0x08, 0xE8, 0x01]) { print("Ergohaven battery reply: \(hex(Array(r[0..<12])))") }
if let r = send([0x08, 0xE8, 0x02]) { print("Ergohaven native-action caps reply: \(hex(Array(r[0..<12])))") }
if rows > 0 && cols > 0, let lr = send([0x11]) {
    let layers = Int(lr[1]), total = layers * rows * cols * 2
    var buf = [UInt8](); var off = 0
    while off < total {
        let n = min(28, total - off)
        guard let r = send([0x12, UInt8(off >> 8), UInt8(off & 0xFF), UInt8(n)]) else { print("keymap read timed out at \(off)"); break }
        buf += r[4..<(4 + n)]; off += n
    }
    var lines = ""
    for l in 0..<layers {
        lines += "layer \(l):\n"
        for r in 0..<rows {
            var row = [String]()
            for c in 0..<cols { let i = ((l * rows + r) * cols + c) * 2; if i + 1 < buf.count { row.append(String(format: "%04x", Int(buf[i]) << 8 | Int(buf[i + 1]))) } }
            lines += "  " + row.joined(separator: " ") + "\n"
        }
    }
    try? lines.write(toFile: prefix + "-keymap.txt", atomically: true, encoding: .utf8)
    print("keymap: read \(buf.count) of \(total) bytes -> \(prefix)-keymap.txt")
}
if rows > 0 {
    for (name, qsid) in [("Ball DPI", 121), ("Mode", 135), ("Ball axis", 131), ("Scroll sens", 128), ("Sniper sens", 127), ("Text sens", 129), ("Auto layer", 143), ("Auto layer timeout", 324)] {
        if let r = send([0xFE, 0x0A, UInt8(qsid & 0xFF), UInt8(qsid >> 8)]) { print("setting \(name) (qsid \(qsid)): status \(r[0]) value bytes \(hex(Array(r[1..<5])))") }
    }
}
