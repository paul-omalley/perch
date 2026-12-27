using System.Text.Json;

namespace Perch.Pointer.Core;

// Cover boxes for screen shares: solid rectangles over parts of a display, kept as fractions of it. They belong to one computer (its
// screens), so they are not synced. No system calls; docs/screen-cover.md.

/// <summary>One box, in fractions (0 to 1) of its display, from the top left.</summary>
public readonly record struct CoverBox(double X, double Y, double W, double H)
{
    public const double MinSide = 0.01;

    /// <summary>Held inside the display and never too small to see or grab.</summary>
    public CoverBox Clamped()
    {
        static double Finite(double v) => double.IsFinite(v) ? v : 0;
        var w = Math.Clamp(Finite(W), MinSide, 1);
        var h = Math.Clamp(Finite(H), MinSide, 1);
        return new(Math.Clamp(Finite(X), 0, 1 - w), Math.Clamp(Finite(Y), 0, 1 - h), w, h);
    }

    /// <summary>The box between two corners of a drag.</summary>
    public static CoverBox Between(PointD a, PointD b) =>
        new CoverBox(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Abs(a.X - b.X), Math.Abs(a.Y - b.Y)).Clamped();

    public CoverBox MovedBy(double dx, double dy) => new CoverBox(X + dx, Y + dy, W, H).Clamped();
    /// <summary>The bottom right corner moved; the top left stays.</summary>
    public CoverBox ResizedBy(double dx, double dy) => new CoverBox(X, Y, Math.Min(W + dx, 1 - X), Math.Min(H + dy, 1 - Y)).Clamped();
    public bool Contains(PointD p) => p.X >= X && p.X <= X + W && p.Y >= Y && p.Y <= Y + H;
}

/// <summary>The boxes of each display this computer has had them drawn on.</summary>
public sealed class CoverLayouts
{
    private readonly Dictionary<string, List<CoverBox>> displays = new(StringComparer.Ordinal);

    public static string Key(int x, int y, int width, int height) => $"{width}x{height}@{x},{y}";

    /// <summary>
    /// The boxes for a display. When displays have been rearranged, those drawn on one of the same size still apply: better covered than not.
    /// Another connected display's boxes are never borrowed.
    /// </summary>
    public IReadOnlyList<CoverBox> For(string key, IReadOnlyCollection<string>? connected = null)
    {
        if (displays.TryGetValue(key, out var exact)) return exact;
        var size = key[..(key.IndexOf('@') + 1)];
        return displays.Where(d => d.Key.StartsWith(size, StringComparison.Ordinal) && connected?.Contains(d.Key) != true).OrderBy(d => d.Key, StringComparer.Ordinal).Select(d => d.Value).FirstOrDefault()
               ?? (IReadOnlyList<CoverBox>)Array.Empty<CoverBox>();
    }

    public void Set(string key, IEnumerable<CoverBox> boxes) => displays[key] = boxes.Select(b => b.Clamped()).ToList();

    public string ToJson() => JsonSerializer.Serialize(displays.ToDictionary(d => d.Key, d => d.Value.Select(b => new[] { b.X, b.Y, b.W, b.H })));

    /// <summary>Forgiving: anything that cannot be read is left out.</summary>
    public static CoverLayouts Parse(string? json)
    {
        var layouts = new CoverLayouts();
        try
        {
            using var doc = JsonDocument.Parse(json ?? "{}");
            if (doc.RootElement.ValueKind != JsonValueKind.Object) return layouts;
            foreach (var d in doc.RootElement.EnumerateObject())
            {
                if (d.Value.ValueKind != JsonValueKind.Array || !d.Name.Contains('@')) continue;
                var boxes = new List<CoverBox>();
                foreach (var b in d.Value.EnumerateArray())
                    if (b.ValueKind == JsonValueKind.Array && b.GetArrayLength() == 4 && b.EnumerateArray().All(n => n.ValueKind == JsonValueKind.Number))
                        boxes.Add(new CoverBox(b[0].GetDouble(), b[1].GetDouble(), b[2].GetDouble(), b[3].GetDouble()));
                layouts.Set(d.Name, boxes);
            }
        }
        catch (JsonException) { }
        return layouts;
    }
}
