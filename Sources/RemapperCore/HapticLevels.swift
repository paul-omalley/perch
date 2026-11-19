import Foundation

/// A strength with a name, for devices whose haptic strength is chosen from a short list instead of a free slider.
public struct HapticNamedLevel: Equatable, Sendable {
    public let name: String
    public let value: Int

    public init(name: String, value: Int) {
        self.name = name; self.value = value
    }
}

/// The named haptic strengths a device is offered, and how a stored strength is moved onto one of them.
public enum HapticLevels {
    /// The MX Master 4. The mouse reports "any level" (levels format 0), so these four words are Logi Options+'s own
    /// host-side list for it (its `devices.json`), keyed here by the model.
    public static let mxMaster4: [HapticNamedLevel] = [
        HapticNamedLevel(name: "Subtle", value: 25), HapticNamedLevel(name: "Low", value: 45),
        HapticNamedLevel(name: "Medium", value: 60), HapticNamedLevel(name: "High", value: 100),
    ]

    /// A device that says it takes only specific levels (levels format other than 0): four even steps.
    public static let specific: [HapticNamedLevel] = [
        HapticNamedLevel(name: "25", value: 25), HapticNamedLevel(name: "50", value: 50),
        HapticNamedLevel(name: "75", value: 75), HapticNamedLevel(name: "100", value: 100),
    ]

    /// The named levels for a device, or nil when it has a free slider.
    public static func named(for kind: DeviceKind?, format: HapticLevelsFormat?) -> [HapticNamedLevel]? {
        if kind == .mxMaster4 { return mxMaster4 }
        if format == .specificLevels { return specific }
        return nil
    }

    /// A stored strength as the page shows it, with its unit as the page's other percentages: "Low (45%)" when it is exactly a level with a word for a
    /// name, else the number as stored ("40%"). A level named by its own number (a specific-levels device's "75") is shown once: "75%".
    public static func title(_ value: Int, levels: [HapticNamedLevel]) -> String {
        guard let word = word(for: value, in: levels) else { return "\(value)%" }
        return "\(word) (\(value)%)"
    }

    /// The same for VoiceOver: "Low, 45%", or the number with its unit ("75%"), as the page's other percent sliders are read.
    public static func spoken(_ value: Int, levels: [HapticNamedLevel]) -> String {
        guard let word = word(for: value, in: levels) else { return "\(value)%" }
        return "\(word), \(value)%"
    }

    /// The level's name when the value is exactly a level and the name is a word, not the number itself.
    private static func word(for value: Int, in levels: [HapticNamedLevel]) -> String? {
        guard let level = levels.first(where: { $0.value == value }), level.name != "\(value)" else { return nil }
        return level.name
    }

    /// The level nearest to a value; a tie goes to the stronger one. Used only when the user moves the control:
    /// a stored strength that is between levels (such as 40) is never rewritten by Perch itself.
    public static func snap(_ value: Int, to levels: [HapticNamedLevel]) -> Int {
        var best: Int?
        for level in levels {
            guard let current = best else { best = level.value; continue }
            let d = abs(level.value - value), dBest = abs(current - value)
            if d < dBest || (d == dBest && level.value > current) { best = level.value }
        }
        return best ?? value
    }
}
