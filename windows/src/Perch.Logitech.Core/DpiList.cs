namespace Perch.Logitech.Core;

/// <summary>
/// The resolutions a Logitech mouse says it supports. The mouse describes them as 16-bit numbers: a plain number is one supported
/// value, and a number whose top three bits are set is a step (the low thirteen bits) that applies up to the number after it.
/// So <c>200, E032, 1F40</c> means 200, then every 50 up to 8000. A reply is only a page of the description, so the pages are
/// joined before this reads them, and the whole description ends with a zero.
/// </summary>
public static class DpiList
{
    /// <summary>Every supported value, lowest first.</summary>
    public static List<int> Values(IReadOnlyList<ushort> words)
    {
        var list = new List<int>();
        var i = 0;
        while (i < words.Count)
        {
            int word = words[i];
            if (word == 0) break;
            if (word >> 13 == 0b111)
            {
                var step = word & 0x1FFF;
                if (step <= 0 || i + 1 >= words.Count || list.Count == 0) break;
                var last = list[^1];
                int end = words[i + 1];
                if (end > last) for (var v = last + step; v <= end; v += step) list.Add(v);
                i += 2;
            }
            else
            {
                list.Add(word);
                i++;
            }
        }
        return list;
    }

    /// <summary>The same, from the bytes of the replies, two to a number, high byte first.</summary>
    public static List<int> Values(IReadOnlyList<byte> bytes)
    {
        var words = new List<ushort>();
        for (var i = 0; i + 1 < bytes.Count; i += 2) words.Add((ushort)(bytes[i] << 8 | bytes[i + 1]));
        return Values(words);
    }

    /// <summary>A number typed into the resolution box as the closest value the device has, and whether it was exactly that (see <see cref="Perch.Core.Devices.NumberSnap"/>).</summary>
    public static (int Value, bool Exact)? Snap(string? typed, IReadOnlyList<int> list) => Perch.Core.Devices.NumberSnap.Snap(typed, list);

    /// <summary>The supported value closest to <paramref name="value"/>, or null if there are none.</summary>
    public static int? Nearest(int value, IReadOnlyList<int> list)
    {
        if (list.Count == 0) return null;
        var best = list[0];
        foreach (var v in list) if (Math.Abs(v - value) < Math.Abs(best - value)) best = v;
        return best;
    }

    /// <summary>The smallest gap between neighbouring values (the slider step), or 50 if there is nothing to compare.</summary>
    public static int SmallestStep(IReadOnlyList<int> list)
    {
        var step = int.MaxValue;
        for (var i = 1; i < list.Count; i++) step = Math.Min(step, list[i] - list[i - 1]);
        return step == int.MaxValue || step <= 0 ? 50 : step;
    }

    /// <summary>"100 to 1000 by 50, 1000 to 44000 by 100": the steps between a list of values, for the log.</summary>
    public static string DescribeSteps(IReadOnlyList<int> list)
    {
        if (list.Count <= 1) return string.Join(", ", list);
        var parts = new List<string>();
        int start = list[0], step = list[1] - list[0];
        for (var i = 1; i + 1 < list.Count; i++)
        {
            var a = list[i]; var b = list[i + 1];
            if (b - a != step) { parts.Add($"{start} to {a} by {step}"); start = a; step = b - a; }
        }
        parts.Add($"{start} to {list[^1]} by {step}");
        return string.Join(", ", parts);
    }
}
