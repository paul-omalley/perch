using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core;

// The cursor ring's settings, in the Mac's shapes (CursorEffects.swift). One ring for the whole PC: it is the top-level "ring" section
// of the config file. Every field has the Mac's default, so a file written by an older version still loads, and unknown fields survive.

/// <summary>The shape of the ring. "Square" has rounded corners; "squircle" is the smoother shape between a square and a circle.</summary>
[JsonConverter(typeof(CamelEnum<RingShape>))] public enum RingShape { Square, Squircle, Rhombus, Circle }
[JsonConverter(typeof(CamelEnum<RingStyle>))] public enum RingStyle { Solid, Dashed }
/// <summary>What a click does to the ring.</summary>
[JsonConverter(typeof(CamelEnum<ClickBehavior>))] public enum ClickBehavior { Shrink, Grow, None }
/// <summary>When the ring hides: when the pointer rests, while it moves, or never.</summary>
[JsonConverter(typeof(CamelEnum<HideBehavior>))] public enum HideBehavior { Never, WhenResting, WhenMoving }
/// <summary>Whether the ring pulses when it appears.</summary>
[JsonConverter(typeof(CamelEnum<PulseBehavior>))] public enum PulseBehavior { Animated, Still }
/// <summary>How often the ring pulses to catch your eye while the pointer rests.</summary>
[JsonConverter(typeof(CamelEnum<AttentionBehavior>))] public enum AttentionBehavior { Never, Sometimes, Often }
/// <summary>How the magnifier scales its picture: sharp pixels, or smoothed.</summary>
[JsonConverter(typeof(CamelEnum<MagnifierQuality>))] public enum MagnifierQuality { Crisp, Smooth }

/// <summary>The key that, held, turns the ring into a magnifier. Left and right keys are told apart. Windows has no Fn key Perch can see.</summary>
[JsonConverter(typeof(CamelEnum<MagnifierKey>))]
public enum MagnifierKey
{
    OptionLeft, OptionRight, ControlLeft, ControlRight, CommandLeft, CommandRight, ShiftLeft, ShiftRight, Function,
    /// <summary>No modifier key opens the lens; a mouse button or key bound to "Cursor ring magnifier" does.</summary>
    None,
}

public static class MagnifierKeys
{
    /// <summary>The Windows virtual key that stands in for a Mac key: Option is Alt, Command is the Windows key.</summary>
    public static int VirtualKey(this MagnifierKey k) => k switch
    {
        MagnifierKey.OptionLeft => 0xA4,    // VK_LMENU
        MagnifierKey.OptionRight => 0xA5,   // VK_RMENU
        MagnifierKey.ControlLeft => 0xA2,   // VK_LCONTROL
        MagnifierKey.ControlRight => 0xA3,  // VK_RCONTROL
        MagnifierKey.CommandLeft => 0x5B,   // VK_LWIN
        MagnifierKey.CommandRight => 0x5C,  // VK_RWIN
        MagnifierKey.ShiftLeft => 0xA0,     // VK_LSHIFT
        MagnifierKey.ShiftRight => 0xA1,    // VK_RSHIFT
        _ => 0,
    };

    /// <summary>
    /// True for a key that opens a menu or the Start menu when it is pressed and let go on its own: Alt (the window's menu bar) and the Windows key
    /// (Start). Holding one of these to open the lens would end with a menu, so the lens sends a harmless key in between (see CursorRingService).
    /// </summary>
    public static bool NeedsMenuMask(this MagnifierKey k) => k is MagnifierKey.OptionLeft or MagnifierKey.OptionRight or MagnifierKey.CommandLeft or MagnifierKey.CommandRight;

    /// <summary>What the key is called on a Windows keyboard.</summary>
    public static string Title(this MagnifierKey k) => k switch
    {
        MagnifierKey.OptionLeft => "Left Alt",
        MagnifierKey.OptionRight => "Right Alt",
        MagnifierKey.ControlLeft => "Left Ctrl",
        MagnifierKey.ControlRight => "Right Ctrl",
        MagnifierKey.CommandLeft => "Left Windows key",
        MagnifierKey.CommandRight => "Right Windows key",
        MagnifierKey.ShiftLeft => "Left Shift",
        MagnifierKey.ShiftRight => "Right Shift",
        MagnifierKey.Function => "Fn (not available on Windows)",
        _ => "None (use a button or key binding)",
    };

    /// <summary>Keys the picker offers on Windows (the Mac's Fn has no Windows counterpart Perch can read).</summary>
    public static readonly MagnifierKey[] Offered =
    {
        MagnifierKey.OptionLeft, MagnifierKey.OptionRight, MagnifierKey.ControlLeft, MagnifierKey.ControlRight,
        MagnifierKey.CommandLeft, MagnifierKey.CommandRight, MagnifierKey.ShiftLeft, MagnifierKey.ShiftRight, MagnifierKey.None,
    };
}

public sealed class RingSettings
{
    /// <summary>Keep the ring on the pointer.</summary>
    public bool AlwaysOn { get; set; }
    public RingShape Shape { get; set; } = RingShape.Circle;
    public RingStyle Style { get; set; } = RingStyle.Solid;
    /// <summary>Ring diameter in points.</summary>
    public double Diameter { get; set; } = 40;
    /// <summary>Line width in points.</summary>
    public double Thickness { get; set; } = 3;
    /// <summary>Glow radius in points. 0 is none.</summary>
    public double Glow { get; set; } = 22;
    /// <summary>Use the system accent colour for the ring, else <see cref="Color"/>.</summary>
    public bool UseAccent { get; set; } = true;
    public RGBA Color { get; set; } = new(1.0, 0.78, 0.10);
    /// <summary>How strongly the inside of the ring is tinted with its colour, 0 to 0.5.</summary>
    public double Fill { get; set; }
    /// <summary>How solid the ring is, 0.1 to 1.</summary>
    public double Opacity { get; set; } = 0.95;
    public bool LeftClickColorEnabled { get; set; }
    public RGBA LeftClickColor { get; set; } = new(0.20, 0.55, 1.0);
    public bool RightClickColorEnabled { get; set; }
    public RGBA RightClickColor { get; set; } = new(1.0, 0.30, 0.30);
    public ClickBehavior ClickBehavior { get; set; } = ClickBehavior.Shrink;
    /// <summary>The size the ring shrinks to while a button is down, as a fraction.</summary>
    public double PressedScale { get; set; } = 0.8;
    /// <summary>Tilt the ring on a click: the left side dips for the left button, the right side for the right.</summary>
    public bool ClickUsesPerspective { get; set; } = true;
    /// <summary>A ripple spreads out when a button is let go.</summary>
    public bool Ripple { get; set; }
    public PulseBehavior Pulse { get; set; } = PulseBehavior.Animated;
    public HideBehavior Hide { get; set; } = HideBehavior.Never;
    public AttentionBehavior Attention { get; set; } = AttentionBehavior.Never;
    /// <summary>The shortcut that turns the ring on and off from anywhere, as the Mac keeps it (a Mac key code, with modifier names control, option, command, shift). Windows registers it as a global hotkey (<see cref="HotKeySpec"/>; Option is Alt, Command is the Windows key), besides the tray, Home and any bound button.</summary>
    public int? ToggleKeyCode { get; set; }
    public List<string> ToggleModifiers { get; set; } = new();
    /// <summary>Turn the ring into a magnifier while <see cref="MagnifierKey"/> is held.</summary>
    public bool MagnifierEnabled { get; set; } = true;
    public MagnifierKey MagnifierKey { get; set; } = MagnifierKey.OptionRight;
    /// <summary>Lens diameter in points.</summary>
    public double MagnifierLength { get; set; } = 310;
    public double MagnifierScale { get; set; } = 2;
    public MagnifierQuality MagnifierQuality { get; set; } = MagnifierQuality.Crisp;
    /// <summary>Pinching on a trackpad changes the zoom while the lens is up (the Mac's). Kept so it survives a sync: Windows has no pinch to read (Perch's touchpad recogniser only reports swipes and taps), so it does nothing here and has no switch.</summary>
    public bool MagnifierPinchZoom { get; set; } = true;
    public ScrollZoomMode MagnifierScrollZoom { get; set; } = ScrollZoomMode.WithShift;

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    public RingSettings Clone() => PointerConfig.Roundtrip(this);

    public const double MinMagnification = 1.25, MaxMagnification = 8;

    /// <summary>
    /// Where the Size and Lens size sliders start, as on the Mac (20 and 120). The limits below that <see cref="Clamped"/> applies are wider (16 and 80), so a
    /// ring or lens saved by an older version still loads as it was; only the slider cannot go that small now.
    /// </summary>
    public const double SliderMinDiameter = 20, SliderMinLensLength = 120;

    /// <summary>The same settings with every value held inside the range the controls allow, so a hand-edited file cannot draw nonsense.</summary>
    public RingSettings Clamped()
    {
        var s = Clone();
        s.Diameter = Math.Clamp(Diameter, 16, 400);
        s.Thickness = Math.Clamp(Thickness, 0.5, 30);
        s.Glow = Math.Clamp(Glow, 0, 60);
        s.Fill = Math.Clamp(Fill, 0, 0.5);
        s.Opacity = Math.Clamp(Opacity, 0.1, 1);
        s.PressedScale = Math.Clamp(PressedScale, 0.3, 1);
        s.MagnifierLength = Math.Clamp(MagnifierLength, 80, 900);
        s.MagnifierScale = Math.Clamp(MagnifierScale, MinMagnification, MaxMagnification);
        return s;
    }

    public static readonly (string Name, double Value)[] GlowPresets = { ("None", 0), ("Decent", 8), ("Shiny", 14), ("Cyberpunk", 22) };
    public static readonly (string Name, double Value)[] SizePresets = { ("Tiny", 40), ("Extra small", 52), ("Small", 64), ("Regular", 78), ("Medium", 96), ("Large", 120), ("Extra large", 150) };
    public static readonly (string Name, double Value)[] WeightPresets = { ("Thin", 3), ("Bold", 6), ("Heavy", 10) };
    /// <summary>The lens size presets, in points, as the Mac has them.</summary>
    public static readonly (string Name, double Value)[] LensSizePresets = { ("Small", 200), ("Medium", 310), ("Large", 440) };
    public static readonly (string Name, double Value)[] ScalePresets = { ("1.5x", 1.5), ("2x", 2), ("3x", 3), ("4x", 4), ("10x", 8) };

    /// <summary>Whether the ring is showing, and how solid: it follows <see cref="Hide"/>. <paramref name="sinceMove"/> is the time since the pointer last moved.</summary>
    public double AlphaFor(double sinceMove) => Hide switch
    {
        HideBehavior.WhenResting => sinceMove > 0.7 ? 0 : Opacity,
        HideBehavior.WhenMoving => sinceMove > 0.25 ? Opacity : 0,
        _ => Opacity,
    };

    /// <summary>Seconds of rest between attention pulses, or null for never.</summary>
    public double? AttentionInterval => Attention switch { AttentionBehavior.Sometimes => 12, AttentionBehavior.Often => 4, _ => null };

    /// <summary>The tilt, in degrees, for a click: positive tips the right side away. The left button dips the left side and the right button the right; both together leave it flat.</summary>
    public static double Tilt(bool left, bool right, double degrees = 32) => ((right ? 1 : 0) - (left ? 1 : 0)) * degrees;
}

/// <summary>Wheel choices every mouse starts from, the top-level "sharedWheel" section. A mouse that made its own choice keeps it.</summary>
public sealed class SharedWheelSettings
{
    public ScrollDirectionPreference? ScrollDirection { get; set; }
    public SmoothScrollSettings? SmoothScroll { get; set; }
    public Momentum.MomentumSettings? Momentum { get; set; }
    public bool? MomentumOnTrackpad { get; set; }
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
    [JsonIgnore] public bool IsEmpty => ScrollDirection == null && SmoothScroll == null && Momentum == null && MomentumOnTrackpad != true && (Extra == null || Extra.Count == 0);
}
