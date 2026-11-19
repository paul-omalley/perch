/// Which Logitech program also manages a mouse. It follows the mouse itself, not its buttons: a mouse with onboard profiles
/// (feature 0x8100) is the one G HUB manages, and every other Logitech mouse, however many standard buttons it has, is Options+'s.
public enum LogitechManager: Sendable {
    case optionsPlus, gHub

    /// nil when the device is not Logitech. `hasOnboardProfiles` is nil until the mouse's features are known, and
    /// unknown means Options+ (G HUB is claimed only on the evidence of 0x8100).
    public static func of(isLogitech: Bool, hasOnboardProfiles: Bool?) -> LogitechManager? {
        guard isLogitech else { return nil }
        return hasOnboardProfiles == true ? .gHub : .optionsPlus
    }

    /// Changing a setting from Perch moves a mouse to host mode (Perch in charge) only when it has onboard profiles (0x8100),
    /// because only those mice run a stored profile that would otherwise ignore the change.
    public static func takesChargeOnEdit(hasOnboardProfiles: Bool) -> Bool { hasOnboardProfiles }
}
