using System.Collections.Concurrent;
using System.Diagnostics;
using System.Windows.Threading;
using Microsoft.Win32;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>
/// Keep Awake: stops the PC sleeping (and, unless told otherwise, the screen saver and the display turning off) for a set time or until turned off.
/// It holds the system's "stay awake" request (SetThreadExecutionState, from a thread of its own that lives as long as it is held) and lets go of it when
/// the screen is locked or the battery runs low if those settings say so. Whether it is on is not saved: Perch never starts with the PC held awake.
/// </summary>
internal sealed class KeepAwakeService : IDisposable
{
    /// <summary>The thread that holds the request: the execution state belongs to a thread, so one thread sets it and keeps it until told to let go.</summary>
    private sealed class Holder : IDisposable
    {
        private readonly BlockingCollection<uint> commands = new();

        public Holder() => new Thread(Run) { IsBackground = true, Name = "Perch keep awake" }.Start();

        private void Run()
        {
            foreach (var flags in commands.GetConsumingEnumerable()) PresentingNative.SetThreadExecutionState(flags);
            PresentingNative.SetThreadExecutionState(PresentingNative.ES_CONTINUOUS);
        }

        public void Set(uint flags) { try { commands.Add(flags); } catch (InvalidOperationException) { } }
        public void Dispose() { try { commands.CompleteAdding(); } catch { } }
    }

    /// <summary>What turned it on, which decides what ends it and what the status says.</summary>
    private enum Source { Manual, Until, App, Schedule }

    private readonly Dispatcher ui;
    private readonly DispatcherTimer endTimer, batteryTimer, scheduleTimer;
    private KeepAwakeSettings settings = new();
    private Holder? holder;
    private string heldAs = "";
    private bool locked;
    private Source source = Source.Manual;
    private Process? watched;
    private bool launched;
    /// <summary>A schedule window the user turned Keep Awake off in: it is not started again until that window has ended.</summary>
    private DateTime? suppressedUntil;

    public bool IsOn { get; private set; }
    /// <summary>When the timer ends, or null for until it is turned off.</summary>
    public DateTime? EndsAt { get; private set; }
    /// <summary>The app it is waiting for to quit, when it was turned on with "while an app is running".</summary>
    public string? WatchedApp { get; private set; }
    /// <summary>Why it is on but not holding the PC awake right now ("the screen is locked", "the battery is low"), or null.</summary>
    public string? PausedFor { get; private set; }
    public event Action? Changed;
    /// <summary>Raised when it turned itself off, with the reason in words.</summary>
    public event Action<string>? StoppedItself;
    /// <summary>Raised when it turned itself on (a schedule, or Perch starting), with the reason in words.</summary>
    public event Action<string>? StartedItself;

    /// <summary>How it is on, in words: "until 5:00 pm, 2h 5m left", "while Teams is running", "until you turn it off".</summary>
    public string Description
    {
        get
        {
            if (!IsOn) return "off";
            if (source == Source.App && WatchedApp != null) return $"while {WatchedApp} is running";
            return EndsAt is { } end ? KeepAwakeSchedules.UntilText(end, DateTime.Now) : "until you turn it off";
        }
    }

    public KeepAwakeService(Dispatcher ui)
    {
        this.ui = ui;
        endTimer = new DispatcherTimer(DispatcherPriority.Normal, ui);
        endTimer.Tick += (_, _) => { endTimer.Stop(); Stop(manual: false); };
        batteryTimer = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromSeconds(20) };
        batteryTimer.Tick += (_, _) => Update();
        scheduleTimer = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromSeconds(30) };
        scheduleTimer.Tick += (_, _) => CheckSchedules();
        scheduleTimer.Start();
        SystemEvents.SessionSwitch += OnSession;
    }

    private void OnSession(object? sender, SessionSwitchEventArgs e)
    {
        if (e.Reason is not (SessionSwitchReason.SessionLock or SessionSwitchReason.SessionUnlock)) return;
        var nowLocked = e.Reason == SessionSwitchReason.SessionLock;
        try { ui.BeginInvoke(new Action(() => { locked = nowLocked; Update(); })); } catch { /* shutting down */ }
    }

    public void Apply(KeepAwakeSettings s)
    {
        settings = s.Clamped();
        if (IsOn) Update();                          // a change to the screen saver rule takes effect now
        if (!launched)
        {
            launched = true;
            if (settings.StartOnLaunch && !IsOn) { TurnOn(); StartedItself?.Invoke("Perch started"); }
        }
        CheckSchedules();
    }

    /// <summary>Turn it on for a number of minutes, or for the usual time when <paramref name="minutes"/> is null and there is one, or until turned off.</summary>
    public void TurnOn(int? minutes = null, bool useDefault = true)
    {
        var length = minutes ?? (useDefault ? settings.DefaultMinutes : null);
        Begin(Source.Manual, length is { } m ? DateTime.Now.AddMinutes(m) : null, null);
        Log.Info("Keep Awake on (" + (length is { } n ? n + " min" : "until turned off") + ")");
    }

    /// <summary>Turn it on until a moment (a typed time such as 5pm, worked out by <see cref="KeepAwakeSchedules.ParseTime"/>).</summary>
    public void TurnOnUntil(DateTime end)
    {
        Begin(Source.Until, end, null);
        Log.Info("Keep Awake on until " + end.ToString("g"));
    }

    /// <summary>Turn it on while an app is running: it turns off when that process exits. False if the app has already gone.</summary>
    public bool TurnOnWhileRunning(int pid)
    {
        Process? p = null;
        try
        {
            p = Process.GetProcessById(pid);
            var name = p.ProcessName;
            p.EnableRaisingEvents = true;
            if (p.HasExited) { p.Dispose(); return false; }
            Begin(Source.App, null, name, p);
            var watching = p;
            p.Exited += (_, _) =>
            {
                try { ui.BeginInvoke(new Action(() => { if (ReferenceEquals(watched, watching)) { Log.Info("Keep Awake: " + name + " has quit"); Stop(manual: false); } })); } catch { /* shutting down */ }
            };
            if (p.HasExited) ui.BeginInvoke(new Action(() => { if (ReferenceEquals(watched, watching)) Stop(manual: false); }));   // quit between the check and the handler
            Log.Info("Keep Awake on while " + name + " is running");
            return true;
        }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception)
        {
            p?.Dispose();
            return false;
        }
    }

    /// <summary>The apps with a window on screen, to choose from for "while an app is running" (this app left out).</summary>
    public static IReadOnlyList<(int Pid, string Name, string Title)> RunningApps()
    {
        var list = new List<(int, string, string)>();
        var me = Environment.ProcessId;
        foreach (var p in Process.GetProcesses())
        {
            try
            {
                if (p.Id != me && p.MainWindowHandle != IntPtr.Zero && !string.IsNullOrWhiteSpace(p.MainWindowTitle)) list.Add((p.Id, p.ProcessName, p.MainWindowTitle));
            }
            catch { /* a process that went away or cannot be read */ }
            finally { p.Dispose(); }
        }
        return list.OrderBy(x => x.Item2, StringComparer.OrdinalIgnoreCase).ToList();
    }

    private void Begin(Source from, DateTime? end, string? app, Process? process = null)
    {
        EndWatching();
        endTimer.Stop();
        source = from; EndsAt = end; WatchedApp = app; watched = process;
        if (end is { } e) { endTimer.Interval = TimeSpan.FromMilliseconds(Math.Max((e - DateTime.Now).TotalMilliseconds, 1000)); endTimer.Start(); }
        IsOn = true;
        batteryTimer.Start();
        Update();
        Changed?.Invoke();
    }

    private void EndWatching()
    {
        var p = watched; watched = null; WatchedApp = null;
        try { p?.Dispose(); } catch { }
    }

    /// <summary>Turn it off because the user asked: a schedule window that is running stays off until it has ended.</summary>
    public void TurnOff() => Stop(manual: true);

    private void Stop(bool manual)
    {
        if (!IsOn) return;
        if (manual && KeepAwakeSchedules.ActiveWindowEnd(settings.Schedules, DateTime.Now) is { } window) suppressedUntil = window;
        IsOn = false; EndsAt = null; PausedFor = null;
        EndWatching();
        endTimer.Stop(); batteryTimer.Stop();
        Release();
        Log.Info("Keep Awake off");
        Changed?.Invoke();
    }

    public void Toggle() { if (IsOn) TurnOff(); else TurnOn(); }

    /// <summary>Once every half minute: start Keep Awake in a schedule window, and end it when its window has gone. Turning it on by hand comes first.</summary>
    private void CheckSchedules()
    {
        var now = DateTime.Now;
        var window = KeepAwakeSchedules.ActiveWindowEnd(settings.Schedules, now);
        if (suppressedUntil is { } until && now >= until) suppressedUntil = null;
        if (IsOn)
        {
            if (source == Source.Schedule && window == null) Stop(manual: false);       // the window was edited away or has finished
            return;
        }
        if (window is { } end && suppressedUntil == null)
        {
            Begin(Source.Schedule, end, null);
            Log.Info("Keep Awake on for a schedule, until " + end.ToString("t"));
            StartedItself?.Invoke("a schedule, until " + KeepAwakeSchedules.EndsText(end, now));
        }
    }

    /// <summary>Hold or let go according to the rules: on a locked screen or a low battery it lets go.</summary>
    private void Update()
    {
        if (!IsOn) return;
        var (percent, charging) = PresentingNative.Battery();
        if (KeepAwakeRules.ShouldStopForBattery(settings, percent, charging))
        {
            if (KeepAwakeSchedules.ActiveWindowEnd(settings.Schedules, DateTime.Now) is { } window) suppressedUntil = window;     // do not restart straight away
            Stop(manual: false);
            StoppedItself?.Invoke("the battery is low");
            return;
        }
        var hold = KeepAwakeRules.ShouldHold(settings, locked, percent, charging);
        var was = PausedFor;
        PausedFor = hold ? null : (locked ? "the screen is locked" : "the battery is low");
        if (hold) Acquire(); else Release();
        if (was != PausedFor) Changed?.Invoke();
    }

    private void Acquire()
    {
        // Letting the screen saver run still keeps the PC itself awake; otherwise the display is kept on too, which stops the saver.
        var flags = PresentingNative.ES_CONTINUOUS | PresentingNative.ES_SYSTEM_REQUIRED | (settings.AllowScreenSaver ? 0 : PresentingNative.ES_DISPLAY_REQUIRED);
        var key = flags.ToString();
        if (holder != null && heldAs == key) return;
        holder ??= new Holder();
        holder.Set(flags);
        heldAs = key;
    }

    private void Release()
    {
        holder?.Dispose(); holder = null; heldAs = "";
    }

    public void Dispose()
    {
        SystemEvents.SessionSwitch -= OnSession;
        endTimer.Stop(); batteryTimer.Stop(); scheduleTimer.Stop();
        IsOn = false;
        EndWatching();
        Release();
    }
}
