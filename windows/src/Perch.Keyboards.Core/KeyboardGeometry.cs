namespace Perch.Keyboards.Core;

/// <summary>One key as it is drawn: its centre and size in pixels, and how far it is turned (degrees, about its own centre).</summary>
public sealed record KeyShape(ViaKey Key, double CenterX, double CenterY, double Width, double Height, double Angle);

/// <summary>The keys of a board laid out in a box of a given size.</summary>
public sealed class KeyboardPicture
{
    public required IReadOnlyList<KeyShape> Shapes { get; init; }
    /// <summary>Pixels per key unit.</summary>
    public double Unit { get; init; }
    public double Width { get; init; }
    public double Height { get; init; }
}

/// <summary>Where each key sits when a definition's layout is drawn: pure arithmetic, so it is tested without a screen.</summary>
public static class KeyboardGeometry
{
    /// <summary>The gap between neighbouring caps, in key units.</summary>
    public const double Gap = 0.08;

    /// <summary>
    /// Fit the keys into at most <paramref name="maxWidth"/> by <paramref name="maxHeight"/> pixels (a zero or negative height means no limit),
    /// with <paramref name="padding"/> around them. The key size is never smaller than <paramref name="minUnit"/>.
    /// </summary>
    public static KeyboardPicture Fit(IReadOnlyList<ViaKey> keys, double maxWidth, double maxHeight = 0, double padding = 8, double minUnit = 8, double maxUnit = 64)
    {
        var box = ViaDefinition.Bounds(keys);
        if (keys.Count == 0 || box.W <= 0 || box.H <= 0) return new KeyboardPicture { Shapes = Array.Empty<KeyShape>(), Unit = minUnit, Width = padding * 2, Height = padding * 2 };
        var unit = (maxWidth - padding * 2) / box.W;
        if (maxHeight > 0) unit = Math.Min(unit, (maxHeight - padding * 2) / box.H);
        unit = Math.Clamp(unit, minUnit, maxUnit);
        var shapes = keys.Select(k =>
        {
            var c = k.Center();
            return new KeyShape(k, padding + (c.X - box.X) * unit, padding + (c.Y - box.Y) * unit, Math.Max(2, (k.W - Gap) * unit), Math.Max(2, (k.H - Gap) * unit), k.R);
        }).ToList();
        return new KeyboardPicture { Shapes = shapes, Unit = unit, Width = box.W * unit + padding * 2, Height = box.H * unit + padding * 2 };
    }

    /// <summary>
    /// Keys that sit next to one another: a left half, a right half, a pod. Used to draw a case behind each group.
    /// </summary>
    public static List<List<ViaKey>> Groups(IReadOnlyList<ViaKey> keys)
    {
        var parent = Enumerable.Range(0, keys.Count).ToArray();
        int Root(int i) { while (parent[i] != i) { parent[i] = parent[parent[i]]; i = parent[i]; } return i; }
        for (var i = 0; i < keys.Count; i++)
            for (var j = i + 1; j < keys.Count; j++)
            {
                var a = keys[i].Center();
                var b = keys[j].Center();
                var reach = (keys[i].W + keys[j].W) / 2 + 0.3;
                if (Math.Sqrt((a.X - b.X) * (a.X - b.X) + (a.Y - b.Y) * (a.Y - b.Y)) < reach) parent[Root(i)] = Root(j);
            }
        return Enumerable.Range(0, keys.Count).GroupBy(Root).Select(g => g.Select(i => keys[i]).ToList()).ToList();
    }

    /// <summary>The smallest convex outline round some points (Andrew's monotone chain), counter-clockwise in screen terms. Used to draw a body plate behind each half.</summary>
    public static List<(double X, double Y)> ConvexHull(IEnumerable<(double X, double Y)> points)
    {
        var pts = points.Distinct().OrderBy(p => p.X).ThenBy(p => p.Y).ToList();
        if (pts.Count < 3) return pts;
        static double Cross((double X, double Y) o, (double X, double Y) a, (double X, double Y) b) => (a.X - o.X) * (b.Y - o.Y) - (a.Y - o.Y) * (b.X - o.X);
        var lower = new List<(double X, double Y)>();
        foreach (var p in pts)
        {
            while (lower.Count >= 2 && Cross(lower[^2], lower[^1], p) <= 0) lower.RemoveAt(lower.Count - 1);
            lower.Add(p);
        }
        var upper = new List<(double X, double Y)>();
        foreach (var p in Enumerable.Reverse(pts))
        {
            while (upper.Count >= 2 && Cross(upper[^2], upper[^1], p) <= 0) upper.RemoveAt(upper.Count - 1);
            upper.Add(p);
        }
        lower.RemoveAt(lower.Count - 1);
        upper.RemoveAt(upper.Count - 1);
        return lower.Concat(upper).ToList();
    }
}
