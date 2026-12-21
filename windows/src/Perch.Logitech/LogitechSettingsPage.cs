using System.Windows;
using System.Windows.Controls;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Core.Input;
using Perch.Logitech.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Wpf.Ui.Controls;

namespace Perch.Logitech;

/// <summary>
/// One Logitech device's settings: resolution, wheel, haptics, report rate, triggers and the profile a gaming mouse keeps on itself.
/// What the person chooses is stored in the shared config (<c>deviceSettings</c>, as on the Mac); the device is written a moment
/// later, only for what changed. A control that is not chosen stays as the device has it.
/// </summary>
internal sealed class LogitechSettingsPage : LogitechPageBase
{
    private readonly string kind;
    private readonly Debounce debounce;
    private Action<DeviceSettingsDto>? pending;
    private StackPanel? saveResults;

    public LogitechSettingsPage(LogitechService svc, IPerchHost host, string kind) : base(svc, host)
    {
        this.kind = kind;
        debounce = new Debounce(run => run());
    }

    public override string Id => "logitech.settings." + kind;
    public override string Title => "Settings";
    public override SymbolRegular Icon => SymbolRegular.Options24;
    public override int Order => 30;
    public override string? Subtitle => "Stored in the device itself";
    protected override string HeaderTitle => Models.TitleFor(kind, Svc.StatusFor(kind)?.Name ?? DeviceKinds.Title(kind));
    protected override string? HeaderSubtitle => "Settings kept in the device";
    protected override bool Busy => pending != null || debounce.IsPending;

    protected override string Signature()
    {
        var st = Svc.StatusFor(kind);
        return st == null ? "none" : $"{st.Asleep}|{st.HasDpi}|{st.HasHaptics}|{st.HasOnboardProfiles}|{st.RunsOnboard}|{st.DpiChoices.Count}|{st.AnalogButtons.Count}|{st.HiResWheelOn}";
    }

    // ------------------------------------------------------------------ edits

    /// <summary>Change a stored setting. Sliders wait a moment for the last change; switches and choices go at once.</summary>
    private void Edit(Action<DeviceSettingsDto> change, bool immediate)
    {
        var before = pending;
        pending = before == null ? change : d => { before(d); change(d); };
        if (immediate) Flush();
        else debounce.Schedule(Commit);
    }

    private void Commit()
    {
        var p = pending; pending = null;
        if (p == null) return;
        try { Svc.ChangeSettings(kind, p); }
        catch (Exception e) { Log.Error("logitech: storing a setting failed", e); }
    }

    protected override void Flush() { debounce.FlushNow(); Commit(); }

    // ------------------------------------------------------------------ the page

    protected override IEnumerable<UIElement> BuildBody(PageContext ctx)
    {
        var body = new List<UIElement>();
        body.AddRange(ConflictNotices(kind));

        var st = Svc.StatusFor(kind);
        if (st == null)
        {
            body.Add(Ui.Notice(NotFoundText(), StatusTone.Info));
            body.Add(Ui.Horizontal(Ui.ButtonFor("Look again", Look, SymbolRegular.ArrowClockwise24)));
            return body;
        }
        var stored = DeviceSettingsStore.For(Host.Config, kind) ?? new DeviceSettingsDto();

        if (st.Asleep) body.Add(Ui.Notice("It did not answer the last time Perch looked, so it is probably asleep. Move it to wake it, then press Refresh. What is shown may be out of date.", StatusTone.Warning));
        if (st.HasOnboardProfiles && st.RunsOnboard == true)
            body.Add(Ui.Notice("This mouse is running the profile stored in it. Changing a setting below switches it to host mode (Perch in charge) for as long as Perch runs; Perch puts it back on its own profile when it quits.", StatusTone.Info));

        body.Add(Ui.Section("Device", null, DeviceRows(st)));
        if (st.HasDpi) body.Add(Ui.Section("Pointer", null, PointerRows(st, stored)));
        var wheel = WheelSections(st, stored);
        body.AddRange(wheel);
        if (st.HasHaptics) body.Add(Ui.Section("Haptics", "How strongly the device buzzes in your hand.", HapticRows(st, stored)));
        if (st.HasHaptics)
            body.Add(Ui.Section($"{st.Name} haptic patterns", "Press a pattern to feel it on the device. The shapes are a sketch of each one, not a measurement. Bind any of them to a button with the Haptic pulse action (Controls page).",
                PageParts.PatternGrid(id => Svc.PlayHaptic(id))));
        if (st.HasForceButton && st.ForceButtonCapabilities is { } fcaps)
            body.Add(Ui.Section("Haptic Sense panel", "How firmly the thumb panel must be pressed to click.", PanelPressRows(st, stored, fcaps)));
        if (st.HasReportRate) body.Add(Ui.Section("Report rate", null, ReportRateRows(st, stored)));
        if (st.HasAnalogButtons) body.Add(Ui.Section($"{st.Name} triggers", "The left and right buttons use hall-effect sensors, so their feel is adjustable. These apply while Perch is in charge of the mouse.", TriggerRows(st, stored)));
        if (st.HasOnboardProfiles) body.Add(OnboardSection(st, stored));

        if (!stored.IsEmptyHardware)
            body.Add(Ui.Horizontal(Ui.ButtonFor("Stop managing these settings", () => { Edit(d => d.ClearHardware(), true); Fill(); }, SymbolRegular.Dismiss24)));
        body.Add(Ui.Caption("Settings you change here are applied whenever the device connects. Anything you leave alone stays as the device has it. Perch writes only the setting you changed, only to this device.").WithMargin(2, 4, 0, 0));
        return body;
    }

    private async void Look()
    {
        try { await Svc.RefreshAsync(kind); Host.RunOnUi(Fill); }
        catch (Exception e) { Log.Error("logitech: refresh failed", e); }
    }

    // ------------------------------------------------------------------ rows

    private UIElement[] DeviceRows(LogitechStatus st)
    {
        var rows = new List<UIElement>
        {
            Ui.Row("Connection", null, PageParts.Value(st.Connection)),
            Ui.Row("Battery", null, PageParts.Value(PageParts.Percent(st.BatteryPercent, st.Charging))),
            Ui.Row("Firmware", "As the device reports it.", PageParts.Value(st.Firmware ?? "Not reported")),
            Ui.Row("Wheel", "As the device reports it. Perch only reads this; it changes the wheel only if you choose to above.", PageParts.Value(SettingsText.WheelLine(st))),
        };
        if (st.EasySwitch is { } es)
            rows.Add(Ui.Row("Easy-Switch", "Read only: Perch never switches host channels.", PageParts.Value(es.Summary)).Anchor("device.easy-switch"));
        rows.Add(Ui.Row("Read it again", "Look at the device now.", Ui.ButtonFor("Refresh", Look, SymbolRegular.ArrowClockwise24)));
        return rows.ToArray();
    }

    private UIElement[] PointerRows(LogitechStatus st, DeviceSettingsDto stored)
    {
        var current = stored.Dpi ?? st.Dpi ?? (st.DpiChoices.Count > 0 ? st.DpiChoices[0] : 1000);
        if (st.DpiChoices.Count > 0)
        {
            var choices = st.DpiChoices;
            return new UIElement[]
            {
                Ui.ChoiceSliderRow("Pointer resolution", $"How far the pointer moves for each bit of hand movement. The slider moves through the {choices.Count} settings this device supports. Click the number to type one.",
                    choices, current, dpi => Edit(d => d.Dpi = dpi, false), "DPI").Anchor("device.dpi"),
            };
        }
        return new UIElement[]
        {
            Ui.SliderRow("Pointer resolution", "How far the pointer moves for each bit of hand movement.", st.DpiMin, st.DpiMax, current,
                v => Edit(d => d.Dpi = (int)Math.Round(v), false), v => $"{(int)v} DPI", st.DpiStep).Anchor("device.dpi"),
        };
    }

    private IEnumerable<UIElement> WheelSections(LogitechStatus st, DeviceSettingsDto stored)
    {
        var scroll = new List<UIElement>();
        FrameworkElement? smartSection = null;
        UIElement? sensitivityRow = null;

        if (st.HasSmartShift)
        {
            var mode = stored.WheelModeValue ?? st.WheelMode ?? WheelStyle.Ratchet;
            var smartOn = stored.SmartShift ?? (st.SmartShiftThreshold ?? 10) != 255;
            var threshold = Math.Min(stored.SmartShiftThreshold ?? st.SmartShiftThreshold ?? 10, 50);
            scroll.Add(Ui.ComboRow("Scroll wheel", "Ratchet clicks notch by notch; free spin runs smoothly.",
                new[] { WheelStyle.Ratchet, WheelStyle.FreeSpin }, mode == WheelStyle.FreeSpin ? 1 : 0,
                m => m == WheelStyle.FreeSpin ? "Free spin" : "Ratchet (clicks)",
                m =>
                {
                    Edit(d => d.WheelModeValue = m, true);
                    if (smartSection != null) smartSection.Visibility = m == WheelStyle.Ratchet ? Visibility.Visible : Visibility.Collapsed;
                }));
            if (st.SmartShiftCapabilities is { TunableTorque: true } scaps)
            {
                var torque = Clamp(stored.ScrollForce ?? st.SmartShiftTorque ?? scaps.DefaultTorque, 1, 100);
                scroll.Add(Ui.SliderRow("Scroll force", "How firm each ratchet notch feels on the wheel.",
                    1, 100, torque, v => Edit(d => d.ScrollForce = (int)Math.Round(v), false), v => $"{(int)v}%", 1).Anchor("device.scroll-force"));
            }
            sensitivityRow = Ui.SliderRow("SmartShift sensitivity", "Lower switches to free spin on a gentler flick.", 1, 50, Math.Max(1, threshold),
                v => Edit(d => d.SmartShiftThreshold = (int)Math.Round(v), false), v => $"{(int)v}", 1);
            sensitivityRow.Visibility = smartOn ? Visibility.Visible : Visibility.Collapsed;
            var toggle = Ui.ToggleRow("SmartShift", "In ratchet mode, a fast flick of the wheel switches it to free spin.", smartOn, on =>
            {
                Edit(d => d.SmartShift = on, true);
                sensitivityRow!.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            });
            smartSection = Ui.Section("SmartShift", null, toggle, sensitivityRow);
            smartSection.Visibility = mode == WheelStyle.Ratchet ? Visibility.Visible : Visibility.Collapsed;
        }
        if (st.HasHiResWheel)
            scroll.Add(Ui.ToggleRow("Reverse the wheel direction", "Done in the mouse itself. Up becomes down.", stored.InvertScroll ?? st.InvertScroll ?? false,
                on => Edit(d => d.InvertScroll = on, true)));
        if (st.HasThumbWheel)
            scroll.Add(Ui.ToggleRow("Reverse the thumb wheel direction", null, stored.InvertThumbWheel ?? st.InvertThumbWheel ?? false,
                on => Edit(d => d.InvertThumbWheel = on, true)));

        if (scroll.Count > 0) yield return Ui.Section("Wheel", null, scroll.ToArray());
        if (smartSection != null) yield return smartSection;
    }

    private UIElement[] HapticRows(LogitechStatus st, DeviceSettingsDto stored)
    {
        var level = stored.HapticLevel ?? st.HapticLevel ?? st.HapticCapabilities?.DefaultLevel ?? 60;
        var rows = new List<UIElement>
        {
            Ui.ToggleRow("Haptic feedback", null, stored.HapticsEnabled ?? st.HapticsEnabled ?? true, on => Edit(d => d.HapticsEnabled = on, true)),
        };
        var named = HapticLevels.Named(kind, st.HapticCapabilities?.LevelsFormat);
        if (named != null)
        {
            var idx = Math.Max(0, named.ToList().FindIndex(l => l.Value == HapticLevels.Snap(level, named)));
            rows.Add(Ui.ComboRow("Haptic strength", null, named, idx, l => HapticLevels.Title(l.Value, named), l => Edit(d => d.HapticLevel = l.Value, true)));
        }
        else
        {
            rows.Add(Ui.SliderRow("Haptic strength", null, 0, 100, Clamp(level, 0, 100), v => Edit(d => d.HapticLevel = (int)Math.Round(v), false), v => $"{(int)v}%", 5));
        }
        if (st.HapticCapabilities?.PowerSaveSupported == true)
        {
            rows.Add(Ui.ToggleRow("Battery saving for haptics", "Lets the mouse reduce haptic feedback automatically when battery is low.",
                stored.HapticPowerSave ?? st.HapticPowerSave ?? false, on => Edit(d => d.HapticPowerSave = on, true)).Anchor("device.haptic-power-save"));
        }
        return rows.ToArray();
    }

    private UIElement[] PanelPressRows(LogitechStatus st, DeviceSettingsDto stored, HidppForceButtonCapabilities fcaps)
    {
        var current = PanelPress.Parse(stored.PanelPress)
            ?? (st.ForceButtonForce is { } f ? PanelPress.FromForce(f, fcaps) : null)
            ?? PanelPressLevel.Medium;
        var choices = PanelPress.All;
        var idx = Math.Max(0, choices.ToList().IndexOf(current));
        var row = Ui.ComboRow("Press force", PanelPress.MayWrite(fcaps) ? "How firmly the panel must be pressed to register a click." : "This mouse reports a fixed press force.",
            choices, idx, PanelPress.Title, l => Edit(d => d.PanelPress = PanelPress.Id(l), true));
        row.IsEnabled = PanelPress.MayWrite(fcaps);
        return new UIElement[] { row.Anchor("device.panel-press") };
    }

    private UIElement[] ReportRateRows(LogitechStatus st, DeviceSettingsDto stored)
    {
        var choices = st.ReportRateChoices.Count > 0 ? st.ReportRateChoices.ToList() : new List<int> { 3 };
        // Show what the mouse says it is doing, so a change it refuses is visible rather than silent.
        var shown = st.ReportRateIndex ?? stored.ReportRate ?? 3;
        var rows = new List<UIElement>
        {
            Ui.ComboRow("Report rate", "How often the mouse reports its movement. Higher is smoother and uses more battery.",
                choices, Math.Max(0, choices.IndexOf(shown)), r => SettingsText.Hertz(r), r => Edit(d => d.ReportRate = r, true)),
        };
        if (stored.ReportRate is { } chosen && st.ReportRateIndex is { } actual && chosen != actual)
            rows.Add(Ui.Notice($"The mouse is still reporting at {SettingsText.Hertz(actual)}. It has not accepted {SettingsText.Hertz(chosen)} from Perch.", StatusTone.Warning));
        return rows.ToArray();
    }

    private UIElement[] TriggerRows(LogitechStatus st, DeviceSettingsDto stored)
    {
        var rows = new List<UIElement>();
        for (var i = 0; i < st.AnalogButtons.Count; i++)
        {
            var index = i;
            var now = st.AnalogButtons[i];
            rows.Add(Ui.Text(i == 0 ? "Left button" : "Right button", 14, FontWeights.SemiBold));
            // A device that reports a largest value of zero for a setting has nothing to slide: that slider is left out rather than thrown at.
            if (st.AnalogMax.Actuation >= 1)
                rows.Add(Ui.SliderRow("Actuation point", $"How far the button must go down to click. 1 is a hair trigger, {st.AnalogMax.Actuation} is deep.",
                    1, st.AnalogMax.Actuation, Clamp(Value(stored.TriggerActuation, i, now.Actuation), 1, st.AnalogMax.Actuation),
                    v => EditTrigger(index, (int)Math.Round(v), d => d.TriggerActuation, (d, l) => d.TriggerActuation = l, st.AnalogButtons.Select(b => b.Actuation).ToList()), v => $"{(int)v}", 1));
            if (st.AnalogMax.RapidTrigger >= 1)
                rows.Add(Ui.SliderRow("Rapid trigger", "How little you let up before it can click again. 1 is the quickest.",
                    1, st.AnalogMax.RapidTrigger, Clamp(Value(stored.TriggerRapid, i, now.RapidTrigger), 1, st.AnalogMax.RapidTrigger),
                    v => EditTrigger(index, (int)Math.Round(v), d => d.TriggerRapid, (d, l) => d.TriggerRapid = l, st.AnalogButtons.Select(b => b.RapidTrigger).ToList()), v => $"{(int)v}", 1));
            if (st.AnalogMax.Haptics >= 1)
                rows.Add(Ui.SliderRow("Click haptics", "The strength of the buzz in each click. 0 turns it off.",
                    0, st.AnalogMax.Haptics, Clamp(Value(stored.TriggerHaptics, i, now.Haptics), 0, st.AnalogMax.Haptics),
                    v => EditTrigger(index, (int)Math.Round(v), d => d.TriggerHaptics, (d, l) => d.TriggerHaptics = l, st.AnalogButtons.Select(b => b.Haptics).ToList()), v => $"{(int)v}", 1));
        }
        return rows.ToArray();
    }

    /// <summary>Like Math.Clamp, but a range the wrong way round (a device that reports nonsense) gives its lower end instead of throwing.</summary>
    private static int Clamp(int v, int lo, int hi) => hi < lo ? lo : Math.Clamp(v, lo, hi);

    private static int Value(List<int>? list, int i, int fallback) => list != null && i < list.Count ? list[i] : fallback;

    /// <summary>A value for one of the two main buttons, kept in the stored settings as a pair (left, right).</summary>
    private void EditTrigger(int index, int value, Func<DeviceSettingsDto, List<int>?> get, Action<DeviceSettingsDto, List<int>> set, List<int> currents)
    {
        Edit(d =>
        {
            var list = get(d)?.ToList() ?? currents.ToList();
            while (list.Count <= index) list.Add(currents.Count > list.Count ? currents[list.Count] : 0);
            list[index] = value;
            set(d, list);
        }, false);
    }

    // ------------------------------------------------------------------ the mouse's own profile

    private FrameworkElement OnboardSection(LogitechStatus st, DeviceSettingsDto stored)
    {
        var rows = new List<UIElement>();
        rows.Add(Ui.ToggleRow("Run from the mouse's own memory",
            "The mouse follows the profile stored in it, so it works the same with Perch closed, or on a different computer. Perch's resolution, report rate and trigger settings are not used while this is on.",
            stored.RunOnMouse ?? st.RunsOnboard ?? false, on => Edit(d => d.RunOnMouse = on, true)));
        if (st.OnboardFormat == 8)
        {
            saveResults = new StackPanel();
            rows.Add(Ui.Row("Save these buttons to the mouse", "Writes what the Buttons page has for this mouse into the mouse, so it does it without Perch. A copy of the mouse's current profile is saved first, and the write is checked afterwards.",
                Ui.ButtonFor("Save to the mouse…", () => SaveToMouse(st), SymbolRegular.Save24)));
            rows.Add(saveResults);
        }
        else if (st.OnboardFormat is { } format)
            rows.Add(Ui.Text($"This mouse stores its profile in format {format}, which Perch cannot write yet.", 12, secondary: true));
        return Ui.Section("Run without Perch", "Only things a mouse can do alone (mouse buttons, keyboard shortcuts, media keys) can be saved. Anything else keeps its normal job on the mouse.", rows.ToArray());
    }

    private void SaveToMouse(LogitechStatus st)
    {
        try
        {
            Flush();
            var s = DeviceSettingsStore.For(Host.Config, kind) ?? new DeviceSettingsDto();
            var plan = OnboardExport.PlanFrom(new PlannedBindings(Host.Config.Resolve(kind, null)));
            var names = new[] { "Left", "Right", "Middle", "Back", "Forward" };
            var lines = new List<string> { "This replaces the buttons stored on the mouse with what Perch has for it:" };
            for (var i = 0; i < plan.Actions.Count; i++) lines.Add($"  {names[i]}: {OnboardExport.Describe(plan.Actions[i])}");
            foreach (var skipped in plan.Skipped) lines.Add($"Kept normal (needs Perch): {names[skipped.Button - 1]}, {skipped.Title}");
            if (s.ReportRate is { } rate) lines.Add($"Report rate: {SettingsText.Hertz(rate)}");
            if (s.Dpi is { } dpi) lines.Add($"Resolution: {dpi} DPI");
            lines.Add("");
            lines.Add("A copy of the mouse's current profile is saved first.");
            System.Windows.MessageBoxResult answer = System.Windows.MessageBox.Show(string.Join(Environment.NewLine, lines), $"Save to {st.Name}?", System.Windows.MessageBoxButton.OKCancel, System.Windows.MessageBoxImage.Question);
            if (answer != System.Windows.MessageBoxResult.OK) return;
            _ = SaveAsync(plan, s);
        }
        catch (Exception e) { Log.Error("logitech: preparing the save to the mouse failed", e); ShowResult(new[] { "Could not prepare the save. Nothing was written." }, false); }
    }

    private async Task SaveAsync(OnboardExport.Plan plan, DeviceSettingsDto s)
    {
        try
        {
            ShowResult(new[] { "Saving to the mouse…" }, true);
            var outcome = await Svc.UpdateOnboardProfile(kind, profile =>
            {
                profile.Buttons = plan.Actions;
                if (s.ReportRate is { } rate) profile.ReportRateIndex = rate;
                if (s.Dpi is { } dpi)
                {
                    var steps = profile.Steps.ToArray();
                    var i = Math.Min(profile.DefaultStep, steps.Length - 1);
                    steps[i] = steps[i] with { X = dpi, Y = dpi };
                    profile.Steps = steps;
                }
            });
            ShowResult(outcome.Lines, outcome.Succeeded);
        }
        catch (Exception e)
        {
            Log.Error("logitech: saving to the mouse failed", e);
            ShowResult(new[] { "Something went wrong. The mouse's profile was backed up first; see the log." }, false);
        }
    }

    private void ShowResult(IEnumerable<string> lines, bool ok)
    {
        Host.RunOnUi(() =>
        {
            if (saveResults == null) return;
            saveResults.Children.Clear();
            foreach (var line in lines) saveResults.Children.Add(Ui.Text(line, 12, secondary: ok));
        });
    }
}
