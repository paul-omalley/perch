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

/// ThumbWheel (0x2150) function 1 reply: `[reporting mode, flags]`. Mode non-zero means diverted. Flags bit 0 is
/// "inverted", bit 1 is "touch", bit 2 is "proximity" (the last two flip as a finger rests on the wheel).
public struct HIDPPThumbWheelStatus: Equatable, Sendable {
    public var diverted: Bool
    public var inverted: Bool
    public var touch: Bool
    public var proximity: Bool

    public init?(payload: [UInt8]) {
        guard payload.count >= 2 else { return nil }
        diverted = payload[0] != 0
        inverted = payload[1] & 0x01 != 0
        touch = payload[1] & 0x02 != 0
        proximity = payload[1] & 0x04 != 0
    }
}

// MARK: - Replies read from the mouse (all parse-only; nothing here sends a request)

private func be16(_ p: [UInt8], _ at: Int) -> Int { Int(p[at]) << 8 | Int(p[at + 1]) }

/// FeatureSet (0x0001) function 1 reply: `[feature ID u16, type, version]`. Type bit 0x40 is "hidden" and bit 0x20
/// "engineering" (see `HIDPPPolicy`).
public struct HIDPPFeatureEntry: Equatable, Sendable {
    public var id: UInt16
    public var typeByte: UInt8
    public var version: UInt8
    public var isHiddenOrEngineering: Bool { HIDPPPolicy.isHiddenOrEngineering(typeByte: typeByte) }

    public init?(payload: [UInt8]) {
        guard payload.count >= 4 else { return nil }
        id = UInt16(be16(payload, 0))
        typeByte = payload[2]
        version = payload[3]
    }
}

/// ReprogControlsV4 (0x1B04) function 1 reply: `[cid u16, task u16, flags, position, group, group mask, extra flags]`.
public struct HIDPPKeyInfo: Equatable, Sendable {
    public var cid: Int
    public var task: Int
    public var flags: UInt8
    public var position: UInt8
    public var group: UInt8
    public var groupMask: UInt8
    public var extraFlags: UInt8
    /// Flags 0x20: the control can be diverted to software.
    public var divertable: Bool { flags & 0x20 != 0 }
    /// Extra flags 0x01: the control can report raw XY movement.
    public var rawXY: Bool { extraFlags & 0x01 != 0 }
    /// Flags 0x80: not a physical button.
    public var isVirtual: Bool { flags & 0x80 != 0 }

    public init?(payload: [UInt8]) {
        guard payload.count >= 9 else { return nil }
        cid = be16(payload, 0)
        task = be16(payload, 2)
        flags = payload[4]
        position = payload[5]
        group = payload[6]
        groupMask = payload[7]
        extraFlags = payload[8]
    }
}

/// DeviceFwInfo (0x0003) function 0 reply: byte 0 the entity count, bytes 1 to 4 the unit ID (never kept), bytes 5 and 6
/// the transports, bytes 7 to 12 three big-endian model IDs (zero means none).
public struct HIDPPModelInfo: Equatable, Sendable {
    public var entityCount: Int
    public var modelIDs: [Int]
    public var primaryModelID: Int? { modelIDs.first }

    public init?(payload: [UInt8]) {
        guard payload.count >= 13 else { return nil }
        entityCount = Int(payload[0])
        modelIDs = [7, 9, 11].map { be16(payload, $0) }.filter { $0 != 0 }
    }
}

/// UnifiedBattery (0x1004) function 1 reply: byte 0 the percentage, byte 2 the charging state (1, 2 and 3 are charging).
public struct HIDPPBatteryStatus: Equatable, Sendable {
    public var percent: Int
    public var charging: Bool

    public init?(payload: [UInt8]) {
        guard payload.count >= 3 else { return nil }
        percent = Int(payload[0])
        charging = [1, 2, 3].contains(Int(payload[2]))
    }
}

/// HiResWheel (0x2121) function 1 reply: byte 0 is the mode. Bit 2 inverts the direction. Writes send `raw` back with
/// that one bit changed.
public struct HIDPPWheelMode: Equatable, Sendable {
    public var raw: UInt8
    public var inverted: Bool { raw & 0x04 != 0 }

    public init?(payload: [UInt8]) {
        guard let first = payload.first else { return nil }
        raw = first
    }
}

/// AdjustableDPI (0x2201) function 2 reply: `[sensor, dpi u16, default u16]`.
public struct HIDPPCurrentDPI: Equatable, Sendable {
    public var dpi: Int

    public init?(payload: [UInt8]) {
        guard payload.count >= 3 else { return nil }
        dpi = be16(payload, 1)
    }
}

/// SmartShift state. Enhanced (0x2111 function 1): `[mode, auto disengage, torque]`. Basic (0x2110 function 0):
/// `[mode, auto disengage]`. Mode 1 is free spin, anything else is ratchet. Auto disengage 255 means SmartShift is off.
public struct HIDPPSmartShiftState: Equatable, Sendable {
    public var mode: DeviceSettings.WheelMode
    public var autoDisengage: Int
    public var torque: Int?

    public init?(enhanced payload: [UInt8]) {
        guard payload.count >= 3 else { return nil }
        mode = payload[0] == 1 ? .freeSpin : .ratchet
        autoDisengage = Int(payload[1])
        torque = Int(payload[2])
    }

    public init?(basic payload: [UInt8]) {
        guard payload.count >= 2 else { return nil }
        mode = payload[0] == 1 ? .freeSpin : .ratchet
        autoDisengage = Int(payload[1])
        torque = nil
    }
}

/// SmartShift with tunable torque (0x2111) function 0 reply: `[flags, default auto disengage, default torque, max force]`.
/// Flags bit 0 is "torque can be tuned".
public struct HIDPPSmartShiftCapabilities: Equatable, Sendable {
    public var tunableTorque: Bool
    public var defaultAutoDisengage: Int
    public var defaultTorque: Int
    public var maxForce: Int

    public init?(payload: [UInt8]) {
        guard payload.count >= 4 else { return nil }
        tunableTorque = payload[0] & 0x01 != 0
        defaultAutoDisengage = Int(payload[1])
        defaultTorque = Int(payload[2])
        maxForce = Int(payload[3])
    }
}

public enum HapticLevelsFormat: Sendable { case allLevels, specificLevels }

/// HapticFeedback (0x19B0) function 0 reply: `[_, flags, levels format, default level, waveform mask u32]`. Flags bit 0
/// is "battery saving can be switched". Levels format 0 takes any level from 0 to 100, anything else a fixed list.
/// A zero mask means the device did not say, so every waveform is offered.
public struct HIDPPHapticCapabilities: Equatable, Sendable {
    public var powerSaveSupported: Bool
    public var levelsFormat: HapticLevelsFormat
    public var defaultLevel: Int
    public var waveformMask: UInt32?

    public init?(payload: [UInt8]) {
        guard payload.count >= 8 else { return nil }
        powerSaveSupported = payload[1] & 0x01 != 0
        levelsFormat = payload[2] == 0 ? .allLevels : .specificLevels
        defaultLevel = Int(payload[3])
        let mask = payload[4...7].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        waveformMask = mask == 0 ? nil : mask
    }

    public func supports(_ waveform: Int) -> Bool {
        guard let mask = waveformMask else { return true }
        guard (0..<32).contains(waveform) else { return false }
        return mask & (1 << UInt32(waveform)) != 0
    }
}

/// ForceSensingButton (0x19C0) function 1 reply: `[button, flags, default u16, max u16, min u16, thresholds]`.
/// Flags bit 0 is "the force can be changed".
public struct HIDPPForceButtonCapabilities: Equatable, Sendable {
    public var button: Int
    public var canChangeForce: Bool
    public var defaultForce: Int
    public var maxForce: Int
    public var minForce: Int
    public var thresholds: Int

    public init?(payload: [UInt8]) {
        guard payload.count >= 9 else { return nil }
        button = Int(payload[0])
        canChangeForce = payload[1] & 0x01 != 0
        defaultForce = be16(payload, 2)
        maxForce = be16(payload, 4)
        minForce = be16(payload, 6)
        thresholds = Int(payload[8])
    }
}

/// ForceSensingButton (0x19C0) function 2 reply: `[force u16, level 2 force u16]`, with no button index.
public struct HIDPPForceButtonConfig: Equatable, Sendable {
    public var force: Int
    public var l2Force: Int

    public init?(payload: [UInt8]) {
        guard payload.count >= 4 else { return nil }
        force = be16(payload, 0)
        l2Force = be16(payload, 2)
    }
}

/// ChangeHost (0x1814) function 0 reply: `[host count, current host]`. Read only: function 1 switches hosts and is never sent.
public struct HIDPPHostSummary: Equatable, Sendable {
    public var count: Int
    public var current: Int

    public init?(payload: [UInt8]) {
        guard payload.count >= 2 else { return nil }
        count = Int(payload[0])
        current = Int(payload[1])
    }
}

/// HostsInfo (0x1815) function 1 reply: `[host index, paired, bus, _, name length]`.
public struct HIDPPHostEntry: Equatable, Sendable {
    public var index: Int
    public var paired: Bool
    public var bus: Int
    public var nameLength: Int

    public init?(payload: [UInt8]) {
        guard payload.count >= 5 else { return nil }
        index = Int(payload[0])
        paired = payload[1] != 0
        bus = Int(payload[2])
        nameLength = Int(payload[4])
    }
}

/// HostsInfo (0x1815) function 3 replies: each page is `[host, offset, up to 14 bytes]` of the UTF-8 friendly name.
public enum HIDPPHostName {
    /// The name from its pages, cut at `length` bytes. Nil if the pages do not cover `length` or are not valid UTF-8.
    public static func assemble(pages: [[UInt8]], length: Int) -> String? {
        guard length > 0 else { return nil }
        var bytes = [UInt8?](repeating: nil, count: length)
        for page in pages where page.count >= 2 {
            for (i, byte) in page.dropFirst(2).enumerated() {
                let at = Int(page[1]) + i
                if at < length { bytes[at] = byte }
            }
        }
        guard !bytes.contains(where: { $0 == nil }) else { return nil }
        return String(bytes: bytes.map { $0! }, encoding: .utf8)
    }
}
