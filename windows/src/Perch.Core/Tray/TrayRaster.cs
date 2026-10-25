namespace Perch.Core.Tray;

/// <summary>A rectangle in pixels (fractions allowed).</summary>
public readonly record struct RectF(double X, double Y, double W, double H)
{
    public double Right => X + W;
    public double Bottom => Y + H;
    public RectF Inset(double d) => new(X + d, Y + d, W - 2 * d, H - 2 * d);
}

/// <summary>
/// A picture with premultiplied red, green, blue and alpha, each 0 to 1. The tray icon is drawn into one of these by plain arithmetic (no GDI+),
/// so every size is drawn the same way and the drawing can be checked by tests and looked at without a Windows PC.
/// </summary>
public sealed class Pixmap
{
    public int Width { get; }
    public int Height { get; }
    /// <summary>Premultiplied RGBA, four floats a pixel, rows from the top.</summary>
    public float[] Data { get; }

    public Pixmap(int width, int height)
    {
        Width = width; Height = height;
        Data = new float[width * height * 4];
    }

    /// <summary>From 8-bit BGRA with straight (not premultiplied) alpha, the layout of a Windows bitmap.</summary>
    public static Pixmap FromStraightBgra(byte[] bgra, int width, int height, int stride)
    {
        var p = new Pixmap(width, height);
        for (var y = 0; y < height; y++)
            for (var x = 0; x < width; x++)
            {
                var s = y * stride + x * 4; var d = (y * width + x) * 4;
                var a = bgra[s + 3] / 255f;
                p.Data[d] = bgra[s + 2] / 255f * a; p.Data[d + 1] = bgra[s + 1] / 255f * a; p.Data[d + 2] = bgra[s] / 255f * a; p.Data[d + 3] = a;
            }
        return p;
    }

    /// <summary>8-bit BGRA with straight alpha, top row first, as a Windows bitmap or icon wants it.</summary>
    public byte[] ToStraightBgra()
    {
        var o = new byte[Width * Height * 4];
        for (var i = 0; i < Width * Height; i++)
        {
            var a = Data[i * 4 + 3];
            float r = 0, g = 0, b = 0;
            if (a > 0.0001f) { r = Data[i * 4] / a; g = Data[i * 4 + 1] / a; b = Data[i * 4 + 2] / a; }
            o[i * 4] = To8(b); o[i * 4 + 1] = To8(g); o[i * 4 + 2] = To8(r); o[i * 4 + 3] = To8(a);
        }
        return o;
    }

    /// <summary>8-bit BGRA with premultiplied alpha (what a WPF Pbgra32 image wants).</summary>
    public byte[] ToPremultipliedBgra()
    {
        var o = new byte[Width * Height * 4];
        for (var i = 0; i < Width * Height; i++)
        {
            o[i * 4] = To8(Data[i * 4 + 2]); o[i * 4 + 1] = To8(Data[i * 4 + 1]); o[i * 4 + 2] = To8(Data[i * 4]); o[i * 4 + 3] = To8(Data[i * 4 + 3]);
        }
        return o;
    }

    private static byte To8(float v) => (byte)Math.Clamp((int)MathF.Round(v * 255f), 0, 255);

    public float AlphaAt(int x, int y) => Data[(y * Width + x) * 4 + 3];

    /// <summary>The picture's alpha as a mask.</summary>
    public Mask AlphaMask()
    {
        var m = new Mask(Width, Height);
        for (var i = 0; i < Width * Height; i++) m.Coverage[i] = Data[i * 4 + 3];
        return m;
    }

    /// <summary>Lays <paramref name="top"/> over this picture (same size).</summary>
    public void SourceOver(Pixmap top)
    {
        for (var i = 0; i < Width * Height; i++)
        {
            var k = 1 - top.Data[i * 4 + 3];
            for (var c = 0; c < 4; c++) Data[i * 4 + c] = top.Data[i * 4 + c] + Data[i * 4 + c] * k;
        }
    }

    /// <summary>Rubs out this picture wherever the mask covers it (a hole, or a clear ring).</summary>
    public void Erase(Mask mask)
    {
        for (var i = 0; i < Width * Height; i++)
        {
            var k = 1 - mask.Coverage[i];
            for (var c = 0; c < 4; c++) Data[i * 4 + c] *= k;
        }
    }

    /// <summary>A layer of one colour wherever the mask covers it.</summary>
    public static Pixmap Solid(Mask mask, Rgb ink)
    {
        var p = new Pixmap(mask.Width, mask.Height);
        float r = ink.R / 255f, g = ink.G / 255f, b = ink.B / 255f;
        for (var i = 0; i < mask.Width * mask.Height; i++)
        {
            var a = mask.Coverage[i];
            p.Data[i * 4] = r * a; p.Data[i * 4 + 1] = g * a; p.Data[i * 4 + 2] = b * a; p.Data[i * 4 + 3] = a;
        }
        return p;
    }

    /// <summary>
    /// Draws <paramref name="source"/> into <paramref name="dest"/> of a new layer the size of this one, averaging every source pixel a destination
    /// pixel covers (a box filter, so a 256 pixel master comes down to 16 pixels without shimmer). With a <paramref name="tint"/> only the source's
    /// alpha is used, drawn in that colour.
    /// </summary>
    public static Pixmap Scaled(Pixmap source, RectF dest, int width, int height, Rgb? tint = null)
    {
        var layer = new Pixmap(width, height);
        if (dest.W <= 0 || dest.H <= 0) return layer;
        double sx = source.Width / dest.W, sy = source.Height / dest.H;
        var x0 = Math.Max(0, (int)Math.Floor(dest.X)); var x1 = Math.Min(width, (int)Math.Ceiling(dest.Right));
        var y0 = Math.Max(0, (int)Math.Floor(dest.Y)); var y1 = Math.Min(height, (int)Math.Ceiling(dest.Bottom));
        for (var y = y0; y < y1; y++)
            for (var x = x0; x < x1; x++)
            {
                // The part of this pixel that the destination rectangle covers, and the source area behind it.
                double ax = Math.Max(x, dest.X), bx = Math.Min(x + 1, dest.Right), ay = Math.Max(y, dest.Y), by = Math.Min(y + 1, dest.Bottom);
                if (bx <= ax || by <= ay) continue;
                var cover = (bx - ax) * (by - ay);
                double u0 = (ax - dest.X) * sx, u1 = (bx - dest.X) * sx, v0 = (ay - dest.Y) * sy, v1 = (by - dest.Y) * sy;
                double r = 0, g = 0, b = 0, a = 0, total = 0;
                for (var j = (int)Math.Floor(v0); j < Math.Min(source.Height, Math.Ceiling(v1)); j++)
                {
                    var wy = Math.Min(j + 1, v1) - Math.Max(j, v0);
                    if (wy <= 0) continue;
                    for (var i = (int)Math.Floor(u0); i < Math.Min(source.Width, Math.Ceiling(u1)); i++)
                    {
                        var wx = Math.Min(i + 1, u1) - Math.Max(i, u0);
                        if (wx <= 0) continue;
                        var w = wx * wy; var s = (j * source.Width + i) * 4;
                        r += source.Data[s] * w; g += source.Data[s + 1] * w; b += source.Data[s + 2] * w; a += source.Data[s + 3] * w; total += w;
                    }
                }
                if (total <= 0) continue;
                var d = (y * width + x) * 4;
                var k = cover / total;
                if (tint is { } t)
                {
                    var alpha = (float)(a * k);
                    layer.Data[d] = t.R / 255f * alpha; layer.Data[d + 1] = t.G / 255f * alpha; layer.Data[d + 2] = t.B / 255f * alpha; layer.Data[d + 3] = alpha;
                }
                else
                {
                    layer.Data[d] = (float)(r * k); layer.Data[d + 1] = (float)(g * k); layer.Data[d + 2] = (float)(b * k); layer.Data[d + 3] = (float)(a * k);
                }
            }
        return layer;
    }
}

/// <summary>How much of each pixel a shape covers, 0 to 1.</summary>
public sealed class Mask
{
    public int Width { get; }
    public int Height { get; }
    public float[] Coverage { get; }

    public Mask(int width, int height) { Width = width; Height = height; Coverage = new float[width * height]; }

    /// <summary>Samples the shape on a grid inside every pixel, so its edges are anti-aliased.</summary>
    public static Mask Of(int width, int height, Func<double, double, bool> inside, int samples = 6)
    {
        var m = new Mask(width, height);
        var inv = 1.0 / samples;
        for (var y = 0; y < height; y++)
            for (var x = 0; x < width; x++)
            {
                var hit = 0;
                for (var j = 0; j < samples; j++)
                    for (var i = 0; i < samples; i++)
                        if (inside(x + (i + 0.5) * inv, y + (j + 0.5) * inv)) hit++;
                m.Coverage[y * width + x] = (float)(hit * inv * inv);
            }
        return m;
    }

    /// <summary>This shape with <paramref name="hole"/> cut out of it.</summary>
    public Mask Minus(Mask hole)
    {
        var m = new Mask(Width, Height);
        for (var i = 0; i < Coverage.Length; i++) m.Coverage[i] = Coverage[i] * (1 - hole.Coverage[i]);
        return m;
    }

    /// <summary>Both shapes together.</summary>
    public Mask Plus(Mask other)
    {
        var m = new Mask(Width, Height);
        for (var i = 0; i < Coverage.Length; i++) m.Coverage[i] = Math.Min(1f, Coverage[i] + other.Coverage[i] * (1 - Coverage[i]));
        return m;
    }
}

/// <summary>Shapes as "is this point inside" tests, in pixels, for <see cref="Mask.Of"/>.</summary>
public static class Shape
{
    public static Func<double, double, bool> Ellipse(double cx, double cy, double rx, double ry) =>
        (x, y) => { var dx = (x - cx) / rx; var dy = (y - cy) / ry; return dx * dx + dy * dy <= 1; };

    public static Func<double, double, bool> RoundedRect(RectF r, double radius)
    {
        radius = Math.Min(radius, Math.Min(r.W, r.H) / 2);
        return (x, y) =>
        {
            if (x < r.X || x > r.Right || y < r.Y || y > r.Bottom) return false;
            var cx = Math.Clamp(x, r.X + radius, r.Right - radius); var cy = Math.Clamp(y, r.Y + radius, r.Bottom - radius);
            var dx = x - cx; var dy = y - cy;
            return dx * dx + dy * dy <= radius * radius;
        };
    }

    /// <summary>A rounded rectangle with a different radius on the top corners and on the bottom ones.</summary>
    public static Func<double, double, bool> RoundedRect(RectF r, double top, double bottom)
    {
        top = Math.Min(top, Math.Min(r.W, r.H) / 2); bottom = Math.Min(bottom, Math.Min(r.W, r.H) / 2);
        return (x, y) =>
        {
            if (x < r.X || x > r.Right || y < r.Y || y > r.Bottom) return false;
            var radius = y < r.Y + r.H / 2 ? top : bottom;
            var cx = Math.Clamp(x, r.X + radius, r.Right - radius);
            var cy = y < r.Y + r.H / 2 ? Math.Max(y, r.Y + radius) : Math.Min(y, r.Bottom - radius);
            var dx = x - cx; var dy = y - cy;
            return dx * dx + dy * dy <= radius * radius;
        };
    }

    /// <summary>A polygon (even-odd).</summary>
    public static Func<double, double, bool> Polygon(IReadOnlyList<(double X, double Y)> pts) => (x, y) =>
    {
        var inside = false;
        for (int i = 0, j = pts.Count - 1; i < pts.Count; j = i++)
        {
            var (xi, yi) = pts[i]; var (xj, yj) = pts[j];
            if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) inside = !inside;
        }
        return inside;
    };

    /// <summary>A line of the given width with round ends along a polyline.</summary>
    public static Func<double, double, bool> Stroke(IReadOnlyList<(double X, double Y)> pts, double width)
    {
        var half = width / 2; var h2 = half * half;
        return (x, y) =>
        {
            for (var i = 0; i + 1 < pts.Count; i++)
            {
                var (ax, ay) = pts[i]; var (bx, by) = pts[i + 1];
                double dx = bx - ax, dy = by - ay; var len2 = dx * dx + dy * dy;
                var t = len2 <= 0 ? 0 : Math.Clamp(((x - ax) * dx + (y - ay) * dy) / len2, 0, 1);
                double px = ax + t * dx - x, py = ay + t * dy - y;
                if (px * px + py * py <= h2) return true;
            }
            return false;
        };
    }

    /// <summary>Points along a cubic Bezier curve.</summary>
    public static List<(double X, double Y)> Curve((double X, double Y) p0, (double X, double Y) p1, (double X, double Y) p2, (double X, double Y) p3, int steps = 16)
    {
        var pts = new List<(double X, double Y)>(steps + 1);
        for (var i = 0; i <= steps; i++)
        {
            var t = i / (double)steps; var u = 1 - t;
            pts.Add((u * u * u * p0.X + 3 * u * u * t * p1.X + 3 * u * t * t * p2.X + t * t * t * p3.X,
                     u * u * u * p0.Y + 3 * u * u * t * p1.Y + 3 * u * t * t * p2.Y + t * t * t * p3.Y));
        }
        return pts;
    }
}
