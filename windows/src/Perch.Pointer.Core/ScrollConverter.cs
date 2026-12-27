namespace Perch.Pointer.Core;

/// <summary>
/// Turns ball movement into whole-pixel scroll steps, carrying the fractional part so slow rolling still scrolls (ported from
/// ScrollConverter.swift). Vertical follows dy and horizontal follows dx (right and down positive), before any inversion.
/// </summary>
public sealed class ScrollConverter
{
    private double remainderX, remainderY;
    private double travelX, travelY;
    private bool? lockedVertical;

    /// <summary>Movement (counts) before the axis lock commits to a direction.</summary>
    public const double LockDistance = 6;

    public (int Horizontal, int Vertical) Convert(double dx, double dy, ScrollSettings s)
    {
        double mx = dx, my = dy;
        if (s.LockAxis && s.Horizontal)          // with sideways off there is nothing to lock out
        {
            // The first direction moved wins and is kept until the lock is released, so a wobble cannot switch axis mid-scroll.
            if (lockedVertical == null)
            {
                travelX += Math.Abs(mx); travelY += Math.Abs(my);
                if (travelX + travelY >= LockDistance) lockedVertical = travelY >= travelX;
            }
            if (lockedVertical ?? Math.Abs(my) >= Math.Abs(mx)) mx = 0; else my = 0;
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

    public void Reset() { remainderX = 0; remainderY = 0; Unlock(); }

    /// <summary>Forget the locked direction, keeping the fractions.</summary>
    public void Unlock() { travelX = travelY = 0; lockedVertical = null; }
}
