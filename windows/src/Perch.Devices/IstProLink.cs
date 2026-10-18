using System.Diagnostics;
using Perch.Devices.Core;
using Perch.Platform;
using Perch.Platform.Hid;

namespace Perch.Devices;

/// <summary>
/// Sends the IST Pro's resolution stages, and remembers what came of it. It writes to the mouse only when <see cref="Send"/> is called,
/// which the Settings page does when the person changes a stage or presses a button: never at start-up, never on a timer, never because the
/// config changed. One send at a time, on a worker thread (a mouse that does not answer cannot hold up the app).
/// </summary>
internal sealed class IstProLink
{
    private readonly object gate = new();
    private bool writing;
    private int[]? queued;
    private IReadOnlyList<(string Route, CpiWriteOutcome Outcome)> last = Array.Empty<(string, CpiWriteOutcome)>();
    private DateTime? lastAt;
    private bool notSent;

    // The Mouse Assistant check lists every process, which can be slow, so a timer does it and the UI reads the last answer.
    private volatile bool assistantRunning;
    private Timer? assistantTimer;

    /// <summary>Start the background check (every 2 seconds).</summary>
    public void Start() => assistantTimer ??= new Timer(_ => assistantRunning = MouseAssistantRunning(), null, 0, 2000);

    /// <summary>Stop it.</summary>
    public void Stop() { assistantTimer?.Dispose(); assistantTimer = null; }

    /// <summary>Check again now, on a worker thread (after the PC wakes, say).</summary>
    public void CheckSoon() => Task.Run(() => { assistantRunning = MouseAssistantRunning(); StatusChanged?.Invoke(); });

    /// <summary>Raised on a worker thread whenever the status changed.</summary>
    public event Action? StatusChanged;

    /// <summary>True if any Mouse Assistant process (its engine or its window) is running. Matches the process name by prefix.</summary>
    public static bool MouseAssistantRunning()
    {
        try
        {
            foreach (var p in Process.GetProcesses())
            {
                using (p)
                {
                    if (p.ProcessName.StartsWith("MouseAssistant", StringComparison.OrdinalIgnoreCase)) return true;
                }
            }
        }
        catch { }
        return false;
    }

    public static HidInterface Describe(HidInfo h, int? maxButtons = null, IReadOnlyList<int>? featureIds = null, bool? hasXY = null) =>
        new(h.Vid, h.Pid, h.UsagePage, h.Usage, h.InputLength, h.FeatureLength, h.Product, h.Manufacturer, h.Path, maxButtons, featureIds, hasXY);

    /// <summary>What to show now. <paramref name="chosen"/> is what the person has set on the page.</summary>
    public CpiState Snapshot(IReadOnlyList<int> chosen)
    {
        var routes = IstProRoutes.Find(HidWatcher.Instance.Snapshot.Where(h => IstProCandidate(h)).Select(h => Describe(h))).Select(r => r.Name).ToList();
        lock (gate)
            return new CpiState
            {
                Routes = routes, MouseAssistantRunning = assistantRunning, Writing = writing, Chosen = chosen,
                Last = last, LastAt = lastAt, NotSent = notSent,
            };
    }

    private static bool IstProCandidate(HidInfo h) => h.Vid == ElecomIstPro.VendorId && ElecomIstPro.IsIstProPid(h.Pid);

    /// <summary>Send these stages to the mouse (caused by the person changing a stage or pressing Send). Returns at once.</summary>
    public void Send(IReadOnlyList<int> stages)
    {
        lock (gate)
        {
            if (writing) { queued = stages.ToArray(); return; }
            writing = true;
            notSent = false;
        }
        StatusChanged?.Invoke();
        var work = stages.ToArray();
        Task.Run(() => Run(work));
    }

    private void Run(int[] stages)
    {
        while (true)
        {
            try { DoSend(stages); }
            catch (Exception e)
            {
                Log.Error("IST Pro send failed", e);
                lock (gate) { last = new[] { ("mouse", CpiWriteOutcome.Skipped(stages, "an unexpected error: " + e.Message)) }; lastAt = DateTime.Now; notSent = true; }
            }
            lock (gate)
            {
                if (queued != null) { stages = queued; queued = null; continue; }
                writing = false;
            }
            break;
        }
        StatusChanged?.Invoke();
    }

    private void DoSend(int[] stages)
    {
        if (MouseAssistantRunning())
        {
            Log.Warn("IST Pro: Mouse Assistant is running, so the resolution stages were not written");
            lock (gate) { notSent = true; }
            return;
        }

        // A fresh look at the HID interfaces, then the feature report ids of just the channels that could take the messages.
        var found = HidEnumerator.List(IstProCandidate);
        var interfaces = found.Select(h => h.UsagePage >= 0xFF00 && h.FeatureLength >= ElecomIstPro.ReportLength
            ? Describe(h, null, HidCapsReader.FeatureReportIds(h.Path)) : Describe(h)).ToList();
        var routes = IstProRoutes.Find(interfaces);
        if (routes.Count == 0)
        {
            Log.Warn("IST Pro: not found when it was time to send the resolution stages");
            lock (gate) { notSent = true; }
            return;
        }

        var results = new List<(string, CpiWriteOutcome)>();
        foreach (var route in routes)
        {
            if (route.Candidates.Count == 0)
            {
                var vendor = interfaces.Where(i => i.Pid == route.Pid && i.IsVendorChannel && i.FeatureLength >= ElecomIstPro.ReportLength).ToList();
                var why = vendor.Count == 0
                    ? "Windows lists no vendor channel with 64-byte feature reports for it"
                    : "Perch could not confirm which vendor channel carries feature report 5, so it did not write to any of them";
                results.Add((route.Name, CpiWriteOutcome.Skipped(stages, why)));
                Log.Warn($"IST Pro ({route.Name}): {why}");
                continue;
            }
            var byPath = found.ToDictionary(h => h.Path, StringComparer.OrdinalIgnoreCase);
            var channels = route.Candidates.Select(c => new HidChannel(byPath[c.Path])).ToList();
            try
            {
                var outcome = IstProCpiWriter.Apply(channels, stages, route.Bridged, Thread.Sleep);
                if (!outcome.Confirmed && channels.All(c => c.Refused))
                    outcome = outcome with { Failure = $"Windows would not open the mouse's vendor channel (error {channels[0].OpenError}); another program may have it" };
                results.Add((route.Name, outcome));
                Log.Info($"IST Pro ({route.Name}): stages {string.Join("/", outcome.Stages)} " +
                         (outcome.Confirmed ? $"acknowledged by the mouse (attempt {outcome.Attempts})" : $"NOT confirmed after {outcome.Attempts} attempt(s): {outcome.Failure}"));
            }
            finally { foreach (var c in channels) c.Dispose(); }
        }
        lock (gate)
        {
            last = results;
            lastAt = DateTime.Now;
            notSent = !results.Any(r => r.Item2.Confirmed);
        }
    }
}
