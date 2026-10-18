using System.Diagnostics;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Sync.Core;

namespace Perch.Sync;

/// <summary>What the report-rate probe heard from one mouse.</summary>
internal sealed record PollingProbeResult(string Kind, PollingResult? Result, int Reports);

/// <summary>
/// Device health, all of it local. What this feature can see on its own: the battery history other features append to
/// (<c>health/battery-&lt;device&gt;.jsonl</c>, the Mac's format), a report-rate test over the raw mouse movement the host reports, and checks
/// over the shared config. Nothing here records what was typed, and nothing leaves the PC.
/// </summary>
internal sealed class HealthService
{
    public enum ProbeKind { Idle, Listening, Done, Failed }

    private readonly IPerchHost host;
    private readonly object gate = new();
    private PollingCollector? collector;
    private IDisposable? demand;
    private int probeId;

    public BatteryStore Batteries { get; }
    public ProbeKind Probe { get; private set; } = ProbeKind.Idle;
    public IReadOnlyList<PollingProbeResult> Results { get; private set; } = Array.Empty<PollingProbeResult>();
    public string? ProbeMessage { get; private set; }
    /// <summary>Raised on the UI thread.</summary>
    public event Action? Changed;

    public HealthService(IPerchHost host, string folder)
    {
        this.host = host;
        Batteries = new BatteryStore(folder);
    }

    // ---- polling rate

    /// <summary>
    /// Listen to the raw mouse movement the host reports for a few seconds while the mouse is moved, and work out each mouse's report rate
    /// as Perch receives it. The host only produces those events while someone asks, so the request is made first and let go of on every
    /// way out (finished, failed, stopped, woken). Call on the UI thread.
    /// </summary>
    public void StartPollingTest(double seconds = 6)
    {
        if (Probe == ProbeKind.Listening) return;
        EndListening();
        int id;
        try
        {
            lock (gate) { collector = new PollingCollector(); id = ++probeId; }
            demand = host.RequestRawMouseMoves();
            host.RawMouseMove += OnMove;
        }
        catch (Exception e)
        {
            Log.Warn("The report-rate test could not start: " + e.Message);
            EndListening();
            Probe = ProbeKind.Failed; ProbeMessage = "The report-rate test could not start: " + e.Message;
            Changed?.Invoke();
            return;
        }
        Probe = ProbeKind.Listening; ProbeMessage = null; Results = Array.Empty<PollingProbeResult>();
        Changed?.Invoke();
        _ = Task.Run(async () =>
        {
            await Task.Delay(TimeSpan.FromSeconds(seconds)).ConfigureAwait(false);
            host.RunOnUi(() => Finish(id));
        });
    }

    private void OnMove(string? kind, int dx, int dy)
    {
        // Timestamp first: the whole measurement is when each report reached us. Only the time is kept, never the movement.
        var now = (ulong)(Stopwatch.GetTimestamp() * (1_000_000_000.0 / Stopwatch.Frequency));
        lock (gate) collector?.Add(kind, now);
    }

    /// <summary>Stop listening and let go of the host's request. Safe to call any number of times.</summary>
    private PollingCollector? EndListening()
    {
        PollingCollector? done;
        try { host.RawMouseMove -= OnMove; } catch (Exception) { }
        lock (gate) { done = collector; collector = null; }
        var d = demand; demand = null;
        try { d?.Dispose(); } catch (Exception e) { Log.Warn("Could not let go of the mouse feed: " + e.Message); }
        return done;
    }

    private void Finish(int id)
    {
        if (id != probeId || Probe != ProbeKind.Listening) return;          // cancelled meanwhile
        var heard = EndListening();
        if (heard == null || heard.EventsHeard == 0)
        {
            Probe = ProbeKind.Failed;
            ProbeMessage = "Perch did not hear any mouse movement. Move the mouse you want to test the whole time the test runs.";
        }
        else
        {
            Results = heard.Results().Select(r => new PollingProbeResult(r.Kind, r.Result, r.Reports)).ToList();
            Probe = ProbeKind.Done;
        }
        Changed?.Invoke();
    }

    /// <summary>The PC woke: a test that was listening is over, and pages re-read the battery file.</summary>
    public void Resumed()
    {
        if (Probe == ProbeKind.Listening) { EndListening(); probeId++; Probe = ProbeKind.Idle; }
        Changed?.Invoke();
    }

    public void ResetProbe() { Probe = ProbeKind.Idle; Results = Array.Empty<PollingProbeResult>(); ProbeMessage = null; Changed?.Invoke(); }

    public void Stop()
    {
        EndListening();
        probeId++;
        if (Probe == ProbeKind.Listening) Probe = ProbeKind.Idle;
    }
}
