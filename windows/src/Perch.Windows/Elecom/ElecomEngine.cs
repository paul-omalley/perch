using System.Diagnostics;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Core.Elecom;
using Perch.Platform.Native;

namespace Perch.Windows.Elecom;

/// <summary>
/// Keeps ELECOM's filter driver configured so the IST Pro's buttons report to Perch, and reads those reports.
/// One background thread does all the driver work: it applies the config, re-applies it when the bindings or the
/// devices change (replug, sleep, a Mouse Assistant that came and went), and resets the driver on the way out.
/// </summary>
internal sealed class ElecomEngine : IDisposable
{
    /// <summary>
    /// Only the G1000 dongle's report layout has been proven on hardware. Any other ELECOM device (a HUGE, the wired
    /// IST Pro, a Bluetooth mouse) is left strictly alone, because the wrong layout could garble its pointer.
    /// </summary>
    private static readonly ushort[] SupportedProducts = { 0x01A9 };

    private sealed class FilterState
    {
        public required string Path;
        public ushort Vid, Pid, Rev;
        public string Key = "";
        public bool Ready;
        /// <summary>Perch has configured this filter at some point and has not reset it since, so it must be reset on exit.</summary>
        public bool Touched;
        public int Failures;
        public DateTime RetryAt = DateTime.MinValue;
    }

    private sealed class ReaderState
    {
        public required string Path;
        public IntPtr Handle;
        public Thread? Thread;
    }

    private readonly ElecomLink link = new();
    private readonly Func<ResolvedBindings> resolver;
    private readonly Dictionary<string, FilterState> filters = new(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> ignored = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, ReaderState> readers = new(StringComparer.OrdinalIgnoreCase);
    private readonly object readerGate = new();
    private readonly ManualResetEventSlim wake = new(false);
    private readonly object stateGate = new();
    private Thread? worker;
    private volatile bool stopping;
    private volatile bool paused;
    private volatile bool resetRequested;
    private bool startedReliable = true;
    private bool wasLive;

    public event Action<ElecomButtonEvent>? ButtonEvent;
    public event Action? StatusChanged;
    /// <summary>Raised when buttons may have been left held down because the driver stopped talking to Perch (so held keys can be let go).</summary>
    public event Action? LinkLost;

    private string status = "Starting";
    public string Status { get { lock (stateGate) return status; } }

    public ElecomEngine(Func<ResolvedBindings> resolver) { this.resolver = resolver; }

    public void Start()
    {
        if (worker != null) return;
        worker = new Thread(Loop) { IsBackground = true, Name = "Perch ELECOM engine" };
        worker.Start();
    }

    /// <summary>Ask for a re-check now (bindings or the foreground app changed).</summary>
    public void Reapply() => wake.Set();

    public void SetPaused(bool value) { paused = value; wake.Set(); }

    /// <summary>Reset every filter Perch set up, then set them up again on the next pass.</summary>
    public void RequestReset() { resetRequested = true; wake.Set(); }

    private void SetStatus(string s)
    {
        lock (stateGate) { if (status == s) return; status = s; }
        Log.Info("ELECOM: " + s);
        StatusChanged?.Invoke();
    }

    private void Loop()
    {
        while (!stopping)
        {
            try { Tick(); }
            catch (Exception e) { Log.Error("ELECOM engine tick failed", e); SetStatus("ELECOM engine error: " + e.Message); }
            wake.Wait(3000);
            wake.Reset();
        }
    }

    /// <summary>True if any Mouse Assistant process (the engine or its UI) is running. Matches by name prefix.</summary>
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

    private void LoseLive()
    {
        if (!wasLive) return;
        wasLive = false;
        try { LinkLost?.Invoke(); } catch (Exception e) { Log.Error("LinkLost handler failed", e); }
    }

    private void Tick()
    {
        if (resetRequested)
        {
            resetRequested = false;
            ResetAll();
            LoseLive();
        }
        if (paused)
        {
            ResetAll();
            LoseLive();
            SetStatus("Paused");
            return;
        }
        if (MouseAssistantRunning())
        {
            // Mouse Assistant owns the driver while it runs; stay out of its way (and do not reset what it set up) and come back when it exits.
            foreach (var f in filters.Values) { f.Ready = false; f.Touched = false; }
            LoseLive();
            SetStatus("ELECOM Mouse Assistant is running, so Perch is leaving the ELECOM buttons to it. Quit it to use Perch.");
            return;
        }
        if (!link.IsLinked)
        {
            var err = link.Initialize(Paths.ElecomAgentDll);
            if (err != null) { SetStatus(err); return; }
        }

        var paths = Win32.EnumerateInterfaces(ElecomDriverConfig.FilterInterface);
        foreach (var gone in filters.Keys.Where(k => !paths.Contains(k, StringComparer.OrdinalIgnoreCase)).ToList())
        {
            Log.Info("ELECOM filter went away: " + gone);
            filters.Remove(gone);
            LoseLive();
        }

        var slots = ElecomDriverConfig.PlanSlots(resolver(), ActionPlanner.IsRunnable);
        var fn = ElecomDriverConfig.BuildFunctionConfig(slots);
        var key = Convert.ToHexString(fn);
        var bound = ElecomDriverConfig.BoundButtons(resolver(), ActionPlanner.IsRunnable).ToList();

        foreach (var path in paths)
        {
            if (ignored.Contains(path)) continue;
            if (!filters.TryGetValue(path, out var st))
            {
                if (!link.GetDeviceInfo(path, out var vid, out var pid, out var rev)) continue;   // the link logs why
                if (vid != ElecomDriverConfig.VendorId || !SupportedProducts.Contains(pid))
                {
                    Log.Info($"ELECOM filter left alone (device {vid:X4}:{pid:X4} is not a supported dongle): {path}");
                    ignored.Add(path);
                    continue;
                }
                st = new FilterState { Path = path, Vid = vid, Pid = pid, Rev = rev };
                filters[path] = st;
                Log.Info($"ELECOM filter found: {vid:X4}:{pid:X4} rev {rev} {path}");
            }
            if (DateTime.UtcNow < st.RetryAt) continue;

            if (!st.Ready)
            {
                if (ApplyFull(st, fn)) { st.Key = key; st.Ready = true; st.Failures = 0; }
                else Backoff(st);
            }
            else if (st.Key != key)
            {
                if (ApplyFunction(st, fn)) { st.Key = key; Log.Info($"ELECOM bindings updated: buttons {string.Join(", ", bound.Select(s => s + 1))}"); }
                else { st.Ready = false; Backoff(st); }
            }
            else if (startedReliable && link.Command(st.Path, ElecomDriverConfig.CmdSetFilterHandle) == 0 &&
                     link.Command(st.Path, ElecomDriverConfig.CmdIsStarted) != 0)
            {
                // The driver forgot our config (unplug, sleep). Apply it again.
                Log.Warn("ELECOM filter is no longer started; re-applying " + st.Path);
                st.Ready = false;
                LoseLive();
            }
        }

        EnsureReaders();

        var ready = filters.Values.Count(f => f.Ready);
        if (ready > 0) wasLive = true;
        if (filters.Count == 0) SetStatus("ELECOM driver ready, but no IST Pro dongle found");
        else SetStatus($"ELECOM driver active: {ready} of {filters.Count} dongle port(s) set up, buttons {(bound.Count == 0 ? "none bound" : string.Join(", ", bound.Select(s => s + 1)))}");
    }

    private static void Backoff(FilterState st)
    {
        st.Failures++;
        st.RetryAt = DateTime.UtcNow.AddSeconds(Math.Min(60, 3 * st.Failures));
    }

    private bool ApplyFull(FilterState st, byte[] fn)
    {
        var p = st.Path;
        var steps = new (string Name, Func<int> Run)[]
        {
            ("SetFilterHandle", () => link.Command(p, ElecomDriverConfig.CmdSetFilterHandle)),
            ("SetFilterHardwareConfig", () => link.SetHardwareConfig(p, ElecomDriverConfig.BuildHardwareConfig(st.Vid, st.Pid, st.Rev))),
            ("SetFilterFunction", () => { var r = link.Command(p, ElecomDriverConfig.CmdSetFilterFunction, fn); if (r == 0) st.Touched = true; return r; }),
            ("StartFilterFunction", () => link.Command(p, ElecomDriverConfig.CmdStartFilter)),
        };
        foreach (var (name, run) in steps)
        {
            var result = run();
            if (result != 0)
            {
                Log.Error($"ELECOM {name} failed with {result} on {p}");
                if (st.Touched) ResetOne(st);                       // never leave a half-configured filter behind
                return false;
            }
        }

        // After a successful start the driver should say "started". If it does not, the watchdog would misfire, so switch it off.
        if (link.Command(p, ElecomDriverConfig.CmdIsStarted) != 0)
        {
            startedReliable = false;
            Log.Warn("IsStartedFilter does not report started after a successful start; the watchdog is off.");
        }
        Log.Info("ELECOM filter configured: " + p);
        return true;
    }

    private bool ApplyFunction(FilterState st, byte[] fn)
    {
        var p = st.Path;
        if (link.Command(p, ElecomDriverConfig.CmdSetFilterHandle) != 0) return false;
        if (link.Command(p, ElecomDriverConfig.CmdSetFilterFunction, fn) != 0) return false;
        return link.Command(p, ElecomDriverConfig.CmdStartFilter) == 0;
    }

    private void ResetOne(FilterState st)
    {
        link.Command(st.Path, ElecomDriverConfig.CmdSetFilterHandle);
        link.Command(st.Path, ElecomDriverConfig.CmdStopFilter);
        var r = link.Command(st.Path, ElecomDriverConfig.CmdResetFilter);
        Log.Info($"ELECOM filter reset ({r}): {st.Path}");
        st.Ready = false;
        st.Touched = false;
    }

    /// <summary>Stop and reset every filter Perch touched, so the buttons go back to doing nothing special.</summary>
    private void ResetAll()
    {
        if (!link.IsLinked) { foreach (var f in filters.Values) { f.Ready = false; f.Touched = false; } return; }
        foreach (var st in filters.Values.Where(f => f.Touched || f.Ready).ToList()) ResetOne(st);
    }

    // ---- the FF10 channel: the driver sends a report here when a bound button goes down or up

    private void EnsureReaders()
    {
        Win32.HidD_GetHidGuid(out var hid);
        foreach (var path in Win32.EnumerateInterfaces(hid))
        {
            lock (readerGate)
            {
                if (readers.TryGetValue(path, out var existing) && existing.Thread is { IsAlive: true }) continue;
            }
            if (!Win32.TryDescribeHid(path, out var vid, out var pid, out var page, out _, out var inLen)) continue;
            if (vid != 0x056E || pid != 0x0200 || page != 0xFF10) continue;
            var h = Win32.CreateFile(path, Win32.GENERIC_READ | Win32.GENERIC_WRITE, Win32.SHARE_RW, IntPtr.Zero, Win32.OPEN_EXISTING, 0, IntPtr.Zero);
            if (h == Win32.InvalidHandle) h = Win32.CreateFile(path, Win32.GENERIC_READ, Win32.SHARE_RW, IntPtr.Zero, Win32.OPEN_EXISTING, 0, IntPtr.Zero);
            if (h == Win32.InvalidHandle) { Log.Warn("Cannot open the ELECOM FF10 channel"); continue; }
            var len = Math.Max((int)inLen, 24);
            var rs = new ReaderState { Path = path, Handle = h };
            rs.Thread = new Thread(() => ReadLoop(rs, len)) { IsBackground = true, Name = "Perch ELECOM reader" };
            lock (readerGate) readers[path] = rs;
            rs.Thread.Start();
            Log.Info("Listening on the ELECOM FF10 channel");
        }
    }

    private void ReadLoop(ReaderState rs, int len)
    {
        var buf = new byte[len];
        while (!stopping)
        {
            if (!Win32.ReadFile(rs.Handle, buf, buf.Length, out var n, IntPtr.Zero)) break;
            if (n <= 0) continue;
            var ev = ElecomDriverConfig.ParseReport(buf.AsSpan(0, n));
            if (ev == null) continue;
            try { ButtonEvent?.Invoke(ev.Value); } catch (Exception e) { Log.Error("ELECOM button handler failed", e); }
        }
        Win32.CloseHandle(rs.Handle);
        lock (readerGate) readers.Remove(rs.Path);
        Log.Info("ELECOM FF10 reader ended");
        if (!stopping) { LoseLive(); wake.Set(); }
    }

    /// <summary>Reset the driver and close the link. Safe to call more than once.</summary>
    public void Dispose()
    {
        stopping = true;
        wake.Set();
        worker?.Join(2000);
        try { ResetAll(); } catch (Exception e) { Log.Error("ELECOM reset on exit failed", e); }
        lock (readerGate) foreach (var r in readers.Values) Win32.CancelIoEx(r.Handle, IntPtr.Zero);
        link.Dispose();
    }

    /// <summary>One-shot recovery for <c>--reset-driver</c>: reset every ELECOM filter, whether or not this run set it up.</summary>
    public static string ResetEverything()
    {
        using var l = new ElecomLink();
        var err = l.Initialize(Paths.ElecomAgentDll);
        if (err != null) return err;
        var count = 0;
        foreach (var path in Win32.EnumerateInterfaces(ElecomDriverConfig.FilterInterface))
        {
            l.Command(path, ElecomDriverConfig.CmdSetFilterHandle);
            l.Command(path, ElecomDriverConfig.CmdStopFilter);
            var r = l.Command(path, ElecomDriverConfig.CmdResetFilter);
            Log.Info($"Reset {path}: {r}");
            count++;
        }
        return $"Reset {count} ELECOM filter(s).";
    }
}
