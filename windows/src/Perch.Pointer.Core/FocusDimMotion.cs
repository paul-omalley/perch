namespace Perch.Pointer.Core;

/// <summary>
/// The decisions behind Focus Dim moving smoothly, kept free of Windows so they are tested anywhere: whether the bright area glides or snaps, whether a
/// move crossed to another monitor, which of a monitor's rectangles actually changed (and which pooled window carries which rectangle), and how often a
/// burst of window-moved events may turn into a batch of window moves.
/// </summary>
public static class FocusDimMotion
{
    public enum Move { Snap, Glide }

    /// <summary>
    /// How the bright area gets to a new window when focus moves. It glides only when the user wants animation, the user is not dragging or sizing a
    /// window (the hole must stay on the live frame, one to one), there was a bright area before to glide from, and the new bright area is on the same
    /// monitors as the old one (a glide that ends on another monitor would sweep a half-lit frame across the seam). Everything else snaps.
    /// </summary>
    public static Move DecideMove(bool animationsOn, bool userIsMovingAWindow, bool hadBrightBefore, bool crossesMonitors) =>
        animationsOn && !userIsMovingAWindow && hadBrightBefore && !crossesMonitors ? Move.Glide : Move.Snap;

    /// <summary>Which monitors a bright rectangle touches, as a bit per monitor (the first monitor is bit 0). Up to 64 monitors.</summary>
    public static ulong MonitorsTouched((double X, double Y, double W, double H) hole, IReadOnlyList<(int X, int Y, int Width, int Height)> monitors)
    {
        ulong mask = 0;
        if (hole.W <= 0 || hole.H <= 0) return 0;
        for (var i = 0; i < monitors.Count && i < 64; i++)
        {
            var m = monitors[i];
            var overlapsX = hole.X < m.X + m.Width && hole.X + hole.W > m.X;
            var overlapsY = hole.Y < m.Y + m.Height && hole.Y + hole.H > m.Y;
            if (overlapsX && overlapsY) mask |= 1UL << i;
        }
        return mask;
    }

    /// <summary>The monitors any of these rectangles touches.</summary>
    public static ulong MonitorsTouched(IEnumerable<(double X, double Y, double W, double H)> holes, IReadOnlyList<(int X, int Y, int Width, int Height)> monitors)
    {
        ulong mask = 0;
        foreach (var h in holes) mask |= MonitorsTouched(h, monitors);
        return mask;
    }

    /// <summary>True when the bright area moved to a different set of monitors (it is on one the old one was not, or has left one). Empty sides never count.</summary>
    public static bool CrossesMonitors(IEnumerable<(double X, double Y, double W, double H)> from, IEnumerable<(double X, double Y, double W, double H)> to,
        IReadOnlyList<(int X, int Y, int Width, int Height)> monitors)
    {
        var a = MonitorsTouched(from, monitors);
        var b = MonitorsTouched(to, monitors);
        return a != 0 && b != 0 && a != b;
    }
}

/// <summary>One pooled window's change: it now covers <see cref="Rect"/> (monitor pixels), or is hidden when <see cref="Visible"/> is false.</summary>
public readonly record struct SlotChange(int Slot, bool Visible, (int Left, int Top, int Right, int Bottom) Rect, bool BecameVisible);

/// <summary>
/// Which pooled window carries which rectangle on one monitor. A new set of rectangles is matched to the windows that carried the old ones (an unchanged
/// rectangle keeps its window and is not touched; one that moved or resized keeps the window it overlapped most), so a drag moves the same few windows
/// every frame, and only the windows whose rectangle really changed are reported. Windows left over are hidden. Pure.
/// </summary>
public sealed class RectSlots
{
    private readonly List<(int Left, int Top, int Right, int Bottom)?> slots = new();

    /// <summary>How many windows the pool has (visible or hidden).</summary>
    public int Count => slots.Count;

    /// <summary>The rectangle each window carries now (null when hidden).</summary>
    public IReadOnlyList<(int Left, int Top, int Right, int Bottom)?> Current => slots;

    /// <summary>How many windows the rectangles in use need: one past the last window that carries one (windows after it are free to be spares).</summary>
    public int InUse => slots.FindLastIndex(s => s.HasValue) + 1;

    /// <summary>Forget every rectangle (all windows are hidden now) but keep the windows in the pool, so the next Focus Dim finds them ready.</summary>
    public void Reset()
    {
        for (var i = 0; i < slots.Count; i++) slots[i] = null;
    }

    /// <summary>Give the new rectangles to windows and say what changed. The pool grows when there are more rectangles than windows.</summary>
    public List<SlotChange> Update(IReadOnlyList<(int Left, int Top, int Right, int Bottom)> next)
    {
        var old = slots.ToArray();
        var assigned = new int[next.Count];
        Array.Fill(assigned, -1);
        var taken = new bool[old.Length];

        // 1. A rectangle that did not change keeps its window.
        for (var j = 0; j < next.Count; j++)
            for (var i = 0; i < old.Length; i++)
                if (!taken[i] && old[i] is { } o && o == next[j]) { assigned[j] = i; taken[i] = true; break; }

        // 2. A rectangle that moved or resized takes the window it overlaps most.
        var pairs = new List<(long Area, int Slot, int Rect)>();
        for (var j = 0; j < next.Count; j++)
        {
            if (assigned[j] >= 0) continue;
            for (var i = 0; i < old.Length; i++)
                if (!taken[i] && old[i] is { } o)
                {
                    var area = Overlap(o, next[j]);
                    if (area > 0) pairs.Add((area, i, j));
                }
        }
        foreach (var p in pairs.OrderByDescending(p => p.Area).ThenBy(p => p.Slot).ThenBy(p => p.Rect))
        {
            if (assigned[p.Rect] >= 0 || taken[p.Slot]) continue;
            assigned[p.Rect] = p.Slot; taken[p.Slot] = true;
        }

        // 3. What is left goes to the lowest free window, or a new one.
        for (var j = 0; j < next.Count; j++)
        {
            if (assigned[j] >= 0) continue;
            var free = Array.FindIndex(taken, t => !t);
            if (free < 0) { slots.Add(null); free = slots.Count - 1; Array.Resize(ref taken, slots.Count); Array.Resize(ref old, slots.Count); }
            assigned[j] = free; taken[free] = true;
        }

        var target = new (int, int, int, int)?[slots.Count];
        for (var j = 0; j < next.Count; j++) target[assigned[j]] = next[j];

        var changes = new List<SlotChange>();
        for (var i = 0; i < slots.Count; i++)
        {
            var before = i < old.Length ? old[i] : null;
            if (before == target[i]) continue;
            slots[i] = target[i];
            changes.Add(new SlotChange(i, target[i].HasValue, target[i] ?? default, target[i].HasValue && !before.HasValue));
        }
        return changes;
    }

    /// <summary>
    /// Make the pool exactly the windows in use plus <paramref name="spare"/> hidden ones after the last of them: surplus hidden windows at the end are dropped, and when
    /// the pool is short of spares it grows (the new slots are empty, so every spare is hidden). A rectangle count that goes up later (a bright window reaching a screen
    /// edge splits the dimmed area into more pieces) then takes a spare that already exists instead of a window being made in the middle of a drag. Returns the new count.
    /// </summary>
    public int Trim(int spare)
    {
        var want = InUse + Math.Max(spare, 0);
        if (slots.Count > want) slots.RemoveRange(want, slots.Count - want);
        while (slots.Count < want) slots.Add(null);
        return slots.Count;
    }

    private static long Overlap((int Left, int Top, int Right, int Bottom) a, (int Left, int Top, int Right, int Bottom) b)
    {
        long w = Math.Min(a.Right, b.Right) - Math.Max(a.Left, b.Left);
        long h = Math.Min(a.Bottom, b.Bottom) - Math.Max(a.Top, b.Top);
        return w > 0 && h > 0 ? w * h : 0;
    }
}

public enum ThrottleAction { RunNow, Schedule, AlreadyScheduled }

/// <summary>What to do with a request for an update: run it now, run it after <see cref="DelaySeconds"/>, or nothing (one is already waiting, and it will pick this request up).</summary>
public readonly record struct ThrottleDecision(ThrottleAction Action, double DelaySeconds);

/// <summary>
/// Coalesces a flood of window-moved events (a 1000 Hz mouse can raise hundreds a second) into at most one batch per interval, about a display frame.
/// The first request runs at once, so a single move is never delayed; requests inside the interval wait for its end, and a request that arrives while one is
/// already waiting joins it. Times are seconds on any steady clock. Pure.
/// </summary>
public sealed class UpdateThrottle
{
    public const double DefaultInterval = 0.008;
    private readonly double interval;
    private double lastRun = double.NegativeInfinity;
    private bool scheduled;

    public UpdateThrottle(double intervalSeconds = DefaultInterval) => interval = Math.Max(intervalSeconds, 0);

    public bool IsScheduled => scheduled;

    public ThrottleDecision Request(double now)
    {
        if (scheduled) return new ThrottleDecision(ThrottleAction.AlreadyScheduled, 0);
        var since = now - lastRun;
        if (since >= interval) { lastRun = now; return new ThrottleDecision(ThrottleAction.RunNow, 0); }
        scheduled = true;
        return new ThrottleDecision(ThrottleAction.Schedule, interval - Math.Max(since, 0));
    }

    /// <summary>The waiting update is running now.</summary>
    public void Fired(double now) { scheduled = false; lastRun = now; }

    public void Reset() { scheduled = false; lastRun = double.NegativeInfinity; }
}

/// <summary>
/// Counts what Focus Dim does while a window is moved, for the log: events received, batches of window moves made, how long they took. At most one line a
/// second, and none unless a window was really being moved (<see cref="MinBatchesToReport"/> or more batches). Pure (the caller times the batches).
/// </summary>
public sealed class BatchStats
{
    /// <summary>A second with fewer batches than this was not a window being moved (one focus change makes one), so it is not logged.</summary>
    public const int MinBatchesToReport = 3;

    private int events, batches, windows;
    private double totalMs, maxMs;
    private double since = double.NaN;

    public void Event() => events++;

    public void Batch(double milliseconds, int windowsMoved)
    {
        batches++; windows += windowsMoved; totalMs += milliseconds;
        if (milliseconds > maxMs) maxMs = milliseconds;
    }

    /// <summary>The line to log now (null when less than a second has passed since the last one, or nothing was batched), and the counters start again.</summary>
    public string? Report(double now)
    {
        if (double.IsNaN(since)) since = now;
        var span = now - since;
        if (span < 1.0) return null;
        string? line = null;
        if (batches >= MinBatchesToReport)
            line = $"Focus Dim smoothness: {batches / span:0} batches/s, average {totalMs / batches:0.00} ms, longest {maxMs:0.00} ms, {(double)windows / batches:0.0} windows moved per batch, {events / span:0} window events/s";
        events = batches = windows = 0; totalMs = maxMs = 0; since = now;
        return line;
    }
}
