namespace Perch.Pointer.Core;

/// <summary>
/// The still zoom's maths: which part of the snapshot of the display is showing. The picture and the display are the same size in pixels
/// (<see cref="Width"/> by <see cref="Height"/>); at <see cref="Level"/> the display shows a window of the picture that is Width / Level wide, whose top left
/// corner is (<see cref="OriginX"/>, <see cref="OriginY"/>) in picture pixels. Pure, so it is tested anywhere.
/// </summary>
public readonly record struct ZoomView(double Width, double Height, double Level, double OriginX, double OriginY)
{
    public const double MinLevel = 1, MaxLevel = 8, Step = 0.25;

    public static double ClampLevel(double level) => double.IsNaN(level) ? MinLevel : Math.Clamp(level, MinLevel, MaxLevel);

    /// <summary>One notch in or out: 25 percent of the original size, held between 1x and 8x. Two notches is two steps, and so on.</summary>
    public static double StepLevel(double level, int notches) => ClampLevel(ClampLevel(level) + notches * Step);

    /// <summary>Whole notches from a wheel turn (120 units is one notch). A small turn of a smooth wheel counts as one notch the way it points.</summary>
    public static int NotchesFromWheel(int delta) => delta == 0 ? 0 : delta > 0 ? Math.Max(1, delta / 120) : Math.Min(-1, delta / 120);

    /// <summary>The visible window's size in picture pixels.</summary>
    public double ViewWidth => Width / Level;
    public double ViewHeight => Height / Level;

    /// <summary>A view with the origin held so that the picture always covers the whole display (no edge of the picture ever shows).</summary>
    public ZoomView Clamped()
    {
        var level = ClampLevel(Level);
        var ox = Math.Clamp(double.IsNaN(OriginX) ? 0 : OriginX, 0, Math.Max(0, Width - Width / level));
        var oy = Math.Clamp(double.IsNaN(OriginY) ? 0 : OriginY, 0, Math.Max(0, Height - Height / level));
        return this with { Level = level, OriginX = ox, OriginY = oy };
    }

    /// <summary>The view at 1x: the whole picture.</summary>
    public static ZoomView Whole(double width, double height) => new(width, height, 1, 0, 0);

    /// <summary>
    /// The view for a pointer position at a level: the picture follows the pointer in proportion (the pointer at the left edge of the display shows the left
    /// edge of the picture, at the right edge the right edge), which also leaves the point under the pointer the same point of the screen as before the
    /// zoom, at every level. The pointer is in display pixels.
    /// </summary>
    public static ZoomView ForPointer(double width, double height, double level, PointD pointer)
    {
        var l = ClampLevel(level);
        var fx = width <= 0 ? 0 : Math.Clamp(pointer.X / width, 0, 1);
        var fy = height <= 0 ? 0 : Math.Clamp(pointer.Y / height, 0, 1);
        return new ZoomView(width, height, l, fx * (width - width / l), fy * (height - height / l)).Clamped();
    }

    /// <summary>The same view with the pointer moved: the picture pans with the mouse.</summary>
    public ZoomView PannedTo(PointD pointer) => ForPointer(Width, Height, Level, pointer);

    /// <summary>The picture point under a display point.</summary>
    public PointD ToPicture(PointD display) => new(OriginX + display.X / Level, OriginY + display.Y / Level);

    /// <summary>Where a picture point is on the display.</summary>
    public PointD ToDisplay(PointD picture) => new((picture.X - OriginX) * Level, (picture.Y - OriginY) * Level);

    /// <summary>
    /// A new level with the point under <paramref name="anchor"/> (a display point, the pointer) kept under it, then held so the picture still covers
    /// the display. Anchoring is exact except where holding the picture over the display forbids it (near an edge).
    /// </summary>
    public ZoomView WithLevel(double level, PointD anchor)
    {
        var l = ClampLevel(level);
        var under = ToPicture(anchor);
        return (this with { Level = l, OriginX = under.X - anchor.X / l, OriginY = under.Y - anchor.Y / l }).Clamped();
    }

    /// <summary>One or more wheel or arrow notches in (positive) or out (negative) around the anchor.</summary>
    public ZoomView Stepped(int notches, PointD anchor) => WithLevel(StepLevel(Level, notches), anchor);

    /// <summary>The source rectangle of the picture that is showing.</summary>
    public RectD Visible => new(OriginX, OriginY, ViewWidth, ViewHeight);
}

/// <summary>A short ease-out between two zoom levels (used when the setting "animate" is on). Times are in seconds from any steady clock.</summary>
public readonly record struct ZoomAnimation(double From, double To, double StartedAt, double Duration)
{
    public const double DefaultDuration = 0.14;

    public static ZoomAnimation None(double level) => new(level, level, 0, 0);
    public static ZoomAnimation Begin(double from, double to, double now, bool animate) => animate && Math.Abs(from - to) > 1e-9 ? new(from, to, now, DefaultDuration) : None(to);

    public bool Done(double now) => Duration <= 0 || now - StartedAt >= Duration;

    public double Value(double now)
    {
        if (Done(now)) return To;
        var t = Math.Clamp((now - StartedAt) / Duration, 0, 1);
        var eased = 1 - Math.Pow(1 - t, 3);
        return From + (To - From) * eased;
    }
}
