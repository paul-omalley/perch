namespace Perch.Core.Devices;

/// <summary>
/// A number someone typed into a resolution box ("1600", "1,600", "800 dpi") as the closest value the device really has.
/// The same rule as the Mac app's <c>DPIList.snap</c>; pure, so it is tested.
/// </summary>
public static class NumberSnap
{
    /// <summary>
    /// The value from <paramref name="list"/> closest to the number in <paramref name="typed"/> (only the digits count), and whether it was exactly that.
    /// Null when there is no number in the text or the device has no list. A tie goes to the first (lower, in a rising list) value.
    /// </summary>
    public static (int Value, bool Exact)? Snap(string? typed, IReadOnlyList<int> list)
    {
        if (string.IsNullOrEmpty(typed) || list.Count == 0) return null;
        var digits = new string(typed.Where(char.IsDigit).ToArray());
        if (digits.Length == 0 || digits.Length > 9) return null;
        if (!int.TryParse(digits, out var wanted)) return null;
        var best = list[0];
        foreach (var v in list) if (Math.Abs(v - wanted) < Math.Abs(best - wanted)) best = v;
        return (best, best == wanted);
    }
}
