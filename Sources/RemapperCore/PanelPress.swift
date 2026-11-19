import Foundation

/// How firmly the MX Master 4's haptic panel must be pressed to click. The four names are worked out from the force range
/// the mouse reports (0x19C0 function 1), so they follow the unit rather than fixed numbers: Light is its minimum, Medium
/// its default, Hard 1.2 times the default, Firm its maximum.
public enum PanelPressLevel: String, Codable, CaseIterable, Sendable {
    case light, medium, hard, firm

    public var title: String {
        switch self {
        case .light: return "Light"
        case .medium: return "Medium"
        case .hard: return "Hard"
        case .firm: return "Firm"
        }
    }

    /// The force this level means on a unit with this range. Hard is kept inside the range the unit reported.
    public func force(_ caps: HIDPPForceButtonCapabilities) -> Int {
        switch self {
        case .light: return caps.minForce
        case .medium: return caps.defaultForce
        case .hard: return min(Int((Double(caps.defaultForce) * 1.2).rounded()), caps.maxForce)
        case .firm: return caps.maxForce
        }
    }

    /// The level a force is exactly at, or nil when it is between levels (such as one set by another app).
    public init?(force: Int, caps: HIDPPForceButtonCapabilities) {
        guard let level = PanelPressLevel.allCases.first(where: { $0.force(caps) == force }) else { return nil }
        self = level
    }
}

/// The panel press setter and the rule that guards it.
public enum PanelPress {
    /// `0x19C0` function 3: `[button, force_hi, force_lo, l2_hi, l2_lo]`. The level 2 force is 2.5 times the force
    /// (the RE report's bytes for the four levels), dropping any half.
    public static func writeParams(button: Int, force: Int) -> [UInt8] {
        let l2 = Int(Double(force) * 2.5)
        return [UInt8(clamping: button), UInt8(clamping: force >> 8), UInt8(clamping: force & 0xFF), UInt8(clamping: l2 >> 8), UInt8(clamping: l2 & 0xFF)]
    }

    /// Perch writes the force only to a unit that has said it can be changed (function 1, flags bit 0). Nothing read yet, nothing written.
    public static func mayWrite(_ caps: HIDPPForceButtonCapabilities?) -> Bool {
        caps?.canChangeForce == true
    }
}
