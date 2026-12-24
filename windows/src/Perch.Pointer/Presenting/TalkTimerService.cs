using System.Diagnostics;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;
using Perch.Pointer.Teleprompter;

namespace Perch.Pointer.Presenting;

/// <summary>
/// Runs the Talk Timer countdown on the UI dispatcher, fires haptic pacing cues on compatible Logitech devices, manages the
/// optional screen-share-excluded floating pill, and handles opt-in bidirectional sync with the Teleprompter.
/// </summary>
internal sealed class TalkTimerService : IDisposable
{
    private readonly IPerchHost host;
    private readonly Dispatcher ui;
    private readonly TeleprompterService teleprompter;
    private readonly TalkTimerEngine engine = new();
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly DispatcherTimer timer;

    private TalkTimerSettings settings;
    private TalkTimerWindow? window;
    private bool syncingTeleprompter;
    private bool disposed;

    public TalkTimerStatus Status { get; private set; } = TalkTimerStatus.Idle;
    public event Action? Changed;

    public TalkTimerService(IPerchHost host, Dispatcher ui, TeleprompterService teleprompter)
    {
        this.host = host;
        this.ui = ui;
        this.teleprompter = teleprompter;
        settings = PointerConfig.TalkTimer(host.Config).Normalized();

        timer = new DispatcherTimer(DispatcherPriority.Normal, ui)
        {
            Interval = TimeSpan.FromMilliseconds(250),
        };
        timer.Tick += (_, _) => OnTick();

        teleprompter.RunningChanged += OnTeleprompterRunningChanged;
    }

    private double Now => clock.Elapsed.TotalSeconds;

    public bool HasHapticHardware()
    {
        if (settings.HapticTarget == TalkTimerHapticTarget.Off) return false;
        return host.HasHaptics(TalkTimerEngine.DeviceKindForTarget(settings.HapticTarget));
    }

    public void TestHaptic(int waveform)
    {
        if (settings.HapticTarget == TalkTimerHapticTarget.Off) return;
        var kind = TalkTimerEngine.DeviceKindForTarget(settings.HapticTarget);
        try
        {
            host.PlayHaptic(kind, Math.Clamp(waveform, TalkTimerSettings.MinWaveform, TalkTimerSettings.MaxWaveform));
        }
        catch (Exception e)
        {
            Log.Warn("talk-timer: could not play test haptic: " + e.Message);
        }
    }

    public void Apply(TalkTimerSettings next)
    {
        RunOnUi(() =>
        {
            var normalized = next.Normalized();
            var posChanged = normalized.PillPosition != settings.PillPosition;
            settings = normalized;
            Status = engine.StatusAt(settings, Now);
            if (engine.IsActive)
            {
                if (settings.ShowPill)
                {
                    EnsureWindow();
                    window!.ApplySettings(settings, posChanged);
                    if (!window.IsVisible) window.Show();
                }
                else
                {
                    window?.Hide();
                }
            }
            else
            {
                window?.Hide();
            }
            Changed?.Invoke();
        });
    }

    public (bool Ok, string Message) Start(int? minutes = null)
    {
        if (minutes is { } m && (m < TalkTimerSettings.MinDurationMinutes || m > TalkTimerSettings.MaxDurationMinutes))
            return (false, $"minutes is from {TalkTimerSettings.MinDurationMinutes} to {TalkTimerSettings.MaxDurationMinutes}.");

        var chosen = minutes ?? settings.DurationMinutes;
        RunOnUi(() =>
        {
            engine.Start(chosen, settings, Now);
            if (!timer.IsEnabled) timer.Start();
            Status = engine.StatusAt(settings, Now);
            ShowPillIfEnabled(resetPosition: true);
            SyncTeleprompter(running: true);
            Changed?.Invoke();
        });
        return (true, $"Talk timer started for {chosen} min");
    }

    public (bool Ok, string Message) Stop()
    {
        if (!engine.IsActive) return (true, "Talk timer is already off");
        RunOnUi(() =>
        {
            engine.Stop();
            timer.Stop();
            Status = TalkTimerStatus.Idle;
            window?.Hide();
            window?.ResetCustomPosition();
            SyncTeleprompter(running: false);
            Changed?.Invoke();
        });
        return (true, "Talk timer stopped");
    }

    public (bool Ok, string Message) Pause()
    {
        if (engine.Phase != TalkTimerPhase.Running)
            return (true, engine.Phase == TalkTimerPhase.Paused ? "Talk timer is already paused" : "Talk timer is not running");

        RunOnUi(() =>
        {
            if (engine.Pause(Now))
            {
                Status = engine.StatusAt(settings, Now);
                window?.Update(Status);
                SyncTeleprompter(running: false);
                Changed?.Invoke();
            }
        });
        return (true, "Talk timer paused");
    }

    public (bool Ok, string Message) Resume()
    {
        if (engine.Phase != TalkTimerPhase.Paused)
            return (true, engine.Phase == TalkTimerPhase.Running ? "Talk timer is already running" : "Talk timer is not paused");

        RunOnUi(() =>
        {
            if (engine.Resume(Now))
            {
                if (!timer.IsEnabled) timer.Start();
                Status = engine.StatusAt(settings, Now);
                ShowPillIfEnabled(resetPosition: false);
                SyncTeleprompter(running: true);
                Changed?.Invoke();
            }
        });
        return (true, "Talk timer resumed");
    }

    public (bool Ok, string Message) Toggle(int? minutes = null) =>
        engine.IsActive ? Stop() : Start(minutes);

    public (bool Ok, string Message) Adjust(int minutes)
    {
        if (minutes == 0 || minutes < -60 || minutes > 60)
            return (false, "minutes is from -60 to 60 (non-zero).");
        if (!engine.IsActive)
            return (false, "Talk timer is not active.");

        var changed = false;
        RunOnUi(() =>
        {
            changed = engine.Adjust(minutes, settings, Now);
            if (changed)
            {
                if (engine.Phase == TalkTimerPhase.Running && !timer.IsEnabled) timer.Start();
                Status = engine.StatusAt(settings, Now);
                ShowPillIfEnabled(resetPosition: false);
                Changed?.Invoke();
            }
        });
        if (!changed) return (false, "Cannot adjust the talk timer right now.");
        var sign = minutes > 0 ? "+" : "";
        return (true, $"Talk timer adjusted by {sign}{minutes} min");
    }

    public void EnsureOnScreen()
    {
        RunOnUi(() => window?.EnsureOnScreen());
    }

    private void OnTick()
    {
        if (!engine.IsActive) { timer.Stop(); return; }
        var now = Now;
        var cues = engine.Tick(settings, now);
        foreach (var cue in cues)
        {
            if (settings.HapticTarget != TalkTimerHapticTarget.Off)
            {
                try { host.PlayHaptic(cue.DeviceKind, cue.Waveform); }
                catch (Exception e) { Log.Warn("talk-timer: haptic cue failed: " + e.Message); }
            }
            if (!settings.ShowPill)
                FlashHud.Show($"Talk timer: {cue.Label}", 2.0);
        }
        Status = engine.StatusAt(settings, now);
        if (window is { IsVisible: true }) window.Update(Status);
        Changed?.Invoke();
    }

    private void OnTeleprompterRunningChanged(bool running, bool stopAsked)
    {
        if (!settings.SyncWithTeleprompter || syncingTeleprompter || disposed) return;
        syncingTeleprompter = true;
        try
        {
            if (running)
            {
                if (engine.Phase == TalkTimerPhase.Idle)
                {
                    engine.Start(settings.DurationMinutes, settings, Now);
                    if (!timer.IsEnabled) timer.Start();
                    Status = engine.StatusAt(settings, Now);
                    ShowPillIfEnabled(resetPosition: true);
                    Changed?.Invoke();
                }
                else if (engine.Phase == TalkTimerPhase.Paused)
                {
                    engine.Resume(Now);
                    if (!timer.IsEnabled) timer.Start();
                    Status = engine.StatusAt(settings, Now);
                    ShowPillIfEnabled(resetPosition: false);
                    Changed?.Invoke();
                }
            }
            else if (stopAsked && engine.Phase == TalkTimerPhase.Running)
            {
                engine.Pause(Now);
                Status = engine.StatusAt(settings, Now);
                window?.Update(Status);
                Changed?.Invoke();
            }
        }
        finally
        {
            syncingTeleprompter = false;
        }
    }

    private void SyncTeleprompter(bool running)
    {
        if (!settings.SyncWithTeleprompter || syncingTeleprompter) return;
        syncingTeleprompter = true;
        try
        {
            if (running)
            {
                if (teleprompter.HasScript && !teleprompter.IsRunning) teleprompter.Play();
            }
            else
            {
                if (teleprompter.IsRunning) teleprompter.Pause();
            }
        }
        finally
        {
            syncingTeleprompter = false;
        }
    }

    private void EnsureWindow()
    {
        if (window != null) return;
        window = new TalkTimerWindow(settings);
        window.PauseResumeClicked += () =>
        {
            if (engine.Phase == TalkTimerPhase.Running) Pause();
            else if (engine.Phase == TalkTimerPhase.Paused) Resume();
        };
        window.PlusOneClicked += () => Adjust(1);
        window.StopClicked += () => Stop();
    }

    private void ShowPillIfEnabled(bool resetPosition)
    {
        if (!settings.ShowPill) { window?.Hide(); return; }
        EnsureWindow();
        if (resetPosition) window!.ResetCustomPosition();
        window!.ApplySettings(settings, positionChanged: resetPosition);
        window.Update(Status);
        if (!window.IsVisible) window.Show();
    }

    private void RunOnUi(Action action)
    {
        if (ui.CheckAccess()) action();
        else ui.Invoke(action);
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        teleprompter.RunningChanged -= OnTeleprompterRunningChanged;
        RunOnUi(() =>
        {
            timer.Stop();
            window?.Close();
            window = null;
        });
    }
}
