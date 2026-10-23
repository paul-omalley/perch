using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core;

// The presenting tools: Keep Awake, Hide Desktop, Focus Dim and Mirror. Their look and behaviour are settings (the top-level "keepAwake", "desktop"
// and "mirror" sections of the config, the Mac's shape: Presenting.swift, so they sync). Whether each one is ON right now is never saved, so Perch
// never starts with a hidden desktop, a dimmed screen or a camera on that you forgot about. Everything here is pure, so the rules are tested anywhere.

// ---- Keep Awake

public sealed class KeepAwakeSettings
{
    /// <summary>How long Keep Awake stays on when it is turned on without a time: minutes, or null for until it is turned off.</summary>
    public int? DefaultMinutes { get; set; }
    /// <summary>Let the display sleep and the screen saver start (the PC itself stays awake). Off keeps the screen awake too.</summary>
    public bool AllowScreenSaver { get; set; }
    /// <summary>Let the PC sleep while the screen is locked.</summary>
    public bool LockScreenAllowsSleep { get; set; } = true;
    /// <summary>Turn Keep Awake off when the battery gets low (and the PC is not on the charger).</summary>
    public bool StopOnLowBattery { get; set; } = true;
    public int LowBatteryPercent { get; set; } = 20;
    /// <summary>The Mac's shortcut. Kept so it survives; Windows turns it on and off from the tray and any button.</summary>
    public int? ToggleKeyCode { get; set; }
    public List<string> ToggleModifiers { get; set; } = new();
    /// <summary>Turn Keep Awake on (for the usual time) when Perch starts.</summary>
    public bool StartOnLaunch { get; set; }
    /// <summary>Weekly windows in which Keep Awake turns itself on and off. A manual turn-off pauses the window that is running.</summary>
    public List<KeepAwakeSchedule> Schedules { get; set; } = new();

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public KeepAwakeSettings Clone() => PointerConfig.Roundtrip(this);

    public KeepAwakeSettings Clamped()
    {
        var s = Clone();
        s.LowBatteryPercent = Math.Clamp(LowBatteryPercent, 5, 90);
        if (DefaultMinutes is { } m) s.DefaultMinutes = Math.Clamp(m, 1, 7 * 24 * 60);
        s.Schedules = s.Schedules.Where(x => x.IsValid).ToList();
        return s;
    }

    /// <summary>The times the menu and the page offer, in minutes.</summary>
    public static readonly int[] DurationChoices = { 15, 30, 60, 120, 240, 480, 720 };

    public static string Title(int? minutes)
    {
        if (minutes is not { } m) return "Until turned off";
        if (m < 60) return $"{m} minutes";
        if (m % 60 == 0) return m == 60 ? "1 hour" : $"{m / 60} hours";
        return $"{m / 60} h {m % 60} min";
    }

    /// <summary>A countdown as the menu shows it: 1:05:09, or 4:30.</summary>
    public static string Countdown(int seconds)
    {
        var s = Math.Max(seconds, 0);
        int h = s / 3600, m = s % 3600 / 60, sec = s % 60;
        return h > 0 ? $"{h}:{m:00}:{sec:00}" : $"{m}:{sec:00}";
    }
}

/// <summary>One weekly window for Keep Awake: on these days, from this time to that time (each "HH:mm", 24 hour, the same day).</summary>
[JsonConverter(typeof(KeepAwakeScheduleConverter))]
public sealed class KeepAwakeSchedule
{
    /// <summary>Lower case day names, "monday" to "sunday".</summary>
    public List<string> Days { get; set; } = new();
    public string From { get; set; } = "09:00";
    public string To { get; set; } = "17:00";
    public bool Enabled { get; set; } = true;

    public KeepAwakeSchedule() { }
    public KeepAwakeSchedule(IEnumerable<string> days, string from, string to, bool enabled = true) { Days = days.ToList(); From = from; To = to; Enabled = enabled; }

    /// <summary>Minutes after midnight for "HH:mm", or null.</summary>
    public static int? Minutes(string text)
    {
        var parts = (text ?? "").Split(':');
        if (parts.Length != 2 || !int.TryParse(parts[0], out var h) || !int.TryParse(parts[1], out var m) || h is < 0 or > 23 || m is < 0 or > 59) return null;
        return h * 60 + m;
    }

    public bool IsValid => Minutes(From) is { } a && Minutes(To) is { } b && a < b && Days.Count > 0 && Days.All(d => KeepAwakeSchedules.DayNames.Contains(d));

    /// <summary>In words: "Weekdays 09:00 to 17:00".</summary>
    public string Summary => $"{KeepAwakeSchedules.Describe(Days)} {From} to {To}";
}

/// <summary>Reads a schedule leniently (a missing or wrong-typed field takes its default) so one odd entry never throws the whole section away.</summary>
internal sealed class KeepAwakeScheduleConverter : JsonConverter<KeepAwakeSchedule>
{
    public override KeepAwakeSchedule Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        var s = new KeepAwakeSchedule();
        using var doc = JsonDocument.ParseValue(ref reader);
        if (doc.RootElement.ValueKind != JsonValueKind.Object) return new KeepAwakeSchedule { Days = new() };
        foreach (var p in doc.RootElement.EnumerateObject())
        {
            switch (p.Name)
            {
                case "days" when p.Value.ValueKind == JsonValueKind.Array:
                    s.Days = p.Value.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.String).Select(x => x.GetString()!).ToList(); break;
                case "from" when p.Value.ValueKind == JsonValueKind.String: s.From = p.Value.GetString()!; break;
                case "to" when p.Value.ValueKind == JsonValueKind.String: s.To = p.Value.GetString()!; break;
                case "enabled" when p.Value.ValueKind is JsonValueKind.True or JsonValueKind.False: s.Enabled = p.Value.GetBoolean(); break;
            }
        }
        return s;
    }

    public override void Write(Utf8JsonWriter writer, KeepAwakeSchedule value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        writer.WriteStartArray("days"); foreach (var d in value.Days) writer.WriteStringValue(d); writer.WriteEndArray();
        writer.WriteString("from", value.From); writer.WriteString("to", value.To); writer.WriteBoolean("enabled", value.Enabled);
        writer.WriteEndObject();
    }
}

/// <summary>Typed times, typed schedules, and the question "is a schedule on now?" for Keep Awake. Mirrors KeepAwakeSchedules in the Mac's Presenting.swift.</summary>
public static class KeepAwakeSchedules
{
    public static readonly string[] DayNames = { "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday" };

    private static readonly System.Text.RegularExpressions.Regex TimePattern = new(@"^(\d{1,2})(?::(\d\d))? *(am|pm)?$");
    private static readonly System.Text.RegularExpressions.Regex ClockPattern = new(@"(\d{1,2}):(\d{2})");

    /// <summary>
    /// A typed time ("5pm", "5:30 pm", "17:30", "9") as the next moment that clock time comes round, or null if it is not a time. With am or pm, or a 24 hour
    /// time ("17:30", "09"), it is the next time that exact time comes; a bare 12 hour time ("5", "9:15") is the next time either half of the day matches it.
    /// </summary>
    public static DateTime? ParseTime(string text, DateTime now)
    {
        var t = (text ?? "").Trim().ToLowerInvariant();
        var m = TimePattern.Match(t);
        if (!m.Success) return null;
        var hourText = m.Groups[1].Value;
        var inputHour = int.Parse(hourText);
        var ampm = m.Groups[3].Success ? m.Groups[3].Value : null;
        var hour = inputHour;
        if (ampm == "pm" && inputHour < 12) hour += 12;
        if (ampm == "am" && inputHour == 12) hour = 0;
        var minute = m.Groups[2].Success ? int.Parse(m.Groups[2].Value) : 0;
        if (hour is < 0 or > 23 || minute is < 0 or > 59) return null;
        if (ampm != null && inputHour is < 1 or > 12) return null;
        var target = new DateTime(now.Year, now.Month, now.Day, hour, minute, 0, now.Kind);
        var explicitTime = ampm != null || hour > 12 || hourText.StartsWith('0');
        while (target <= now) target = target.AddHours(explicitTime ? 24 : 12);
        return target;
    }

    /// <summary>
    /// A typed schedule: "Monday to Friday from 09:00 to 17:00", "weekdays 9:00 to 17:30", "every day except Saturday and Sunday from 09:00 to 17:00".
    /// Needs a start and an end time ("H:mm" or "HH:mm"); no days means every day.
    /// </summary>
    public static KeepAwakeSchedule? Parse(string text)
    {
        var lower = (text ?? "").ToLowerInvariant();
        var times = ClockPattern.Matches(lower).Select(x => $"{int.Parse(x.Groups[1].Value):00}:{x.Groups[2].Value}").ToList();
        if (times.Count < 2) return null;
        var mentioned = DayNames.Where(d => lower.Contains(d)).ToList();
        if (lower.Contains("weekday")) mentioned = DayNames.Take(5).ToList();
        if (lower.Contains("weekend")) mentioned = new List<string> { "saturday", "sunday" };
        var to = lower.IndexOf(" to ", StringComparison.Ordinal);
        if (to >= 0 && mentioned.Count == 2 && !lower.Contains("except") && !lower.Contains("weekend"))
        {
            var first = Array.IndexOf(DayNames, mentioned[0]); var second = Array.IndexOf(DayNames, mentioned[1]);
            var at = lower.IndexOf(mentioned[0], StringComparison.Ordinal); var next = lower.IndexOf(mentioned[1], StringComparison.Ordinal);
            if (at < to && to < next && first < second) mentioned = DayNames.Skip(first).Take(second - first + 1).ToList();   // "monday to friday" is the days in between too
        }
        List<string> days;
        if (lower.Contains("except"))
        {
            if (mentioned.Count == 0) return null;
            days = DayNames.Where(d => !mentioned.Contains(d)).ToList();
        }
        else days = mentioned.Count == 0 ? DayNames.ToList() : mentioned;
        var schedule = new KeepAwakeSchedule(days, times[0], times[1]);
        return schedule.IsValid ? schedule : null;
    }

    /// <summary>"Every day", "Weekdays", "Weekends", "Mon, Wed" and so on.</summary>
    public static string Describe(IEnumerable<string> days)
    {
        var set = new HashSet<string>(days);
        if (set.SetEquals(DayNames)) return "Every day";
        if (set.SetEquals(DayNames.Take(5))) return "Weekdays";
        if (set.SetEquals(new[] { "saturday", "sunday" })) return "Weekends";
        return string.Join(", ", DayNames.Where(set.Contains).Select(d => char.ToUpperInvariant(d[0]) + d.Substring(1, 2)));
    }

    /// <summary>The end of the schedule window that covers <paramref name="now"/>, or null when none does. The first matching window wins.</summary>
    public static DateTime? ActiveWindowEnd(IEnumerable<KeepAwakeSchedule> schedules, DateTime now)
    {
        var weekday = DayNames[((int)now.DayOfWeek + 6) % 7];
        var minuteNow = now.Hour * 60 + now.Minute;
        foreach (var s in schedules)
        {
            if (!s.Enabled || !s.IsValid || !s.Days.Contains(weekday)) continue;
            if (KeepAwakeSchedule.Minutes(s.From) is not { } a || KeepAwakeSchedule.Minutes(s.To) is not { } b || a > minuteNow || minuteNow >= b) continue;
            return new DateTime(now.Year, now.Month, now.Day, b / 60, b % 60, 0, now.Kind);
        }
        return null;
    }

    /// <summary>A time left in words: "2h 5m", "45m", "30s".</summary>
    public static string Left(int seconds)
    {
        var s = Math.Max(seconds, 0);
        if (s >= 3600) return $"{s / 3600}h {s % 3600 / 60}m";
        if (s >= 60) return $"{(s + 59) / 60}m";
        return $"{s}s";
    }

    /// <summary>When it ends in words: "5:00 pm", "tomorrow 9:00 am", "Fri 9:00 am".</summary>
    public static string EndsText(DateTime end, DateTime now)
    {
        var clock = end.ToString("h:mm tt", System.Globalization.CultureInfo.InvariantCulture).ToLowerInvariant();
        if (end.Date == now.Date) return clock;
        if (end.Date == now.Date.AddDays(1)) return "tomorrow " + clock;
        return end.ToString("ddd", System.Globalization.CultureInfo.InvariantCulture) + " " + clock;
    }

    /// <summary>"until 5:00 pm, 2h 5m left".</summary>
    public static string UntilText(DateTime end, DateTime now) => $"until {EndsText(end, now)}, {Left((int)Math.Ceiling((end - now).TotalSeconds))} left";
}

/// <summary>The rules for Keep Awake, with no system calls so they are tested.</summary>
public static class KeepAwakeRules
{
    /// <summary>Whether it should keep holding the PC awake now. <paramref name="batteryPercent"/> is null for a PC with no battery.</summary>
    public static bool ShouldHold(KeepAwakeSettings settings, bool locked, int? batteryPercent, bool charging)
    {
        if (locked && settings.LockScreenAllowsSleep) return false;
        if (settings.StopOnLowBattery && batteryPercent is { } level && !charging && level <= settings.LowBatteryPercent) return false;
        return true;
    }

    /// <summary>Whether Keep Awake should switch itself off for good (not just pause): the battery is low and the PC is not charging.</summary>
    public static bool ShouldStopForBattery(KeepAwakeSettings settings, int? batteryPercent, bool charging) =>
        settings.StopOnLowBattery && batteryPercent is { } level && !charging && level <= settings.LowBatteryPercent;
}

// ---- Hide Desktop and Focus Dim

/// <summary>What Focus Dim leaves bright.</summary>
[JsonConverter(typeof(CamelEnum<DimMode>))]
public enum DimMode { ActiveWindow, AllWindowsOfActiveApp }

/// <summary>How Focus Dim treats everything that is not the active window. Windows only draws <see cref="Dim"/>; the others are kept so a style chosen on the Mac syncs through.</summary>
[JsonConverter(typeof(CamelEnum<DimStyle>))]
public enum DimStyle { Dim, Blur, DimAndBlur }

public static class PresentingEnums
{
    public static string Title(this DimMode m) => m == DimMode.ActiveWindow ? "The active window" : "All windows of the active app";
    public static double Ratio(this MirrorAspect a) => a switch { MirrorAspect.Square => 1, MirrorAspect.FourThree => 4.0 / 3, _ => 16.0 / 9 };
    public static string Title(this MirrorAspect a) => a switch { MirrorAspect.Square => "Square (1:1)", MirrorAspect.FourThree => "Standard (4:3)", _ => "Wide (16:9)" };
}

public sealed class DesktopSettings
{
    public DimMode DimMode { get; set; } = DimMode.ActiveWindow;
    public DimStyle DimStyle { get; set; } = DimStyle.Dim;
    /// <summary>How long a window must have the focus before the dimming follows it, so something that grabs the focus for a split second
    /// (a password or security prompt, a launcher) does not make the screen flash. Seconds, 0 to 1.</summary>
    public double DimSettleSeconds { get; set; } = 0.15;
    /// <summary>How long the dimming takes to move from one window to the next. Seconds.</summary>
    public double DimFadeSeconds { get; set; } = 0.3;
    /// <summary>Never follow system prompts and background helpers (security and password prompts, notifications, launchers): the dimming stays where it is.</summary>
    public bool DimIgnoreSystemPrompts { get; set; } = true;
    /// <summary>How soft the blur is (radius in points) when the style blurs. Kept for the Mac; Windows only dims.</summary>
    public double DimBlurRadius { get; set; } = 4;
    /// <summary>How dark the dimming is, 0.1 to 0.95.</summary>
    public double DimStrength { get; set; } = 0.55;
    public RGBA DimColor { get; set; } = new(0, 0, 0);
    /// <summary>Fade the dimming in and out.</summary>
    public bool DimAnimates { get; set; } = true;
    public int? HideDesktopKeyCode { get; set; }
    public List<string> HideDesktopModifiers { get; set; } = new();
    public int? DimKeyCode { get; set; }
    public List<string> DimModifiers { get; set; } = new();

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public DesktopSettings Clone() => PointerConfig.Roundtrip(this);

    public DesktopSettings Clamped()
    {
        var s = Clone();
        s.DimStrength = Math.Clamp(DimStrength, 0.1, 0.95);
        s.DimSettleSeconds = Math.Clamp(DimSettleSeconds, 0, 1);
        s.DimFadeSeconds = Math.Clamp(DimFadeSeconds, 0.05, 1.5);
        s.DimBlurRadius = Math.Clamp(DimBlurRadius, 1, 30);
        return s;
    }
}

/// <summary>A window on screen, for the Focus Dim rules. <see cref="Layer"/> 0 is an ordinary window; anything else (a tool tip, a shell window) is never kept bright.</summary>
public readonly record struct ScreenWindow(long Number, int Pid, int Layer);

/// <summary>
/// Decides when Focus Dim moves to a new window. A window has to hold the focus for the settle time before the dimming follows it, so a prompt that
/// steals the focus for a moment changes nothing. The first window is shown at once. Mirrors the Mac's DimFollower and its tests.
/// </summary>
public sealed class DimFollower
{
    public readonly record struct Action(bool Commit, long? Window)
    {
        public static readonly Action None = new(false, null);
        public static Action CommitTo(long? window) => new(true, window);
    }

    /// <summary>The window the dimming is on now (null: nothing is dimmed).</summary>
    public long? Current { get; private set; }
    private bool hasCommitted;
    private long? pending;
    private bool hasPending;
    private double pendingSince;

    public void Reset() { Current = null; hasCommitted = false; pending = null; hasPending = false; pendingSince = 0; }

    /// <summary><paramref name="candidate"/> is the window that has the focus now (null when there is none to stand behind). Times are in seconds.</summary>
    public Action Update(long? candidate, double now, double settle)
    {
        if (!hasCommitted) { hasCommitted = true; Current = candidate; hasPending = false; return Action.CommitTo(candidate); }
        if (candidate == Current) { hasPending = false; return Action.None; }
        if (settle <= 0) { Current = candidate; hasPending = false; return Action.CommitTo(candidate); }
        if (!hasPending || pending != candidate) { pending = candidate; hasPending = true; pendingSince = now; return Action.None; }
        if (now - pendingSince >= settle) { Current = candidate; hasPending = false; return Action.CommitTo(candidate); }
        return Action.None;
    }
}

public static class FocusDimRules
{
    /// <summary>Apps that are not places you work (the Mac's list, by bundle id). An app with no Dock icon never counts either. Kept for parity with the Mac.</summary>
    public static bool IsTransientApp(string? bundleId, bool regular)
    {
        if (!regular) return true;
        return bundleId != null && TransientBundleIds.Contains(bundleId);
    }

    public static readonly IReadOnlySet<string> TransientBundleIds = new HashSet<string>
    {
        "com.apple.SecurityAgent", "com.apple.coreservices.uiagent", "com.apple.UserNotificationCenter", "com.apple.notificationcenterui",
        "com.apple.LocalAuthenticationRemoteService", "com.apple.accessibility.universalAccessAuthWarn", "com.apple.systemuiserver",
        "com.apple.controlcenter", "com.apple.loginwindow", "com.apple.dock", "com.apple.Spotlight", "com.apple.PIPAgent",
        "com.apple.talagent", "com.apple.CoreLocationAgent", "com.apple.AuthenticationServicesCore.AuthenticationServicesAgent",
    };

    /// <summary>Windows programs that show prompts and flyouts for a moment (lower case, without .exe): consent and credential prompts, the lock screen, search and Start, the touch keyboard.</summary>
    public static readonly IReadOnlySet<string> TransientProcesses = new HashSet<string>
    {
        "consent", "credentialuibroker", "logonui", "lockapp", "securityhealthsystray", "shellexperiencehost", "searchhost", "searchapp", "searchui",
        "startmenuexperiencehost", "textinputhost", "widgets", "dwm", "sihost", "runtimebroker",
    };

    /// <summary>Window classes of shell flyouts and toasts.</summary>
    public static readonly IReadOnlySet<string> TransientClasses = new HashSet<string>
    {
        "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland", "XamlExplorerHostIslandWindow", "ToastWindow", "TaskListThumbnailWnd", "Shell_InputSwitchTopLevelWindow",
    };

    /// <summary>
    /// Whether a window that has taken the focus is a system prompt or a helper Focus Dim should not follow. <paramref name="processName"/> is
    /// the program (with or without .exe, any case), <paramref name="isToolWindowWithoutOwner"/> is a tool window (no taskbar button) that has no owner.
    /// </summary>
    public static bool IsTransientWindow(string? processName, string? className, bool isToolWindowWithoutOwner)
    {
        if (isToolWindowWithoutOwner) return true;
        if (className != null && TransientClasses.Contains(className)) return true;
        if (processName == null) return false;
        var name = processName.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? processName[..^4] : processName;
        return TransientProcesses.Contains(name.ToLowerInvariant());
    }

    /// <summary>
    /// The windows that stay bright, from the windows on screen listed front to back: the active app's front window, or (for
    /// <see cref="DimMode.AllWindowsOfActiveApp"/>) the run of the active app's windows at the front, which come forward together.
    /// Empty when the active app has no ordinary window on screen (then nothing is dimmed).
    /// </summary>
    public static IReadOnlyList<ScreenWindow> Bright(DimMode mode, IReadOnlyList<ScreenWindow> windows, int frontPid)
    {
        var ordinary = windows.Where(w => w.Layer == 0).ToList();
        var first = ordinary.FindIndex(w => w.Pid == frontPid);
        if (first < 0) return Array.Empty<ScreenWindow>();
        if (mode != DimMode.AllWindowsOfActiveApp) return new[] { ordinary[first] };
        var run = new List<ScreenWindow>();
        for (var i = first; i < ordinary.Count && ordinary[i].Pid == frontPid; i++) run.Add(ordinary[i]);
        return run;
    }

    /// <summary>The back-most window that stays bright (what the dimming sits just behind on the Mac), or null when nothing is dimmed.</summary>
    public static ScreenWindow? Anchor(DimMode mode, IReadOnlyList<ScreenWindow> windows, int frontPid)
    {
        var bright = Bright(mode, windows, frontPid);
        return bright.Count == 0 ? null : bright[^1];
    }
}

// ---- Mirror

[JsonConverter(typeof(CamelEnum<MirrorAspect>))]
public enum MirrorAspect { Square, FourThree, SixteenNine }

public sealed class MirrorSettings
{
    public RingShape Shape { get; set; } = RingShape.Circle;
    public MirrorAspect Aspect { get; set; } = MirrorAspect.Square;
    /// <summary>The width of the window.</summary>
    public double Size { get; set; } = 240;
    /// <summary>Show the picture the way a mirror does (left is left).</summary>
    public bool Flipped { get; set; } = true;
    public double BorderWidth { get; set; } = 3;
    public RGBA BorderColor { get; set; } = new(1, 1, 1);
    public bool Shadow { get; set; } = true;
    public double Opacity { get; set; } = 1;
    /// <summary>Fade out while the pointer is over it, so it never gets in the way.</summary>
    public bool FadesOnHover { get; set; } = true;
    public double HoverOpacity { get; set; } = 0.2;
    public ScreenPosition Position { get; set; } = ScreenPosition.BottomRight;
    public KeystrokeScreens Screens { get; set; } = KeystrokeScreens.Main;
    /// <summary>The camera's unique ID (the Mac's, or a Windows camera's), or null for the usual one.</summary>
    public string? CameraID { get; set; }
    public double Brightness { get; set; }
    public double Contrast { get; set; } = 1;
    public double Saturation { get; set; } = 1;
    public int? ToggleKeyCode { get; set; }
    public List<string> ToggleModifiers { get; set; } = new();

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public MirrorSettings Clone() => PointerConfig.Roundtrip(this);

    public MirrorSettings Clamped()
    {
        var s = Clone();
        s.Size = Math.Clamp(Size, 100, 900);
        s.BorderWidth = Math.Clamp(BorderWidth, 0, 24);
        s.Opacity = Math.Clamp(Opacity, 0.2, 1);
        s.HoverOpacity = Math.Clamp(HoverOpacity, 0, 1);
        s.Brightness = Math.Clamp(Brightness, -0.5, 0.5);
        s.Contrast = Math.Clamp(Contrast, 0.5, 1.5);
        s.Saturation = Math.Clamp(Saturation, 0, 2);
        return s;
    }

    /// <summary>The window's size: the width, and the height that goes with the shape of picture chosen.</summary>
    public (double Width, double Height) WindowSize()
    {
        var w = Math.Clamp(Size, 100, 900);
        return (w, w / Aspect.Ratio());
    }
}

// ---- Hide Desktop: where the wallpaper goes, and the picture adjustments Mirror applies

/// <summary>How Windows fits the wallpaper to the screen (the registry's WallpaperStyle and TileWallpaper).</summary>
public enum WallpaperFit { Center, Tile, Stretch, Fit, Fill, Span }

public static class WallpaperLayout
{
    /// <summary>The fit the registry values mean: style 0 (centre, or tile when TileWallpaper is 1), 2 stretch, 6 fit, 10 fill, 22 span.</summary>
    public static WallpaperFit From(int style, bool tile) => style switch
    {
        0 => tile ? WallpaperFit.Tile : WallpaperFit.Center,
        2 => WallpaperFit.Stretch,
        6 => WallpaperFit.Fit,
        22 => WallpaperFit.Span,
        _ => WallpaperFit.Fill,
    };

    /// <summary>Where the picture is drawn on a target of the given size (in the same units as the picture): its left, top, width and height. Tile draws it at its own size from the corner.</summary>
    public static (double X, double Y, double Width, double Height) Place(WallpaperFit fit, double imageW, double imageH, double targetW, double targetH)
    {
        if (imageW <= 0 || imageH <= 0) return (0, 0, targetW, targetH);
        switch (fit)
        {
            case WallpaperFit.Stretch: return (0, 0, targetW, targetH);
            case WallpaperFit.Center: return ((targetW - imageW) / 2, (targetH - imageH) / 2, imageW, imageH);
            case WallpaperFit.Tile: return (0, 0, imageW, imageH);
            case WallpaperFit.Fit:
            {
                var k = Math.Min(targetW / imageW, targetH / imageH);
                return ((targetW - imageW * k) / 2, (targetH - imageH * k) / 2, imageW * k, imageH * k);
            }
            default:                                         // fill and span: cover the target, cropping what overhangs
            {
                var k = Math.Max(targetW / imageW, targetH / imageH);
                return ((targetW - imageW * k) / 2, (targetH - imageH * k) / 2, imageW * k, imageH * k);
            }
        }
    }
}

/// <summary>Mirror's brightness, contrast and colour, applied to a frame of 4-byte BGRA pixels. Pure, so it is tested.</summary>
public static class PictureAdjust
{
    public static bool IsNeutral(double brightness, double contrast, double saturation) =>
        Math.Abs(brightness) < 0.001 && Math.Abs(contrast - 1) < 0.001 && Math.Abs(saturation - 1) < 0.001;

    /// <summary>Adjust the pixels in place. Brightness is added (-0.5 to 0.5 of full scale), contrast scales around mid grey, and saturation scales away from each pixel's grey.</summary>
    public static void Apply(byte[] bgra, int length, double brightness, double contrast, double saturation)
    {
        if (IsNeutral(brightness, contrast, saturation)) return;
        var lut = new byte[256];
        for (var i = 0; i < 256; i++) lut[i] = (byte)Math.Clamp(Math.Round(((i / 255.0 - 0.5) * contrast + 0.5 + brightness) * 255), 0, 255);
        var useSaturation = Math.Abs(saturation - 1) >= 0.001;
        var s = (float)saturation;
        for (var p = 0; p + 3 < length; p += 4)
        {
            float b = bgra[p], g = bgra[p + 1], r = bgra[p + 2];
            if (useSaturation)
            {
                var grey = 0.114f * b + 0.587f * g + 0.299f * r;
                b = Math.Clamp(grey + (b - grey) * s, 0, 255); g = Math.Clamp(grey + (g - grey) * s, 0, 255); r = Math.Clamp(grey + (r - grey) * s, 0, 255);
            }
            bgra[p] = lut[(int)b]; bgra[p + 1] = lut[(int)g]; bgra[p + 2] = lut[(int)r];
        }
    }
}

/// <summary>What Perch writes down while Keep Awake is on, so a quick restart (an update, a crash, a quit and reopen) can put it back. Schedules are not
/// written down: they start themselves again.</summary>
public sealed class KeepAwakeRecord
{
    /// <summary>The app (process name) it is on for, or null for a plain start (a time, until a clock time, or until turned off).</summary>
    public string? App { get; set; }
    /// <summary>When it ends, or null for until it is turned off.</summary>
    public DateTime? EndsAt { get; set; }
    /// <summary>The last time Perch was running with it on (refreshed every few seconds), so a long gap does not count as a quick restart.</summary>
    public DateTime LastSeen { get; set; }
}

public enum KeepAwakeRestoreKind { Manual, App }

/// <summary>What to do at launch: back on for some seconds (or until turned off), or back on while an app is open.</summary>
public sealed record KeepAwakeRestorePlan(KeepAwakeRestoreKind Kind, int? Seconds = null, string? App = null);

public static class KeepAwakeRestore
{
    /// <summary>How long Perch may have been away and still put Keep Awake back.</summary>
    public static readonly TimeSpan Window = TimeSpan.FromMinutes(15);

    /// <summary>What to do at launch, or null to start with Keep Awake off as usual: a record that is old, from the future, or already over is ignored.</summary>
    public static KeepAwakeRestorePlan? Plan(KeepAwakeRecord? record, DateTime now)
    {
        if (record is null) return null;
        var away = (now - record.LastSeen).TotalSeconds;
        if (away < -60 || away > Window.TotalSeconds) return null;
        if (record.App is { } name) return new KeepAwakeRestorePlan(KeepAwakeRestoreKind.App, App: name);
        if (record.EndsAt is not { } end) return new KeepAwakeRestorePlan(KeepAwakeRestoreKind.Manual);
        var left = (int)Math.Ceiling((end - now).TotalSeconds);
        return left > 1 ? new KeepAwakeRestorePlan(KeepAwakeRestoreKind.Manual, Seconds: left) : null;
    }
}
