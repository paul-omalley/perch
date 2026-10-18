namespace Perch.Keyboards.Core;

/// <summary>
/// The keyboard stores a colour as hue and saturation (0 to 255 each, hue in the high byte); its brightness is a control of its own.
/// These turn that into red, green and blue for a colour picker and back.
/// </summary>
public static class ViaColor
{
    public static (byte R, byte G, byte B) ToRgb(int value, double brightness = 1)
    {
        var hue = ((value >> 8) & 0xFF) / 255.0 * 360.0;
        var sat = (value & 0xFF) / 255.0;
        return HsvToRgb(hue, sat, Math.Clamp(brightness, 0, 1));
    }

    /// <summary>The hue and saturation word for a colour. Brightness is dropped: it is set on its own control.</summary>
    public static int FromRgb(byte r, byte g, byte b)
    {
        var (h, s, _) = RgbToHsv(r, g, b);
        return (int)Math.Round(h / 360.0 * 255) << 8 | (int)Math.Round(s * 255);
    }

    public static (double H, double S, double V) RgbToHsv(byte r, byte g, byte b)
    {
        double rf = r / 255.0, gf = g / 255.0, bf = b / 255.0;
        var max = Math.Max(rf, Math.Max(gf, bf));
        var min = Math.Min(rf, Math.Min(gf, bf));
        var d = max - min;
        double h;
        if (d == 0) h = 0;
        else if (max == rf) h = 60 * (((gf - bf) / d % 6 + 6) % 6);
        else if (max == gf) h = 60 * ((bf - rf) / d + 2);
        else h = 60 * ((rf - gf) / d + 4);
        return (h, max == 0 ? 0 : d / max, max);
    }

    public static (byte R, byte G, byte B) HsvToRgb(double h, double s, double v)
    {
        h = ((h % 360) + 360) % 360;
        var c = v * s;
        var x = c * (1 - Math.Abs(h / 60 % 2 - 1));
        var m = v - c;
        (double r, double g, double b) = h switch
        {
            < 60 => (c, x, 0.0),
            < 120 => (x, c, 0.0),
            < 180 => (0.0, c, x),
            < 240 => (0.0, x, c),
            < 300 => (x, 0.0, c),
            _ => (c, 0.0, x),
        };
        return ((byte)Math.Round((r + m) * 255), (byte)Math.Round((g + m) * 255), (byte)Math.Round((b + m) * 255));
    }
}
