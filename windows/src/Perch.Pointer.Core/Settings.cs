using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core;

// The pointer feature's config models. They read and write the Mac app's JSON shapes exactly (Config.swift, ScrollConverter.swift,
// ActivationGate.swift, SmoothScroll.swift, DeviceSettings.swift). Every class keeps [JsonExtensionData] so a field it does not
// model survives a save, and every field has the Mac's default so a file written by an older version still loads.

public sealed class RGBA
{
    public double R { get; set; }
    public double G { get; set; }
    public double B { get; set; }
    public double A { get; set; } = 1;

    public RGBA() { }
    public RGBA(double r, double g, double b, double a = 1) { R = r; G = g; B = b; A = a; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public RGBA Clone() => new(R, G, B, A) { Extra = Extra == null ? null : new Dictionary<string, JsonElement>(Extra) };

    private static byte To255(double v) => (byte)Math.Round(Math.Clamp(v, 0, 1) * 255);

    /// <summary>"#RRGGBB" (the alpha is not part of it).</summary>
    public string ToHex() => $"#{To255(R):X2}{To255(G):X2}{To255(B):X2}";

    /// <summary>Reads "#RRGGBB" or "RRGGBB" (and the short "#RGB"). Returns null if it is not a colour.</summary>
    public static (double R, double G, double B)? ParseHex(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var s = text.Trim().TrimStart('#');
        if (s.Length == 3) s = string.Concat(s.Select(c => new string(c, 2)));
        if (s.Length != 6) return null;
        if (!int.TryParse(s, System.Globalization.NumberStyles.HexNumber, System.Globalization.CultureInfo.InvariantCulture, out var v)) return null;
        return (((v >> 16) & 0xFF) / 255.0, ((v >> 8) & 0xFF) / 255.0, (v & 0xFF) / 255.0);
    }

    /// <summary>Change the colour but keep the alpha (the dim strength for the spotlight).</summary>
    public bool TrySetHex(string? text)
    {
        var c = ParseHex(text);
        if (c == null) return false;
        R = c.Value.R; G = c.Value.G; B = c.Value.B;
        return true;
    }
}

/// <summary>Enums are written as camelCase words ("highlightFirst"), as the Mac app does.</summary>
public sealed class CamelEnum<T> : JsonStringEnumConverter<T> where T : struct, Enum
{
    public CamelEnum() : base(JsonNamingPolicy.CamelCase, allowIntegerValues: false) { }
}

/// <summary>What the real pointer does while an effect is active.</summary>
[JsonConverter(typeof(CamelEnum<PointerMode>))]
public enum PointerMode
{
    /// <summary>The real pointer is frozen from the moment the button goes down and the effect moves by raw counts (Logi's default).</summary>
    HighlightFirst,
    /// <summary>The real pointer keeps moving normally and the effect follows it.</summary>
    CursorFirst,
}

[JsonConverter(typeof(CamelEnum<EffectKind>))]
public enum EffectKind
{
    /// <summary>Dim the screen, leave a spotlight hole.</summary>
    Vignette,
    /// <summary>A circular lens that magnifies the screen.</summary>
    Magnifier,
    /// <summary>The cursor ring around the pointer. A build before this one cannot read a file that lists it, so the Mac only adds it when chosen.</summary>
    Ring,
}

/// <summary>The shape of the magnifier's lens.</summary>
[JsonConverter(typeof(CamelEnum<LensShape>))]
public enum LensShape { Circle, RoundedSquare, Squircle, Rhombus }

public static class LensShapes
{
    /// <summary>The lens that matches a ring: a ring that is a square gives a rounded square lens, and so on.</summary>
    public static LensShape Matching(RingShape ring) => ring switch
    {
        RingShape.Circle => LensShape.Circle, RingShape.Square => LensShape.RoundedSquare, RingShape.Squircle => LensShape.Squircle, _ => LensShape.Rhombus,
    };

    /// <summary>The ring outline a lens shape follows, for the shapes that are not a plain circle or rounded square.</summary>
    public static RingShape? Outline(this LensShape s) => s switch { LensShape.Squircle => RingShape.Squircle, LensShape.Rhombus => RingShape.Rhombus, _ => null };
}

/// <summary>When the scroll wheel (or a two-finger scroll) changes the lens's zoom instead of scrolling the page behind it.</summary>
[JsonConverter(typeof(CamelEnum<ScrollZoomMode>))]
public enum ScrollZoomMode { Off, WithShift, WhileOpen }

public static class ScrollZoomModes
{
    /// <summary>Whether a wheel event, with or without Shift held, should change the zoom instead of scrolling the page.</summary>
    public static bool Takes(this ScrollZoomMode mode, bool shift) => mode switch
    {
        ScrollZoomMode.Off => false,
        ScrollZoomMode.WithShift => shift,
        _ => true,
    };
}

public sealed class EffectSettings
{
    /// <summary>Effects the double press cycles through, in order.</summary>
    public List<EffectKind> Selected { get; set; } = new() { EffectKind.Vignette, EffectKind.Magnifier };
    public PointerMode PointerMode { get; set; } = PointerMode.HighlightFirst;
    /// <summary>Warp the pointer to the centre of the screen when an effect starts.</summary>
    public bool CenterOnStart { get; set; }
    /// <summary>Keep the effect on screen after the button is released, until a click, a pointer move or a dismiss key.</summary>
    public bool Freeze { get; set; }
    /// <summary>Confine the effect to the screen it started on.</summary>
    public bool Boxing { get; set; }
    /// <summary>Spotlight only: dim just the pointer's screen.</summary>
    public bool OnlyCurrentScreen { get; set; }
    /// <summary>Multiplier on raw counts when the effect is driven by raw motion (highlightFirst).</summary>
    public double MotionScale { get; set; } = 1.0;
    /// <summary>Lens diameter as a percentage of screen height.</summary>
    public double MagnifierDiameterPercent { get; set; } = 40;
    public RGBA MagnifierColor { get; set; } = new(1, 1, 1);
    public double Magnification { get; set; } = 2.0;
    /// <summary>Spotlight hole diameter as a percentage of screen height.</summary>
    public double VignetteDiameterPercent { get; set; } = 40;
    /// <summary>The dim colour. Its alpha is the dim strength.</summary>
    public RGBA VignetteColor { get; set; } = new(0, 0, 0, 0.8);
    /// <summary>Fade in and out, in seconds.</summary>
    public double FadeDuration { get; set; } = 0.5;
    /// <summary>Magnifier: keep the lens updating as the screen changes underneath it (off is one frozen snapshot).</summary>
    public bool MagnifierLive { get; set; } = true;
    public double LiveFrameRate { get; set; } = 30;
    /// <summary>Not used on Windows (the screen capture does not include the pointer), but kept so the Mac's value survives.</summary>
    public bool LensShowsCursor { get; set; }
    public LensShape MagnifierShape { get; set; } = LensShape.Circle;
    /// <summary>The Mac's older on/off flag for scroll zoom. Still written so an older build reads the file; <see cref="MagnifierScrollMode"/> supersedes it.</summary>
    public bool MagnifierScrollZoom { get; set; }
    public ScrollZoomMode MagnifierScrollMode
    {
        // A file from before the mode existed has only the flag: on keeps scrolling the zoom whenever the lens is up.
        get => scrollMode ?? (MagnifierScrollZoom ? ScrollZoomMode.WhileOpen : ScrollZoomMode.WithShift);
        set => scrollMode = value;
    }
    private ScrollZoomMode? scrollMode;
    /// <summary>Show the lens's picture as sharp pixels instead of smoothed.</summary>
    public bool MagnifierCrisp { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public EffectSettings Clone() => PointerConfig.Roundtrip(this);

    /// <summary>
    /// The effects a double press cycles through: the ticked ones, except the ring while it is on all the time (then it is a separate
    /// thing, not one of the effects that take turns). Never empty.
    /// </summary>
    public List<EffectKind> Cycle(bool ringAlwaysOn)
    {
        var list = Selected.Where(k => !(k == EffectKind.Ring && ringAlwaysOn)).ToList();
        if (list.Count == 0) list.Add(EffectKind.Vignette);
        return list;
    }
}

/// <summary>The slow pointer ("sniper") speed, as a fraction of normal: 0.3 is 30 percent.</summary>
public sealed class PointerSpeedSettings
{
    public double Factor { get; set; } = 0.3;
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
    public PointerSpeedSettings Clone() => PointerConfig.Roundtrip(this);
}

/// <summary>How a held button starts an effect (distance and hold time). The counts depend on the mouse.</summary>
public sealed class GateConfig
{
    /// <summary>The effect starts once the root of the summed squares of raw counts since the button went down exceeds this. Logi: 20.</summary>
    public double StartDistance { get; set; } = 20;
    /// <summary>The effect starts once the button has been held longer than this many seconds. A release at or below it is a short press. Logi: 0.5.</summary>
    public double HoldThreshold { get; set; } = 0.5;
    /// <summary>Two short presses closer together than this make a double press, which cycles the effect. Logi: 1.0.</summary>
    public double DoublePressWindow { get; set; } = 1.0;
    /// <summary>Toggle mode: a second click inside this many seconds is a double click.</summary>
    public double ToggleClickWindow { get; set; } = 0.4;

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
    public GateConfig Clone() => PointerConfig.Roundtrip(this);
}

/// <summary>Scroll mode: the ball acts like a scroll wheel.</summary>
public sealed class ScrollSettings
{
    /// <summary>Scroll pixels per count of ball movement. 1.0 is one for one.</summary>
    public double Speed { get; set; } = 0.35;
    public bool InvertVertical { get; set; }
    public bool InvertHorizontal { get; set; }
    /// <summary>Allow left and right scrolling at all.</summary>
    public bool Horizontal { get; set; } = true;
    /// <summary>Scroll only along the axis the movement mostly follows.</summary>
    public bool LockAxis { get; set; } = true;
    /// <summary>Mac only (trackpad-style scroll phases). Kept so the Mac's value survives.</summary>
    public bool SmoothPhases { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
    public ScrollSettings Clone() => PointerConfig.Roundtrip(this);
}

/// <summary>Smooth scrolling for a mouse whose wheel clicks line by line. Chosen per mouse, off until switched on.</summary>
public sealed class SmoothScrollSettings : IEquatable<SmoothScrollSettings>
{
    public bool Enabled { get; set; }
    /// <summary>0 is a short, snappy glide; 1 is a long, floaty one.</summary>
    public double Smoothness { get; set; } = 0.4;
    /// <summary>How far one click travels, as a multiple of the usual (1 is about 60 pixels).</summary>
    public double Distance { get; set; } = 1;
    /// <summary>0 to 1: how much faster spins travel further.</summary>
    public double Acceleration { get; set; } = 0.3;
    /// <summary>Mac only (begin, change and end phases). Kept so the Mac's value survives.</summary>
    public bool UsePhases { get; set; }
    /// <summary>
    /// Windows only (the Mac ignores it): the smallest wheel step sent to apps, in wheel units (120 is a notch). Small steps make the
    /// smoothest glide, but a few older apps ignore anything under a full notch. 120 sends whole notches only.
    /// </summary>
    public int Quantum { get; set; } = DefaultQuantum;

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public const int DefaultQuantum = 12, MinQuantum = 4, MaxQuantum = 120;

    /// <summary>One click is a normal Windows notch: 120 wheel units, which apps scroll by about 100 pixels.</summary>
    public const double PixelsPerClick = 100.0;
    /// <summary>Wheel units sent per pixel of glide.</summary>
    public const double UnitsPerPixel = 120.0 / PixelsPerClick;
    public const double MinSmoothness = 0.0, MaxSmoothness = 1.0, MinDistance = 0.4, MaxDistance = 3.0;

    public SmoothScrollSettings() { }
    public SmoothScrollSettings(bool enabled, double smoothness = 0.4, double distance = 1, double acceleration = 0.3, bool usePhases = false)
    {
        Enabled = enabled; Smoothness = smoothness; Distance = distance; Acceleration = acceleration; UsePhases = usePhases;
    }

    /// <summary>The time constant of the glide, in seconds: about 63 percent of a click's distance is covered in this time.</summary>
    [JsonIgnore] public double GlideSeconds => 0.04 + 0.30 * Math.Min(Math.Max(Smoothness, 0), 1);

    public SmoothScrollSettings Clone() => PointerConfig.Roundtrip(this);

    public bool Equals(SmoothScrollSettings? o) =>
        o != null && Enabled == o.Enabled && Smoothness == o.Smoothness && Distance == o.Distance && Acceleration == o.Acceleration && UsePhases == o.UsePhases && Quantum == o.Quantum;
    public override bool Equals(object? obj) => Equals(obj as SmoothScrollSettings);
    public override int GetHashCode() => HashCode.Combine(Enabled, Smoothness, Distance, Acceleration, UsePhases, Quantum);
}

/// <summary>What a mouse's wheel should do, stated outright rather than relative to the system's setting.</summary>
[JsonConverter(typeof(CamelEnum<ScrollDirectionPreference>))]
public enum ScrollDirectionPreference
{
    FollowSystem,
    /// <summary>The page moves the way the wheel does, like a phone: rolling toward you moves the page down.</summary>
    Natural,
    /// <summary>Rolling toward you goes down the page.</summary>
    Traditional,
}

public static class ScrollDirectionExtensions
{
    /// <summary>
    /// Whether the wheel has to be flipped for this preference, given whether the system is "natural". Windows mice are always
    /// traditional (the wheel forward scrolls up), so on Windows <paramref name="systemIsNatural"/> is false.
    /// </summary>
    public static bool NeedsFlip(this ScrollDirectionPreference p, bool systemIsNatural) => p switch
    {
        ScrollDirectionPreference.Natural => !systemIsNatural,
        ScrollDirectionPreference.Traditional => systemIsNatural,
        _ => false,
    };
}

/// <summary>Effect, slow-pointer and scroll-mode settings a mouse has of its own. Until it has changed something it uses the shared ones.</summary>
public sealed class DeviceOverrides
{
    public EffectSettings? Effects { get; set; }
    public PointerSpeedSettings? PointerSpeed { get; set; }
    public ScrollSettings? Scroll { get; set; }
    public GateConfig? Gate { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    [JsonIgnore] public bool IsEmpty => Effects == null && PointerSpeed == null && Scroll == null && Gate == null && (Extra == null || Extra.Count == 0);
}

/// <summary>For an action with an on and an off state: held, or toggled by a click. Stored as the strings "hold" and "toggle".</summary>
public enum ActivationMode { Hold, Toggle }

public static class ActivationModes
{
    /// <summary>The mode of an action (hold when it says nothing or something unknown).</summary>
    public static ActivationMode Of(string? mode) => string.Equals(mode, "toggle", StringComparison.OrdinalIgnoreCase) ? ActivationMode.Toggle : ActivationMode.Hold;

    /// <summary>
    /// What a press or release does to a two-state mode: held, it is on while the button is down; toggled, a press flips it and a
    /// release does nothing. Returns the new state, or null for "no change".
    /// </summary>
    public static bool? Next(ActivationMode mode, bool down, bool isOn) => mode switch
    {
        ActivationMode.Hold => down,
        _ => down ? !isOn : null,
    };
}

public static class EffectSelection
{
    /// <summary>
    /// The effects list after ticking or unticking one. They stay in the Mac's order (spotlight, then magnifier), and the list is
    /// never left empty: unticking the last one keeps it. The result is what the page must show, so it and the file agree.
    /// </summary>
    public static List<EffectKind> Toggle(IEnumerable<EffectKind> current, EffectKind effect, bool on)
    {
        var list = current.Where(k => k != effect).ToList();
        if (on) list.Add(effect);
        list.Sort((a, b) => ((int)a).CompareTo((int)b));
        if (list.Count == 0) list.Add(effect);
        return list;
    }
}
