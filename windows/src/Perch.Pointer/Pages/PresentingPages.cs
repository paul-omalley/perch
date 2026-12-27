using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Presenting;
using Wpf.Ui.Controls;

namespace Perch.Pointer.Pages;

/// <summary>
/// What the three presenting-tool pages share: a body that is built again when the tool is turned on or off elsewhere (the tray menu, a button), so the
/// switches on the page always say what is true. Whether a tool is on is never saved; only its look and behaviour are settings.
/// </summary>
internal abstract class PresentingPageBase : PointerPageBase
{
    // Made again by every Build (see Body): the shell keeps one page object and builds it each time the page is opened, and an element can only have one
    // parent, so a container made once would still belong to the first build's page when the second build tried to add it to its own.
    private StackPanel container = new();
    private DispatcherTimer? clock;
    private Action? unsubscribe;

    protected override bool IsShared => true;
    public override string? Subtitle => Detail;
    protected abstract string Detail { get; }
    protected abstract IEnumerable<UIElement> Sections();
    /// <summary>The service's change event, to follow it for as long as the page is open.</summary>
    protected abstract void Watch(Action changed, out Action stop);

    /// <summary>The live preview to dock under the page, built once per time the page is shown, or null for none.</summary>
    protected virtual FrameworkElement? CreateDock() => null;

    protected override IEnumerable<UIElement> Body()
    {
        Dock = CreateDock();
        container = new StackPanel();
        Rebuild();
        unsubscribe?.Invoke();
        Watch(() => ui.BeginInvoke(new Action(Rebuild)), out var stop);
        unsubscribe = stop;
        yield return container;
    }

    private readonly Dispatcher ui = System.Windows.Application.Current.Dispatcher;

    protected void Rebuild()
    {
        CommitNow();
        container.Children.Clear();
        UIElement[] parts;
        try { parts = Sections().ToArray(); }
        catch (Exception e) { Log.Error($"The page '{Id}' failed to build", e); parts = new[] { Ui.Notice("This part could not be shown: " + e.Message, StatusTone.Bad) }; }
        foreach (var p in parts) container.Children.Add(p);
    }

    /// <summary>Rebuild every second while open (for a countdown).</summary>
    protected void TickEverySecond()
    {
        clock?.Stop();
        clock = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        clock.Tick += (_, _) => Rebuild();
        clock.Start();
    }

    /// <summary>A row to record the tool's global shortcut (see <see cref="ToolShortcutRow"/>).</summary>
    protected UIElement ShortcutRow(PresentingTool tool, string title, string description, int? code, IReadOnlyList<string> mods, Action<int?, List<string>> store)
        => ToolShortcutRow.Make(tool, title, description, code, mods, store, CommitNow);

    public override void Closed()
    {
        clock?.Stop(); clock = null;
        unsubscribe?.Invoke(); unsubscribe = null;
        base.Closed();
    }
}

// ---- Keep Awake

internal sealed class KeepAwakePage : PresentingPageBase
{
    private KeepAwakeSettings local = new();

    public override string Id => "pointer.shared.keepawake";
    public override string Title => "Keep Awake";
    public override SymbolRegular Icon => SymbolRegular.WeatherSunny24;
    public override int Order => 34;
    protected override string Detail => "Stop the PC sleeping, for a set time or until you turn it off. It is never on when Perch starts.";

    private static KeepAwakeService? Service => PointerFeature.Current?.KeepAwake;

    protected override void Watch(Action changed, out Action stop)
    {
        var s = Service;
        if (s == null) { stop = () => { }; return; }
        s.Changed += changed;
        stop = () => s.Changed -= changed;
        if (s.IsOn) TickEverySecond();
    }

    private void K(Action<KeepAwakeSettings> change, bool rebuild = false)
    {
        change(local);
        Edit(c => PointerConfig.UpdateKeepAwake(c, change));
        if (rebuild) Rebuild();
    }

    /// <summary>Delete a schedule at once and offer Undo (it is put back in its place, exactly as it was).</summary>
    private void DeleteSchedule(int index, string summary)
    {
        CommitNow();
        UndoableEdit.Do(Host, $"Deleted the schedule {summary}", cfg => ConfigEdits.DeleteKeepAwakeSchedule(index, cfg) is { } undo ? undo.Restore : null,
                        afterUndo: () => Dispatcher.CurrentDispatcher.BeginInvoke(new Action(Rebuild)));
        Rebuild();
    }

    protected override IEnumerable<UIElement> Sections()
    {
        local = PointerConfig.KeepAwake(Host.Config);
        var s = local;
        var service = Service;
        var on = service?.IsOn ?? false;

        var top = new List<UIElement>
        {
            Ui.ToggleRow("Keep the PC awake", null, on, v => { if (v) service?.TurnOn(); else service?.TurnOff(); }).Anchor("awake.toggle"),
        };
        if (service != null && on)
        {
            var text = service.PausedFor is { } reason ? $"On, but not holding the PC awake right now: {reason}."
                : $"Keeping the PC awake {service.Description}.";
            top.Add(Ui.Notice(text, service.PausedFor != null ? StatusTone.Warning : StatusTone.Info));
        }
        var wrap = new WrapPanel();
        foreach (var m in KeepAwakeSettings.DurationChoices)
        {
            var minutes = m;
            var b = Ui.ButtonFor(KeepAwakeSettings.Title(minutes), () => service?.TurnOn(minutes, useDefault: false));
            b.Margin = new Thickness(0, 2, 6, 2);
            wrap.Children.Add(b);
        }
        top.Add(Ui.Row("Keep it awake for", null, wrap));
        top.Add(ShortcutRow(PresentingTool.KeepAwake, "Shortcut", "Turns Keep Awake on (for the usual time) or off from anywhere.", s.ToggleKeyCode, s.ToggleModifiers, (c, m) => K(x => { x.ToggleKeyCode = c; x.ToggleModifiers = m; })));
        yield return Ui.Section("Keep Awake", "It can also be turned on from the tray menu, and from any button (Tools > Turn Keep Awake on or off).", top.ToArray());

        // Until a time, and while an app is running.
        var untilBox = new System.Windows.Controls.TextBox { Width = 120 };
        var untilNote = new System.Windows.Controls.TextBlock { Margin = new Thickness(0, 4, 0, 0), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        void StartUntil()
        {
            var error = PointerFeature.KeepAwakeUntil(untilBox.Text);
            untilNote.Text = error ?? ""; untilNote.Visibility = error == null ? Visibility.Collapsed : Visibility.Visible;
            if (error == null) untilBox.Text = "";
        }
        untilBox.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Enter) StartUntil(); };
        var apps = PointerFeature.KeepAwakeApps().GroupBy(a => a.Name).Select(g => g.First()).ToList();
        var appChoice = apps.Count > 0 ? 0 : -1;
        var appNote = new System.Windows.Controls.TextBlock { Margin = new Thickness(0, 4, 0, 0), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        var whileRows = new List<UIElement>();
        if (apps.Count == 0) whileRows.Add(Ui.Caption("No apps with a window are open right now. Open the app first, then come back here."));
        else
        {
            whileRows.Add(Ui.ComboRow("App", "Keep Awake turns off when this app quits.", apps, 0, a => a.Name + " (" + (a.Title.Length > 40 ? a.Title[..39] + "..." : a.Title) + ")", a => appChoice = apps.IndexOf(a), 360));
            whileRows.Add(Ui.Row("Keep it awake while it is open", null, Ui.ButtonFor("Start", () =>
            {
                var error = appChoice >= 0 ? PointerFeature.KeepAwakeWhile(apps[appChoice].Pid) : "Pick an app first.";
                appNote.Text = error ?? ""; appNote.Visibility = error == null ? Visibility.Collapsed : Visibility.Visible;
            })));
        }
        whileRows.Add(appNote);
        yield return Ui.Section("Until a time", "Type a time such as 5pm, 5:30 pm or 17:30. If that time has already passed today it means the next one.",
            Ui.Row("Keep it awake until", null, Ui.Horizontal(untilBox, Ui.ButtonFor("Start", StartUntil))), untilNote);
        yield return Ui.Section("While an app is running", null, whileRows.ToArray());

        // Weekly schedules.
        var scheduleRows = new List<UIElement>();
        for (var i = 0; i < s.Schedules.Count; i++)
        {
            var index = i; var item = s.Schedules[i];
            scheduleRows.Add(Ui.Row(item.Summary, item.IsValid ? (item.Enabled ? "On" : "Off") : "Not valid, so it is ignored",
                Ui.Horizontal(
                    Ui.ButtonFor(item.Enabled ? "Turn off" : "Turn on", () => K(x => { if (index < x.Schedules.Count) x.Schedules[index].Enabled = !item.Enabled; }, rebuild: true)),
                    Ui.ButtonFor("Delete", () => DeleteSchedule(index, item.Summary)))));
        }
        if (s.Schedules.Count == 0) scheduleRows.Add(Ui.Caption("No schedules yet."));
        var phrase = new System.Windows.Controls.TextBox { Width = 330 };
        var phraseNote = new System.Windows.Controls.TextBlock { Margin = new Thickness(0, 4, 0, 0), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        void AddSchedule()
        {
            var parsed = KeepAwakeSchedules.Parse(phrase.Text);
            if (parsed == null)
            {
                phraseNote.Text = "I could not read that. Give a start and an end time in 24 hour form, and optionally the days. For example: Monday to Friday from 09:00 to 17:00.";
                phraseNote.Visibility = Visibility.Visible;
                return;
            }
            K(x => x.Schedules.Add(new KeepAwakeSchedule(parsed.Days, parsed.From, parsed.To)), rebuild: true);
        }
        phrase.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Enter) AddSchedule(); };
        scheduleRows.Add(Ui.Row("Add a schedule", "For example: weekdays 09:00 to 17:00, or every day except Saturday and Sunday from 08:30 to 18:00.", Ui.Horizontal(phrase, Ui.ButtonFor("Add", AddSchedule))));
        scheduleRows.Add(phraseNote);
        yield return Ui.Section("Schedules", "Keep Awake turns itself on and off in these windows (checked every half minute while Perch is running). If you turn it off by hand, it stays off until that window has ended. Turning it on by hand always comes first.", scheduleRows.ToArray()).Anchor("awake.schedules");

        yield return Ui.Section("When Perch starts", null,
            Ui.ToggleRow("Turn Keep Awake on when Perch starts", "For the time chosen below under \"Keep it on for\".", s.StartOnLaunch, v => K(x => x.StartOnLaunch = v)));

        var choices = new List<int?> { null }; choices.AddRange(KeepAwakeSettings.DurationChoices.Select(x => (int?)x));
        yield return Ui.Section("When it is turned on", null,
            Ui.ComboRow("Keep it on for", null, choices, Math.Max(choices.IndexOf(s.DefaultMinutes), 0), KeepAwakeSettings.Title, v => K(x => x.DefaultMinutes = v), 200).Anchor("awake.duration"));

        var holds = new List<UIElement>
        {
            Ui.ToggleRow("Let the screen saver and display sleep start", s.AllowScreenSaver
                ? "The PC itself stays awake, but the screen can dim, turn off or show the screen saver."
                : "The screen stays on too, so the screen saver never starts.", s.AllowScreenSaver, v => K(x => x.AllowScreenSaver = v, rebuild: true)).Anchor("awake.screensaver"),
            Ui.ToggleRow("Let the PC sleep while the screen is locked", null, s.LockScreenAllowsSleep, v => K(x => x.LockScreenAllowsSleep = v)),
            Ui.ToggleRow("Turn it off when the battery gets low", null, s.StopOnLowBattery, v => K(x => x.StopOnLowBattery = v, rebuild: true)).Anchor("awake.battery"),
        };
        if (s.StopOnLowBattery)
            holds.Add(PageRows.Slider("Low battery is", "Only when the PC is not on the charger. A PC with no battery ignores this.", 5, 50, s.LowBatteryPercent, v => K(x => x.LowBatteryPercent = (int)Math.Round(v / 5) * 5), v => $"{v:0}%", 5));
        yield return Ui.Section("What it holds awake", "A laptop still sleeps when its lid is closed (unless Windows is set not to): Keep Awake cannot change that.", holds.ToArray());
    }
}

// ---- Hide Desktop and Focus Dim

internal sealed class DesktopPage : PresentingPageBase
{
    private DesktopSettings local = new();

    public override string Id => "pointer.shared.desktop";
    public override string Title => "Hide Desktop and Focus Dim";
    public override SymbolRegular Icon => SymbolRegular.Desktop24;
    public override int Order => 35;
    protected override string Detail => "Hide the desktop icons for a clean screen (the wallpaper stays), and dim everything but the window you are working in. Neither is on when Perch starts.";

    private static DesktopService? Service => PointerFeature.Current?.Desktop;

    protected override void Watch(Action changed, out Action stop)
    {
        var s = Service;
        if (s == null) { stop = () => { }; return; }
        s.Changed += changed;
        stop = () => s.Changed -= changed;
    }

    private void D(Action<DesktopSettings> change, bool rebuild = false)
    {
        change(local);
        Edit(c => PointerConfig.UpdateDesktop(c, change));
        if (rebuild) Rebuild();
    }

    private static readonly DimMode[] Modes = { DimMode.ActiveWindow, DimMode.AllWindowsOfActiveApp };
    private static readonly DimStyle[] Styles = { DimStyle.Dim, DimStyle.Blur, DimStyle.DimAndBlur };

    protected override IEnumerable<UIElement> Sections()
    {
        local = PointerConfig.Desktop(Host.Config);
        var s = local;
        var service = Service;

        var hideRows = new List<UIElement>
        {
            Ui.ToggleRow("Hide the desktop icons", null, service?.DesktopHidden ?? false, v => { if (v) service?.HideDesktop(); else service?.ShowDesktop(); }).Anchor("desktop.hide"),
            ShortcutRow(PresentingTool.HideDesktop, "Shortcut", "Hides or shows the desktop icons from anywhere.", s.HideDesktopKeyCode, s.HideDesktopModifiers, (c, m) => D(x => { x.HideDesktopKeyCode = c; x.HideDesktopModifiers = m; })),
        };
        hideRows.Add(Ui.ToggleRow("Turn back on when Perch starts", "Hide Desktop and Focus Dim come back if they were on when Perch last closed.", s.RestoreSwitches, v => D(x => x.RestoreSwitches = v)).Anchor("desktop.restore"));
        if (service is { Problem.Length: > 0 } && !service.DesktopHidden) hideRows.Add(Ui.Notice(service.Problem, StatusTone.Warning));
        yield return Ui.Section("Hide Desktop", "Hides the desktop icons the way Explorer's own View menu does, so nothing is moved or deleted and the wallpaper stays. Perch checks that they really are hidden, and if Explorer shows them again it hides them again. They come back when you turn it off, when Perch quits, and at the next start if Perch was closed unexpectedly. Icons you had already hidden yourself are left hidden. Turn it on and off from here, the tray menu, or any button (Tools > Hide the desktop icons).",
            hideRows.ToArray());

        var dimRows = new List<UIElement>
        {
            Ui.ToggleRow("Focus Dim", "Dim everything but the active window.", service?.DimOn ?? false, v => { if (v) service?.DimOnNow(); else service?.DimOff(); }).Anchor("dim.toggle"),
            ShortcutRow(PresentingTool.FocusDim, "Shortcut", "Turns Focus Dim on or off from anywhere.", s.DimKeyCode, s.DimModifiers, (c, m) => D(x => { x.DimKeyCode = c; x.DimModifiers = m; })),
            Ui.ComboRow("Keep bright", null, Modes, Array.IndexOf(Modes, s.DimMode), m => m.Title(), m => D(x => x.DimMode = m), 260).Anchor("dim.mode"),
            PageRows.Slider("How dark", null, 10, 95, Math.Round(s.DimStrength * 100), v => D(x => x.DimStrength = Math.Round(v) / 100), v => $"{v:0}%", 1).Anchor("dim.strength"),
            EffectsPage.ColourRow("Dimming colour", "A hex colour such as #000000.", s.DimColor, hex => D(x => x.DimColor.TrySetHex(hex))),
            Ui.ComboRow("What it does to the rest", "Dim darkens everything else. Blur frosts it so you can still see where things are. Dim and blur does both. If Windows will not blur, it dims.", Styles, Array.IndexOf(Styles, s.DimStyle), st => st.Title(), st => D(x => x.DimStyle = st, rebuild: true), 200).Anchor("dim.style"),
        };
        if (s.DimStyle != DimStyle.Dim)
            dimRows.Add(PageRows.Slider("Blur amount", FocusDimLook.BlurHelp, FocusDimLook.MinBlurRadius, FocusDimLook.MaxBlurRadius, s.DimBlurRadius, v => D(x => x.DimBlurRadius = Math.Round(v)), v => $"{v:0}", 1));
        yield return Ui.Section("Focus Dim", "The taskbar is never dimmed. It follows you as you switch windows and apps.", dimRows.Concat(new UIElement[] {
            Ui.ToggleRow("Fade between windows", "The bright area glides from one window to the next, and the dimming fades in and out.", s.DimAnimates, v => D(x => x.DimAnimates = v)),
            PageRows.Slider("Fade time", null, 5, 150, Math.Round(s.DimFadeSeconds * 100), v => D(x => x.DimFadeSeconds = Math.Round(v) / 100), v => $"{v / 100:0.00} s", 5),
            PageRows.Slider("Wait before following focus", "A window has to keep the focus this long before the dimming moves to it, so a prompt that grabs the focus for a moment does not make the screen flash.", 0, 100, Math.Round(s.DimSettleSeconds * 100), v => D(x => x.DimSettleSeconds = Math.Round(v) / 100), v => $"{v / 100:0.00} s", 5),
            Ui.ToggleRow("Ignore system prompts and helpers", "Security and password prompts, search and Start, notifications and launchers never move the dimming. A prompt that has the focus stays bright so you can read it.", s.DimIgnoreSystemPrompts, v => D(x => x.DimIgnoreSystemPrompts = v)) }).ToArray());
    }
}

// ---- Mirror

internal sealed class MirrorPage : PresentingPageBase
{
    private MirrorSettings local = new();
    private MirrorPreview? preview;

    protected override FrameworkElement? CreateDock()
    {
        preview = new MirrorPreview();
        preview.Configure(PointerConfig.Mirror(Host.Config));
        return preview;
    }
    protected override string DockCaption => "Mirror";
    protected override double DockHeight => 160;

    public override string Id => "pointer.shared.mirror";
    public override string Title => "Mirror";
    public override SymbolRegular Icon => SymbolRegular.Video24;
    public override int Order => 36;
    protected override string Detail => "Your camera in a small window over everything: check how you look before a call, or put yourself in a recording. Nothing is recorded or saved.";

    private static MirrorService? Service => PointerFeature.Current?.Mirror;

    protected override void Watch(Action changed, out Action stop)
    {
        var s = Service;
        if (s == null) { stop = () => { }; return; }
        s.Changed += changed;
        stop = () => s.Changed -= changed;
        s.RefreshCameras();
    }

    private void M(Action<MirrorSettings> change, bool rebuild = false)
    {
        change(local);
        preview?.Configure(local);
        Edit(c => PointerConfig.UpdateMirror(c, change));
        if (rebuild) Rebuild();
    }

    private static readonly RingShape[] Shapes = { RingShape.Square, RingShape.Squircle, RingShape.Rhombus, RingShape.Circle };
    private static string ShapeName(RingShape s) => s switch { RingShape.Square => "Square", RingShape.Squircle => "Squircle", RingShape.Rhombus => "Diamond", _ => "Ellipse" };

    /// <summary>The Quality and Frame rate pickers. They list only what the connected camera makes (Automatic until Perch has seen the camera's formats, which needs the Mirror on once), and a line says what is in use.</summary>
    private IEnumerable<UIElement> QualityRows(MirrorSettings s, MirrorService? service)
    {
        var formats = service?.FormatsOfChosenCamera;
        var qualities = CameraFormatChoice.AvailableQualities(formats).ToList();
        var rates = new List<int> { 0 };
        rates.AddRange(CameraFormatChoice.AvailableFrameRates(formats, s.Quality));
        // A setting that came from another computer and this camera cannot do is still shown, so the page never lies about what is chosen.
        if (!qualities.Contains(s.Quality)) qualities.Add(s.Quality);
        if (!rates.Contains(s.FrameRate)) rates.Add(s.FrameRate);
        string QualityName(MirrorQuality q) => CameraFormatChoice.Title(q) + (CameraFormatChoice.AvailableQualities(formats).Contains(q) ? "" : " (this camera has none)");
        string RateName(int r) => r == 0 ? "Automatic (the best the camera makes)" : r + " fps" + (CameraFormatChoice.AvailableFrameRates(formats, s.Quality).Contains(r) ? "" : " (not at this size)");

        yield return Ui.ComboRow("Quality", "The size of the picture. Automatic is about 720p.", qualities, Math.Max(qualities.IndexOf(s.Quality), 0), QualityName, q => M(x => x.Quality = q, rebuild: true), 260).Anchor("mirror.quality");
        yield return Ui.ComboRow("Frame rate", "How many pictures a second.", rates, Math.Max(rates.IndexOf(s.FrameRate), 0), RateName, r => M(x => x.FrameRate = r, rebuild: true), 260);
        var line = service?.QualityDescription
            ?? (formats == null ? "Turn the Mirror on once and the choices here will list what your camera can do." : "Turn the Mirror on to see what is in use.");
        yield return Ui.Caption(line);
        yield return Ui.Caption("Higher settings use more CPU and battery. A change is applied at once while the Mirror is on.");
    }

    protected override IEnumerable<UIElement> Sections()
    {
        local = PointerConfig.Mirror(Host.Config);
        var s = local;
        var service = Service;

        var top = new List<UIElement>
        {
            Ui.ToggleRow("Show the Mirror", null, service?.IsOn ?? false, v => { if (v) service?.Show(); else service?.Hide(); }).Anchor("mirror.toggle"),
        };
        top.Add(ShortcutRow(PresentingTool.Mirror, "Shortcut", "Shows or hides the Mirror from anywhere.", s.ToggleKeyCode, s.ToggleModifiers, (c, m) => M(x => { x.ToggleKeyCode = c; x.ToggleModifiers = m; })));
        if (service?.Message is { } message) top.Add(Ui.Notice(message, StatusTone.Warning));
        top.Add(Ui.Row("Camera privacy", "If the camera does not start, check that Windows lets desktop apps use it.",
            Ui.ButtonFor("Open camera privacy settings", () =>
            {
                try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-settings:privacy-webcam") { UseShellExecute = true })?.Dispose(); }
                catch (Exception e) { Log.Warn("Could not open the camera privacy settings: " + e.Message); }
            })));
        yield return Ui.Section("Mirror", "Drag the window to move it. It fades while the pointer is over it, so it never gets in the way. The camera is only on while it is showing. It can also be turned on from the tray menu, and from any button (Tools > Show or hide the Mirror).", top.ToArray());

        var cameras = new List<(string? Id, string Name)> { (null, "The usual camera") };
        if (service != null) cameras.AddRange(service.Cameras.Select(c => ((string?)c.Id, c.Name)));
        if (s.CameraID != null && !cameras.Any(c => c.Id == s.CameraID)) cameras.Add((s.CameraID, "The camera chosen on another computer"));
        var cameraRows = new List<UIElement>
        {
            Ui.ComboRow("Camera", null, cameras, Math.Max(cameras.FindIndex(c => c.Id == s.CameraID), 0), c => c.Name, c => M(x => x.CameraID = c.Id, rebuild: true), 300).Anchor("mirror.camera"),
        };
        cameraRows.AddRange(QualityRows(s, service));
        cameraRows.Add(Ui.ToggleRow("Flip it like a mirror", null, s.Flipped, v => M(x => x.Flipped = v)).Anchor("mirror.flip"));
        cameraRows.Add(PageRows.Slider("Brightness", null, -0.5, 0.5, s.Brightness, v => M(x => x.Brightness = Math.Round(v * 20) / 20), v => $"{v:+0.00;-0.00;0.00}", 0.05));
        cameraRows.Add(PageRows.Slider("Contrast", null, 0.5, 1.5, s.Contrast, v => M(x => x.Contrast = Math.Round(v * 20) / 20), v => $"{v:0.00}", 0.05));
        cameraRows.Add(PageRows.Slider("Colour", null, 0, 2, s.Saturation, v => M(x => x.Saturation = Math.Round(v * 20) / 20), v => $"{v:0.00}", 0.05));
        yield return Ui.Section("Camera", null, cameraRows.ToArray());

        var look = new List<UIElement>
        {
            Ui.ComboRow("Shape", null, Shapes, Array.IndexOf(Shapes, s.Shape), ShapeName, v => M(x => x.Shape = v), 200).Anchor("mirror.shape"),
            Ui.ComboRow("Proportions", null, Enum.GetValues<MirrorAspect>(), Array.IndexOf(Enum.GetValues<MirrorAspect>(), s.Aspect), a => a.Title(), a => M(x => x.Aspect = a), 220),
            PageRows.Slider("Size", null, 100, 600, s.Size, v => M(x => x.Size = Math.Round(v / 10) * 10), v => $"{v:0} px", 10),
            PageRows.Slider("Border", null, 0, 16, s.BorderWidth, v => M(x => x.BorderWidth = Math.Round(v * 2) / 2), v => $"{v:0.0} px", 0.5),
        };
        if (s.BorderWidth > 0) look.Add(EffectsPage.ColourRow("Border colour", "A hex colour such as #FFFFFF.", s.BorderColor, hex => M(x => x.BorderColor.TrySetHex(hex))));
        look.Add(Ui.ToggleRow("Shadow", null, s.Shadow, v => M(x => x.Shadow = v)));
        look.Add(PageRows.Slider("Opacity", null, 20, 100, Math.Round(s.Opacity * 100), v => M(x => x.Opacity = Math.Round(v / 5) * 5 / 100), v => $"{v:0}%", 5));
        look.Add(Ui.ToggleRow("Fade while the pointer is over it", null, s.FadesOnHover, v => M(x => x.FadesOnHover = v, rebuild: true)));
        if (s.FadesOnHover) look.Add(PageRows.Slider("Faded to", null, 0, 80, Math.Round(s.HoverOpacity * 100), v => M(x => x.HoverOpacity = Math.Round(v / 5) * 5 / 100), v => $"{v:0}%", 5));
        yield return Ui.Section("Look", null, look.ToArray());

        var positions = Enum.GetValues<ScreenPosition>();
        var screens = new[] { KeystrokeScreens.Main, KeystrokeScreens.Pointer };
        yield return Ui.Section("Where", null,
            Ui.ComboRow("Position", null, positions, Array.IndexOf(positions, s.Position), p => p.Title(), p => M(x => x.Position = p), 200).Anchor("mirror.position"),
            Ui.ComboRow("On", null, screens, Math.Max(Array.IndexOf(screens, s.Screens), 0), m => m == KeystrokeScreens.Main ? "The main screen" : "The screen the pointer is on", m => M(x => x.Screens = m), 260));
    }
}
