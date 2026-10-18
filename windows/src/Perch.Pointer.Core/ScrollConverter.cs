namespace Perch.Pointer.Core;

/// <summary>
/// Turns ball movement into whole-pixel scroll steps, carrying the fractional part so slow rolling still scrolls (ported from
/// ScrollConverter.swift). Vertical follows dy and horizontal follows dx (right and down positive), before any inversion.
/// </summary>
public sealed class ScrollConverter
{
    private double remainderX, remainderY;

    public (int Horizontal, int Vertical) Convert(double dx, double dy, ScrollSettings s)
    {
        double mx = dx, my = dy;
        if (s.LockAxis)
        {
            if (Math.Abs(my) >= Math.Abs(mx)) mx = 0; else my = 0;
        }
        if (!s.Horizontal) mx = 0;

        var speed = Math.Max(s.Speed, 0);
        var sx = mx * speed + remainderX;
        var sy = my * speed + remainderY;
        if (s.InvertHorizontal) sx = -sx;
        if (s.InvertVertical) sy = -sy;
        // A tiny nudge so exact multiples are not held back by floating point.
        var ix = (int)Math.Truncate(sx + (sx < 0 ? -1e-9 : 1e-9));
        var iy = (int)Math.Truncate(sy + (sy < 0 ? -1e-9 : 1e-9));
        // The remainder is kept in the pre-inversion frame so flipping a setting mid-scroll cannot create a jump.
        remainderX = s.InvertHorizontal ? -(sx - ix) : (sx - ix);
        remainderY = s.InvertVertical ? -(sy - iy) : (sy - iy);
        return (ix, iy);
    }

    public void Reset() { remainderX = 0; remainderY = 0; }
}
