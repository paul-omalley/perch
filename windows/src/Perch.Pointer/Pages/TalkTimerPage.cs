using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using Perch.Core.Design;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Presenting;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// Talk Timer &amp; Haptic Pacing Coach: countdown controls, quick presets, haptic pacing cues on compatible Logitech devices,
/// screen-share-excluded floating pill settings, and opt-in Teleprompter sync.
/// </summary>
internal sealed class TalkTimerPage : PresentingPageBase
{
    private long quietUntil;
    private System.Windows.Threading.DispatcherTimer? settleTimer;

    public override string Id => "pointer.shared.talktimer";
    public override string Title => "Talk Timer";
    public override SymbolRegular Icon => SymbolRegular.Timer24;
    public override int Order => 36;
    protected override string Detail => "Countdown timer with haptic pacing cues on compatible Logitech devices and a screen-share-excluded floating pill.";

    private static TalkTimerService? Service => PointerFeature.Current?.TalkTimer;

    protected override void Watch(Action changed, out Action stop)
    {
        var s = Service;
        void OnConfig() { if (Environment.TickCount64 >= quietUntil) changed(); }
        if (s != null) s.Changed += changed;
        Host.ConfigChanged += OnConfig;
        stop = () =>
        {
            if (s != null) s.Changed -= changed;
            Host.ConfigChanged -= OnConfig;
        };
    }

    private void RebuildAfterSettle()
    {
        quietUntil = Environment.TickCount64 + 450;
        settleTimer?.Stop();
        settleTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        settleTimer.Tick += (_, _) => { settleTimer?.Stop(); Rebuild(); };
        settleTimer.Start();
    }

    public override void Closed()
    {
        settleTimer?.Stop();
        settleTimer = null;
        base.Closed();
    }

    private void Update(Action<TalkTimerSettings> change, bool rebuild = false)
    {
        var copy = PointerConfig.Copy(Host.Config);
        PointerConfig.UpdateTalkTimer(copy, change);
        Host.UpdateConfig(copy);
        if (rebuild) Rebuild();
    }

    protected override IEnumerable<UIElement> Sections()
    {
        var service = Service;
        var s = PointerConfig.TalkTimer(Host.Config).Normalized();
        var status = service?.Status ?? TalkTimerStatus.Idle;

        // Live controls
        var buttons = new WrapPanel();
        if (!status.IsActive)
        {
            buttons.Children.Add(Ui.ButtonFor($"Start {s.DurationMinutes} min", () => { service?.Start(s.DurationMinutes); Rebuild(); }, SymbolRegular.Play24, accent: true));
        }
        else
        {
            if (status.Phase == TalkTimerPhase.Running)
                buttons.Children.Add(Ui.ButtonFor("Pause", () => { service?.Pause(); Rebuild(); }, SymbolRegular.Pause24, accent: true));
            else if (status.Phase == TalkTimerPhase.Paused)
                buttons.Children.Add(Ui.ButtonFor("Resume", () => { service?.Resume(); Rebuild(); }, SymbolRegular.Play24, accent: true));
            buttons.Children.Add(Ui.ButtonFor("+1 min", () => { service?.Adjust(1); Rebuild(); }, SymbolRegular.Add24));
            buttons.Children.Add(Ui.ButtonFor("+5 min", () => { service?.Adjust(5); Rebuild(); }));
            buttons.Children.Add(Ui.ButtonFor("-1 min", () => { service?.Adjust(-1); Rebuild(); }));
            buttons.Children.Add(Ui.ButtonFor("Stop", () => { service?.Stop(); Rebuild(); }, SymbolRegular.Stop24));
        }

        var statusTitle = status.IsActive ? $"Status: {status.DisplayText}" : "Ready to start";
        var statusDetail = status.Phase switch
        {
            TalkTimerPhase.Overtime => "Counting up overtime. Add minutes to restart the countdown or stop the timer.",
            TalkTimerPhase.Paused => "Countdown is paused. Resume when you continue.",
            TalkTimerPhase.Running => $"Urgency: {status.Urgency}. Haptic cues fire automatically at your thresholds.",
            _ => "Use Start, a quick preset below, Home, the tray panel, or perch talk-timer start.",
        };

        var presetButtons = new WrapPanel();
        foreach (var preset in TalkTimerSettings.Presets)
        {
            var m = preset;
            presetButtons.Children.Add(Ui.ButtonFor($"{m} min", () => { service?.Start(m); Rebuild(); }));
        }

        yield return Ui.Section("Timer", null,
            Ui.Row(statusTitle, statusDetail, buttons),
            Ui.Row("Quick start", "Starts the timer immediately for the chosen length.", presetButtons),
            Ui.SliderRow("Default duration", "Used when starting without a specific length.",
                TalkTimerSettings.MinDurationMinutes, TalkTimerSettings.MaxDurationMinutes, s.DurationMinutes,
                v => Update(t => t.DurationMinutes = (int)Math.Round(v)),
                v => $"{(int)Math.Round(v)} min", step: 1, unit: "min").Anchor("talk-timer.duration"));

        // Haptic pacing cues
        var hapticRows = new List<UIElement>();
        if (service != null && s.HapticTarget != TalkTimerHapticTarget.Off && !service.HasHapticHardware())
            hapticRows.Add(Ui.Notice("No compatible haptic Logitech device (Spotlight 2 or MX Master 4) is connected right now. The timer pill and on-screen cues still work.", StatusTone.Info));

        var targets = TalkTimerHapticTargetExtensions.All;
        var targetIndex = targets.ToList().IndexOf(s.HapticTarget);
        hapticRows.Add(Ui.ComboRow("Haptic device", "Which Logitech device receives pacing vibrations.",
            targets, Math.Max(0, targetIndex), t => t.Title(),
            t => Update(x => x.HapticTarget = t, rebuild: true)).Anchor("talk-timer.haptics"));

        var choices = TalkTimerSettings.HapticChoices;
        int ChoiceIndex(int waveform) => Math.Max(0, choices.ToList().FindIndex(c => c.Id == waveform));

        hapticRows.Add(Ui.ToggleRow("Halfway cue", "Buzz once when half of the talk has elapsed.",
            s.HalfwayCue, v => Update(t => t.HalfwayCue = v)));
        hapticRows.Add(WaveformRow("Halfway pattern", choices, ChoiceIndex(s.HalfwayWaveform),
            id => Update(t => t.HalfwayWaveform = id), () => service?.TestHaptic(s.HalfwayWaveform)));

        hapticRows.Add(Ui.TextRow("Warning minutes", "Comma-separated minutes remaining to buzz (for example 5, 2, 1).",
            TalkTimerSettings.FormatWarningMinutes(s.WarningMinutes),
            text =>
            {
                quietUntil = Environment.TickCount64 + 450;
                Update(t => t.WarningMinutes = TalkTimerSettings.ParseWarningMinutes(text), rebuild: false);
                RebuildAfterSettle();
            }, width: 180, placeholder: "5, 2, 1"));
        hapticRows.Add(WaveformRow("Warning pattern", choices, ChoiceIndex(s.WarningWaveform),
            id => Update(t => t.WarningWaveform = id), () => service?.TestHaptic(s.WarningWaveform)));

        hapticRows.Add(WaveformRow("Time's up pattern", choices, ChoiceIndex(s.EndWaveform),
            id => Update(t => t.EndWaveform = id), () => service?.TestHaptic(s.EndWaveform)));

        hapticRows.Add(Ui.SliderRow("Overtime repeat", "Repeat the time's up vibration every N minutes past zero (0 disables repeats).",
            0, TalkTimerSettings.MaxOvertimeRepeatMinutes, s.OvertimeRepeatMinutes,
            v => Update(t => t.OvertimeRepeatMinutes = (int)Math.Round(v)),
            v => (int)Math.Round(v) == 0 ? "Off" : $"Every {(int)Math.Round(v)} min", step: 1, unit: "min"));

        yield return Ui.Section("Haptic pacing cues",
            "Silent vibrations keep you on time without glancing at the screen. Test buttons play directly on the selected device.",
            hapticRows.ToArray());

        // Floating pill
        var positions = TalkTimerPositionExtensions.All;
        var posIndex = positions.ToList().IndexOf(s.PillPosition);
        yield return Ui.Section("Floating pill",
            "Drag the pill anywhere while it is visible. When hidden, pacing cues flash briefly on screen instead.",
            Ui.ToggleRow("Show floating pill", "Display a compact countdown pill above other windows.",
                s.ShowPill, v => Update(t => t.ShowPill = v)),
            Ui.ToggleRow("Hide from screen sharing", "Uses Windows WDA_EXCLUDEFROMCAPTURE to keep the pill out of shares and recordings.",
                s.ExcludeFromCapture, v => Update(t => t.ExcludeFromCapture = v)).Anchor("talk-timer.capture"),
            Ui.ComboRow("Default position", "Where the pill appears when started.",
                positions, Math.Max(0, posIndex), p => p.Title(),
                p => Update(t => t.PillPosition = p)),
            Ui.SliderRow("Opacity", "How solid the floating pill appears.",
                40, 100, Math.Round(s.PillOpacity * 100),
                v => Update(t => t.PillOpacity = Math.Clamp(v / 100.0, TalkTimerSettings.MinOpacity, TalkTimerSettings.MaxOpacity)),
                v => $"{(int)Math.Round(v)}%", step: 2, unit: "%"));

        // Teleprompter sync
        yield return Ui.Section("Teleprompter sync", null,
            Ui.ToggleRow("Sync with Teleprompter", "Opt-in: starting, pausing or resuming the Teleprompter also controls the Talk Timer, and vice versa.",
                s.SyncWithTeleprompter, v => Update(t => t.SyncWithTeleprompter = v)).Anchor("talk-timer.teleprompter"));
    }

    private static FrameworkElement WaveformRow(string title, IReadOnlyList<TalkTimerHapticChoice> choices, int selected, Action<int> changed, Action onTest)
    {
        var box = new ComboBox { Width = 190, Margin = new Thickness(0, 0, 8, 0) };
        foreach (var c in choices) box.Items.Add(TalkTimerSettings.HapticLabel(c.Id));
        box.SelectedIndex = Math.Clamp(selected, 0, Math.Max(0, choices.Count - 1));
        box.SelectionChanged += (_, _) =>
        {
            if (box.SelectedIndex >= 0 && box.SelectedIndex < choices.Count) changed(choices[box.SelectedIndex].Id);
        };
        var panel = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        panel.Children.Add(box);
        panel.Children.Add(Ui.ButtonFor("Test", onTest, SymbolRegular.Flash24));
        return Ui.Row(title, null, panel);
    }
}
