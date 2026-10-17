import Foundation

/// A firmware release as a keyboard reports it: a version and, for Keychron, the date it was built.
public struct FirmwareBuild: Equatable, Sendable {
    public var text: String
    public var version: String?
    public var date: Date?

    public init(text: String, version: String? = nil, date: Date? = nil) { self.text = text; self.version = version; self.date = date }

    /// Keychron reports "v1.0.5 2024-11-09-03:43:17" (version, then QMK's build date and time).
    public static func parseKeychron(_ text: String) -> FirmwareBuild {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = trimmed.split(separator: " ").first.map(String.init).flatMap { $0.hasPrefix("v") ? String($0.dropFirst()) : nil }
        var date: Date?
        if let match = try? NSRegularExpression(pattern: #"(\d{4})-(\d{2})-(\d{2})(?:-(\d{2}):(\d{2}):(\d{2}))?"#).firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) {
            func n(_ i: Int) -> Int? { Range(match.range(at: i), in: trimmed).flatMap { Int(trimmed[$0]) } }
            var parts = DateComponents(); parts.year = n(1); parts.month = n(2); parts.day = n(3); parts.hour = n(4) ?? 0; parts.minute = n(5) ?? 0; parts.second = n(6) ?? 0
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
            date = calendar.date(from: parts)
        }
        return FirmwareBuild(text: trimmed, version: version, date: date)
    }
}

public extension FirmwareBuild {
    /// QMK builds embed their build date and time ("2024-11-09-10:47:01") in the firmware, in the same form the keyboard reports
    /// it. The latest plausible one in a file is when that file was built.
    static func embeddedDate(in image: [UInt8]) -> Date? {
        let text = String(decoding: image, as: UTF8.self)
        guard let regex = try? NSRegularExpression(pattern: #"(\d{4})-(\d{2})-(\d{2})-(\d{2}):(\d{2}):(\d{2})"#) else { return nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        let dates: [Date] = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            func n(_ i: Int) -> Int? { Range(m.range(at: i), in: text).flatMap { Int(text[$0]) } }
            guard let y = n(1), (2015...2045).contains(y), let mo = n(2), (1...12).contains(mo), let d = n(3), (1...31).contains(d),
                  let h = n(4), h < 24, let mi = n(5), mi < 60, let sec = n(6), sec < 60 else { return nil }
            return calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: sec))
        }
        return dates.max()
    }
}

/// How a firmware file compares with what is on the keyboard.
public enum FirmwareAge: Equatable, Sendable {
    case newer
    /// Built at the same moment as the firmware on the keyboard: the same release.
    case same
    case older
    /// Within a day of it, by a date that is not exact: cannot be told apart from older.
    case uncertain
    case unknown

    /// An exact comparison, from the build date inside the file against the keyboard's own: a minute either way is the same build.
    public static func exact(fileBuilt: Date?, installed: FirmwareBuild) -> FirmwareAge {
        guard let fileBuilt, let built = installed.date else { return .unknown }
        let gap = fileBuilt.timeIntervalSince(built)
        return gap > 60 ? .newer : gap < -60 ? .older : .same
    }

    /// A rough comparison, from a date the file was published rather than built: only "a day or more newer" is trusted.
    public static func rough(fileDate: Date?, installed: FirmwareBuild) -> FirmwareAge {
        guard let fileDate, let built = installed.date else { return .unknown }
        let gap = fileDate.timeIntervalSince(built)
        return gap > 86_400 ? .newer : gap < -86_400 ? .older : .uncertain
    }

    /// Whether installing needs the person to say they know what they are doing.
    public var needsOverride: Bool { self == .older || self == .uncertain || self == .unknown }
}

/// QwertyKeys boards report one version per chip (host, then each half) through a custom value, and the standard VIA
/// "firmware version" value as a single number.
public enum QMKFirmwareVersions {
    public static let alicePacket = VIA.requestCustomValue(channel: 66, id: 100, value: 0)
    public static let standardPacket = VIA.pad([VIA.Command.getKeyboardValue, 0x04])

    /// "1.0.5" from the number VIA stores: major in the second byte, then minor and patch as a nibble each.
    public static func format(_ value: UInt32) -> String { "\((value >> 8) & 0xFF).\((value >> 4) & 0xF).\(value & 0xF)" }

    public static func standard(from reply: [UInt8]) -> String? {
        guard reply.count >= 6, reply[0] == VIA.Command.getKeyboardValue, reply[1] == 0x04 else { return nil }
        let value = UInt32(reply[2]) << 24 | UInt32(reply[3]) << 16 | UInt32(reply[4]) << 8 | UInt32(reply[5])
        return value == 0 ? nil : format(value)
    }

    /// One version per chip, or nil if the board does not answer this.
    public static func alice(from reply: [UInt8]) -> [String]? {
        guard reply.count >= 4, reply[0] == VIA.Command.customGet, reply[1] == 66, reply[2] == 100 else { return nil }
        let count = Int(reply[3])
        guard (1...4).contains(count), reply.count >= 4 + count * 4 else { return nil }
        return (0..<count).map { i in
            let b = 4 + i * 4
            return format(UInt32(reply[b]) << 24 | UInt32(reply[b + 1]) << 16 | UInt32(reply[b + 2]) << 8 | UInt32(reply[b + 3]))
        }
    }

    /// The chips' versions in words: three means host, left half and right half; one means the main controller.
    public static func describe(_ versions: [String]) -> String {
        switch versions.count {
        case 3: return "Host v\(versions[0]) · Left half v\(versions[1]) · Right half v\(versions[2])"
        case 1: return "v\(versions[0])"
        default: return versions.map { "v\($0)" }.joined(separator: " · ")
        }
    }
}

public extension Keychron {
    enum Bootloader: UInt8, Sendable { case unknown = 0, stm32 = 1, wb32 = 2 }

    static func requestDFUInfo() -> [UInt8] { VIA.pad([Command.misc, 0x02]) }

    /// The chip name (such as "STM32L432xx") and which bootloader the keyboard has.
    static func dfuInfo(from reply: [UInt8]) -> (chip: String, bootloader: Bootloader)? {
        guard reply.count >= 8, reply[0] == Command.misc, reply[1] == 0x02, reply[2] == 0, reply[3] == 1 else { return nil }
        let length = Int(reply[4])
        guard reply.count >= 5 + length + 3, reply[5 + length] == 2 else { return nil }
        let chip = String(decoding: reply[5..<(5 + length)], as: UTF8.self)
        return (chip, Bootloader(rawValue: reply[5 + length + 2]) ?? .unknown)
    }
}
