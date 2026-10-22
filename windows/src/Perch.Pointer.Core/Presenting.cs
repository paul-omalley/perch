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

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public KeepAwakeSettings Clone() => PointerConfig.Roundtrip(this);

    public KeepAwakeSettings Clamped()
    {
        var s = Clone();
        s.LowBatteryPercent = Math.Clamp(LowBatteryPercent, 5, 90);
        if (DefaultMinutes is { } m) s.DefaultMinutes = Math.Clamp(m, 1, 7 * 24 * 60);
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

public static class PresentingEnums
{
    public static string Title(this DimMode m) => m == DimMode.ActiveWindow ? "The active window" : "All windows of the active app";
    public static double Ratio(this MirrorAspect a) => a switch { MirrorAspect.Square => 1, MirrorAspect.FourThree => 4.0 / 3, _ => 16.0 / 9 };
    public static string Title(this MirrorAspect a) => a switch { MirrorAspect.Square => "Square (1:1)", MirrorAspect.FourThree => "Standard (4:3)", _ => "Wide (16:9)" };
}

public sealed class DesktopSettings
{
    public DimMode DimMode { get; set; } = DimMode.ActiveWindow;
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
        return s;
    }
}

/// <summary>A window on screen, for the Focus Dim rules. <see cref="Layer"/> 0 is an ordinary window; anything else (a tool tip, a shell window) is never kept bright.</summary>
public readonly record struct ScreenWindow(long Number, int Pid, int Layer);

public static class FocusDimRules
{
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
