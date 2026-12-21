namespace Perch.Logitech.Core;

/// <summary>The HID++ 2.0 feature ids Perch talks to (the same ones the Mac app uses).</summary>
public static class FeatureId
{
    public const ushort Root = 0x0000, FeatureSet = 0x0001, FirmwareVersion = 0x0003, DeviceName = 0x0005;
    public const ushort Battery = 0x1000, UnifiedBattery = 0x1004;
    public const ushort ChangeHost = 0x1814, HostsInfo = 0x1815;
    public const ushort Haptics = 0x19B0, ForceSensingButton = 0x19C0, AnalogButtons = 0x1B0C, ReprogControls = 0x1B04, WirelessStatus = 0x1D4B;
    public const ushort SmartShift = 0x2110, SmartShiftEnhanced = 0x2111, HiResWheel = 0x2121, ThumbWheel = 0x2150;
    public const ushort AdjustableDpi = 0x2201, ExtendedDpi = 0x2202;
    public const ushort ReportRate = 0x8061, OnboardProfiles = 0x8100;

    /// <summary>Names for the diagnostics page, from the Mac app's probe.</summary>
    public static readonly IReadOnlyDictionary<ushort, string> Names = new Dictionary<ushort, string>
    {
        [0x0000] = "Root", [0x0001] = "FeatureSet", [0x0003] = "DeviceFirmwareVersion", [0x0005] = "DeviceName",
        [0x0007] = "DeviceFriendlyName", [0x1000] = "BatteryStatus", [0x1004] = "UnifiedBattery",
        [0x1814] = "ChangeHost", [0x1815] = "HostsInfo", [0x1B04] = "ReprogControlsV4 (button remapping)",
        [0x1D4B] = "WirelessDeviceStatus", [0x2110] = "SmartShift", [0x2111] = "SmartShiftEnhanced",
        [0x2121] = "HiResWheel", [0x2150] = "ThumbWheel", [0x2201] = "AdjustableDPI", [0x2202] = "ExtendedAdjustableDPI",
        [0x0011] = "PropertyAccess", [0x1701] = "UserActivityMonitoring", [0x19B0] = "HapticFeedback",
        [0x19C0] = "ForceSensingButton", [0x1A01] = "3DSensor", [0x2205] = "PointerMotionScaling",
        [0x2250] = "AnalysisMode", [0x0020] = "ConfigChange", [0x0021] = "CryptoIdentifier",
        [0x1B0C] = "AdjustableTriggers (analog buttons)", [0x8061] = "ReportRate (extended)", [0x8100] = "OnboardProfiles",
    };

    public static string NameOf(ushort id) => Names.TryGetValue(id, out var n) ? n : "";
}
