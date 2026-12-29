namespace Perch.Core.Diagnostics;

/// <summary>
/// Decides when this process's USER or GDI handle use is worth a log line. It looks at the lifetime peak as well as the current count,
/// because a burst can be made and released between two looks. Each threshold is reported once.
/// </summary>
public sealed class HandleWatch
{
    private static readonly uint[] Thresholds = { 500, 1000, 2500, 5000, 8000 };
    private uint reported;

    /// <summary>True when the highest of these counts has passed a threshold that has not been reported yet.</summary>
    public bool Note(uint user, uint gdi, uint userPeak, uint gdiPeak)
    {
        var max = Math.Max(Math.Max(user, gdi), Math.Max(userPeak, gdiPeak));
        uint crossed = 0;
        foreach (var t in Thresholds)
            if (max >= t) crossed = t;
        if (crossed <= reported) return false;
        reported = crossed;
        return true;
    }
}
