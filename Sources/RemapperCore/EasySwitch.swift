import Foundation

/// One Easy-Switch channel as the mouse reports it (ChangeHost 0x1814 and HostsInfo 0x1815). Read only: Perch never
/// switches channel and never writes to a host slot.
public struct EasySwitchHost: Equatable, Sendable {
    public let index: Int
    public let paired: Bool
    /// The link the host is paired over, as HostsInfo numbers it. 0 when the mouse did not say.
    public let bus: Int
    /// The host's friendly name, when it could be read in full.
    public let name: String?

    public init(index: Int, paired: Bool, bus: Int, name: String?) {
        self.index = index
        self.paired = paired
        self.bus = bus
        self.name = name
    }

    /// 5 is Bolt, 4 is Bluetooth; anything else is named by its number rather than guessed at.
    public var busTitle: String {
        switch bus {
        case 5: "Bolt"
        case 4: "Bluetooth"
        default: "Connection type \(bus)"
        }
    }
}

public struct EasySwitchStatus: Equatable, Sendable {
    public let count: Int
    /// The channel the mouse is on, counted from 0 as the mouse reports it. May be outside `0..<count` if the mouse says so.
    public let current: Int
    public let hosts: [EasySwitchHost]

    /// "Channel 1 of 3 (Bolt)". When the current channel is not one of the channels, nothing is claimed: "3 channels".
    public var summary: String {
        guard (0..<count).contains(current) else { return count == 1 ? "1 channel" : "\(count) channels" }
        let base = "Channel \(current + 1) of \(count)"
        guard let host = hosts.first(where: { $0.index == current }), host.bus != 0 else { return base }
        return "\(base) (\(host.busTitle))"
    }

    /// Hosts are built from the count; entries are matched by their own index, so a host that did not answer leaves a gap
    /// (not paired, bus 0) without moving the others. `names` is keyed by host index and may be empty.
    public static func make(summary: HIDPPHostSummary, entries: [HIDPPHostEntry], names: [Int: String]) -> EasySwitchStatus {
        let hosts = (0..<summary.count).map { i -> EasySwitchHost in
            guard let entry = entries.first(where: { $0.index == i }) else {
                return EasySwitchHost(index: i, paired: false, bus: 0, name: names[i])
            }
            return EasySwitchHost(index: i, paired: entry.paired, bus: entry.bus, name: names[i])
        }
        return EasySwitchStatus(count: summary.count, current: summary.current, hosts: hosts)
    }

    /// The friendly name comes in pages of 14 bytes (HostsInfo fn3 `[host, offset]`). The offsets to ask for while the offset is
    /// below the name length. A name longer than `longestName` is not read at all, so the number of requests stays small.
    public static let namePageSize = 14
    public static let longestName = 64

    public static func nameOffsets(length: Int) -> [Int] {
        guard length > 0, length <= longestName else { return [] }
        return Array(stride(from: 0, to: length, by: namePageSize))
    }
}
