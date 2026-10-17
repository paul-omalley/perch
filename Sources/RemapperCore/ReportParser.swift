import Foundation

/// A parsed HID mouse input report from an ELECOM device.
public struct MouseReport: Equatable, Sendable {
    /// Raw button bits. Bit 0 = left, 1 = right, 2 = middle, 3 = back, 4 = forward,
    /// bits 5 to 7 = Fn1 to Fn3 on the HUGE (undeclared in its descriptor, so macOS
    /// drops them) or ordinary buttons 6 to 8 on the Bridge G1000.
    public var buttons: UInt8
    public var dx: Int16
    public var dy: Int16
    public var wheel: Int8
    public var pan: Int8
}

/// Where the fields sit in a device's mouse input report.
/// Offsets are in bytes within the *body*, that is, after the report ID byte.
public struct ReportLayout: Equatable, Sendable {
    public var reportID: UInt8
    public var buttons = 0
    public var x = 1
    public var y = 3
    public var wheel = 5
    public var pan = 6
    /// Body length, excluding the report ID.
    public var bodyLength = 7

    public init(reportID: UInt8) { self.reportID = reportID }
}

public enum ElecomDevices {
    public static let vendorID = 0x056E

    /// Layouts verified against the vendor's device table and the Bridge G1000's
    /// decoded descriptor. Everything else is logged by the probe but not acted on.
    public static func layout(productID: Int) -> ReportLayout? {
        switch productID {
        case 0x010C, 0x010D, 0x011C, 0x019B:
            // HUGE own receivers. Mouse is report ID 1, 5 buttons declared,
            // Fn1 to Fn3 hidden in the upper three bits of the button byte.
            return ReportLayout(reportID: 1)
        case 0x01A9:
            // Bridge G1000. Report ID 1 is the keyboard, mouse is report ID 2,
            // all 8 buttons declared.
            return ReportLayout(reportID: 2)
        default:
            return nil
        }
    }

    public static func name(productID: Int) -> String {
        switch productID {
        case 0x010C: return "HUGE M-HT1UR"
        case 0x010D: return "HUGE M-HT1DR"
        case 0x011C: return "HUGE M-HT1DR (rev 2)"
        case 0x019B: return "HUGE M-HT1UR (rev 2)"
        case 0x01A9: return "Bridge G1000"
        case 0x018A: return "IST Pro (direct)"
        default: return String(format: "ELECOM 0x%04X", productID)
        }
    }
}

public enum ReportParser {
    /// Parse a mouse report. `bytes` may or may not start with the report ID,
    /// depending on how the OS delivers it; both are handled.
    public static func parse(reportID: UInt8, bytes: [UInt8], layout: ReportLayout) -> MouseReport? {
        guard reportID == layout.reportID else { return nil }
        let body: ArraySlice<UInt8>
        if bytes.count == layout.bodyLength + 1, bytes.first == reportID {
            body = bytes.dropFirst()
        } else if bytes.count >= layout.bodyLength {
            body = bytes.prefix(layout.bodyLength)
        } else {
            return nil
        }
        let b = Array(body)
        func int16(_ i: Int) -> Int16 { Int16(bitPattern: UInt16(b[i]) | UInt16(b[i + 1]) << 8) }
        return MouseReport(
            buttons: b[layout.buttons],
            dx: int16(layout.x),
            dy: int16(layout.y),
            wheel: Int8(bitPattern: b[layout.wheel]),
            pan: Int8(bitPattern: b[layout.pan])
        )
    }
}

/// Turns successive button bytes into press/release edges.
public struct ButtonEdgeTracker {
    private var previous: UInt8 = 0
    public init() {}

    /// Returns (bit, isDown) for every bit that changed.
    public mutating func edges(for buttons: UInt8) -> [(bit: Int, down: Bool)] {
        let changed = buttons ^ previous
        previous = buttons
        guard changed != 0 else { return [] }
        return (0..<8).compactMap { bit in
            let mask = UInt8(1) << UInt8(bit)
            guard changed & mask != 0 else { return nil }
            return (bit, buttons & mask != 0)
        }
    }
}
