import Foundation

/// The opt-in low-battery notice: once at 20% and once at 10% until the device has charged.
public enum LowBatteryAlerts {
    public static let low = 20, veryLow = 10, recovered = 30

    /// The level to remember and whether to say something now. `warned` is 0 if nothing has been said.
    public static func next(warned: Int, percent: Int, charging: Bool) -> (warned: Int, notify: Bool) {
        if charging || percent >= recovered { return (0, false) }
        let level = percent <= veryLow ? veryLow : percent <= low ? low : 0
        if level != 0, warned == 0 || level < warned { return (level, true) }
        return (warned, false)
    }
}
