using System.Windows;
using System.Windows.Threading;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Native;
using Perch.Pointer.Core;
using Perch.Pointer.Core.HyperKey;

namespace Perch.Pointer.HyperKey;

/// <summary>
/// Windows Hyper key runtime using HookEngine's priority IHyperKeyHook slot (no registry Scancode Map).
/// Includes a 30s safety watchdog, AltGr synthetic Left Ctrl suppression when Right Alt is Hyper,
/// mouse-button chord tracking, key-capture swallow callback for "Another key...", and automatic release
/// on pause, suspend/lock/disconnect/logoff/resume, disable, and exit.
/// </summary>
internal sealed class HyperKeyController : IDisposable
{
    private static readonly TimeSpan WatchdogTimeout = TimeSpan.FromSeconds(30);

    private readonly IPerchHost host;
    private readonly Dispatcher ui;
    private readonly object gate = new();
    private readonly HyperKeyMachine machine = new();
    private readonly DispatcherTimer watchdog;
    private HyperKeySettings settings = new();
    private volatile ushort sourceVk;
    private volatile bool enabled;
    private volatile bool rightOptionActive;
    private Action<ushort?>? captureCallback;
    private bool disposed;

    public event Action? StatusChanged;

    public HyperKeyController(IPerchHost host, Dispatcher ui)
    {
        this.host = host;
        this.ui = ui;
        watchdog = new DispatcherTimer(DispatcherPriority.Normal, ui) { Interval = WatchdogTimeout };
        watchdog.Tick += (_, _) =>
        {
            watchdog.Stop();
            Log.Warn("Hyper key: 30s safety watchdog released held modifiers");
            ReleaseHeld();
        };
        host.SetHyperKeyHook(OnKey, OnMouseDown);
    }

    public string StatusText
    {
        get
        {
            if (!settings.Enabled) return "Off";
            if (sourceVk == 0) return "Could not apply: unsupported key";
            return $"Active ({settings.Source.Title})";
        }
    }

    public void Apply(AppConfig config)
    {
        var next = PointerConfig.HyperKey(config);
        lock (gate)
        {
            var wasEnabled = enabled;
            var oldSource = sourceVk;
            settings = next.Clone();
            machine.TapAction = settings.EffectiveTapAction;
            machine.ShortcutConfigured = settings.HasTapShortcut;
            sourceVk = HyperKeyMapping.VkForSource(settings.Source) ?? 0;
            enabled = settings.Enabled && sourceVk != 0;
            rightOptionActive = enabled && settings.Source.Equals(HyperSource.RightOption);
            if ((wasEnabled && !enabled) || oldSource != sourceVk)
                ResetLocked();
        }
        StatusChanged?.Invoke();
    }

    /// <summary>Capture the next physical key press for "Another key..." (Esc cancels and returns null).</summary>
    public void BeginKeyCapture(Action<ushort?> onCaptured)
    {
        lock (gate) captureCallback = onCaptured;
    }

    public void CancelKeyCapture()
    {
        lock (gate) captureCallback = null;
    }

    public void ReleaseHeld()
    {
        lock (gate) ResetLocked();
    }

    private void ResetLocked()
    {
        var chordUsed = machine.KeyboardChordUsed;
        var outputs = machine.Handle(HyperKeyEvent.Reset);
        StopWatchdog();
        DispatchOutputs(outputs, chordUsed);
    }

    private bool OnKey(ushort vk, uint scanCode, uint flags, bool down)
    {
        if (disposed) return false;
        Action<ushort?>? captured = null;
        ushort? capturedVk = null;
        IReadOnlyList<HyperKeyOutput> outputs = Array.Empty<HyperKeyOutput>();
        bool chordUsed = false;

        lock (gate)
        {
            if (captureCallback != null)
            {
                if (!down) return true;
                captured = captureCallback;
                captureCallback = null;
                capturedVk = vk == VirtualKeys.Escape ? null : vk;
                ui.BeginInvoke(() => captured(capturedVk));
                return true;
            }

            if (!enabled) return false;

            // AltGr on international keyboards emits a synthetic Left Ctrl (scanCode 0x21D or extended 0x1D)
            // immediately before Right Alt. Do not count it as a chord when Right Alt is the Hyper key.
            if (rightOptionActive && vk == VirtualKeys.LControl && (scanCode == 0x21D || (scanCode == 0x1D && (flags & Win32.LLKHF_EXTENDED) != 0)))
                return false;

            if (vk == sourceVk)
            {
                chordUsed = machine.KeyboardChordUsed;
                outputs = machine.Handle(down ? HyperKeyEvent.TriggerDown : HyperKeyEvent.TriggerUp);
                if (down && machine.IsHeld) StartWatchdog();
                else if (!down) StopWatchdog();
            }
            else if (down && machine.IsHeld)
            {
                machine.Handle(HyperKeyEvent.OtherKeyDown);
                return false;
            }
            else
            {
                return false;
            }
        }

        var swallow = false;
        foreach (var o in outputs)
        {
            if (o == HyperKeyOutput.Swallow) { swallow = true; continue; }
            DispatchOutput(o, chordUsed);
        }
        return swallow;
    }

    private void OnMouseDown()
    {
        if (disposed || !enabled) return;
        lock (gate)
        {
            if (machine.IsHeld) machine.Handle(HyperKeyEvent.OtherMouseDown);
        }
    }

    private void DispatchOutputs(IReadOnlyList<HyperKeyOutput> outputs, bool chordUsed)
    {
        foreach (var o in outputs)
            if (o != HyperKeyOutput.Swallow) DispatchOutput(o, chordUsed);
    }

    private void DispatchOutput(HyperKeyOutput output, bool chordUsed)
    {
        switch (output)
        {
            case HyperKeyOutput.ModifiersDown:
                InputSender.SendHyperDown();
                break;
            case HyperKeyOutput.ModifiersUp:
                InputSender.SendHyperUp(chordUsed);
                break;
            case HyperKeyOutput.TapEscape:
                InputSender.SendEscapeTap();
                break;
            case HyperKeyOutput.TapCapsLock:
                InputSender.SendCapsLockToggle();
                break;
            case HyperKeyOutput.TapShortcut:
                var chord = MacShortcuts.ToChordText(settings.TapKeyCode, settings.TapModifiers);
                if (VirtualKeys.ParseChord(chord) is { } keys)
                    InputSender.Tap(keys);
                break;
        }
    }

    private void StartWatchdog() => ui.BeginInvoke(() => { watchdog.Stop(); if (!disposed) watchdog.Start(); });
    private void StopWatchdog() => ui.BeginInvoke(() => watchdog.Stop());

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        ReleaseHeld();
        host.SetHyperKeyHook(null, null);
        watchdog.Stop();
    }
}
