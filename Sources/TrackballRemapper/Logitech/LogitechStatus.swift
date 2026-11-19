import Foundation
import RemapperCore

/// What Perch knows about one connected Logitech device, for the Devices page.
struct LogitechDeviceStatus: Identifiable, Equatable {
    var id: String
    var kind: DeviceKind?
    var name: String
    /// The model ID the device reports over HID++ (0x0003), when it answered.
    var modelID: Int?
    var connection: String
    var batteryPercent: Int?
    var charging = false

    var hasDPI = false
    /// Gaming mice use the extended resolution feature (separate x and y, lift-off distance).
    var usesExtendedDPI = false
    var dpi: Int?
    var lod: Int?
    var dpiMin = 200, dpiMax = 8000, dpiStep = 50
    /// Every resolution the mouse itself says it supports, lowest first. Empty until it has been read.
    var dpiChoices: [Int] = []

    var hasSmartShift = false
    var wheelMode: DeviceSettings.WheelMode?
    var smartShiftThreshold: Int?
    /// MX Master 4 and later: SmartShift with tunable torque (0x2111) rather than the basic 0x2110.
    var smartShiftEnhanced = false
    /// The ratchet's scroll force can be tuned (0x2111 fn0 flags bit 0).
    var hasTunableTorque = false
    /// Scroll force as the wheel reports it, 1 to 100.
    var scrollForce: Int?
    /// What the wheel says its defaults are (0x2111 fn0), read once per device.
    var smartShiftDefaults: HIDPPSmartShiftCapabilities?

    var hasHiResWheel = false
    var invertScroll: Bool?

    var hasThumbWheel = false
    var invertThumbWheel: Bool?

    /// Gaming mice: report rate as an index (0 is 125 Hz ... 6 is 8000 Hz) and which indexes it offers.
    var hasReportRate = false
    var reportRateIndex: Int?
    var reportRateChoices: [Int] = []

    /// PRO X2 Superstrike's adjustable triggers (left, right).
    struct AnalogButton: Equatable { var actuation: Int; var rapidTrigger: Int; var haptics: Int }
    var hasAnalogButtons = false
    var analogButtons: [AnalogButton] = []
    struct AnalogRange: Equatable { var actuation = 10, rapidTrigger = 5, haptics = 5 }
    var analogMax = AnalogRange()

    /// Onboard profiles: whether the mouse runs its own stored profile (true) or follows the Mac (false).
    var hasOnboardProfiles = false
    var runsOnboard: Bool?
    /// The mouse's stored profile format; only format 8 is understood well enough to write.
    var onboardFormat: Int?

    var hasHaptics = false
    var hapticsEnabled: Bool?
    /// Flags bit 1: the mouse turns battery saving on by itself; writes must keep it as read.
    var hapticPowerSave: Bool?
    var hapticLevel: Int?
    /// What the mouse says its haptics can do (battery saving, level format, the patterns it can play), read once with the device.
    var hapticCapabilities: HIDPPHapticCapabilities?
    /// The haptic panel's force range and whether it can be changed (0x19C0 fn1, button 0), read once per device.
    var forceButton: HIDPPForceButtonCapabilities?
    /// The panel's force as the mouse reports it, and the named level it is exactly at (nil when between levels).
    var panelPress: PanelPressLevel?
    var panelForce: Int?

    /// Easy-Switch channels (0x1814, 0x1815): which one the mouse is on and what each holds. Read out only, once per connection.
    var easySwitch: EasySwitchStatus?
}

enum SettingsText {
    /// "1000 Hz" for a report-rate index (0 is 125 Hz ... 6 is 8000 Hz).
    static func hertz(_ index: Int) -> String {
        DeviceSettings.reportRateHertz.indices.contains(index) ? "\(DeviceSettings.reportRateHertz[index]) Hz" : "rate \(index)"
    }
}
