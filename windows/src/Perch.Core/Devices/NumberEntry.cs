using System.Globalization;

namespace Perch.Core.Devices;

/// <summary>
/// A number typed beside a slider ("95", "1,600 dpi", "0,5 s", "50 %") turned into a value the slider can hold. Pure, so it is tested.
/// The Mac app has the same rules in Swift (<c>NumberEntry</c>) and the two must stay identical, notes included:
/// "Limited to &lt;max or min&gt;" and "Rounded to &lt;value&gt;".
/// </summary>
public static class NumberEntry
{
    // Longest first, so "ms" is taken before "s" and "seconds" before "s".
    private static readonly string[] Units =
    {
        "seconds", "second", "minutes", "counts", "count", "secs", "mins", "dpi", "cpi", "sec", "min", "pts", "pt", "px", "ms", "mm", "%", "x", "×", "s",
    };

    /// <summary>
    /// The number in what was typed, or null when there is none (empty, or something else). Spaces are ignored; a trailing unit or percent sign is
    /// ignored and not converted (s, ms, pt, px, x, dpi, %, and a few like them); a thousands comma is dropped ("1,600" is 1600, because exactly
    /// three digits follow a lone comma); a decimal point or a decimal comma is accepted ("0.5", "0,5", "12,5", "1.600,5"); a leading sign is kept.
    /// </summary>
    public static double? Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var s = new string(text.Where(c => !char.IsWhiteSpace(c)).ToArray()).ToLowerInvariant().Replace('−', '-');
        for (var pass = 0; pass < 2; pass++)
        {
            var stripped = false;
            foreach (var unit in Units)
            {
                if (!s.EndsWith(unit, StringComparison.Ordinal)) continue;
                var rest = s[..^unit.Length];
                if (rest.Length == 0 || !(char.IsDigit(rest[^1]) || rest[^1] == '.' || rest[^1] == ',')) continue;
                s = rest; stripped = true; break;
            }
            if (!stripped) break;
        }
        var negative = false;
        if (s.StartsWith('-')) { negative = true; s = s[1..]; }
        else if (s.StartsWith('+')) s = s[1..];
        if (s.Length == 0 || !s.Any(char.IsDigit) || s.Any(c => !char.IsDigit(c) && c != '.' && c != ',')) return null;

        var plain = Separators(s);
        if (plain is null) return null;
        if (!double.TryParse(plain, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var value) || double.IsNaN(value) || double.IsInfinity(value)) return null;
        if (negative) value = -value;
        return value == 0 ? 0 : value;                                              // never -0
    }

    /// <summary>The digits with a '.' for the decimal point, or null when the commas and dots do not make sense together.</summary>
    private static string? Separators(string s)
    {
        var dots = s.Count(c => c == '.');
        var commas = s.Count(c => c == ',');
        if (dots == 0 && commas == 0) return s;
        if (dots > 0 && commas > 0)
        {
            // Both: the one that comes last is the decimal mark and may appear once; the other is a thousands mark.
            var decimalMark = s.LastIndexOf('.') > s.LastIndexOf(',') ? '.' : ',';
            var thousands = decimalMark == '.' ? ',' : '.';
            if (s.Count(c => c == decimalMark) != 1) return null;
            var at = s.IndexOf(decimalMark);
            if (s[..at].Contains(decimalMark) || s[(at + 1)..].Contains(thousands)) return null;
            var whole = Group(s[..at], thousands);
            return whole is null ? null : whole + "." + s[(at + 1)..];
        }
        var mark = dots > 0 ? '.' : ',';
        var count = Math.Max(dots, commas);
        var parts = s.Split(mark);
        if (count == 1)
        {
            var (a, b) = (parts[0], parts[1]);
            // A lone comma followed by exactly three digits after one to three (not starting 0) is a thousands comma; anything else is a decimal mark.
            var thousand = mark == ',' && b.Length == 3 && a.Length is >= 1 and <= 3 && a[0] != '0';
            return thousand ? a + b : (a.Length == 0 ? "0" : a) + "." + b;
        }
        return Group(s, mark);                                                      // several: they are all thousands marks ("1,000,000", "1.600.000")
    }

    /// <summary>Digits grouped in threes by <paramref name="mark"/> ("1,600,000") joined up, or null when the groups are wrong.</summary>
    private static string? Group(string s, char mark)
    {
        var parts = s.Split(mark);
        if (parts[0].Length is < 1 or > 3) return null;
        for (var i = 1; i < parts.Length; i++) if (parts[i].Length != 3) return null;
        return string.Concat(parts);
    }

    /// <summary>
    /// A typed number as the slider will hold it: kept inside <paramref name="min"/> to <paramref name="max"/> and, when <paramref name="step"/> is
    /// above zero, moved to the nearest multiple of the step counted from <paramref name="min"/> (a tie goes up; one that would pass the top goes
    /// down a step). The note says what happened: "Limited to 95" when it was out of range, otherwise "Rounded to 0.5" when the step moved it,
    /// and null when it was taken exactly as typed.
    /// </summary>
    public static (double Value, string? Note) Apply(double typed, double min, double max, double step)
    {
        if (max < min) (min, max) = (max, min);
        if (double.IsNaN(typed)) return (min, null);
        var tol = 1e-9 * Math.Max(1, Math.Abs(typed));
        var value = typed;
        var limited = false;
        if (value < min - tol) { value = min; limited = true; }
        else if (value > max + tol) { value = max; limited = true; }
        value = Math.Clamp(value, min, max);

        if (step > 0)
        {
            var steps = Math.Round(Math.Round((value - min) / step, 9), MidpointRounding.AwayFromZero);
            var snapped = min + steps * step;
            while (snapped > max + tol && snapped - step >= min - tol) snapped -= step;
            var places = Math.Min(9, Math.Max(Places(step), Places(min)));
            value = Math.Clamp(Math.Round(snapped, places), min, max);
        }

        if (limited) return (value, "Limited to " + Format(value));
        if (step > 0 && Math.Abs(value - typed) > tol) return (value, "Rounded to " + Format(value));
        return (value, null);
    }

    /// <summary>What was typed, taken the whole way: parsed, limited and rounded. Null when there was no number in it (the field just goes back).</summary>
    public static (double Value, string? Note)? Resolve(string? text, double min, double max, double step) =>
        Parse(text) is { } typed ? Apply(typed, min, max, step) : null;

    /// <summary>A value for a note or an edit box: no trailing zeros, at most six decimals, a dot for the decimal mark ("95", "0.5", "-0.25").</summary>
    public static string Format(double value)
    {
        var s = Math.Round(value, 6).ToString("0.######", CultureInfo.InvariantCulture);
        return s == "-0" ? "0" : s;
    }

    private static int Places(double x)
    {
        var s = Math.Round(Math.Abs(x), 9).ToString("0.#########", CultureInfo.InvariantCulture);
        var dot = s.IndexOf('.');
        return dot < 0 ? 0 : s.Length - dot - 1;
    }
}
