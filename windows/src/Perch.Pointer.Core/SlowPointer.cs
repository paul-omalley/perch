namespace Perch.Pointer.Core;

/// <summary>The result of one slowed move.</summary>
public readonly record struct SlowResult(PointD Target, int X, int Y, bool Resynced);

/// <summary>
/// The maths behind slow pointer ("sniper") mode, ported from SlowPointer.swift for Windows.
///
/// On Windows the low-level mouse hook reports the position the pointer is about to move to, as whole pixels. If the hook swallows
/// the move, the real cursor stays where it was, so the next report is measured from that same spot. We therefore take the change
/// as the reported position minus the real cursor position, scale it, and add it to our own virtual cursor kept in floating point.
/// The fractional part lives in that virtual position, so slow movement never stalls (no dead zone). The caller then puts the real
/// cursor on the rounded virtual position with SetCursorPos.
///
/// If something else moves the real cursor (another mouse, a program), the cursor is no longer where we last put it, and the
/// virtual position is resynced to it before the next move is scaled.
/// </summary>
public sealed class SlowPointer
{
    /// <summary>Where we believe the cursor is, in virtual desktop pixels.</summary>
    public PointD? Position { get; private set; }
    private (int X, int Y)? lastPosted;

    public bool IsActive => Position != null;

    public void Begin(PointD at)
    {
        Position = at;
        lastPosted = ((int)Math.Round(at.X), (int)Math.Round(at.Y));
    }

    public void End()
    {
        Position = null;
        lastPosted = null;
    }

    /// <summary>
    /// A move the system reported at (<paramref name="eventX"/>, <paramref name="eventY"/>) while the real cursor was at
    /// (<paramref name="cursorX"/>, <paramref name="cursorY"/>). Returns where to put the cursor.
    /// </summary>
    public SlowResult Apply(int eventX, int eventY, int cursorX, int cursorY, double factor, IReadOnlyList<RectD> bounds)
    {
        var cursor = new PointD(cursorX, cursorY);
        var resynced = false;
        if (Position == null) { Position = cursor; resynced = true; }
        else if (lastPosted is { } lp && (cursorX != lp.X || cursorY != lp.Y)) { Position = cursor; resynced = true; }

        // Factor 0 parks the pointer: every move is replaced by one to the same spot.
        var f = Math.Min(Math.Max(factor, 0), 1);
        var next = new PointD(Position!.Value.X + (eventX - cursorX) * f, Position.Value.Y + (eventY - cursorY) * f);
        var target = Geometry.Clamp(next, bounds);
        Position = target;
        var x = (int)Math.Round(target.X);
        var y = (int)Math.Round(target.Y);
        lastPosted = (x, y);
        return new SlowResult(target, x, y, resynced);
    }
}
