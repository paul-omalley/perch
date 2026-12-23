import Foundation

/// One HID++ 2.0 call: a feature by its 16-bit ID and a function number (0 to 15).
public struct HIDPPCall: Hashable, Sendable {
    public let feature: UInt16
    public let function: UInt8

    public init(feature: UInt16, function: UInt8) {
        self.feature = feature
        self.function = function
    }
}

/// What Perch may ever send to a Logitech mouse over HID++. Everything that reaches a mouse goes through this list:
/// a call that is not a documented getter or setter, or that touches a feature that must never be looked up, is refused
/// before anything is sent. The MX Master 4 hides 22 engineering features (firmware update, calibration, test and
/// manufacturing functions) behind its normal ones, plus the DFU feature, and nothing Perch does needs any of them,
/// not even an IRoot lookup. See docs/research/2026-11-19-mx-master-4-live-dump.md.
public enum HIDPPPolicy {
    /// The 22 hidden engineering features on the MX Master 4, in the order the dump lists them (indexes 0x17 to 0x2D,
    /// without 0x1602, which is an ordinary feature). Never looked up and never called.
    public static let engineeringFeatures: Set<UInt16> = [
        0x1802, 0x1803, 0x1807, 0x1816, 0x1805, 0x1830, 0x1891, 0x18A1, 0x1E00, 0x1E02, 0x1E22,
        0x1E30, 0x1EB0, 0x1861, 0x9205, 0x9201, 0x9300, 0x9401, 0x9402, 0x9001, 0x18B1, 0x18C0,
    ]

    /// Every feature that is never looked up and never called: the engineering ones and DFU (0x00D1), which can
    /// put the mouse into firmware update mode.
    public static let forbiddenFeatures: Set<UInt16> = engineeringFeatures.union([0x00D1])

    public static func mayLookUp(_ feature: UInt16) -> Bool { !forbiddenFeatures.contains(feature) }

    /// The feature table gives each feature a type byte; bit 0x40 and bit 0x20 mark hidden and engineering features.
    public static func isHiddenOrEngineering(typeByte: UInt8) -> Bool { typeByte & 0x60 != 0 }

    private static func calls(_ feature: UInt16, _ functions: [UInt8]) -> [HIDPPCall] {
        functions.map { HIDPPCall(feature: feature, function: $0) }
    }

    /// Functions that only report. Each one is in the live dump or in the reverse engineering report, or is one of the
    /// gaming-mouse reads Perch already used.
    public static let getters: Set<HIDPPCall> = Set([
        calls(0x0000, [0, 1]),               // IRoot: GetFeature, GetProtocolVersion (also the ping)
        calls(0x0001, [0, 1]),               // FeatureSet: count, feature ID by index
        calls(0x0003, [0, 1]),               // DeviceFirmwareVersion: device info (model ID), firmware per entity. Never fn2 (serial)
        calls(0x0005, [0, 1, 2]),            // DeviceName: length, name chunk, type
        calls(0x1B04, [0, 1, 2]),            // ReprogControlsV4: count, control info, reporting state
        calls(0x19B0, [0, 1, 3]),            // HapticFeedback: capabilities, config, info. Never fn5 (stop) or fn6
        calls(0x19C0, [0, 1, 2]),            // ForceSensingButton: capabilities, button capabilities, button config
        calls(0x2110, [0]),                  // SmartShift
        calls(0x2111, [0, 1]),               // SmartShift with tunable torque: capabilities, mode
        calls(0x2121, [0, 1]),               // HiResWheel: capabilities, mode
        calls(0x2150, [0, 1]),               // ThumbWheel: info, status
        calls(0x2201, [0, 1, 2]),            // AdjustableDPI: sensor count, list, current
        calls(0x1004, [0, 1]),               // UnifiedBattery: capabilities, status
        calls(0x1814, [0, 4]),               // ChangeHost: host info, capabilities. Never fn1 (switch host)
        calls(0x1815, [0, 1, 3]),            // HostsInfo: feature info, host info, friendly name
        calls(0x2202, [1, 2, 5]),            // extended DPI (gaming mice)
        calls(0x8061, [1, 2]),               // report rate (gaming mice)
        calls(0x1B0C, [0, 2]),               // analogue triggers (gaming mice)
        calls(0x8100, [0, 2, 4, 5, 0xB]),    // onboard profiles (gaming mice)
    ].joined())

    /// Functions that change something on the mouse. On an MX Master 4 only these: divert (`0x1B04` fn3), thumb wheel
    /// (`0x2150` fn2), wheel invert (`0x2121` fn2), DPI (`0x2201` fn3, three bytes with no level byte), haptic config
    /// (`0x19B0` fn2 `[flags, level]`) and play (`0x19B0` fn4 `[waveform, 0]`), SmartShift torque (`0x2111` fn2) and
    /// panel press force (`0x19C0` fn3). The rest are the gaming-mouse writes Perch already had.
    public static let setters: Set<HIDPPCall> = Set([
        calls(0x1B04, [3]),
        calls(0x2150, [2]),
        calls(0x2121, [2]),
        calls(0x2201, [3]),
        calls(0x19B0, [2, 4]),
        calls(0x2111, [2]),
        calls(0x19C0, [3]),
        calls(0x2110, [1]),
        calls(0x2202, [6]),
        calls(0x8061, [3]),
        calls(0x1B0C, [1]),
        calls(0x8100, [1, 3, 6, 7, 8, 0xC]),
    ].joined())

    /// A call may be sent when it is a documented getter or setter on a feature that may be looked up, or (when
    /// explicitly opted in for Desk KVM) ChangeHost 0x1814 fn1.
    public static let optInHostSwitch = HIDPPCall(feature: 0x1814, function: 1)

    public static func mayCall(_ call: HIDPPCall, allowHostSwitch: Bool = false) -> Bool {
        mayLookUp(call.feature) && (getters.contains(call) || setters.contains(call) || (allowHostSwitch && call == optInHostSwitch))
    }

    /// Software IDs in use by something other than the app's ordinary requests: the probe (`--hidpp-probe`) uses 0x0A, the dump tool 0x0B,
    /// and the quit-time release (`LogitechService.releaseNow`, which sends and matches its own replies) 0x0E, so ordinary requests
    /// never use them and a reply can never be taken for the wrong sender's.
    public static let reservedSoftwareIDs: Set<UInt8> = [0x0A, 0x0B, 0x0E]

    /// The next software ID after `id`: cycles 1 to 15, skips the reserved ones, and is never 0 (0 is for notifications).
    public static func nextSoftwareID(after id: UInt8) -> UInt8 {
        var next = id
        repeat { next = next % 15 + 1 } while reservedSoftwareIDs.contains(next)
        return next
    }
}
