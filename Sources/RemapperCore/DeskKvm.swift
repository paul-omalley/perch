import Foundation

// Desk KVM Mode: DDC/CI monitor brightness, contrast and input source control, opt-in Logitech Easy-Switch host switching,
// and named Desk KVM presets. Mirrors windows/src/Perch.Pointer.Core/DeskKvm.cs (config key "deskKvm", sync item "global/deskKvm").

public enum DdcVcp {
    public static let brightness: UInt8 = 0x10
    public static let contrast: UInt8 = 0x12
    public static let inputSource: UInt8 = 0x60
}

public struct DdcInputSource: Equatable, Sendable {
    public let code: Int
    public let id: String
    public let name: String
    public let aliases: [String]
}

public enum DdcInputs {
    public static let all: [DdcInputSource] = [
        DdcInputSource(code: 0x01, id: "vga1", name: "VGA 1", aliases: ["vga", "vga-1", "vga 1"]),
        DdcInputSource(code: 0x03, id: "dvi1", name: "DVI 1", aliases: ["dvi", "dvi-1", "dvi 1"]),
        DdcInputSource(code: 0x04, id: "dvi2", name: "DVI 2", aliases: ["dvi-2", "dvi 2"]),
        DdcInputSource(code: 0x0F, id: "dp1", name: "DisplayPort 1", aliases: ["dp", "dp-1", "dp 1", "displayport", "displayport-1", "displayport 1"]),
        DdcInputSource(code: 0x10, id: "dp2", name: "DisplayPort 2", aliases: ["dp-2", "dp 2", "displayport-2", "displayport 2"]),
        DdcInputSource(code: 0x11, id: "hdmi1", name: "HDMI 1", aliases: ["hdmi", "hdmi-1", "hdmi 1"]),
        DdcInputSource(code: 0x12, id: "hdmi2", name: "HDMI 2", aliases: ["hdmi-2", "hdmi 2"]),
        DdcInputSource(code: 0x13, id: "hdmi3", name: "HDMI 3", aliases: ["hdmi-3", "hdmi 3"]),
        DdcInputSource(code: 0x1B, id: "usbc", name: "USB-C", aliases: ["usb-c", "usb c", "type-c", "thunderbolt", "dp-alt"]),
    ]

    public static func parse(_ code: Int) -> Int? {
        (0...255).contains(code) ? code : nil
    }

    public static func parse(_ text: String?) -> Int? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let norm = raw.lowercased()
        for item in all {
            if item.id == norm || item.name.lowercased() == norm || item.aliases.contains(norm) {
                return item.code
            }
        }
        if norm.hasPrefix("0x"), let hex = Int(norm.dropFirst(2), radix: 16) {
            return parse(hex)
        }
        if let dec = Int(norm) {
            return parse(dec)
        }
        return nil
    }

    public static func parse(json: JSONValue?) -> Int? {
        guard let value = json else { return nil }
        if let s = value.asString { return parse(s) }
        if let d = value.asDouble, d == d.rounded(), d >= 0, d <= 255 { return Int(d) }
        return nil
    }

    public static func canonicalID(_ code: Int) -> String {
        all.first { $0.code == code }?.id ?? String(format: "0x%02X", code)
    }

    public static func label(_ code: Int) -> String {
        all.first { $0.code == code }?.name ?? String(format: "Input 0x%02X", code)
    }

    public static func clampPercent(_ value: Int) -> Int {
        min(max(value, 0), 100)
    }

    public static func scalePercentToRaw(_ percent: Int, max maxVal: Int) -> Int {
        let clamped = clampPercent(percent)
        let effectiveMax = maxVal > 0 ? maxVal : 100
        return Int((Double(clamped) * Double(effectiveMax) / 100.0).rounded())
    }

    public static func scaleRawToPercent(_ raw: Int, max maxVal: Int) -> Int {
        guard maxVal > 0 else { return clampPercent(raw) }
        return clampPercent(Int((Double(raw) * 100.0 / Double(maxVal)).rounded()))
    }
}

/// Pure DDC/CI I2C packet builder and reply parser used by Apple Silicon IOAVService.
public enum DdcPacket {
    public static let chipAddress: UInt8 = 0x37
    public static let dataAddress: UInt8 = 0x51
    public static let replySource: UInt8 = 0x6E
    public static let hostReplySeed: UInt8 = 0x50

    public static func buildWrite(vcpCode: UInt8, value: UInt16) -> [UInt8] {
        let hi = UInt8(value >> 8)
        let lo = UInt8(value & 0xFF)
        let checksum = replySource ^ dataAddress ^ 0x84 ^ 0x03 ^ vcpCode ^ hi ^ lo
        return [0x84, 0x03, vcpCode, hi, lo, checksum]
    }

    public static func buildRead(vcpCode: UInt8) -> [UInt8] {
        let checksum = replySource ^ dataAddress ^ 0x82 ^ 0x01 ^ vcpCode
        return [0x82, 0x01, vcpCode, checksum]
    }

    public static func parseReadReply(_ reply: [UInt8], expectedVcp: UInt8) -> (current: Int, max: Int)? {
        guard reply.count >= 11,
              reply[0] == replySource,
              reply[2] == 0x02,
              reply[3] == 0x00,
              reply[4] == expectedVcp else { return nil }
        var xor = hostReplySeed
        for i in 0..<10 { xor ^= reply[i] }
        guard xor == reply[10] else { return nil }
        let maxVal = (Int(reply[6]) << 8) | Int(reply[7])
        var current = (Int(reply[8]) << 8) | Int(reply[9])
        if expectedVcp == DdcVcp.inputSource { current &= 0xFF }
        return (current, maxVal)
    }
}

public struct DeskKvmMonitorAction: Codable, Equatable, Sendable {
    public var display: String
    public var brightness: Int?
    public var contrast: Int?
    public var input: String?

    public init(display: String = "all", brightness: Int? = nil, contrast: Int? = nil, input: String? = nil) {
        self.display = display
        self.brightness = brightness.map(DdcInputs.clampPercent)
        self.contrast = contrast.map(DdcInputs.clampPercent)
        self.input = input
    }
}

public struct DeskKvmPreset: Codable, Equatable, Sendable, Identifiable {
    public static let allowedIcons = [
        "display.2", "display", "sun.max", "moon", "bolt", "sparkles", "rectangle.connected.to.line.below",
    ]

    public var id: String
    public var name: String
    public var icon: String
    public var monitors: [DeskKvmMonitorAction]
    public var easySwitchHost: Int?
    public var easySwitchDevice: String?

    public var safeIcon: String { Self.allowedIcons.contains(icon) ? icon : "display.2" }

    public static func newID() -> String { String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(8)) }

    public init(id: String = DeskKvmPreset.newID(), name: String = "New preset", icon: String = "display.2",
                monitors: [DeskKvmMonitorAction] = [], easySwitchHost: Int? = nil, easySwitchDevice: String? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.monitors = monitors
        self.easySwitchHost = easySwitchHost
        self.easySwitchDevice = easySwitchDevice
    }

    public var summary: String {
        var parts: [String] = []
        for m in monitors {
            var items: [String] = []
            if let input = m.input, let code = DdcInputs.parse(input) { items.append(DdcInputs.label(code)) }
            if let b = m.brightness { items.append("Brightness \(DdcInputs.clampPercent(b))%") }
            if let c = m.contrast { items.append("Contrast \(DdcInputs.clampPercent(c))%") }
            if !items.isEmpty { parts.append(items.joined(separator: ", ")) }
        }
        if let ch = easySwitchHost, (1...3).contains(ch) { parts.append("Channel \(ch)") }
        return parts.isEmpty ? "No changes configured" : parts.joined(separator: "; ")
    }
}

public struct DeskKvmSettings: Codable, Equatable, Sendable {
    public var allowHostSwitch: Bool
    public var presets: [DeskKvmPreset]
    public var extra: [String: JSONValue]?

    public init(allowHostSwitch: Bool = false, presets: [DeskKvmPreset] = [], extra: [String: JSONValue]? = nil) {
        self.allowHostSwitch = allowHostSwitch
        self.presets = presets
        self.extra = extra
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        init?(stringValue: String) { self.stringValue = stringValue }
        var intValue: Int? { nil }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        var allow = false
        var list: [DeskKvmPreset] = []
        var unknowns: [String: JSONValue] = [:]
        for key in c.allKeys {
            switch key.stringValue {
            case "allowHostSwitch":
                allow = (try? c.decode(Bool.self, forKey: key)) ?? false
            case "presets":
                if var arr = try? c.nestedUnkeyedContainer(forKey: key) {
                    while !arr.isAtEnd {
                        if let preset = try? arr.decode(DeskKvmPreset.self) {
                            list.append(preset)
                        } else {
                            _ = try? arr.decode(JSONValue.self)
                        }
                    }
                }
            default:
                if let val = try? c.decode(JSONValue.self, forKey: key) {
                    unknowns[key.stringValue] = val
                }
            }
        }
        allowHostSwitch = allow
        presets = list
        extra = unknowns.isEmpty ? nil : unknowns
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encode(allowHostSwitch, forKey: DynamicKey(stringValue: "allowHostSwitch")!)
        try c.encode(presets, forKey: DynamicKey(stringValue: "presets")!)
        if let extra {
            for (k, v) in extra.sorted(by: { $0.key < $1.key }) {
                try c.encode(v, forKey: DynamicKey(stringValue: k)!)
            }
        }
    }
}

public struct DeskKvmMonitorSnapshot: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let isPrimary: Bool
    public let ddcSupported: Bool
    public let brightness: Int?
    public let contrast: Int?
    public let inputCode: Int?
    public let inputName: String?
    public var hdr: Bool?

    public init(id: String, name: String, isPrimary: Bool, ddcSupported: Bool,
                brightness: Int? = nil, contrast: Int? = nil, inputCode: Int? = nil, inputName: String? = nil, hdr: Bool? = nil) {
        self.id = id
        self.name = name
        self.isPrimary = isPrimary
        self.ddcSupported = ddcSupported
        self.brightness = brightness
        self.contrast = contrast
        self.inputCode = inputCode
        self.inputName = inputName
        self.hdr = hdr
    }

    /// Whether a value read back is the one sent, compared in the monitor's own steps, which can be coarser than a percent.
    /// A monitor can accept a write and ignore it (HDR mode usually locks brightness).
    public static func took(wantedPercent: Int, raw: Int, max top: Int) -> Bool {
        let range = top > 0 ? top : 100
        return abs(raw - DdcInputs.scalePercentToRaw(wantedPercent, max: range)) <= Swift.max(1, range / 50)
    }

    public func ignoredMessage(_ what: String) -> String {
        "\(name) didn't take the \(what) change\(hdr == true ? " (HDR is on, which usually locks it)" : "")."
    }
}

public struct DeskKvmEasySwitchHost: Equatable, Sendable, Identifiable {
    public let index: Int
    public let paired: Bool
    public let busTitle: String
    public let name: String?
    public var id: Int { index }

    public init(index: Int, paired: Bool, busTitle: String, name: String?) {
        self.index = index
        self.paired = paired
        self.busTitle = busTitle
        self.name = name
    }
}

public struct DeskKvmEasySwitchDevice: Equatable, Sendable, Identifiable {
    public let kind: String
    public let name: String
    public let count: Int
    public let current: Int
    public let hosts: [DeskKvmEasySwitchHost]
    public var id: String { "\(kind):\(name)" }

    public init(kind: String, name: String, count: Int, current: Int, hosts: [DeskKvmEasySwitchHost]) {
        self.kind = kind
        self.name = name
        self.count = count
        self.current = current
        self.hosts = hosts
    }
}

public struct DeskKvmStatus: Codable, Equatable, Sendable {
    public let monitors: [DeskKvmMonitorSnapshot]
    public let allowHostSwitch: Bool
    public let presetCount: Int
    public let lastPresetId: String?
    public let lastPresetName: String?

    public static let empty = DeskKvmStatus(monitors: [], allowHostSwitch: false, presetCount: 0)

    public init(monitors: [DeskKvmMonitorSnapshot], allowHostSwitch: Bool, presetCount: Int,
                lastPresetId: String? = nil, lastPresetName: String? = nil) {
        self.monitors = monitors
        self.allowHostSwitch = allowHostSwitch
        self.presetCount = presetCount
        self.lastPresetId = lastPresetId
        self.lastPresetName = lastPresetName
    }
}

public enum DeskKvmNames {
    public static func find(_ query: String?, in presets: [DeskKvmPreset]) -> DeskKvmPreset? {
        guard let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else { return nil }
        if let byID = presets.first(where: { $0.id.caseInsensitiveCompare(q) == .orderedSame }) { return byID }
        if let exact = presets.first(where: { $0.name.caseInsensitiveCompare(q) == .orderedSame }) { return exact }
        let prefix = presets.filter { $0.name.lowercased().hasPrefix(q.lowercased()) }
        if prefix.count == 1 { return prefix[0] }
        let contains = presets.filter { $0.name.localizedCaseInsensitiveContains(q) }
        return contains.count == 1 ? contains[0] : nil
    }

    public static func unique(_ baseName: String, existing: [DeskKvmPreset]) -> String {
        let names = Set(existing.map { $0.name.lowercased() })
        if !names.contains(baseName.lowercased()) { return baseName }
        var i = 2
        while names.contains("\(baseName) \(i)".lowercased()) { i += 1 }
        return "\(baseName) \(i)"
    }
}

public enum DeskKvmPresets {
    public static func switchToMac(existing: [DeskKvmPreset]) -> DeskKvmPreset {
        DeskKvmPreset(
            name: DeskKvmNames.unique("Switch to Mac", existing: existing),
            icon: "display.2",
            monitors: [DeskKvmMonitorAction(display: "all", input: "usbc")],
            easySwitchHost: 1
        )
    }

    public static func switchToPC(existing: [DeskKvmPreset]) -> DeskKvmPreset {
        DeskKvmPreset(
            name: DeskKvmNames.unique("Switch to PC", existing: existing),
            icon: "display",
            monitors: [DeskKvmMonitorAction(display: "all", input: "dp1")],
            easySwitchHost: 2
        )
    }

    public static func brightDay(existing: [DeskKvmPreset]) -> DeskKvmPreset {
        DeskKvmPreset(
            name: DeskKvmNames.unique("Bright Day", existing: existing),
            icon: "sun.max",
            monitors: [DeskKvmMonitorAction(display: "all", brightness: 85, contrast: 75)]
        )
    }

    public static func evening(existing: [DeskKvmPreset]) -> DeskKvmPreset {
        DeskKvmPreset(
            name: DeskKvmNames.unique("Evening", existing: existing),
            icon: "moon",
            monitors: [DeskKvmMonitorAction(display: "all", brightness: 35, contrast: 65)]
        )
    }
}

public enum DeskKvmStepKind: String, Equatable, Sendable {
    case brightness, contrast, input, easySwitch
}

public struct DeskKvmStep: Equatable, Sendable {
    public let kind: DeskKvmStepKind
    public let displayID: String?
    public let displayName: String?
    public let value: Int
    public let deviceKind: String?

    public init(kind: DeskKvmStepKind, displayID: String? = nil, displayName: String? = nil, value: Int, deviceKind: String? = nil) {
        self.kind = kind
        self.displayID = displayID
        self.displayName = displayName
        self.value = value
        self.deviceKind = deviceKind
    }
}

public struct DeskKvmPlan: Equatable, Sendable {
    public let steps: [DeskKvmStep]
    public let warnings: [String]
}

public enum DeskKvmPlanner {
    public static func resolveMonitors(_ selector: String?, in monitors: [DeskKvmMonitorSnapshot]) -> [DeskKvmMonitorSnapshot] {
        let q = selector?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let supported = monitors.filter(\.ddcSupported)
        if q.isEmpty || q.caseInsensitiveCompare("all") == .orderedSame || q == "*" {
            return supported.isEmpty ? monitors : supported
        }
        if let byID = monitors.first(where: { $0.id.caseInsensitiveCompare(q) == .orderedSame }) { return [byID] }
        let exact = monitors.filter { $0.name.caseInsensitiveCompare(q) == .orderedSame }
        if !exact.isEmpty { return exact }
        // Before substrings: "2" means the second monitor, not one with a 2 in its model name.
        if let index = Int(q), index >= 1, index <= monitors.count { return [monitors[index - 1]] }
        let sub = monitors.filter { $0.name.localizedCaseInsensitiveContains(q) }
        if !sub.isEmpty { return sub }
        return []
    }

    /// Always orders DDC/CI monitor writes first and Logitech Easy-Switch host switching last.
    public static func plan(preset: DeskKvmPreset, monitors: [DeskKvmMonitorSnapshot], allowHostSwitch: Bool) -> DeskKvmPlan {
        var steps: [DeskKvmStep] = []
        var warnings: [String] = []
        for action in preset.monitors {
            let targets = resolveMonitors(action.display, in: monitors)
            if targets.isEmpty {
                if action.brightness != nil || action.contrast != nil || !(action.input ?? "").isEmpty {
                    warnings.append("No monitor matched \"\(action.display)\".")
                }
                continue
            }
            for target in targets {
                guard target.ddcSupported else {
                    warnings.append("\(target.name) does not support DDC/CI.")
                    continue
                }
                if let b = action.brightness {
                    steps.append(DeskKvmStep(kind: .brightness, displayID: target.id, displayName: target.name, value: DdcInputs.clampPercent(b)))
                }
                if let c = action.contrast {
                    steps.append(DeskKvmStep(kind: .contrast, displayID: target.id, displayName: target.name, value: DdcInputs.clampPercent(c)))
                }
                if let input = action.input, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if let code = DdcInputs.parse(input) {
                        steps.append(DeskKvmStep(kind: .input, displayID: target.id, displayName: target.name, value: code))
                    } else {
                        warnings.append("Unknown input source \"\(input)\".")
                    }
                }
            }
        }
        if let channel = preset.easySwitchHost {
            if !(1...3).contains(channel) {
                warnings.append("Easy-Switch channel \(channel) is out of range (1 to 3).")
            } else if !allowHostSwitch {
                warnings.append("Easy-Switch host switching was skipped because it is turned off in Desk KVM settings.")
            } else {
                steps.append(DeskKvmStep(kind: .easySwitch, value: channel, deviceKind: preset.easySwitchDevice))
            }
        }
        return DeskKvmPlan(steps: steps, warnings: warnings)
    }
}
