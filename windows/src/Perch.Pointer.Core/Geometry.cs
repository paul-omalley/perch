namespace Perch.Pointer.Core;

/// <summary>A point in screen pixels (or in any consistent unit), with fractions.</summary>
public readonly record struct PointD(double X, double Y)
{
    public static PointD operator +(PointD a, PointD b) => new(a.X + b.X, a.Y + b.Y);
    public static PointD operator -(PointD a, PointD b) => new(a.X - b.X, a.Y - b.Y);
    public double Distance(PointD other) => Math.Sqrt((X - other.X) * (X - other.X) + (Y - other.Y) * (Y - other.Y));
}

/// <summary>A rectangle in screen pixels: the top left corner and the size. The right and bottom edges are exclusive.</summary>
public readonly record struct RectD(double X, double Y, double Width, double Height)
{
    public double MinX => X;
    public double MinY => Y;
    public double MaxX => X + Width;
    public double MaxY => Y + Height;
    public PointD Centre => new(X + Width / 2, Y + Height / 2);
    public bool Contains(PointD p) => p.X >= MinX && p.X < MaxX && p.Y >= MinY && p.Y < MaxY;
}

/// <summary>A port of the Mac app's Geometry.swift, with the y axis pointing down as it does on Windows.</summary>
public static class Geometry
{
    /// <summary>
    /// Keep a point inside the union of the given frames. A point already inside any frame is returned unchanged. Otherwise it
    /// snaps to the nearest edge, stopping <paramref name="inset"/> short of the far edge.
    /// </summary>
    public static PointD Clamp(PointD p, IReadOnlyList<RectD> frames, double inset = 1)
    {
        if (frames.Count == 0) return p;
        var best = p;
        var bestDistance = double.MaxValue;
        for (var i = 0; i < frames.Count; i++)      // indexed, so a hot path allocates no enumerator
        {
            var f = frames[i];
            var c = new PointD(Math.Min(Math.Max(p.X, f.MinX), f.MaxX - inset), Math.Min(Math.Max(p.Y, f.MinY), f.MaxY - inset));
            var d = c.Distance(p);
            if (d == 0) return p;
            if (d < bestDistance) { bestDistance = d; best = c; }
        }
        return best;
    }

    /// <summary>Lens or spotlight radius in pixels. Effects are sized as a percentage of the screen height (the diameter is that share).</summary>
    public static double Radius(double percent, double screenHeight) => percent / 100 * screenHeight / 2;

    public static PointD Centre(RectD rect) => rect.Centre;

    /// <summary>The frame that holds the point, or the first one if none does (or null for an empty list).</summary>
    public static RectD? FrameContaining(PointD p, IReadOnlyList<RectD> frames)
    {
        for (var i = 0; i < frames.Count; i++) if (frames[i].Contains(p)) return frames[i];
        return frames.Count > 0 ? frames[0] : null;
    }
}
