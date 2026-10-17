import Foundation

/// The settings Keychron adds to VIA's raw-HID channel (debounce, snap click, wireless power saving), as their open
/// firmware (`keyboards/keychron/common/keychron_raw_hid.c`) defines them. A board says which it has: the feature
/// bits from `0xA2`, then the "misc" bits from `0xA7 0x01`. Perch only asks a board for what it says it has.
public enum Keychron {
    public static let vendorID = 0x3434

    enum Command {
        static let protocolVersion: UInt8 = 0xA0, firmwareVersion: UInt8 = 0xA1, supportedFeatures: UInt8 = 0xA2, misc: UInt8 = 0xA7
    }

    enum Misc {
        static let protocolVersion: UInt8 = 0x01
        static let getDebounce: UInt8 = 0x05, setDebounce: UInt8 = 0x06
        static let snapClickInfo: UInt8 = 0x07, getSnapClick: UInt8 = 0x08, setSnapClick: UInt8 = 0x09, saveSnapClick: UInt8 = 0x0A
        static let getLowPower: UInt8 = 0x0B, setLowPower: UInt8 = 0x0C
    }

    public struct Features: OptionSet, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let defaultLayer = Features(rawValue: 1 << 0), bluetooth = Features(rawValue: 1 << 1), receiver24G = Features(rawValue: 1 << 2)
        public static let analogMatrix = Features(rawValue: 1 << 3), infoChangedNotify = Features(rawValue: 1 << 4)
        public static let dynamicDebounce = Features(rawValue: 1 << 5), snapClick = Features(rawValue: 1 << 6), keychronRGB = Features(rawValue: 1 << 7)
    }

    public struct MiscFeatures: OptionSet, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let dfuInfo = MiscFeatures(rawValue: 1 << 0), language = MiscFeatures(rawValue: 1 << 1), debounce = MiscFeatures(rawValue: 1 << 2)
        public static let snapClick = MiscFeatures(rawValue: 1 << 3), wirelessLowPower = MiscFeatures(rawValue: 1 << 4), reportRate = MiscFeatures(rawValue: 1 << 5)
    }

    // MARK: Requests

    public static func requestFeatures() -> [UInt8] { VIA.pad([Command.supportedFeatures]) }
    public static func requestFirmwareVersion() -> [UInt8] { VIA.pad([Command.firmwareVersion]) }
    public static func requestMiscVersion() -> [UInt8] { VIA.pad([Command.misc, Misc.protocolVersion]) }
    public static func requestDebounce() -> [UInt8] { VIA.pad([Command.misc, Misc.getDebounce]) }
    public static func setDebounce(type: UInt8, milliseconds: UInt8) -> [UInt8] { VIA.pad([Command.misc, Misc.setDebounce, type, milliseconds]) }
    public static func requestSnapClickCount() -> [UInt8] { VIA.pad([Command.misc, Misc.snapClickInfo]) }
    public static func requestSnapClick(start: Int, count: Int) -> [UInt8] { VIA.pad([Command.misc, Misc.getSnapClick, UInt8(start), UInt8(count)]) }
    public static func setSnapClick(start: Int, pairs: [SnapClick]) -> [UInt8] {
        VIA.pad([Command.misc, Misc.setSnapClick, UInt8(start), UInt8(pairs.count)] + pairs.flatMap { [$0.type.rawValue, $0.first, $0.second] })
    }
    public static func saveSnapClick() -> [UInt8] { VIA.pad([Command.misc, Misc.saveSnapClick]) }
    public static func requestLowPower() -> [UInt8] { VIA.pad([Command.misc, Misc.getLowPower]) }
    public static func setLowPower(_ settings: LowPower) -> [UInt8] {
        VIA.pad([Command.misc, Misc.setLowPower, UInt8(settings.backlightSeconds & 0xFF), UInt8(settings.backlightSeconds >> 8),
                 UInt8(settings.sleepSeconds & 0xFF), UInt8(settings.sleepSeconds >> 8)])
    }

    // MARK: Replies

    public static func features(from reply: [UInt8]) -> Features? {
        reply.count >= 3 && reply[0] == Command.supportedFeatures ? Features(rawValue: reply[2]) : nil
    }

    /// "v1.0.5 2024-..." as the firmware reports it.
    public static func firmwareVersion(from reply: [UInt8]) -> String? {
        guard reply.count >= 2, reply[0] == Command.firmwareVersion else { return nil }
        let bytes = reply[1...].prefix { $0 != 0 }
        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    private static func ok(_ reply: [UInt8], _ sub: UInt8) -> Bool { reply.count >= 3 && reply[0] == Command.misc && reply[1] == sub && reply[2] == 0 }

    public static func miscFeatures(from reply: [UInt8]) -> (version: Int, features: MiscFeatures)? {
        guard ok(reply, Misc.protocolVersion), reply.count >= 6 else { return nil }
        return (Int(reply[3]) | Int(reply[4]) << 8, MiscFeatures(rawValue: reply[5]))
    }

    // MARK: Debounce

    public enum DebounceType: UInt8, CaseIterable, Sendable {
        case symmetricDeferGlobal, symmetricDeferPerRow, symmetricDeferPerKey, symmetricEagerPerRow, symmetricEagerPerKey, asymmetricEagerDeferPerKey, none

        public var label: String {
            switch self {
            case .symmetricDeferGlobal: return "Defer, whole keyboard"
            case .symmetricDeferPerRow: return "Defer, per row"
            case .symmetricDeferPerKey: return "Defer, per key"
            case .symmetricEagerPerRow: return "Eager, per row"
            case .symmetricEagerPerKey: return "Eager, per key"
            case .asymmetricEagerDeferPerKey: return "Eager press, deferred release"
            case .none: return "None"
            }
        }
    }

    public struct Debounce: Equatable, Sendable {
        public var type: DebounceType
        public var milliseconds: Int
        public init(type: DebounceType, milliseconds: Int) { self.type = type; self.milliseconds = milliseconds }
    }

    public static func debounce(from reply: [UInt8]) -> Debounce? {
        guard ok(reply, Misc.getDebounce), reply.count >= 6, let type = DebounceType(rawValue: reply[4]) else { return nil }
        return Debounce(type: type, milliseconds: Int(reply[5]))
    }

    public static func accepted(_ reply: [UInt8], sub: UInt8) -> Bool { ok(reply, sub) }
    public static var setDebounceSub: UInt8 { Misc.setDebounce }
    public static var setSnapClickSub: UInt8 { Misc.setSnapClick }
    public static var saveSnapClickSub: UInt8 { Misc.saveSnapClick }
    public static var setLowPowerSub: UInt8 { Misc.setLowPower }

    // MARK: Snap click

    /// Two keys that cannot both be held: when both are pressed, one of them wins.
    public enum SnapClickType: UInt8, CaseIterable, Sendable {
        case off, regular, lastInput, firstKey, secondKey, neutral

        public var label: String {
            switch self {
            case .off: return "Off"
            case .regular: return "Regular"
            case .lastInput: return "Last input wins"
            case .firstKey: return "First key wins"
            case .secondKey: return "Second key wins"
            case .neutral: return "Neutral (both cancel)"
            }
        }
    }

    public struct SnapClick: Equatable, Sendable {
        public var type: SnapClickType
        public var first: UInt8
        public var second: UInt8
        public init(type: SnapClickType, first: UInt8, second: UInt8) { self.type = type; self.first = first; self.second = second }
    }

    public static func snapClickCount(from reply: [UInt8]) -> Int? {
        ok(reply, Misc.snapClickInfo) && reply.count >= 4 ? Int(reply[3]) : nil
    }

    public static func snapClicks(from reply: [UInt8], count: Int) -> [SnapClick]? {
        guard ok(reply, Misc.getSnapClick), reply.count >= 3 + count * 3 else { return nil }
        return (0..<count).compactMap { i in
            SnapClickType(rawValue: reply[3 + i * 3]).map { SnapClick(type: $0, first: reply[4 + i * 3], second: reply[5 + i * 3]) }
        }
    }

    // MARK: Wireless power saving

    /// How long a wireless board waits, in seconds, before it turns its backlight off and before it goes to sleep. The
    /// firmware refuses less than 5 and less than 60.
    public struct LowPower: Equatable, Sendable {
        public static let minimumBacklight = 5, minimumSleep = 60
        public var backlightSeconds: Int
        public var sleepSeconds: Int
        public init(backlightSeconds: Int, sleepSeconds: Int) { self.backlightSeconds = backlightSeconds; self.sleepSeconds = sleepSeconds }
        public var isAcceptable: Bool {
            backlightSeconds >= Self.minimumBacklight && sleepSeconds >= Self.minimumSleep && backlightSeconds <= 0xFFFF && sleepSeconds <= 0xFFFF
        }
    }

    public static func lowPower(from reply: [UInt8]) -> LowPower? {
        guard ok(reply, Misc.getLowPower), reply.count >= 7 else { return nil }
        return LowPower(backlightSeconds: Int(reply[3]) | Int(reply[4]) << 8, sleepSeconds: Int(reply[5]) | Int(reply[6]) << 8)
    }
}
