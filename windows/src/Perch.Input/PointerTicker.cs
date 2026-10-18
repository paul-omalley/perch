using System.Diagnostics;
using Perch.Platform;

namespace Perch.Input;

/// <summary>
/// A steady timer on its own thread for work that has to be smooth (scroll mode and smooth scrolling, about 120 times a second).
/// Windows timers only tick every 15.6 ms unless the system timer resolution is raised, so while this is running it asks for
/// 1 ms, and gives it back when it stops. The callback gets the seconds since the last tick, and an exception in it is logged, never thrown.
/// </summary>
public sealed class PointerTicker : IDisposable
{
    private readonly string name;
    private readonly double intervalSeconds;
    private readonly Action<double> tick;
    private readonly object gate = new();
    private sealed class Run { public volatile bool Stop; public Thread? Thread; }
    private Run? current;

    public PointerTicker(string name, double intervalSeconds, Action<double> tick)
    {
        this.name = name; this.intervalSeconds = intervalSeconds; this.tick = tick;
    }

    public bool IsRunning { get { lock (gate) return current is { Stop: false }; } }

    /// <summary>Start ticking (does nothing if it already is). Each start gets its own thread, so a late stop never cancels a new start.</summary>
    public void Start()
    {
        lock (gate)
        {
            if (current is { Stop: false }) return;
            var run = new Run();
            run.Thread = new Thread(() => Loop(run)) { IsBackground = true, Name = name, Priority = ThreadPriority.AboveNormal };
            current = run;
            run.Thread.Start();
        }
    }

    /// <summary>Stop ticking. Safe to call from inside the callback.</summary>
    public void Stop()
    {
        Run? run;
        lock (gate) { run = current; current = null; if (run != null) run.Stop = true; }
        var t = run?.Thread;
        if (t != null && t != Thread.CurrentThread) t.Join(300);
    }

    private void Loop(Run run)
    {
        PointerNative.timeBeginPeriod(1);
        try
        {
            var clock = Stopwatch.StartNew();
            var last = clock.Elapsed.TotalSeconds;
            var next = last + intervalSeconds;
            while (!run.Stop)
            {
                var now = clock.Elapsed.TotalSeconds;
                var wait = next - now;
                // Sleep in 1 ms steps (the timer resolution is raised for this) and never spin: a tick may be up to a millisecond late,
                // which does not matter because the callback is told how long it really was.
                if (wait > 0.0005) { Thread.Sleep(1); continue; }
                var dt = Math.Min(now - last, 0.05);     // a stalled machine slows the motion rather than lurching it
                last = now;
                next = now + intervalSeconds;
                try { tick(dt); } catch (Exception e) { Log.Error(name + " tick failed", e); }
            }
        }
        finally { PointerNative.timeEndPeriod(1); }
    }

    public void Dispose() => Stop();
}
