using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Perch.Core.Config;
using Perch.Devices.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using SymbolRegular = Wpf.Ui.Controls.SymbolRegular;

namespace Perch.Devices;

/// <summary>The Settings page of a device this feature owns: the IST Pro's resolution stages, the HUGE's notes, or what is known about another mouse.</summary>
internal sealed class DeviceSettingsPage : PerchPage
{
    private readonly DevicesFeature feature;
    private readonly string kind;

    // Per build (the page is rebuilt each time it is shown).
    private IPerchHost? host;
    private DispatcherTimer? debounce;
    private bool dirty;
    private int[] stages = ElecomIstPro.DefaultStages.ToArray();
    private Slider[] sliders = Array.Empty<Slider>();
    private EditableNumber[] labels = Array.Empty<EditableNumber>();
    private ContentControl? statusHost;
    private Action? statusHandler;

    public DeviceSettingsPage(DevicesFeature feature, string kind) { this.feature = feature; this.kind = kind; }

    public override string Id => "devices.settings";
    public override string Title => "Settings";
    public override SymbolRegular Icon => SymbolRegular.Settings24;
    public override int Order => 60;

    public override FrameworkElement Build(PageContext ctx)
    {
        Closed();                                     // a rebuild first lets go of the last build
        host = ctx.Host;
        try
        {
            var d = feature.Find(kind);
            if (d == null)
                return Ui.ScrollPage(Ui.PageHeader("Settings"), Ui.Notice("This device is not here at the moment, so there is nothing to show.", StatusTone.Info));
            return d.What switch
            {
                PlannedKind.IstPro => BuildIstPro(ctx, d),
                PlannedKind.Huge => BuildHuge(d),
                _ => BuildOtherMouse(ctx, d),
            };
        }
        catch (Exception e)
        {
            Log.Error("Devices: the settings page failed to build", e);
            return Ui.ScrollPage(Ui.PageHeader("Settings"), Ui.Notice("This page could not be built: " + e.Message, StatusTone.Bad));
        }
    }

    public override void Closed()
    {
        try { if (dirty) CommitStages(); } catch (Exception e) { Log.Warn("Devices: could not save the stages on closing: " + e.Message); }
        debounce?.Stop();
        debounce = null;
        if (statusHandler != null) { feature.Link.StatusChanged -= statusHandler; statusHandler = null; }
    }

    // ---------------------------------------------------------------- IST Pro

    private FrameworkElement BuildIstPro(PageContext ctx, PlannedDevice d)
    {
        var h = ctx.Host;
        stages = CpiSettings.GetStages(h.Config, DeviceKinds.IstPro);
        var rows = new UIElement[ElecomIstPro.StageCount];
        sliders = new Slider[ElecomIstPro.StageCount];
        labels = new EditableNumber[ElecomIstPro.StageCount];
        for (var i = 0; i < ElecomIstPro.StageCount; i++) rows[i] = StageRow(i);

        debounce = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        debounce.Tick += (_, _) => { debounce?.Stop(); CommitStages(); };

        statusHost = new ContentControl { Content = StatusBlock() };
        statusHandler = () => h.RunOnUi(() => { if (statusHost != null) statusHost.Content = StatusBlock(); });
        feature.Link.StatusChanged += statusHandler;

        var buttons = Ui.Horizontal(
            Ui.ButtonFor("Send to the mouse", () => { if (dirty) CommitStages(); else feature.Link.Send(stages); }, SymbolRegular.Send24, accent: true),
            Ui.ButtonFor("Reset to 500 / 1000 / 1500", ResetStages, SymbolRegular.ArrowReset24));
        buttons.Margin = new Thickness(0, 0, 0, 18);

        var content = new List<UIElement>();
        if (DeviceImages.HeaderPhoto(DeviceImages.VendorArt(DeviceKinds.IstPro)) is { } photo) content.Add(photo);
        content.Add(Ui.Section("Resolution", "The button on the mouse cycles through these three stages. They are kept in the mouse, so they stay when Perch is closed.", rows).Anchor("device.dpi"));
        content.Add(statusHost);
        content.Add(buttons);
        content.Add(Ui.Section("Connection", null,
            Ui.Row("Connected by", null, Value(d.Subtitle ?? "Connected")),
            Ui.Row("USB ID", null, Value(IstProIds(d.Subtitle)))));
        content.Add(Ui.Caption("Perch writes to the mouse only when you change a stage or press Send to the mouse, never when it starts. After each message the mouse is asked to repeat it back, " +
                               "and Perch tries once more if it does not. The mouse cannot be asked which stage is active or what it holds, so the values above are what Perch last set " +
                               "(or ELECOM's defaults if you have not changed them). Report rate is not changed. Perch does not read the mouse's firmware version because the protocol Perch knows has no message for it.")
            .WithMargin(2, 0, 0, 0));
        return Ui.ScrollPage(Ui.PageHeader("Settings", "IST Pro"), content.ToArray());
    }

    /// <summary>The USB ids behind the connection line: the dongle is 056E:01A9 and the cable is 056E:018A.</summary>
    private static string IstProIds(string? connection)
    {
        var ids = new List<string>();
        if (connection?.Contains("dongle", StringComparison.OrdinalIgnoreCase) == true) ids.Add("056E:01A9 (dongle)");
        if (connection?.Contains("cable", StringComparison.OrdinalIgnoreCase) == true) ids.Add("056E:018A (cable)");
        return ids.Count == 0 ? "056E:01A9 or 056E:018A" : string.Join(", ", ids);
    }

    private static TextBlock Value(string text)
    {
        var t = Ui.Text(text, 13, null, secondary: true, wrap: false);
        return t;
    }

    private FrameworkElement StatusBlock()
    {
        var state = feature.Link.Snapshot(stages);
        var (text, tone) = IstProStatus.Describe(state);
        var pt = tone switch { NoteTone.Good => StatusTone.Good, NoteTone.Warning => StatusTone.Warning, NoteTone.Info => StatusTone.Info, _ => StatusTone.Neutral };
        return Ui.Notice(text, pt);
    }

    private Grid StageRow(int i)
    {
        var slider = new Slider
        {
            Minimum = ElecomIstPro.CpiMin, Maximum = ElecomIstPro.CpiMax, TickFrequency = ElecomIstPro.CpiStep, IsSnapToTickEnabled = true,
            SmallChange = ElecomIstPro.CpiStep, LargeChange = 1000, Value = stages[i], HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 14, 0),
        };
        // The value is a clickable number: type a CPI and it snaps to a hundred inside the mouse's range.
        var label = new EditableNumber(96) { Display = () => Cpi(stages[i]), EditText = () => stages[i].ToString(), Suffix = "CPI" };
        System.Windows.Automation.AutomationProperties.SetName(slider, $"Stage {i + 1} resolution");
        label.AutomationName = $"Stage {i + 1} resolution, type a value from {ElecomIstPro.CpiMin} to {ElecomIstPro.CpiMax}";
        sliders[i] = slider; labels[i] = label;
        var note = Ui.Text("", 12, null, secondary: false, wrap: true);
        note.Foreground = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(0xE0, 0x8A, 0x1E));
        note.Visibility = Visibility.Collapsed;
        label.Commit = typed =>
        {
            var snap = Perch.Core.Devices.NumberSnap.Snap(typed, ElecomIstPro.CpiChoices);
            if (snap is not { } s) return null;                                   // not a number: leave it as it was
            if (s.Value != stages[i]) slider.Value = s.Value;                     // the slider's change updates the stage, the label and the send
            var wanted = new string(typed.Where(char.IsDigit).ToArray());
            return s.Exact ? null : $"{int.Parse(wanted):N0} is not a setting this mouse has: using the closest, {Cpi(s.Value)}.";
        };
        label.NoteChanged += n => { note.Text = n ?? ""; note.Visibility = string.IsNullOrEmpty(n) ? Visibility.Collapsed : Visibility.Visible; };
        slider.ValueChanged += (_, e) =>
        {
            var v = ElecomIstPro.Clamped((int)Math.Round(e.NewValue));
            if (v == stages[i]) return;
            stages[i] = v;
            label.Refresh();
            note.Visibility = Visibility.Collapsed;
            Changed();
        };
        // Name on the left, the slider takes all the room in the middle, the value on the right.
        var g = new Grid { MinHeight = 38 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(110) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(110) });
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        g.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var name = Ui.Text($"Stage {i + 1}", 14); name.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(name, 0); Grid.SetColumn(slider, 1); Grid.SetColumn(label, 2);
        Grid.SetRow(note, 1); Grid.SetColumn(note, 1); Grid.SetColumnSpan(note, 2);
        g.Children.Add(name); g.Children.Add(slider); g.Children.Add(label); g.Children.Add(note);
        return g;
    }

    private static string Cpi(int v) => $"{v:N0} CPI";

    /// <summary>A stage moved: wait for it to settle (a drag is many changes), then save and send once.</summary>
    private void Changed()
    {
        dirty = true;
        if (debounce == null) return;
        debounce.Stop();
        debounce.Start();
    }

    private void ResetStages()
    {
        for (var i = 0; i < ElecomIstPro.StageCount; i++)
        {
            stages[i] = ElecomIstPro.DefaultStages[i];
            sliders[i].Value = stages[i];
            labels[i].Refresh();
        }
        dirty = true;
        CommitStages();
    }

    /// <summary>Save the stages into the config and send them to the mouse, once.</summary>
    private void CommitStages()
    {
        debounce?.Stop();
        dirty = false;
        var h = host;
        if (h == null) return;
        var copy = ConfigStore.Decode(ConfigStore.Encode(h.Config));
        CpiSettings.SetStages(copy, DeviceKinds.IstPro, stages);
        h.UpdateConfig(copy);
        feature.Link.Send(stages);
    }

    // ---------------------------------------------------------------- HUGE

    private FrameworkElement BuildHuge(PlannedDevice d)
    {
        var content = new List<UIElement>();
        if (DeviceImages.HeaderPhoto(DeviceImages.VendorArt(DeviceKinds.Huge)) is { } photo) content.Add(photo);
        content.Add(Ui.Section("Connection", null,
            Ui.Row("Connected by", null, Value(d.Subtitle ?? "Connected")),
            Ui.Row("USB ID", null, Value($"056E:{d.Pid:X4}"))));
        content.Add(Ui.Section("Resolution", null,
            Ui.Row("Pointer speed", "ELECOM Mouse Assistant lists no adjustable resolution for the HUGE: it uses the switch on the mouse itself, and Perch cannot change it.", Value("On the mouse"))));
        content.Add(Ui.Caption("Perch remaps this mouse's buttons on the Buttons page. Nothing is written to the mouse itself.").WithMargin(2, 0, 0, 0));
        return Ui.ScrollPage(Ui.PageHeader("Settings", "HUGE"), content.ToArray());
    }

    // ---------------------------------------------------------------- any other mouse

    private FrameworkElement BuildOtherMouse(PageContext ctx, PlannedDevice d)
    {
        var traits = feature.Traits(d.Kind);
        var content = new List<UIElement>();
        var file = d.Catalogued?.ImageFile ?? traits?.Photo;
        var crop = feature.Catalog.Entries.FirstOrDefault(e => file != null && e.ImageFile == file)?.Crop;
        var photo = DeviceImages.HeaderPhoto(DeviceImages.Catalogue(file, crop));
        if (photo != null) content.Add(photo);

        content.Add(Ui.Notice(
            "Perch sees a mouse's real buttons. Some mice (Glorious ones, for example) can be programmed inside the mouse so that a side button sends a keyboard shortcut instead. " +
            "Those presses arrive from a keyboard-style interface that Windows does not let Perch read, so a button like that can look dead here. " +
            "To use it with Perch, set the button back to Back, Forward or another mouse button with the maker's own software first.", StatusTone.Info));

        var rows = new List<UIElement>
        {
            Ui.TextRow("Name", "How this mouse is listed in Perch.", d.Title, name => feature.Rename(d.Kind, name), 380),
            Ui.Row("Connection", null, Value(d.Connected ? "Connected" : "Not connected")),
            Ui.Row("Made by", null, Value(string.IsNullOrWhiteSpace(d.Maker) ? "Unknown" : d.Maker!)),
            Ui.Row("USB ID", null, Value($"{d.Vid:X4}:{d.Pid:X4}")),
        };
        if (traits != null) rows.Add(Ui.Row("Buttons", "As far as the mouse says.", Value(traits.ButtonCount.ToString())));
        rows.Add(Ui.Row("Details from", null, Value(d.Source)));
        content.Add(Ui.Section("This mouse", "What Perch knows about it.", rows.ToArray()));

        // An ELECOM mouse that ELECOM's own list does not name: pick the model, as the Mac's set-up sheet offers.
        if (traits is { Family: "elecom" } && d.Catalogued == null && feature.Catalog.Entries.Count > 0)
        {
            var models = feature.Catalog.Models();
            var box = new ComboBox { Width = 220 };
            box.Items.Add("Choose a model...");
            foreach (var m in models) box.Items.Add(m.Name);
            box.SelectedIndex = 0;
            box.SelectionChanged += (_, _) =>
            {
                if (box.SelectedIndex < 1 || box.SelectedIndex > models.Count) return;
                feature.ChooseModel(d.Kind, models[box.SelectedIndex - 1]);
                ctx.Navigate("devices.settings");
            };
            content.Add(Ui.Section("Which ELECOM model is it?", "Perch does not recognise this one. Pick the closest model and Perch will use its name and button count.",
                Ui.Row("Model", null, box)));
        }

        var actions = Ui.Horizontal(Ui.ButtonFor("Hide this mouse", () => { feature.Hide(d.Kind); ctx.Navigate("home"); }, SymbolRegular.EyeOff24));
        if (!d.Connected) actions.Children.Add(Ui.ButtonFor("Forget this mouse", () =>
        {
            if (feature.ForgetUndoable(d.Kind) is { } forgotten) ToastCenter.OfferUndo($"Forgot {forgotten.Name}", forgotten.Undo);
            ctx.Navigate("home");
        }, SymbolRegular.Delete24));
        actions.Margin = new Thickness(0, 0, 0, 12);
        content.Add(actions);
        content.Add(Ui.Caption("Hiding a mouse takes it off Home (use it for a keyboard that also shows up as a mouse). You can show it again from Other mice.").WithMargin(2, 0, 0, 0));
        return Ui.ScrollPage(Ui.PageHeader("Settings", d.Title), content.ToArray());
    }
}
