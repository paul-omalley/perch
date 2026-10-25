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
    /// frosted layer is built around these so a bright window is never frosted (see <see cref="BlurRectsIn"/>).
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

    /// <summary>
    /// How many pixels the frosted rectangles stay back from a bright window, on the hole side only (the hole grows by this much before the rest is worked out).
    /// Zero: the frosted rectangles end exactly where the bright window starts, with no gap. Raise it to 1 only if the acrylic edge is seen to bleed over the
    /// window's border on a PC (the frost then stops a pixel short, which shows as a hair of unfrosted dimmed screen around the window instead).
    /// </summary>
    public const int BlurHoleMargin = 0;

    /// <summary>
    /// The frosted layer as rectangles: everything in one monitor except the bright windows, as non-overlapping pixel boxes inside the monitor's window
    /// (its own top left is 0, 0). Windows's blur accent frosts a window's whole rectangle and ignores a window region, so instead of cutting holes the
    /// frost is built from several windows that never cover a bright window. Null holes means nothing is dimmed, so nothing is frosted (an empty list).
    /// </summary>
    public static List<(int Left, int Top, int Right, int Bottom)> BlurRectsIn(IEnumerable<(double X, double Y, double W, double H)>? holes, int monitorX, int monitorY, int monitorWidth, int monitorHeight, int margin = BlurHoleMargin)
    {
        if (holes == null) return new();
        var boxes = HolesIn(holes, monitorX, monitorY, monitorWidth, monitorHeight);
        if (margin > 0) boxes = boxes.Select(b => (b.Left - margin, b.Top - margin, b.Right + margin, b.Bottom + margin)).ToList();
        return Complement(boxes, monitorWidth, monitorHeight);
    }

    /// <summary>
    /// The pixel boxes of a <paramref name="width"/> by <paramref name="height"/> area that no hole covers, as the fewest simple pieces a band sweep gives:
    /// the area is cut into horizontal bands at every hole edge, each band keeps the gaps between the holes that cross it, and a gap that is the same in
    /// the band above is joined to it. The boxes never overlap, never touch a hole and together fill exactly the rest. Holes are clipped to the area, and
    /// empty ones (or ones wholly outside) are ignored.
    /// </summary>
    public static List<(int Left, int Top, int Right, int Bottom)> Complement(IEnumerable<(int Left, int Top, int Right, int Bottom)> holes, int width, int height)
    {
        var result = new List<(int Left, int Top, int Right, int Bottom)>();
        if (width < 1 || height < 1) return result;
        var clipped = new List<(int Left, int Top, int Right, int Bottom)>();
        foreach (var h in holes)
        {
            var l = Math.Max(h.Left, 0); var t = Math.Max(h.Top, 0); var r = Math.Min(h.Right, width); var b = Math.Min(h.Bottom, height);
            if (r > l && b > t) clipped.Add((l, t, r, b));
        }
        var edges = new SortedSet<int> { 0, height };
        foreach (var h in clipped) { edges.Add(h.Top); edges.Add(h.Bottom); }
        var ys = edges.ToList();
        var previous = new List<int>();                    // indexes in result of the boxes that end at this band's top
        for (var i = 0; i + 1 < ys.Count; i++)
        {
            int y0 = ys[i], y1 = ys[i + 1];
            var spans = clipped.Where(h => h.Top <= y0 && h.Bottom >= y1).Select(h => (h.Left, h.Right)).OrderBy(s => s.Left).ToList();
            var gaps = new List<(int, int)>();
            var x = 0;
            foreach (var (l, r) in spans)
            {
                if (l > x) gaps.Add((x, l));
                x = Math.Max(x, r);
            }
            if (x < width) gaps.Add((x, width));
            var current = new List<int>();
            foreach (var (l, r) in gaps)
            {
                var join = previous.FindIndex(j => result[j].Left == l && result[j].Right == r);
                if (join >= 0)
                {
                    var j = previous[join];
                    result[j] = (l, result[j].Top, r, y1);
                    current.Add(j);
                }
                else
                {
                    result.Add((l, y0, r, y1));
                    current.Add(result.Count - 1);
                }
            }
            previous = current;
        }
        return result;
    }

    /// <summary>The words under the style row, as the Mac has them for the blur amount.</summary>
    public static string BlurHelp => "Low keeps other windows readable at a glance; high turns them into soft shapes. Windows has one blur strength of its own, so this sets how much of it shows.";
}
