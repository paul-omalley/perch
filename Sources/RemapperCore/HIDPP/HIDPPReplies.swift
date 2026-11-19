import Foundation

/// Pure parsing and encoding of HID++ 2.0 replies, kept out of the app target so it can be tested.
public enum HIDPP {
    /// The bytes after the four-byte header (report ID, device index, feature index, function and software ID).
    public static func payload(_ report: [UInt8]) -> [UInt8] {
        report.count > 4 ? Array(report[4...]) : []
    }
}

/// HapticFeedback (0x19B0) function 1 reply and function 2 write: `[flags, level]`. Flags bit 0 is
/// "enabled", bit 1 is "battery saving" (the mouse sets it on its own); writes must keep bit 1 as read.
public struct HIDPPHapticConfig: Equatable, Sendable {
    public var enabled: Bool
    public var powerSave: Bool
    public var level: Int

    public init?(payload: [UInt8]) {
        guard payload.count >= 2 else { return nil }
        enabled = payload[0] & 0x01 != 0
        powerSave = payload[0] & 0x02 != 0
        level = Int(payload[1])
    }

    public static func writeParams(enabled: Bool, powerSave: Bool, level: Int) -> [UInt8] {
        [(enabled ? 0x01 : 0) | (powerSave ? 0x02 : 0), UInt8(min(max(level, 0), 100))]
    }
}
