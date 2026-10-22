using System.Collections.Concurrent;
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

    private readonly Dispatcher ui;
    private readonly DispatcherTimer endTimer, batteryTimer;
    private KeepAwakeSettings settings = new();
    private Holder? holder;
    private string heldAs = "";
    private bool locked;

    public bool IsOn { get; private set; }
    /// <summary>When the timer ends, or null for until it is turned off.</summary>
    public DateTime? EndsAt { get; private set; }
    /// <summary>Why it is on but not holding the PC awake right now ("the screen is locked", "the battery is low"), or null.</summary>
    public string? PausedFor { get; private set; }
    public event Action? Changed;
    /// <summary>Raised when it turned itself off, with the reason in words.</summary>
    public event Action<string>? StoppedItself;

    public KeepAwakeService(Dispatcher ui)
    {
        this.ui = ui;
        endTimer = new DispatcherTimer(DispatcherPriority.Normal, ui);
        endTimer.Tick += (_, _) => { endTimer.Stop(); TurnOff(); };
        batteryTimer = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromSeconds(20) };
        batteryTimer.Tick += (_, _) => Update();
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
    }

    /// <summary>Turn it on for a number of minutes, or for the usual time when <paramref name="minutes"/> is null and there is one, or until turned off.</summary>
    public void TurnOn(int? minutes = null, bool useDefault = true)
    {
        var length = minutes ?? (useDefault ? settings.DefaultMinutes : null);
        endTimer.Stop();
        EndsAt = length is { } m ? DateTime.Now.AddMinutes(m) : null;
        if (EndsAt is { } end) { endTimer.Interval = TimeSpan.FromMilliseconds(Math.Max((end - DateTime.Now).TotalMilliseconds, 1000)); endTimer.Start(); }
        IsOn = true;
        batteryTimer.Start();
        Update();
        Log.Info("Keep Awake on (" + (length is { } n ? n + " min" : "until turned off") + ")");
        Changed?.Invoke();
    }

    public void TurnOff()
    {
        if (!IsOn) return;
        IsOn = false; EndsAt = null; PausedFor = null;
        endTimer.Stop(); batteryTimer.Stop();
        Release();
        Log.Info("Keep Awake off");
        Changed?.Invoke();
    }

    public void Toggle() { if (IsOn) TurnOff(); else TurnOn(); }

    /// <summary>Hold or let go according to the rules: on a locked screen or a low battery it lets go.</summary>
    private void Update()
    {
        if (!IsOn) return;
        var (percent, charging) = PresentingNative.Battery();
        if (KeepAwakeRules.ShouldStopForBattery(settings, percent, charging))
        {
            TurnOff();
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
        endTimer.Stop(); batteryTimer.Stop();
        IsOn = false;
        Release();
    }
}
