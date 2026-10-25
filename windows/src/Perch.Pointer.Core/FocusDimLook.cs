namespace Perch.Pointer.Core;

/// <summary>How one Focus Dim layer looks: the colour layer's opacity, and whether (and how strongly) the frosted layer under it shows.</summary>
public readonly record struct DimLook(double TintOpacity, bool UsesBlur, double BlurOpacity);

/// <summary>
/// What Focus Dim does to everything but the bright windows: Dim (a colour layer), Blur (a frosted layer showing a soft blur of what is behind it), or
/// both. The Mac blurs with the window server's own radius (1 to 30). Windows has one blur strength of its own (the acrylic or blur-behind that the
/// Start menu uses), so the amount sets how much of the frosted layer shows through instead: the least is a quarter of it, the most all of it.
/// If the blur cannot be switched on (an old Windows, or Windows says no) the look falls back to dimming only. Pure, so it is tested anywhere.
/// </summary>
public static class FocusDimLook
{
    /// <summary>A blur-only layer still gets a whisper of colour (as on the Mac), so there is something for the frosted layer to sit in.</summary>
    public const double BlurOnlyTint = 0.02;

    public const double MinBlurRadius = 1, MaxBlurRadius = 30, LeastBlurShown = 0.25;

    public static string Title(this DimStyle style) => style switch { DimStyle.Dim => "Dim", DimStyle.Blur => "Blur", _ => "Dim and blur" };

    /// <summary>The blur amount as the share of the frosted layer that shows: 1 gives a quarter, 30 gives all of it.</summary>
    public static double BlurShown(double radius)
    {
        var t = (Math.Clamp(radius, MinBlurRadius, MaxBlurRadius) - MinBlurRadius) / (MaxBlurRadius - MinBlurRadius);
        return LeastBlurShown + (1 - LeastBlurShown) * t;
    }

    /// <summary>The look for a style. <paramref name="blurWorks"/> is false when Windows would not blur, which gives the dimming alone whatever the style.</summary>
    public static DimLook For(DimStyle style, double strength, double blurRadius, bool blurWorks)
    {
        if (style == DimStyle.Dim || !blurWorks) return new DimLook(strength, false, 0);
        return new DimLook(style == DimStyle.Blur ? BlurOnlyTint : strength, true, BlurShown(blurRadius));
    }

    /// <summary>Whether the style needs the frosted layer at all.</summary>
    public static bool NeedsBlur(DimStyle style) => style != DimStyle.Dim;

    /// <summary>
    /// The bright rectangles as pixel boxes inside one monitor's window (its own top left is 0, 0), clipped to it, with the empty ones left out. The
    /// frosted layer is cut with these so a bright window is never frosted.
    /// </summary>
    public static List<(int Left, int Top, int Right, int Bottom)> HolesIn(IEnumerable<(double X, double Y, double W, double H)> holes, int monitorX, int monitorY, int monitorWidth, int monitorHeight)
    {
        var list = new List<(int, int, int, int)>();
        foreach (var h in holes)
        {
            var l = (int)Math.Floor(Math.Max(h.X - monitorX, 0));
            var t = (int)Math.Floor(Math.Max(h.Y - monitorY, 0));
            var r = (int)Math.Ceiling(Math.Min(h.X + h.W - monitorX, monitorWidth));
            var b = (int)Math.Ceiling(Math.Min(h.Y + h.H - monitorY, monitorHeight));
            if (r - l >= 1 && b - t >= 1) list.Add((l, t, r, b));
        }
        return list;
    }

    /// <summary>The words under the style row, as the Mac has them for the blur amount.</summary>
    public static string BlurHelp => "Low keeps other windows readable at a glance; high turns them into soft shapes. Windows has one blur strength of its own, so this sets how much of it shows.";
}
