using System.Text.Json;
using System.Text.Json.Serialization;
using Perch.Core.Config;

namespace Perch.Logitech.Core;

public enum WheelStyle { Ratchet, FreeSpin }

/// <summary>
/// Settings that live on a device itself rather than in a button binding: its sensor resolution, how its wheel feels, haptics.
/// A value of null means "leave it as the device has it", so Perch never changes anything you have not chosen to change.
/// The JSON is exactly the Mac app's <c>DeviceSettings</c> (the config's <c>deviceSettings</c> section, keyed by device kind);
/// fields this feature does not model (smooth scrolling, the software wheel flips, the IST Pro's stages) are kept in
/// <see cref="Extra"/> and written back untouched.
/// </summary>
public sealed class DeviceSettingsDto
{
    /// <summary>Pointer sensor resolution, in dots per inch.</summary>
    public int? Dpi { get; set; }
    /// <summary>"ratchet" or "freeSpin".</summary>
    public string? WheelMode { get; set; }
    /// <summary>SmartShift: a fast flick of the wheel switches it from ratchet to free spin.</summary>
    public bool? SmartShift { get; set; }
    /// <summary>How hard the flick must be, 1 (easiest) to 50.</summary>
    public int? SmartShiftThreshold { get; set; }
    public bool? InvertScroll { get; set; }
    public bool? InvertThumbWheel { get; set; }
    public bool? HapticsEnabled { get; set; }
    /// <summary>Haptic strength, 0 to 100.</summary>
    public int? HapticLevel { get; set; }
    /// <summary>Haptic battery saving (0x19B0 flags bit 1).</summary>
    public bool? HapticPowerSave { get; set; }
    /// <summary>MX Master 4 SmartShift enhanced torque, 1 to 100.</summary>
    public int? ScrollForce { get; set; }
    /// <summary>MX Master 4 haptic panel press level: "light", "medium", "hard", or "firm".</summary>
    public string? PanelPress { get; set; }
    /// <summary>Gaming mice: report rate as Logitech's extended index (0 is 125 Hz ... 6 is 8000 Hz).</summary>
    public int? ReportRate { get; set; }
    /// <summary>Gaming mice: lift-off distance, 0 low, 1 medium, 2 high.</summary>
    public int? LiftOffDistance { get; set; }
    /// <summary>PRO X2 Superstrike: left then right button. Actuation point 1 (hair trigger) to 10 (deep).</summary>
    public List<int>? TriggerActuation { get; set; }
    /// <summary>Rapid trigger level 1 (fastest) to 5.</summary>
    public List<int>? TriggerRapid { get; set; }
    /// <summary>Click haptics 0 (off) to 5.</summary>
    public List<int>? TriggerHaptics { get; set; }
    /// <summary>Gaming mice: true runs the profile stored on the mouse (no software needed); false has the mouse follow Perch.</summary>
    public bool? RunOnMouse { get; set; }
    /// <summary>"followSystem", "natural" or "traditional": which way this mouse's wheel should go.</summary>
    public string? ScrollDirection { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore]
    public WheelStyle? WheelModeValue
    {
        get => WheelMode switch { "ratchet" => WheelStyle.Ratchet, "freeSpin" => WheelStyle.FreeSpin, _ => null };
        set => WheelMode = value switch { WheelStyle.Ratchet => "ratchet", WheelStyle.FreeSpin => "freeSpin", _ => null };
    }

    /// <summary>Nothing chosen for the device itself (the software-only fields in <see cref="Extra"/> do not count).</summary>
    [JsonIgnore]
    public bool IsEmptyHardware => HardwareJson(this) == HardwareJson(new DeviceSettingsDto());

    /// <summary>Nothing at all stored, extras included: the entry can leave the file.</summary>
    [JsonIgnore]
    public bool IsEmpty => IsEmptyHardware && (Extra == null || Extra.Count == 0);

    public DeviceSettingsDto Clone() => ConfigJson.Deserialize<DeviceSettingsDto>(ConfigJson.Serialize(this)) ?? new DeviceSettingsDto();

    /// <summary>Only what is written to the device itself, as text (for comparing). The software-only extras are left out.</summary>
    public static string HardwareJson(DeviceSettingsDto s)
    {
        var copy = new DeviceSettingsDto
        {
            Dpi = s.Dpi, WheelMode = s.WheelMode, SmartShift = s.SmartShift, SmartShiftThreshold = s.SmartShiftThreshold,
            ScrollForce = s.ScrollForce, InvertScroll = s.InvertScroll, InvertThumbWheel = s.InvertThumbWheel,
            HapticsEnabled = s.HapticsEnabled, HapticPowerSave = s.HapticPowerSave, HapticLevel = s.HapticLevel,
            PanelPress = s.PanelPress, ReportRate = s.ReportRate, LiftOffDistance = s.LiftOffDistance,
            TriggerActuation = s.TriggerActuation, TriggerRapid = s.TriggerRapid, TriggerHaptics = s.TriggerHaptics,
            RunOnMouse = s.RunOnMouse, ScrollDirection = s.ScrollDirection,
        };
        return ConfigJson.Serialize(copy);
    }

    /// <summary>The same settings with every hardware field cleared and the software-only extras kept ("stop managing these settings").</summary>
    public void ClearHardware()
    {
        Dpi = null; WheelMode = null; SmartShift = null; SmartShiftThreshold = null; ScrollForce = null;
        InvertScroll = null; InvertThumbWheel = null; HapticsEnabled = null; HapticPowerSave = null; HapticLevel = null;
        PanelPress = null; ReportRate = null; LiftOffDistance = null;
        TriggerActuation = null; TriggerRapid = null; TriggerHaptics = null; RunOnMouse = null; ScrollDirection = null;
    }
}

/// <summary>
/// The groups of settings that are written together. A change writes only the groups that changed, and only to the devices of the
/// kind it belongs to.
/// </summary>
[Flags]
public enum SettingGroups
{
    None = 0,
    /// <summary>Pointer resolution (and lift-off distance on gaming mice).</summary>
    Resolution = 1,
    /// <summary>Wheel mode and SmartShift.</summary>
    Wheel = 2,
    /// <summary>Which way the wheel turns.</summary>
    ScrollDirection = 4,
    ThumbWheel = 8,
    Haptics = 16,
    ReportRate = 32,
    /// <summary>The Superstrike's adjustable left and right buttons.</summary>
    Triggers = 64,
    /// <summary>Whether a gaming mouse runs its own stored profile or follows Perch.</summary>
    Mode = 128,
    /// <summary>MX Master 4 force-sensing haptic panel click threshold.</summary>
    PanelPress = 256,
    All = Resolution | Wheel | ScrollDirection | ThumbWheel | Haptics | ReportRate | Triggers | Mode | PanelPress,
}

/// <summary>Reading the config's <c>deviceSettings</c> section tolerantly, and deciding what a change to it means for the devices.</summary>
public static class DeviceSettingsStore
{
    public const string SectionName = "deviceSettings";

    /// <summary>The raw section: one entry per device kind. A section that is missing or unreadable is an empty one.</summary>
    public static Dictionary<string, JsonElement> ReadRaw(AppConfig config)
    {
        var raw = config.GetSection<Dictionary<string, JsonElement>>(SectionName);
        return raw ?? new Dictionary<string, JsonElement>();
    }

    /// <summary>The settings stored for one device kind, or null if none (or the entry cannot be read).</summary>
    public static DeviceSettingsDto? For(AppConfig config, string kind) => For(ReadRaw(config), kind);

    public static DeviceSettingsDto? For(Dictionary<string, JsonElement> raw, string kind)
    {
        if (!raw.TryGetValue(kind, out var el)) return null;
        try { return el.Deserialize<DeviceSettingsDto>(ConfigJson.Options); }
        catch (JsonException) { return null; }
    }

    /// <summary>
    /// Store one device's settings, leaving every other device's entry exactly as it was. An empty set removes the entry, as the Mac
    /// does. Returns the config to hand to the host (a changed copy; the one passed in is not touched).
    /// </summary>
    public static AppConfig With(AppConfig config, string kind, DeviceSettingsDto? settings)
    {
        var copy = ConfigStore.Decode(ConfigStore.Encode(config));
        var raw = ReadRaw(copy);
        if (settings == null || settings.IsEmpty) raw.Remove(kind);
        else raw[kind] = JsonSerializer.SerializeToElement(settings, ConfigJson.Options);
        copy.SetSection(SectionName, raw);
        return copy;
    }

    /// <summary>
    /// The groups whose stored values differ. A group whose new values are all unset is not written: an unset value means "leave the
    /// device as it is", so clearing a setting never sends anything.
    /// </summary>
    public static SettingGroups Changed(DeviceSettingsDto? old, DeviceSettingsDto? now)
    {
        if (now == null) return SettingGroups.None;
        old ??= new DeviceSettingsDto();
        var g = SettingGroups.None;
        if (Differs(old.Dpi, now.Dpi) || Differs(old.LiftOffDistance, now.LiftOffDistance)) g |= SettingGroups.Resolution;
        if (Differs(old.WheelMode, now.WheelMode) || Differs(old.SmartShift, now.SmartShift) || Differs(old.SmartShiftThreshold, now.SmartShiftThreshold) || Differs(old.ScrollForce, now.ScrollForce)) g |= SettingGroups.Wheel;
        if (Differs(old.InvertScroll, now.InvertScroll) || Differs(old.ScrollDirection, now.ScrollDirection)) g |= SettingGroups.ScrollDirection;
        if (Differs(old.InvertThumbWheel, now.InvertThumbWheel)) g |= SettingGroups.ThumbWheel;
        if (Differs(old.HapticsEnabled, now.HapticsEnabled) || Differs(old.HapticPowerSave, now.HapticPowerSave) || Differs(old.HapticLevel, now.HapticLevel)) g |= SettingGroups.Haptics;
        if (Differs(old.PanelPress, now.PanelPress)) g |= SettingGroups.PanelPress;
        if (Differs(old.ReportRate, now.ReportRate)) g |= SettingGroups.ReportRate;
        if (ListDiffers(old.TriggerActuation, now.TriggerActuation) || ListDiffers(old.TriggerRapid, now.TriggerRapid) || ListDiffers(old.TriggerHaptics, now.TriggerHaptics)) g |= SettingGroups.Triggers;
        if (Differs(old.RunOnMouse, now.RunOnMouse)) g |= SettingGroups.Mode;
        return g & Stored(now);
    }

    /// <summary>The groups that have at least one value chosen.</summary>
    public static SettingGroups Stored(DeviceSettingsDto? s)
    {
        if (s == null) return SettingGroups.None;
        var g = SettingGroups.None;
        if (s.Dpi != null || s.LiftOffDistance != null) g |= SettingGroups.Resolution;
        if (s.WheelMode != null || s.SmartShift != null || s.SmartShiftThreshold != null || s.ScrollForce != null) g |= SettingGroups.Wheel;
        if (s.InvertScroll != null || (s.ScrollDirection != null && s.ScrollDirection != "followSystem")) g |= SettingGroups.ScrollDirection;
        if (s.InvertThumbWheel != null) g |= SettingGroups.ThumbWheel;
        if (s.HapticsEnabled != null || s.HapticPowerSave != null || s.HapticLevel != null) g |= SettingGroups.Haptics;
        if (s.PanelPress != null) g |= SettingGroups.PanelPress;
        if (s.ReportRate != null) g |= SettingGroups.ReportRate;
        if (s.TriggerActuation != null || s.TriggerRapid != null || s.TriggerHaptics != null) g |= SettingGroups.Triggers;
        if (s.RunOnMouse != null) g |= SettingGroups.Mode;
        return g;
    }

    /// <summary>For every device kind whose stored settings changed between two configs: the groups to send. Kinds that did not change are absent.</summary>
    public static Dictionary<string, SettingGroups> Diff(Dictionary<string, JsonElement> before, Dictionary<string, JsonElement> after)
    {
        var result = new Dictionary<string, SettingGroups>();
        foreach (var kind in after.Keys)
        {
            var g = Changed(For(before, kind), For(after, kind));
            if (g != SettingGroups.None) result[kind] = g;
        }
        return result;
    }

    private static bool Differs<T>(T? a, T? b) where T : struct => !Nullable.Equals(a, b);
    private static bool Differs(string? a, string? b) => a != b;

    private static bool ListDiffers(List<int>? a, List<int>? b)
    {
        if (a == null && b == null) return false;
        if (a == null || b == null) return true;
        return !a.SequenceEqual(b);
    }
}

/// <summary>Which way a wheel should go, stated outright rather than relative to the system's setting.</summary>
public static class ScrollDirectionPreference
{
    public const string FollowSystem = "followSystem", Natural = "natural", Traditional = "traditional";

    /// <summary>Whether the wheel has to be flipped for this preference, given whether the system's natural scrolling is on.</summary>
    public static bool NeedsFlip(string? preference, bool systemIsNatural) => preference switch
    {
        Natural => !systemIsNatural,
        Traditional => systemIsNatural,
        _ => false,
    };
}
