using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core.Momentum;
using Perch.Touchpad.Core;
using Wpf.Ui.Controls;
using TextBlock = System.Windows.Controls.TextBlock;

namespace Perch.Touchpad;

/// <summary>
/// The Touchpad page: whether Perch is watching the pad, a live test (fingers, the last gesture, the biggest contact) that listens only
/// while this page is open, a drawing of the pad with its corner zones, the overlap warning with Windows' own gestures, and the
/// tuning sliders. Settings are stored where the Mac keeps them (<c>deviceSettings.trackpad.trackpad</c>), saved a moment after the
/// last change so dragging a slider does not write the file on every step.
/// </summary>
internal sealed class TouchpadPage : PerchPage
{
    private readonly TouchpadFeature feature;
    private DispatcherTimer? tick;
    private DispatcherTimer? commitTimer;
    private bool opened;
    private TouchpadSettings current = new();
    private bool dirty;

    private TextBlock? fingers, last, biggest, waiting;
    private PadView? padView;

    public TouchpadPage(TouchpadFeature feature) { this.feature = feature; }

    public override string Id => "touchpad.gestures";
    public override string Title => "Touchpad";
    public override string? Subtitle => "Gestures on your Precision Touchpad";
    public override SymbolRegular Icon => SymbolRegular.HandDraw24;
    public override int Order => 10;

    public override FrameworkElement Build(PageContext ctx)
    {
        try
        {
            Release();
            return BuildCore(ctx);
        }
        catch (Exception e)
        {
            Log.Error("Touchpad page failed to build", e);
            Release();
            return Ui.ScrollPage(Ui.PageHeader(Title, Subtitle), Ui.Notice("This page could not be shown: " + e.Message, StatusTone.Bad));
        }
    }

    private FrameworkElement BuildCore(PageContext ctx)
    {
        var host = ctx.Host;
        var monitor = feature.Monitor;
        var boundSet = TouchpadConfig.BoundGestures(host.Config);
        current = TouchpadConfig.Settings(host.Config);
        var content = new List<UIElement>();

        // ---- the state of things
        if (feature.PadCount == 0)
            content.Add(Ui.Notice("Perch could not find a Precision Touchpad. Perch can only read Precision Touchpads; an older mouse-style touchpad driver does not expose its fingers. If this computer has a touchpad that Windows lists as a Precision Touchpad (Settings, Bluetooth and devices, Touchpad), unplug and replug it, or restart Perch.", StatusTone.Warning));
        else if (monitor?.Problem is { } problem)
            content.Add(Ui.Notice(problem + ". Gestures will not work on this touchpad, and nothing else is affected.", StatusTone.Bad));
        else if (host.IsPaused)
            content.Add(Ui.Notice("Perch is paused, so no gesture runs an action. The test below still works.", StatusTone.Warning));
        else if (boundSet.Count == 0)
            content.Add(Ui.Notice("No touchpad gesture has an action yet, so Perch is not reading the pad. Choose one on the Buttons page (it is listed there like a mouse button) and Perch starts watching. The test below works whenever this page is open.", StatusTone.Info));
        else
            content.Add(Ui.Notice($"Perch is watching the touchpad for {boundSet.Count} gesture{(boundSet.Count == 1 ? "" : "s")} with an action. It only watches: the touchpad still behaves as Windows has it set.", StatusTone.Good));

        // ---- Windows' own gestures
        var overlaps = TouchpadSystemGestures.Conflicts(boundSet, SystemGestureReader.Read());
        if (overlaps.Count > 0)
        {
            var warn = Ui.Notice("Windows has gestures of its own that do the same thing as ones you have set here. Both will happen.\n" + string.Join("\n", overlaps.Select(o => "• " + o)), StatusTone.Warning);
            var open = Ui.ButtonFor("Open Windows touchpad settings", OpenWindowsSettings, SymbolRegular.Settings24);
            var wrapper = new StackPanel();
            wrapper.Children.Add(warn);
            wrapper.Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, -6, 0, 16), Children = { open } });
            content.Add(wrapper);
        }

        // ---- the live test
        fingers = Ui.Text("0", 14, FontWeights.SemiBold, wrap: false);
        last = Ui.Text("none yet", 14, FontWeights.SemiBold, wrap: false);
        biggest = Ui.Text("none", 14, FontWeights.SemiBold, wrap: false);
        waiting = Ui.Caption("Waiting for the touchpad. Put a finger on it.");
        padView = new PadView(monitor?.Snapshot ?? new TouchpadSnapshot(), monitor?.Snapshot.WidthMm ?? 0, monitor?.Snapshot.HeightMm ?? 0) { Margin = new Thickness(0, 12, 0, 4) };
        padView.Update(boundSet, current.CornerSize);
        var strip = Ui.Horizontal(
            Ui.Stack(Ui.Caption("Fingers on the pad"), fingers).WithMargin(0, 0, 36, 0),
            Ui.Stack(Ui.Caption("Last gesture"), last).WithMargin(0, 0, 36, 0),
            Ui.Stack(Ui.Caption("Biggest contact"), biggest));
        content.Add(Ui.Section("Test", "Touch the pad: you see what Perch reads, and which gesture it recognises. Nothing runs from here.",
            Ui.Stack(strip, padView, waiting)));

        // ---- tuning
        content.Add(BuildMomentumSection(host));
        content.Add(Ui.Section("Taps", "A tap is a quick touch with all the fingers landing together.",
            Slider("Tap speed", "A tap is over within this long.", 0.1, 0.6, current.TapTime, v => current.TapTime = v, v => $"{v:0.00} s", 0.01),
            Slider("Wiggle allowed", "Fingers that move further than this are not tapping. A share of the pad's width.", 0.01, 0.10, current.TapTravel, v => current.TapTravel = v, Percent, 0.005),
            Slider("Landing together", "The fingers of a tap have to touch down within this long of the first.", 0.04, 0.30, current.TapGroupWindow, v => current.TapGroupWindow = v, v => $"{v:0.00} s", 0.01)));
        content.Add(Ui.Section("Swipes", "Three or four fingers moving together in one direction.",
            Slider("Swipe distance", "How far the fingers travel together, as a share of the pad.", 0.05, 0.40, current.SwipeDistance, v => current.SwipeDistance = v, Percent, 0.01),
            Slider("Straightness", "How much further a swipe goes along its direction than across it. Higher is stricter about diagonals.", 1.0, 4.0, current.SwipeAxisRatio, v => current.SwipeAxisRatio = v, v => $"{v:0.0} x", 0.1)));
        content.Add(Ui.Section("Corners and palms", null,
            Slider("Corner size", "How big each corner zone is, as a share of the pad. The shaded squares above.", 0.08, 0.35, current.CornerSize, v => { current.CornerSize = v; padView?.Update(TouchpadConfig.BoundGestures(host.Config), v); }, Percent, 0.01),
            Slider("Palm size", "Contacts wider than this are treated as a palm and ignored. 30 mm is a good start. A pad that does not report contact size marks its own palms, so this does nothing there.", 0.5, 8.0, current.PalmSize, v => current.PalmSize = v, v => $"{v * TouchpadLayout.MmPerSizeUnit:0} mm", 0.1),
            Slider("Pause after a gesture", "Nothing else counts for this long, so one gesture is one event.", 0.1, 0.8, current.Debounce, v => current.Debounce = v, v => $"{v:0.00} s", 0.01)));
        content.Add(Ui.Section(null, null,
            Ui.Row("Back to the standard feel", "Puts every slider on this page back where it started.", Ui.ButtonFor("Reset", () =>
            {
                current = new TouchpadSettings { Extra = current.Extra };
                dirty = true;
                CommitNow();
                ctx.Navigate(Id);
            }))));
        content.Add(Ui.Caption("Gestures that Windows also uses (three and four finger taps and swipes) happen as well, because Perch only watches the touchpad. Switch them to Nothing in Windows' touchpad settings if you want only Perch's action."));

        var page = Ui.ScrollPage(Ui.PageHeader(Title, Subtitle), content.ToArray());

        // The pad is only listened to while this page is shown (and whenever a gesture is bound).
        opened = true;
        feature.PageOpened();
        monitor = feature.Monitor;
        if (monitor != null) monitor.ApplySettings(current);
        tick = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(80) };
        tick.Tick += (_, _) => Refresh();
        tick.Start();
        Refresh();
        return page;
    }

    private static string Percent(double v) => $"{v * 100:0.#}%";

    private UIElement Slider(string title, string description, double min, double max, double value, Action<double> set, Func<double, string> format, double step) =>
        Ui.SliderRow(title, description, min, max, value, v => { set(v); Changed(); }, format, step);

    private void Changed()
    {
        dirty = true;
        feature.Monitor?.ApplySettings(current);          // the test responds at once; the file is written a moment later
        commitTimer ??= new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(400) };
        commitTimer.Tick -= OnCommit;
        commitTimer.Tick += OnCommit;
        commitTimer.Stop();
        commitTimer.Start();
    }

    private void OnCommit(object? sender, EventArgs e) => CommitNow();

    private void CommitNow()
    {
        commitTimer?.Stop();
        if (!dirty) return;
        dirty = false;
        var host = feature.Host;
        if (host == null) return;
        try
        {
            var copy = TouchpadConfig.Copy(host.Config);
            TouchpadConfig.SetSettings(copy, current.Clone());
            host.UpdateConfig(copy);
        }
        catch (Exception e) { Log.Error("Could not save the touchpad settings", e); }
    }

    /// <summary>Update the live readout. Cheap, and only while the page is shown.</summary>
    private void Refresh()
    {
        try
        {
            var m = feature.Monitor;
            if (m == null || fingers == null || last == null || biggest == null) return;
            var s = m.Snapshot;
            fingers.Text = s.Fingers.ToString();
            last.Text = s.LastGesture is { } g ? $"{g.Title()} ({Ago(s.LastGestureAt)})" : "none yet";
            biggest.Text = s.Heard && s.Largest > 0 ? $"{s.Largest * TouchpadLayout.MmPerSizeUnit:0} mm" : (s.Heard && !s.ReportsSize ? "not reported" : "none");
            if (waiting != null) waiting.Visibility = s.Heard || !m.Listening ? Visibility.Collapsed : Visibility.Visible;
            padView?.InvalidateVisual();
        }
        catch (Exception e) { Log.Warn("Touchpad page refresh failed: " + e.Message); }
    }

    private static string Ago(DateTime at)
    {
        var s = (DateTime.Now - at).TotalSeconds;
        return s < 2 ? "just now" : s < 90 ? $"{s:0} s ago" : "a while ago";
    }

    private UIElement BuildMomentumSection(IPerchHost host)
    {
        var panel = new StackPanel();
        void EditMomentum(Action<Perch.Pointer.Core.Momentum.MomentumSettings> change)
        {
            var copy = TouchpadConfig.Copy(host.Config);
            Perch.Pointer.Core.PointerConfig.EditMomentum(copy, TouchpadGestures.DeviceKind, change);
            host.UpdateConfig(copy);
        }
        void Render()
        {
            panel.Children.Clear();
            var m = Perch.Pointer.Core.PointerConfig.Momentum(host.Config, TouchpadGestures.DeviceKind);
            var c = m.Cursor;
            panel.Children.Add(Ui.ToggleRow("Cursor coast", "After a flick on the touchpad, the pointer keeps gliding.", c.Enabled, on =>
            {
                EditMomentum(x => x.Cursor.Enabled = on);
                Render();
            }).Anchor("momentum.cursor"));
            if (c.Enabled)
            {
                panel.Children.Add(Ui.Divider());
                panel.Children.Add(Ui.SliderRow("Coast glide", "How long the pointer glides after a flick.", 0, 1, c.Tuning.Glide,
                    v => EditMomentum(x => x.Cursor.Tuning.MoveGlide(v)), v => $"{v:0.00}", 0.05));
                panel.Children.Add(Ui.SliderRow("Coast firmness", "0 fades slowly; 1 stops more firmly.", 0, 1, c.Tuning.Firmness,
                    v => EditMomentum(x => x.Cursor.Tuning.MoveFirmness(v)), v => $"{v:0.00}", 0.05));
                panel.Children.Add(Ui.SliderRow("Coast sensitivity", "How readily a flick launches a glide.", 0, 1, c.Tuning.Sensitivity,
                    v => EditMomentum(x => x.Cursor.Tuning.MoveSensitivity(v)), v => $"{v:0.00}", 0.05));
                var edges = new[] { Perch.Pointer.Core.Momentum.MomentumEdge.Slide, Perch.Pointer.Core.Momentum.MomentumEdge.Bounce };
                panel.Children.Add(Ui.ComboRow("At screen edge", "Slide along the display edge, or bounce back.", edges, Array.IndexOf(edges, c.Edge),
                    e => e == Perch.Pointer.Core.Momentum.MomentumEdge.Bounce ? "Bounce" : "Slide",
                    e => EditMomentum(x => x.Cursor.Edge = e), 140));
                panel.Children.Add(Ui.ToggleRow("Stop on key press", "Pressing a key ends the cursor glide.", c.StopOnKey,
                    on => EditMomentum(x => x.Cursor.StopOnKey = on)));
            }
            var followsShared = Perch.Pointer.Core.PointerConfig.SharedWheel(host.Config).MomentumOnTrackpad == true;
            panel.Children.Add(Ui.Divider());
            panel.Children.Add(Ui.ToggleRow("Inertia scrolling",
                followsShared ? "Following the shared Inertia scrolling settings." : "Scrolling keeps gliding after a two-finger flick (only when Windows is not already providing inertia).",
                m.Scroll.Enabled, on =>
                {
                    if (followsShared) return;
                    EditMomentum(x => x.Scroll.Enabled = on);
                    Render();
                }));
        }
        Render();
        return Ui.Section("Coast and inertia", "Trackball-style pointer glide and scrolling momentum for Precision Touchpads.", panel);
    }

    private static void OpenWindowsSettings()
    {
        try { Process.Start(new ProcessStartInfo { FileName = TouchpadSystemGestures.SettingsUri, UseShellExecute = true }); }
        catch (Exception e) { Log.Warn("Could not open Windows touchpad settings: " + e.Message); }
    }

    public override void Closed() => Release();

    /// <summary>Stop the timers, save any change not yet saved, and let go of the listening this page asked for.</summary>
    private void Release()
    {
        try
        {
            tick?.Stop(); tick = null;
            CommitNow();
            commitTimer?.Stop(); commitTimer = null;
        }
        catch (Exception e) { Log.Warn("Touchpad page cleanup failed: " + e.Message); }
        if (opened) { opened = false; feature.PageClosed(); }
        fingers = last = biggest = waiting = null;
        padView = null;
    }
}
