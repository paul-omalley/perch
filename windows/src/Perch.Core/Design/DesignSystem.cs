namespace Perch.Core.Design;

// The numbers behind Perch's look, kept apart from any UI toolkit so they can be tested and so the Mac and Windows read the same values
// (docs/design-system.md). A port of the Mac's DesignSystem.swift: same values, same rules. The WPF layer builds its brushes, animations and
// type from these.

// ---- Colour and contrast (WCAG 2.x)

/// <summary>An sRGB colour, 0 to 1 per channel, with an alpha for tokens that are drawn over a surface.</summary>
public readonly record struct DesignColour(double R, double G, double B, double A = 1)
{
    /// <summary><c>0xRRGGBB</c>.</summary>
    public static DesignColour FromHex(uint hex, double a = 1) =>
        new(((hex >> 16) & 0xFF) / 255.0, ((hex >> 8) & 0xFF) / 255.0, (hex & 0xFF) / 255.0, a);

    /// <summary>This colour drawn over an opaque one.</summary>
    public DesignColour Over(DesignColour background) =>
        new(R * A + background.R * (1 - A), G * A + background.G * (1 - A), B * A + background.B * (1 - A), 1);

    /// <summary>"#RRGGBB" for a brush (alpha is not part of it).</summary>
    public string ToHex()
    {
        static int B8(double v) => (int)Math.Round(Math.Clamp(v, 0, 1) * 255);
        return $"#{B8(R):X2}{B8(G):X2}{B8(B):X2}";
    }
}

public static class Contrast
{
    /// <summary>The least contrast Perch accepts for text that carries meaning (WCAG AA, normal size).</summary>
    public const double MinimumText = 4.5;

    /// <summary>WCAG relative luminance of an opaque colour.</summary>
    public static double Luminance(DesignColour c)
    {
        static double Linear(double v) => v <= 0.03928 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
        return 0.2126 * Linear(c.R) + 0.7152 * Linear(c.G) + 0.0722 * Linear(c.B);
    }

    /// <summary>WCAG contrast ratio, 1 to 21. A colour with some transparency is first laid over <paramref name="background"/>.</summary>
    public static double Ratio(DesignColour foreground, DesignColour background)
    {
        var fg = foreground.A < 1 ? foreground.Over(background) : foreground;
        var a = Luminance(fg);
        var b = Luminance(background);
        return (Math.Max(a, b) + 0.05) / (Math.Min(a, b) + 0.05);
    }
}

public enum PaletteMode { Light, Dark }

/// <summary>A named surface text is drawn on.</summary>
public sealed record PaletteSurface(string Name, DesignColour Colour);

/// <summary>
/// The colour tokens, light and dark. Surfaces were measured on the Mac (docs/home-design.md); the text colours are chosen to hold at least
/// 4.5 to 1 on every surface in <see cref="Surfaces"/>, which a system secondary label colour does not always do in light mode.
/// </summary>
public static class PerchPalette
{
    public static readonly PaletteMode[] Modes = { PaletteMode.Light, PaletteMode.Dark };

    /// <summary>The window and the card on it, and a card under the pointer (the card with primary text at 4 percent over it).</summary>
    public static IReadOnlyList<PaletteSurface> Surfaces(PaletteMode mode) => mode == PaletteMode.Light
        ? new[]
        {
            new PaletteSurface("window", DesignColour.FromHex(0xFFFFFF)),
            new PaletteSurface("card", DesignColour.FromHex(0xF6F6F6)),
            new PaletteSurface("card hovered", new DesignColour(0, 0, 0, 0.04).Over(DesignColour.FromHex(0xF6F6F6))),
        }
        : new[]
        {
            new PaletteSurface("window", DesignColour.FromHex(0x262220)),
            new PaletteSurface("card", DesignColour.FromHex(0x2D2A28)),
            new PaletteSurface("card hovered", new DesignColour(1, 1, 1, 0.04).Over(DesignColour.FromHex(0x2D2A28))),
        };

    /// <summary>Secondary text: captions, state lines, helper text.</summary>
    public static DesignColour Secondary(PaletteMode mode) => mode == PaletteMode.Light ? DesignColour.FromHex(0x5A5A60) : DesignColour.FromHex(0xB3AFAD);
    /// <summary>Tertiary text: chevrons, the least important hints. Still readable, just quieter than secondary.</summary>
    public static DesignColour Tertiary(PaletteMode mode) => mode == PaletteMode.Light ? DesignColour.FromHex(0x66666B) : DesignColour.FromHex(0xA6A2A0);
    /// <summary>Primary text.</summary>
    public static DesignColour Primary(PaletteMode mode) => mode == PaletteMode.Light ? DesignColour.FromHex(0x1D1D1F) : DesignColour.FromHex(0xF5F3F1);
    /// <summary>A solid surface to fall back to when transparency effects are off (a material becomes this).</summary>
    public static DesignColour SolidSurface(PaletteMode mode) => mode == PaletteMode.Light ? DesignColour.FromHex(0xF2F2F2) : DesignColour.FromHex(0x2A2624);
}

// ---- Motion

public enum MotionCurve { Spring, EaseOut }

/// <summary>
/// A spring is described the way Apple does: a response (seconds to reach the target) and a damping ratio (1 is critically damped, no
/// overshoot). For an ease out, <see cref="Seconds"/> is the duration.
/// </summary>
public readonly record struct MotionSpec(MotionCurve Curve, double Seconds, double Damping = 1);

public static class PerchMotionTokens
{
    /// <summary>Any change of state: a tile lit, a group opened, a row inserted, removed or moved, a sheet's content.</summary>
    public static readonly MotionSpec State = new(MotionCurve.Spring, 0.30, 1.0);
    /// <summary>Only after a drag released with some speed: a little overshoot because the hand threw it.</summary>
    public static readonly MotionSpec Momentum = new(MotionCurve.Spring, 0.30, 0.8);
    /// <summary>Hover and the release of a press.</summary>
    public static readonly MotionSpec Quick = new(MotionCurve.EaseOut, 0.12);
    /// <summary>Moving between pages.</summary>
    public static readonly MotionSpec Page = new(MotionCurve.Spring, 0.35, 1.0);
    /// <summary>With reduced motion on, movement becomes a cross-fade this long.</summary>
    public const double ReducedFadeSeconds = 0.20;
    /// <summary>How far the old page drifts toward the leading edge while the new one slides in, as a share of the page width.</summary>
    public const double PageParallax = 0.12;
    /// <summary>How long a toast with an Undo stays.</summary>
    public const double UndoSeconds = 10.0;
    /// <summary>A working spinner shows for at least this long so it does not flicker.</summary>
    public const double MinimumWorkingSeconds = 0.25;
}

// ---- Type

/// <summary>One text style: its size, its tracking and its name. Tracking is in em (large text is tightened, small text opened a little).</summary>
public sealed record PerchTextStyle(string Name, double Size, double TrackingEm)
{
    /// <summary>The tracking in points (size times em).</summary>
    public double Tracking => Size * TrackingEm;
}

public static class PerchTypeScale
{
    /// <summary>The smallest size Perch draws text at.</summary>
    public const double MinimumSize = 12.0;

    public static readonly PerchTextStyle LargeTitle = new("largeTitle", 26, -0.02);
    public static readonly PerchTextStyle Title = new("title", 22, -0.02);
    public static readonly PerchTextStyle Title2 = new("title2", 17, -0.015);
    public static readonly PerchTextStyle Title3 = new("title3", 15, -0.01);
    public static readonly PerchTextStyle Headline = new("headline", 13, -0.01);
    public static readonly PerchTextStyle Body = new("body", 13, 0);
    public static readonly PerchTextStyle Callout = new("callout", 12, 0);
    public static readonly PerchTextStyle Subheadline = new("subheadline", 12, 0.005);
    public static readonly PerchTextStyle Footnote = new("footnote", 12, 0.01);
    public static readonly PerchTextStyle Caption = new("caption", 12, 0.01);
    public static readonly PerchTextStyle Caption2 = new("caption2", 12, 0.01);

    public static readonly IReadOnlyList<PerchTextStyle> All = new[]
    {
        LargeTitle, Title, Title2, Title3, Headline, Body, Callout, Subheadline, Footnote, Caption, Caption2,
    };
}

// ---- Navigation

/// <summary>
/// Where you were, newest last: the Back command (Alt+Left, Backspace or the mouse's back button) and the back button take the last one off.
/// Passing through the same place twice in a row records it once, and the list is capped so a long session cannot grow it without end.
/// </summary>
public sealed class NavigationBackStack<TPlace>
{
    private readonly List<TPlace> places = new();

    public NavigationBackStack(int limit = 40) { Limit = limit; }

    public int Limit { get; }
    public IReadOnlyList<TPlace> Places => places;
    public bool IsEmpty => places.Count == 0;
    public int Count => places.Count;

    /// <summary>Where Back would go (the default value when there is nowhere; check <see cref="IsEmpty"/>).</summary>
    public TPlace? Top => places.Count == 0 ? default : places[^1];

    public void Push(TPlace place)
    {
        if (places.Count > 0 && EqualityComparer<TPlace>.Default.Equals(places[^1], place)) return;
        places.Add(place);
        if (places.Count > Limit) places.RemoveRange(0, places.Count - Limit);
    }

    /// <summary>Takes the last place off. False when there is none.</summary>
    public bool TryPop(out TPlace? place)
    {
        if (places.Count == 0) { place = default; return false; }
        place = places[^1];
        places.RemoveAt(places.Count - 1);
        return true;
    }

    public void Clear() => places.Clear();
}
