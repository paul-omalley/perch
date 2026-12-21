namespace Perch.Logitech.Core;

/// <summary>What Perch knows about one connected Logitech device, for the Devices page and for deciding what to write.</summary>
public sealed class LogitechStatus
{
    public string Id { get; set; } = "";
    public string? Kind { get; set; }
    public string Name { get; set; } = "";
    public string Connection { get; set; } = "";
    public int? BatteryPercent { get; set; }
    public bool Charging { get; set; }
    /// <summary>The firmware version text, if the device says (read only).</summary>
    public string? Firmware { get; set; }
    /// <summary>The device did not answer its last look: it is probably asleep.</summary>
    public bool Asleep { get; set; }
    /// <summary>A short note for the Home page chip while something is under way (a write to the mouse's memory).</summary>
    public string? Note { get; set; }

    public bool HasDpi { get; set; }
    /// <summary>Gaming mice use the extended resolution feature (separate x and y, lift-off distance).</summary>
    public bool UsesExtendedDpi { get; set; }
    public int? Dpi { get; set; }
    public int? Lod { get; set; }
    public int DpiMin { get; set; } = 200;
    public int DpiMax { get; set; } = 8000;
    public int DpiStep { get; set; } = 50;
    /// <summary>Every resolution the mouse itself says it supports, lowest first. Empty until it has been read.</summary>
    public IReadOnlyList<int> DpiChoices { get; set; } = Array.Empty<int>();

    public bool HasSmartShift { get; set; }
    public bool HasSmartShiftEnhanced { get; set; }
    public HidppSmartShiftCapabilities? SmartShiftCapabilities { get; set; }
    public WheelStyle? WheelMode { get; set; }
    public int? SmartShiftThreshold { get; set; }
    public int? SmartShiftTorque { get; set; }

    public bool HasHiResWheel { get; set; }
    public bool? InvertScroll { get; set; }
    /// <summary>The wheel's resolution bit (0x2121 mode bit 1): true sends many small steps per notch.</summary>
    public bool? HiResWheelOn { get; set; }
    /// <summary>The wheel's target bit (0x2121 mode bit 0): true means its events go to a program over HID++ instead of the system.</summary>
    public bool? WheelDiverted { get; set; }

    public bool HasThumbWheel { get; set; }
    public bool? InvertThumbWheel { get; set; }

    /// <summary>Gaming mice: report rate as an index (0 is 125 Hz ... 6 is 8000 Hz) and which indexes it offers.</summary>
    public bool HasReportRate { get; set; }
    public int? ReportRateIndex { get; set; }
    public IReadOnlyList<int> ReportRateChoices { get; set; } = Array.Empty<int>();

    /// <summary>PRO X2 Superstrike's adjustable triggers (left, right).</summary>
    public bool HasAnalogButtons { get; set; }
    public List<AnalogButton> AnalogButtons { get; set; } = new();
    public AnalogRange AnalogMax { get; set; } = new();

    /// <summary>Onboard profiles: whether the mouse runs its own stored profile (true) or follows the PC (false).</summary>
    public bool HasOnboardProfiles { get; set; }
    public bool? RunsOnboard { get; set; }
    /// <summary>The mouse's stored profile format; only format 8 is understood well enough to write.</summary>
    public int? OnboardFormat { get; set; }

    public bool HasHaptics { get; set; }
    public bool? HapticsEnabled { get; set; }
    public bool? HapticPowerSave { get; set; }
    public int? HapticLevel { get; set; }
    public HidppHapticCapabilities? HapticCapabilities { get; set; }

    public bool HasForceButton { get; set; }
    public HidppForceButtonCapabilities? ForceButtonCapabilities { get; set; }
    public int? ForceButtonForce { get; set; }

    public EasySwitchStatus? EasySwitch { get; set; }

    public LogitechStatus Clone()
    {
        var c = (LogitechStatus)MemberwiseClone();
        c.AnalogButtons = AnalogButtons.Select(a => a with { }).ToList();
        c.DpiChoices = DpiChoices.ToArray();
        c.ReportRateChoices = ReportRateChoices.ToArray();
        return c;
    }
}

public sealed record AnalogButton(int Actuation, int RapidTrigger, int Haptics);

public sealed record AnalogRange(int Actuation = 10, int RapidTrigger = 5, int Haptics = 5);

public static class SettingsText
{
    /// <summary>One read-only line about the wheel as the device reports it, for the device page. Never implies anything was changed.</summary>
    public static string WheelLine(LogitechStatus s)
    {
        var parts = new List<string>();
        if (s.HasHiResWheel)
        {
            parts.Add(s.HiResWheelOn is { } hi ? (hi ? "hi-res on" : "hi-res off") : "hi-res not reported");
            if (s.WheelDiverted == true) parts.Add("events go to a program, not Windows");
        }
        if (s.HasSmartShift) parts.Add(s.WheelMode == WheelStyle.FreeSpin ? "free spin" : "ratchet");
        return parts.Count == 0 ? "No wheel settings reported (a standard notched wheel)" : string.Join(", ", parts);
    }

    /// <summary>The report rates a gaming mouse can offer, by Logitech's extended index.</summary>
    public static readonly int[] ReportRateHertz = { 125, 250, 500, 1000, 2000, 4000, 8000 };

    /// <summary>"1000 Hz" for a report-rate index (0 is 125 Hz ... 6 is 8000 Hz).</summary>
    public static string Hertz(int index) => index >= 0 && index < ReportRateHertz.Length ? $"{ReportRateHertz[index]} Hz" : $"rate {index}";

    /// <summary>The line under a device on the Home page: connection, battery, and whether it is asleep.</summary>
    public static string Subtitle(LogitechStatus s)
    {
        var parts = new List<string>();
        if (!string.IsNullOrEmpty(s.Connection)) parts.Add(s.Connection);
        if (s.BatteryPercent is { } pct) parts.Add($"{pct}%" + (s.Charging ? " charging" : " battery"));
        if (!string.IsNullOrEmpty(s.Firmware)) parts.Add("firmware " + s.Firmware);
        return string.Join(" · ", parts);
    }
}
