import Foundation

/// How ELECOM Mouse Assistant sets the IST Pro's three resolution stages, as captured from the app
/// itself (docs/captures/IST-PRO-PROTOCOL.md). The messages are plain 64-byte HID feature reports
/// with report ID 5; nothing here is encrypted.
///
///     set a stage   05 00 62 01 <5|6|7> 00 <cpi / 100> 00 ...        (stage 1, 2, 3)
///     commit        05 00 62 40 01 00 00 00 ...
///
/// Through the Bridge G1000 dongle the same message carries a routing byte, 04, after the report ID.
/// The mouse answers each with the same message with 0x20 added to the command (01 becomes 21).
public enum ElecomIstPro {
    public static let reportID: UInt8 = 5
    public static let reportLength = 64
    public static let stageCount = 3
    /// Resolution per stage, in CPI: from Mouse Assistant's own data (1 to 120, in hundreds).
    public static let cpiRange = 100...12000
    public static let cpiStep = 100
    /// What the three stages are on a mouse nobody has changed (Mouse Assistant's defaults).
    public static let defaultStages = [500, 1000, 1500]

    /// The values a stage can take, lowest first.
    public static let cpiChoices: [Int] = Array(stride(from: cpiRange.lowerBound, through: cpiRange.upperBound, by: cpiStep))

    /// A value the mouse will accept: in range, in hundreds.
    public static func clamped(_ cpi: Int) -> Int {
        let stepped = (cpi + cpiStep / 2) / cpiStep * cpiStep
        return min(max(stepped, cpiRange.lowerBound), cpiRange.upperBound)
    }

    /// `bridged` is for the dongle; direct is for the wired mouse.
    public static func setStageFrame(stage: Int, cpi: Int, bridged: Bool) -> [UInt8] {
        frame(bridged: bridged, command: 0x01, id: UInt8(5 + min(max(stage, 0), stageCount - 1)), value: UInt8(clamped(cpi) / cpiStep))
    }

    public static func commitFrame(bridged: Bool) -> [UInt8] {
        frame(bridged: bridged, command: 0x40, id: 0x01, value: 0)
    }

    /// The whole sequence for a set of stages: every stage, then the commit.
    public static func sequence(stages: [Int], bridged: Bool) -> [[UInt8]] {
        var s = stages
        while s.count < stageCount { s.append(defaultStages[s.count]) }
        return (0..<stageCount).map { setStageFrame(stage: $0, cpi: s[$0], bridged: bridged) } + [commitFrame(bridged: bridged)]
    }

    /// Does `reply` answer `request`? The mouse answers every message with command 0x21 and the same
    /// id; for a stage it also repeats the value. (Seen in the capture: a commit is answered
    /// `05 00 62 21 01 00 0a 00`, and a stage `05 00 62 21 06 00 0b 00`.)
    public static func answers(_ reply: [UInt8], request: [UInt8], bridged: Bool) -> Bool {
        let base = bridged ? 2 : 1                      // the 00 byte that comes before 0x62
        guard reply.count > base + 5, request.count > base + 5, reply[0] == reportID, request[0] == reportID else { return false }
        if bridged, reply[1] != 0x04 { return false }
        guard reply[base + 1] == 0x62, reply[base + 2] == 0x21, reply[base + 3] == request[base + 3] else { return false }
        return request[base + 2] != 0x01 || reply[base + 5] == request[base + 5]
    }

    private static func frame(bridged: Bool, command: UInt8, id: UInt8, value: UInt8) -> [UInt8] {
        var f = [UInt8](repeating: 0, count: reportLength)
        f[0] = reportID
        var i = 1
        if bridged { f[i] = 0x04; i += 1 }
        f[i] = 0x00
        f[i + 1] = 0x62
        f[i + 2] = command
        f[i + 3] = id
        f[i + 4] = 0x00
        f[i + 5] = value
        f[i + 6] = 0x00
        return f
    }
}
