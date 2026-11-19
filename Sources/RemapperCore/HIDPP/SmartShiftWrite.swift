import Foundation

/// Which SmartShift feature a wheel has: the 3S and older mice have `0x2110` (fn1 writes `[mode, threshold, 0]`), the MX Master 4
/// has `0x2111` (fn2 writes `[mode, autoDisengage, torque]`).
public enum SmartShiftFeature: Sendable {
    /// `0x2110`
    case basic
    /// `0x2111`
    case enhanced
}

/// Works out the SmartShift writes that bring the wheel to what the user chose. Pure: the service sends what this returns.
public enum SmartShiftWrite {
    /// The auto-disengage value that means SmartShift is off (the wheel stays in ratchet).
    static let off = 255

    /// The writes to send, in order; empty when the wheel already is as chosen. Every write carries the mode byte, because the device
    /// takes the three bytes as one record.
    ///
    /// Threshold rules: free spin keeps the chosen or current threshold (1 to 255); ratchet with SmartShift off is 255; ratchet with
    /// SmartShift on is the chosen or current threshold (255 reads as the default), 1 to 50. The default is the device's own, else 10.
    /// The torque is only sent when the device says it can be tuned. When only the torque changes while SmartShift is off, Options+
    /// writes the default threshold first and the real one second (the torque is not taken while the threshold is 255), so this does too.
    public static func plan(_ feature: SmartShiftFeature, current: HIDPPSmartShiftState, settings: DeviceSettings,
                            capabilities: HIDPPSmartShiftCapabilities?) -> [[UInt8]] {
        // A wheel without a tunable ratchet has nothing to do for a scroll force alone (it must not switch SmartShift on).
        if feature == .basic, settings.wheelMode == nil, settings.smartShift == nil, settings.smartShiftThreshold == nil { return [] }
        let defaultThreshold = capabilities?.defaultAutoDisengage ?? 10
        let mode = settings.wheelMode ?? current.mode

        // Ratchet: is SmartShift on? A choice wins, and a chosen threshold means on. With neither, the 3S's rule is that it is on
        // (a wheel mode alone turns it on, as it always has); the MX Master 4 keeps what it has, so a torque change on its own never
        // switches SmartShift on.
        let smartShiftOn: Bool
        if let chosen = settings.smartShift { smartShiftOn = chosen }
        else if settings.smartShiftThreshold != nil { smartShiftOn = true }
        else { smartShiftOn = feature == .basic || current.autoDisengage != off }

        let threshold: Int
        if mode == .freeSpin {
            threshold = min(max(settings.smartShiftThreshold ?? current.autoDisengage, 1), 255)
        } else if !smartShiftOn {
            threshold = off
        } else {
            let kept = current.autoDisengage == off ? defaultThreshold : current.autoDisengage
            threshold = min(max(settings.smartShiftThreshold ?? kept, 1), 50)
        }

        let modeByte: UInt8 = mode == .freeSpin ? 1 : 2
        switch feature {
        case .basic:
            guard mode != current.mode || threshold != current.autoDisengage else { return [] }
            return [[modeByte, UInt8(threshold), 0]]
        case .enhanced:
            let chosenTorque = capabilities?.tunableTorque == true ? settings.scrollForce : nil
            let torque = min(max(chosenTorque ?? current.torque ?? capabilities?.defaultTorque ?? 75, 1), 100)
            guard mode != current.mode || threshold != current.autoDisengage || torque != current.torque else { return [] }
            let real: [UInt8] = [modeByte, UInt8(threshold), UInt8(torque)]
            let onlyTorqueChanges = mode == current.mode && threshold == current.autoDisengage
            if onlyTorqueChanges && threshold == off {
                return [[modeByte, UInt8(min(max(defaultThreshold, 1), 50)), UInt8(torque)], real]
            }
            return [real]
        }
    }
}
