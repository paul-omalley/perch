namespace Perch.Core.Colours;

/// <summary>
/// A colour as hue, saturation and brightness (what a picker's strip and square show), with the maths to and from red, green and blue
/// and to and from a hex string. Pure arithmetic, so it is tested without a window. Hue is 0 to 360 degrees; the rest are 0 to 1.
/// </summary>
public readonly record struct HsvColour(double H, double S, double V)
{
    /// <summary>From red, green and blue, each 0 to 1. Grey has no hue, so the hue given for it (<paramref name="keepHue"/>) is kept, which stops a picker's strip jumping to red when saturation hits zero.</summary>
    public static HsvColour FromRgb(double r, double g, double b, double keepHue = 0)
    {
        r = Clamp01(r); g = Clamp01(g); b = Clamp01(b);
        var max = Math.Max(r, Math.Max(g, b));
        var min = Math.Min(r, Math.Min(g, b));
        var d = max - min;
        var v = max;
        var s = max <= 0 ? 0 : d / max;
        double h;
        if (d <= 1e-9) h = keepHue;
        else if (max == r) h = 60 * (((g - b) / d) % 6);
        else if (max == g) h = 60 * ((b - r) / d + 2);
        else h = 60 * ((r - g) / d + 4);
        return new HsvColour(WrapHue(h), s, v);
    }

    /// <summary>Red, green and blue, each 0 to 1.</summary>
    public (double R, double G, double B) ToRgb()
    {
        var h = WrapHue(H) / 60;
        var s = Clamp01(S); var v = Clamp01(V);
        var c = v * s;
        var x = c * (1 - Math.Abs(h % 2 - 1));
        var m = v - c;
        var (r, g, b) = (int)Math.Floor(h) switch
        {
            0 => (c, x, 0.0),
            1 => (x, c, 0.0),
            2 => (0.0, c, x),
            3 => (0.0, x, c),
            4 => (x, 0.0, c),
            _ => (c, 0.0, x),
        };
        return (r + m, g + m, b + m);
    }

    /// <summary>Whole 0 to 255 steps, the way a screen shows them.</summary>
    public (byte R, byte G, byte B) ToBytes()
    {
        var (r, g, b) = ToRgb();
        return (Byte(r), Byte(g), Byte(b));
    }

    /// <summary>"#RRGGBB".</summary>
    public string ToHex()
    {
        var (r, g, b) = ToBytes();
        return $"#{r:X2}{g:X2}{b:X2}";
    }

    /// <summary>Read "#RRGGBB", "RRGGBB" or the short "#RGB" (case does not matter, spaces around it are ignored). Null when it is anything else. <paramref name="keepHue"/> is used for greys.</summary>
    public static HsvColour? FromHex(string? text, double keepHue = 0)
    {
        if (ParseHex(text) is not { } c) return null;
        return FromRgb(c.R / 255.0, c.G / 255.0, c.B / 255.0, keepHue);
    }

    /// <summary>The bytes of "#RRGGBB", "RRGGBB" or "#RGB", or null.</summary>
    public static (byte R, byte G, byte B)? ParseHex(string? text)
    {
        if (text == null) return null;
        var t = text.Trim();
        if (t.StartsWith('#')) t = t[1..];
        if (t.Length == 3) t = string.Concat(t.Select(ch => new string(ch, 2)));
        if (t.Length != 6) return null;
        foreach (var ch in t) if (!Uri.IsHexDigit(ch)) return null;
        return (Convert.ToByte(t[..2], 16), Convert.ToByte(t[2..4], 16), Convert.ToByte(t[4..], 16));
    }

    public HsvColour WithHue(double h) => this with { H = WrapHue(h) };

    /// <summary>The same colour with saturation and brightness taken from a point on the square: x across (0 to 1) is saturation, y down (0 to 1) is brightness from the top.</summary>
    public HsvColour AtSquare(double x, double y) => this with { S = Clamp01(x), V = 1 - Clamp01(y) };

    /// <summary>Where this colour sits on the square: x across and y down, each 0 to 1.</summary>
    public (double X, double Y) SquarePoint() => (Clamp01(S), 1 - Clamp01(V));

    public static double WrapHue(double h)
    {
        if (double.IsNaN(h)) return 0;
        h %= 360;
        return h < 0 ? h + 360 : h;
    }

    private static double Clamp01(double v) => double.IsNaN(v) ? 0 : Math.Clamp(v, 0, 1);
    private static byte Byte(double v) => (byte)Math.Round(Clamp01(v) * 255);
}
