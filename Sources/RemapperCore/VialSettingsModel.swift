import Foundation

/// How a settings page turns the number a keyboard stores into what a control shows, and back. Pure, so the read-modify-write of a
/// bit that shares its setting with other bits is tested without a keyboard.
public enum VialSettingValue: Equatable, Sendable {
    case flag(Bool)
    /// The index into the field's variants.
    case choice(Int)
    case number(Int)
}

public enum VialSettingsModel {
    /// What a control shows for the stored `raw` value of its setting.
    public static func value(of field: VialExtras.SettingField, raw: UInt32) -> VialSettingValue {
        switch field.kind {
        case .boolean(let bit, _): return .flag(raw & (1 << UInt32(min(bit, 31))) != 0)
        case .select(let variants): return .choice(min(Int(raw), max(variants.count - 1, 0)))
        case .integer: return .number(Int(raw))
        }
    }

    /// The raw value to write to change one control, keeping every bit of `raw` (the setting as read just now) that the change does not touch.
    /// Nil when the new value does not fit the field.
    public static func raw(setting new: VialSettingValue, for field: VialExtras.SettingField, current raw: UInt32) -> UInt32? {
        let widthMask: UInt64 = field.byteWidth >= 4 ? 0xFFFF_FFFF : (1 << UInt64(8 * field.byteWidth)) - 1
        switch (field.kind, new) {
        case (.boolean(let bit, _), .flag(let on)):
            guard bit >= 0, UInt64(1) << UInt64(bit) <= widthMask else { return nil }
            let mask = UInt32(1) << UInt32(bit)
            return on ? raw | mask : raw & ~mask
        case (.select(let variants), .choice(let i)):
            guard variants.indices.contains(i), UInt64(i) <= widthMask else { return nil }
            return UInt32(i)
        case (.integer(let lo, let hi, _), .number(let n)):
            guard n >= lo, n <= hi, UInt64(n) <= widthMask else { return nil }
            return UInt32(n)
        default:
            return nil
        }
    }
}
