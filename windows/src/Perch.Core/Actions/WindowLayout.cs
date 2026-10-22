namespace Perch.Core.Actions;

/// <summary>A rectangle in screen pixels, y growing downwards (the same as Windows and the Mac window manager use). A port of the Mac's WindowLayout geometry.</summary>
public readonly record struct LayoutRect(double X, double Y, double Width, double Height)
{
    public double MinX => X;
    public double MinY => Y;
    public double MaxX => X + Width;
    public double MaxY => Y + Height;
    public double MidX => X + Width / 2;
    public double MidY => Y + Height / 2;
    public LayoutRect OffsetBy(double dx, double dy) => new(X + dx, Y + dy, Width, Height);
}

/// <summary>Where a window goes, as the Mac's WindowLayout (Sources/RemapperCore/WindowLayout.swift): same targets for the same inputs.</summary>
public enum WindowLayout
{
    LeftHalf, RightHalf, CentreHalf, TopHalf, BottomHalf,
    TopLeft, TopRight, BottomLeft, BottomRight,
    FirstThird, CentreThird, LastThird, FirstTwoThirds, CentreTwoThirds, LastTwoThirds,
    Maximise, AlmostMaximise, MaximiseHeight, Centre,
    MakeSmaller, MakeLarger, MoveLeft, MoveRight, MoveUp, MoveDown,
    NextDisplay, PreviousDisplay, RestoreWindow,
}

public static class WindowLayouts
{
    /// <summary>The catalogue ids Windows does with a layout of its own (the rest of the window actions are keys: Win+arrows).</summary>
    public static readonly IReadOnlyDictionary<string, WindowLayout> ByActionId = new Dictionary<string, WindowLayout>
    {
        ["firstTwoThirds"] = WindowLayout.FirstTwoThirds, ["lastThird"] = WindowLayout.LastThird, ["centreHalf"] = WindowLayout.CentreHalf,
        ["topLeft"] = WindowLayout.TopLeft, ["topRight"] = WindowLayout.TopRight, ["bottomLeft"] = WindowLayout.BottomLeft, ["bottomRight"] = WindowLayout.BottomRight,
        ["firstThird"] = WindowLayout.FirstThird, ["centreThird"] = WindowLayout.CentreThird,
        ["centreTwoThirds"] = WindowLayout.CentreTwoThirds, ["lastTwoThirds"] = WindowLayout.LastTwoThirds,
        ["almostMaximise"] = WindowLayout.AlmostMaximise, ["maximiseHeight"] = WindowLayout.MaximiseHeight, ["restoreWindow"] = WindowLayout.RestoreWindow,
        ["makeSmaller"] = WindowLayout.MakeSmaller, ["makeLarger"] = WindowLayout.MakeLarger,
        ["moveLeft"] = WindowLayout.MoveLeft, ["moveRight"] = WindowLayout.MoveRight, ["moveUp"] = WindowLayout.MoveUp, ["moveDown"] = WindowLayout.MoveDown,
        ["previousDisplay"] = WindowLayout.PreviousDisplay,
    };

    /// <summary>The first two thirds of the area, from its left edge.</summary>
    public static LayoutRect FirstTwoThirds(LayoutRect area) => new(area.MinX, area.MinY, area.Width * 2 / 3, area.Height);

    /// <summary>The last third: it starts where the first two thirds end, so the two never leave a gap or overlap.</summary>
    public static LayoutRect LastThird(LayoutRect area)
    {
        var boundary = area.MinX + area.Width * 2 / 3;
        return new LayoutRect(boundary, area.MinY, area.MaxX - boundary, area.Height);
    }

    /// <summary>The window's new frame, or null for a layout that is not a fixed place (display moves and restore). <paramref name="area"/> is the display's usable area.</summary>
    public static LayoutRect? Target(WindowLayout layout, LayoutRect area, LayoutRect current)
    {
        LayoutRect Tile(double x, double y, double w, double h) => new(area.MinX + x * area.Width, area.MinY + y * area.Height, w * area.Width, h * area.Height);
        LayoutRect Centred(double w, double h)
        {
            var width = Math.Min(w, area.Width); var height = Math.Min(h, area.Height);
            return new LayoutRect(area.MidX - width / 2, area.MidY - height / 2, width, height);
        }
        LayoutRect Bounded(LayoutRect r)
        {
            var w = Math.Min(r.Width, area.Width); var h = Math.Min(r.Height, area.Height);
            return new LayoutRect(Math.Max(area.MinX, Math.Min(r.MinX, area.MaxX - w)), Math.Max(area.MinY, Math.Min(r.MinY, area.MaxY - h)), w, h);
        }
        switch (layout)
        {
            case WindowLayout.LeftHalf: return Tile(0, 0, 0.5, 1);
            case WindowLayout.RightHalf: return Tile(0.5, 0, 0.5, 1);
            case WindowLayout.CentreHalf: return Tile(0.25, 0, 0.5, 1);
            case WindowLayout.TopHalf: return Tile(0, 0, 1, 0.5);
            case WindowLayout.BottomHalf: return Tile(0, 0.5, 1, 0.5);
            case WindowLayout.TopLeft: return Tile(0, 0, 0.5, 0.5);
            case WindowLayout.TopRight: return Tile(0.5, 0, 0.5, 0.5);
            case WindowLayout.BottomLeft: return Tile(0, 0.5, 0.5, 0.5);
            case WindowLayout.BottomRight: return Tile(0.5, 0.5, 0.5, 0.5);
            case WindowLayout.FirstThird: return Tile(0, 0, 1.0 / 3, 1);
            case WindowLayout.CentreThird: return Tile(1.0 / 3, 0, 1.0 / 3, 1);
            case WindowLayout.LastThird: return LastThird(area);
            case WindowLayout.FirstTwoThirds: return FirstTwoThirds(area);
            case WindowLayout.CentreTwoThirds: return Tile(1.0 / 6, 0, 2.0 / 3, 1);
            case WindowLayout.LastTwoThirds: return Tile(1.0 / 3, 0, 2.0 / 3, 1);
            case WindowLayout.Maximise: return area;
            case WindowLayout.AlmostMaximise: return Centred(area.Width * 0.95, area.Height * 0.95);
            case WindowLayout.MaximiseHeight: return Bounded(new LayoutRect(current.MinX, area.MinY, current.Width, area.Height));
            case WindowLayout.Centre: return Centred(current.Width, current.Height);
            case WindowLayout.MakeSmaller:
            case WindowLayout.MakeLarger:
            {
                var direction = layout == WindowLayout.MakeLarger ? 1.0 : -1.0;
                var w = Math.Max(160, current.Width + direction * area.Width * 0.05);
                var h = Math.Max(100, current.Height + direction * area.Height * 0.05);
                return Bounded(new LayoutRect(current.MidX - w / 2, current.MidY - h / 2, w, h));
            }
            case WindowLayout.MoveLeft: return Bounded(current.OffsetBy(-area.Width * 0.05, 0));
            case WindowLayout.MoveRight: return Bounded(current.OffsetBy(area.Width * 0.05, 0));
            case WindowLayout.MoveUp: return Bounded(current.OffsetBy(0, -area.Height * 0.05));
            case WindowLayout.MoveDown: return Bounded(current.OffsetBy(0, area.Height * 0.05));
            default: return null;                                    // next and previous display, restore
        }
    }

    /// <summary>The same place and share of the screen on another display: used by the next and previous display moves.</summary>
    public static LayoutRect MoveToArea(LayoutRect current, LayoutRect from, LayoutRect to)
    {
        var rx = (current.MinX - from.MinX) / from.Width; var ry = (current.MinY - from.MinY) / from.Height;
        return new LayoutRect(to.MinX + rx * to.Width, to.MinY + ry * to.Height, current.Width / from.Width * to.Width, current.Height / from.Height * to.Height);
    }

    /// <summary>Two frames within two pixels of each other: the window has not been moved by hand since the last layout action.</summary>
    public static bool ApproximatelyEqual(LayoutRect a, LayoutRect b) =>
        Math.Abs(a.MinX - b.MinX) < 2 && Math.Abs(a.MinY - b.MinY) < 2 && Math.Abs(a.Width - b.Width) < 2 && Math.Abs(a.Height - b.Height) < 2;

    /// <summary>The frame to give the window so its <em>visible</em> edges land on <paramref name="visible"/>: a window's outer frame carries invisible resize borders (about 7 px each side on Windows 10 and 11).</summary>
    public static LayoutRect OuterFor(LayoutRect visible, LayoutRect outerNow, LayoutRect visibleNow)
    {
        var left = visibleNow.MinX - outerNow.MinX; var top = visibleNow.MinY - outerNow.MinY;
        var right = outerNow.MaxX - visibleNow.MaxX; var bottom = outerNow.MaxY - visibleNow.MaxY;
        return new LayoutRect(visible.MinX - left, visible.MinY - top, visible.Width + left + right, visible.Height + top + bottom);
    }

    /// <summary>The index of the display after (or before) this one in left-to-right, top-to-bottom order, wrapping round.</summary>
    public static int NextDisplayIndex(int index, int count, bool forward) => (index + (forward ? 1 : -1) + count) % count;
}
