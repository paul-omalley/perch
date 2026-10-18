using System.Collections.Concurrent;
using System.Globalization;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>What became of one wheel event, for the Scroll test card.</summary>
public enum WheelNote
{
    /// <summary>Taken over and glided.</summary>
    Smoothed,
    /// <summary>Taken over and reversed (the wheel direction choice).</summary>
    Flipped,
    /// <summary>Left alone: smoothing is off for this mouse.</summary>
    SmoothingOff,
    /// <summary>Left alone: Ctrl, Shift, Alt or Windows was held.</summary>
    Modifier,
    /// <summary>Left alone: the notch is bound to an action.</summary>
    Bound,
    /// <summary>Left alone: the window under the pointer is elevated, so Windows would drop the glide.</summary>
    Elevated,
    /// <summary>Left alone: sent by another program (G HUB, a remote session, an accessibility tool).</summary>
    InjectedByOther,
    /// <summary>Perch's own glide coming back through the hook (ignored on purpose).</summary>
    InjectedByPerch,
    /// <summary>Left alone: Perch could not tell which mouse it came from.</summary>
    Unattributed,
}

/// <summary>One wheel event. Only wheel data: when, which mouse, how much and what happened. Nothing typed is ever recorded.</summary>
public readonly record struct WheelTraceEntry(DateTime Time, string? Device, int Delta, bool Horizontal, bool Used, WheelNote Note, string? Via = null);

/// <summary>
/// The last few wheel events and why each was or was not smoothed, for diagnosing a mouse from its owner's PC. It records nothing
/// unless a page is open or logging is on, so the hook pays nothing the rest of the time. Thread safe: the hook adds, the page reads.
/// </summary>
public sealed class WheelTrace
{
    public const int Capacity = 12;

    private readonly object gate = new();
    private readonly WheelTraceEntry[] ring = new WheelTraceEntry[Capacity];
    private int next, count;
    private readonly ConcurrentQueue<WheelTraceEntry> pendingLog = new();
    private volatile bool pageOpen;
    private volatile bool logging;

    /// <summary>True while something wants entries.</summary>
    public bool Enabled => pageOpen || logging;
    public bool Logging => logging;

    public void SetPageOpen(bool open) => pageOpen = open;

    public void SetLogging(bool on)
    {
        logging = on;
        if (!on) while (pendingLog.TryDequeue(out _)) { }
    }

    public void Add(WheelTraceEntry e)
    {
        lock (gate)
        {
            ring[next] = e;
            next = (next + 1) % Capacity;
            if (count < Capacity) count++;
        }
        if (logging && pendingLog.Count < 500) pendingLog.Enqueue(e);
    }

    /// <summary>The last events, newest first.</summary>
    public IReadOnlyList<WheelTraceEntry> Latest()
    {
        lock (gate)
        {
            var list = new List<WheelTraceEntry>(count);
            for (var i = 1; i <= count; i++) list.Add(ring[(next - i + Capacity) % Capacity]);
            return list;
        }
    }

    public void Clear() { lock (gate) { next = 0; count = 0; } }

    /// <summary>Entries waiting to be written to the log (drained by a timer, never written from the hook).</summary>
    public IReadOnlyList<WheelTraceEntry> TakePendingLog()
    {
        var list = new List<WheelTraceEntry>();
        while (pendingLog.TryDequeue(out var e)) list.Add(e);
        return list;
    }

    public static string Explain(WheelNote note) => note switch
    {
        WheelNote.Smoothed => "smoothed",
        WheelNote.Flipped => "reversed",
        WheelNote.SmoothingOff => "not smoothed: smoothing is off for this mouse",
        WheelNote.Modifier => "not smoothed: a modifier key was held",
        WheelNote.Bound => "not smoothed: this notch is bound to an action",
        WheelNote.Elevated => "not smoothed: the window under the pointer is elevated",
        WheelNote.InjectedByOther => "not smoothed: sent by another program",
        WheelNote.InjectedByPerch => "Perch's own scroll, ignored",
        WheelNote.Unattributed => "not smoothed: Perch could not tell which mouse this was",
        _ => note.ToString(),
    };

    /// <summary>One line: time, mouse, delta, direction, what happened.</summary>
    public static string Describe(WheelTraceEntry e)
    {
        var mouse = e.Device == null ? "unknown" : DeviceKinds.Title(e.Device) + (e.Via != null ? " (" + e.Via + ")" : "");
        var delta = (e.Delta > 0 ? "+" : "") + e.Delta.ToString(CultureInfo.InvariantCulture);
        return $"{e.Time:HH:mm:ss.fff}  {mouse}  {delta}  {(e.Horizontal ? "sideways" : "vertical")}  {Explain(e.Note)}";
    }
}
