using Trigger = Perch.Core.Config.Trigger;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Perch.Windows.Shell;
using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Wpf.Ui.Controls;
using Button = Wpf.Ui.Controls.Button;

namespace Perch.Windows.Pages;

/// <summary>
/// What each control of a mouse does, for the mouse and, if you like, for one app. Bindings inherit the way they do on the Mac:
/// the app's own, then the mouse's, then everything's; "leave alone" cancels an inherited one.
/// </summary>
internal sealed class ButtonsPage : PerchPage
{
    public override string Id => "buttons";
    public override string Title => "Buttons";
    public override SymbolRegular Icon => SymbolRegular.Cursor24;
    public override int Order => 0;

    private PageContext ctx = null!;
    private string? app;
    private Trigger? selected;
    private DeviceLayout? layout;
    private DeviceDiagram? diagram;
    private StackPanel rightPane = new();
    private List<Ctl> controls = new();
    private string? DeviceKind => ctx.Device?.Kind;
    private BindingScope Scope => new(DeviceKind, app);

    /// <summary>One control as the list and the pins see it.</summary>
    private sealed record Ctl(Trigger Trigger, string Name, string? Label, string? Symbol)
    {
        public bool IsCritical => Trigger.Kind == Trigger.HidBit && Trigger.Value <= 1;
    }

    public override FrameworkElement Build(PageContext context)
    {
        ctx = context;
        rightPane = new StackPanel();      // the shell reuses a page instance, and an element can only have one parent
        modifierPane = new StackPanel { Margin = new Thickness(0, 18, 0, 0) };
        diagram = null;
        layout = DeviceLayout.For(DeviceKind);
        var host = ctx.Host;

        // Which app these buttons are for: "Any app", then every app that has a profile (by its friendly name). The Mac's "Add App" menu is the
        // Add app button (the running apps, or one from disk), and "Remove profile" takes the chosen app's profile away with Undo.
        var appBox = new ComboBox { Width = 240 };
        Wpf.Ui.Controls.Button? removeButton = null;
        var filling = false;
        void FillApps()
        {
            filling = true;
            appBox.Items.Clear();
            appBox.Items.Add(new ComboBoxItem { Content = "Any app", Tag = null });
            var profiled = AppProfiles.Profiled(host.Config);
            foreach (var a in profiled) appBox.Items.Add(new ComboBoxItem { Content = a.Name, Tag = a.Id });
            if (app != null && profiled.All(a => a.Id != app)) appBox.Items.Add(new ComboBoxItem { Content = AppProfiles.NameOf(host.Config, app), Tag = app });
            appBox.SelectedIndex = 0;
            for (var i = 0; i < appBox.Items.Count; i++)
                if (appBox.Items[i] is ComboBoxItem { Tag: string id } && id == app) { appBox.SelectedIndex = i; break; }
            if (removeButton != null) removeButton.Visibility = app != null && AppProfiles.Has(host.Config, app) ? Visibility.Visible : Visibility.Collapsed;
            filling = false;
        }
        void Choose(string? next)
        {
            if (next == app) return;
            app = next;
            FillApps();
            Refresh();
        }
        appBox.SelectionChanged += (_, _) => { if (!filling && appBox.SelectedItem is ComboBoxItem item) Choose(item.Tag as string); };

        void AddApp(AppChoice choice)
        {
            // The profile is made now, empty, so the app stays in the list (as on the Mac) even before a button is changed for it.
            var changed = UndoableEdit.Copy(host.Config);
            if (AppProfiles.Add(changed, choice.Id, choice.Name)) host.UpdateConfig(changed);
            app = choice.Id;
            FillApps();
            Refresh();
        }
        var addApp = Ui.ButtonFor("Add app...", () =>
        {
            var dialog = new AppPickerWindow(AppProfiles.Profiled(host.Config).Select(a => a.Id).ToList()) { Owner = Window.GetWindow(rightPane) };
            if (dialog.ShowDialog() == true && dialog.Result != null) AddApp(dialog.Result);
        }, SymbolRegular.Add24);
        var useCurrent = Ui.ButtonFor("Use the app in front", () =>
        {
            if (AppProfiles.IdFor(host.CurrentApp) is { } id) AddApp(new AppChoice(id, AppProfiles.NameOf(host.Config, id), id));
        }, SymbolRegular.Window24);
        removeButton = Ui.ButtonFor("Remove profile", () =>
        {
            var id = app;
            if (id == null) return;
            var name = AppProfiles.NameOf(host.Config, id);
            // Acts at once; Undo brings the profile back with every button it had.
            var done = UndoableEdit.Do(host, $"Removed the profile for {name}", cfg => ConfigEdits.RemoveAppProfiles(id, cfg) is { } undo ? undo.Restore : null,
                afterUndo: () => { FillApps(); Refresh(); });
            if (done) { app = null; FillApps(); Refresh(); }
        }, SymbolRegular.Delete24);
        removeButton.ToolTip = "Take this app's own buttons away. The app goes back to the buttons everywhere else has. You can undo it.";
        FillApps();

        var appWrap = new WrapPanel();
        appWrap.Children.Add(appBox); appBox.Margin = new Thickness(0, 0, 8, 4);
        foreach (var b in new FrameworkElement[] { addApp, useCurrent, removeButton }) { b.Margin = new Thickness(0, 0, 8, 4); appWrap.Children.Add(b); }
        var scopeRow = Ui.Row("In app", "Give this mouse different buttons in one app. \"Any app\" is the default.", appWrap).Anchor("device.app-profiles");

        controls = ComputeControls();
        if (selected == null || controls.All(c => c.Trigger != selected)) selected = controls.FirstOrDefault()?.Trigger;

        var photo = layout != null ? DeviceArt.Full(layout.Kind) : null;
        FrameworkElement main;
        if (layout != null && photo != null)
        {
            var pins = controls.Select(c => layout.Pins.FirstOrDefault(p => p.Trigger == c.Trigger)).Where(p => p != null).Cast<PinSpec>().ToList();
            diagram = new DeviceDiagram(layout, pins, photo, t => { selected = t; Refresh(); });

            var stage = new Grid();
            stage.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            stage.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            var head = StageHeader();
            Grid.SetRow(head, 0);
            Grid.SetRow(diagram, 1);
            diagram.Margin = new Thickness(0, 12, 0, 0);
            stage.Children.Add(head);
            stage.Children.Add(diagram);
            var stageCard = new Border { CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1), Padding = new Thickness(22, 18, 22, 18), Child = stage, Height = 560, Background = AccentWash() };
            stageCard.SetResourceReference(Border.BorderBrushProperty, "CardStrokeColorDefaultBrush");

            var two = new Grid();
            two.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MinWidth = 240 });
            two.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(330) });
            two.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            two.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetColumn(stageCard, 0);
            Grid.SetColumn(rightPane, 1);
            rightPane.Margin = new Thickness(16, 0, 0, 0);
            two.Children.Add(stageCard);
            two.Children.Add(rightPane);
            // Under 700 wide the two halves stack: the picture, then the list of controls, each as wide as the page.
            var stacked = false;
            two.SizeChanged += (_, e) =>
            {
                var narrow = e.NewSize.Width > 0 && e.NewSize.Width < Perch.Core.Design.ResponsiveLayout.ButtonsStackBelow;
                if (narrow == stacked) return;
                stacked = narrow;
                if (narrow)
                {
                    two.ColumnDefinitions[1].Width = new GridLength(0);
                    Grid.SetRow(rightPane, 1); Grid.SetColumn(rightPane, 0);
                    rightPane.Margin = new Thickness(0, 16, 0, 0);
                    stageCard.Height = 420;
                }
                else
                {
                    two.ColumnDefinitions[1].Width = new GridLength(330);
                    Grid.SetRow(rightPane, 0); Grid.SetColumn(rightPane, 1);
                    rightPane.Margin = new Thickness(16, 0, 0, 0);
                    stageCard.Height = 560;
                }
            };
            main = two;
        }
        else
        {
            main = new StackPanel { Children = { DeviceHeader(), rightPane } };
        }

        var body = new List<UIElement>
        {
            Ui.Section(null, null, scopeRow),
            Ui.Notice("Left and right click are never remapped. An action marked \"not on Windows yet\" is kept in your file but does nothing, and its button keeps its normal behaviour.", StatusTone.Info),
            main,
            modifierPane,
        };
        Refresh();
        return Ui.ScrollPage(Ui.PageHeader("Buttons", ctx.Device?.Title), body.ToArray());
    }

    private static Brush AccentWash()
    {
        Color accent;
        try { accent = Wpf.Ui.Appearance.ApplicationAccentColorManager.PrimaryAccent; }
        catch { accent = Color.FromRgb(0x00, 0x78, 0xD4); }
        var wash = new RadialGradientBrush { Center = new Point(0.5, 0.55), GradientOrigin = new Point(0.5, 0.55), RadiusX = 0.75, RadiusY = 0.75 };
        wash.GradientStops.Add(new GradientStop(Color.FromArgb(0x38, accent.R, accent.G, accent.B), 0));
        wash.GradientStops.Add(new GradientStop(Color.FromArgb(0x00, accent.R, accent.G, accent.B), 1));
        wash.Freeze();
        return wash;
    }

    /// <summary>Device name, then a dot and a line of status (green when connected), as on the Mac.</summary>
    private FrameworkElement StageHeader()
    {
        var s = new StackPanel();
        s.Children.Add(Ui.Text(ctx.Device?.Title ?? "Mouse", 20, FontWeights.SemiBold, wrap: false));
        var line = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 4, 0, 0) };
        var dot = new System.Windows.Shapes.Ellipse { Width = 8, Height = 8, Fill = new SolidColorBrush(Ui.ToneColor(ctx.Device?.Tone ?? StatusTone.Neutral)), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) };
        line.Children.Add(dot);
        line.Children.Add(Ui.Text(string.IsNullOrEmpty(ctx.Device?.Status) ? "Not connected" : ctx.Device!.Status, 13, null, secondary: true, wrap: false));
        s.Children.Add(line);
        return s;
    }

    private FrameworkElement DeviceHeader()
    {
        var photo = Shell.DeviceArt.For(DeviceKind);
        if (photo == null) return new Border();
        var row = new Grid();
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var img = new System.Windows.Controls.Image { Source = photo, Height = 130, Stretch = System.Windows.Media.Stretch.Uniform, Margin = new Thickness(0, 0, 20, 0) };
        var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        info.Children.Add(Ui.Text(ctx.Device?.Title ?? "Any mouse", 20, FontWeights.SemiBold));
        if (!string.IsNullOrEmpty(ctx.Device?.Subtitle)) info.Children.Add(Ui.Text(ctx.Device!.Subtitle!, 13, null, secondary: true).WithMargin(0, 2, 0, 0));
        info.Children.Add(Ui.Chip(ctx.Device?.Status ?? "", ctx.Device?.Tone ?? StatusTone.Neutral).WithMargin(0, 10, 0, 0));
        Grid.SetColumn(img, 0); Grid.SetColumn(info, 1);
        row.Children.Add(img); row.Children.Add(info);
        var card = Ui.Card(row, 18);
        card.Margin = new Thickness(0, 0, 0, 18);
        return card;
    }

    // ---------------------------------------------------------------- the controls

    private List<Ctl> ComputeControls()
    {
        var scope = Scope;
        var result = new List<Ctl>();
        if (layout != null)
            foreach (var p in layout.Pins)
                if (!(p.Trigger.Kind == Trigger.HidBit && p.Trigger.Value <= 1)) result.Add(new Ctl(p.Trigger, p.Name, p.Label, p.Symbol));
        foreach (var c in ControlsToShow(ctx.Host.Config, scope))
            if (result.All(r => r.Trigger != c.Trigger)) result.Add(new Ctl(c.Trigger, c.Title, LabelFor(c.Trigger), SymbolFor(c.Trigger)));
        return result;
    }

    private static string? LabelFor(Trigger t) => t.Kind == Trigger.HidBit ? (t.Value + 1).ToString() : t.Kind == Trigger.Wheel ? null : "·";

    private static string? SymbolFor(Trigger t) => t.Kind == Trigger.Wheel ? (WheelDirection)t.Value switch
    {
        WheelDirection.Up => "up", WheelDirection.Down => "down", WheelDirection.TiltLeft => "left", _ => "right",
    } : null;

    private bool IsCustomised(Trigger t) => ctx.Host.Config.OwnBindings(Scope).Any(b => b.Trigger == t);

    private StackPanel modifierPane = new();

    // Only controls Perch sees while they keep their normal job: the rest would be dead without the keys.
    private static readonly Trigger[] ModifierControls =
    {
        Trigger.Button(2), Trigger.Button(3), Trigger.Button(4), Trigger.WheelNotch(WheelDirection.Up), Trigger.WheelNotch(WheelDirection.Down),
        Trigger.WheelNotch(WheelDirection.TiltLeft), Trigger.WheelNotch(WheelDirection.TiltRight),
    };

    private static string KeyName(string modifier) => modifier switch { "control" => "Ctrl", "option" => "Alt", "shift" => "Shift", "command" => "Win", _ => modifier };

    private void EditModifiers(Func<List<ModifierBinding>, bool> change)
    {
        var clone = ConfigStore.Decode(ConfigStore.Encode(ctx.Host.Config));
        var list = ModifierBindings.Read(clone);
        if (!change(list)) return;
        ModifierBindings.Write(clone, list);
        ctx.Host.UpdateConfig(clone);
        Refresh();
    }

    private void RefreshModifiers()
    {
        var scope = Scope;
        bool Here(ModifierBinding b) => b.Device == scope.Device && b.App == scope.App;
        var s = new StackPanel();
        s.Children.Add(Ui.Text("With modifier keys or a held button", 16, FontWeights.SemiBold));
        s.Children.Add(Ui.Text("A different action for a button or the wheel while Ctrl, Alt, Shift or Win is held, or while another button is held. A button used to start such a pair does its own action only when you let it go, as a single press: holding it for push-to-talk, a long press or dragging no longer works.", 13, null, secondary: true).WithMargin(0, 2, 0, 8));
        foreach (var b in ModifierBindings.Read(ctx.Host.Config).Where(Here))
        {
            var row = new DockPanel { Margin = new Thickness(0, 2, 0, 2) };
            var remove = Ui.ButtonFor("Remove", () => EditModifiers(list => list.RemoveAll(x => Here(x) && x.Trigger == b.Trigger && x.Modifiers.SequenceEqual(b.Modifiers) && x.Hold == b.Hold) > 0));
            DockPanel.SetDock(remove, Dock.Right);
            row.Children.Add(remove);
            row.Children.Add(Ui.Text($"{(b.Hold is { } h ? "Hold " + ControlCatalog.Title(h, scope.Device) : string.Join(" + ", b.Modifiers.Select(KeyName)))} + {ControlCatalog.Title(b.Trigger, scope.Device)}: {Summary(b.Action)}", 13, null));
            s.Children.Add(row);
        }

        var keys = ModifierBindings.Names.Select(n => new CheckBox { Content = KeyName(n), Tag = n, Margin = new Thickness(0, 0, 12, 0), MinWidth = 0 }).ToList();
        var control = new ComboBox { MinWidth = 160, Margin = new Thickness(0, 0, 12, 0), ItemsSource = ModifierControls.Select(t => ControlCatalog.Title(t, scope.Device)).ToList(), SelectedIndex = 0 };
        var holds = ModifierControls.Where(t => t.Kind == Trigger.HidBit).ToArray();
        var hold = new ComboBox { MinWidth = 150, Margin = new Thickness(0, 0, 12, 0), ItemsSource = new[] { "No held button" }.Concat(holds.Select(t => "Hold " + ControlCatalog.Title(t, scope.Device))).ToList(), SelectedIndex = 0 };
        var add = new WrapPanel { Margin = new Thickness(0, 8, 0, 0) };
        foreach (var k in keys) add.Children.Add(k);
        add.Children.Add(hold);
        add.Children.Add(control);
        add.Children.Add(Ui.ButtonFor("Add...", () =>
        {
            var mods = keys.Where(k => k.IsChecked == true).Select(k => (string)k.Tag).ToList();
            if (control.SelectedIndex < 0) return;
            var trigger = ModifierControls[control.SelectedIndex];
            Trigger? starter = hold.SelectedIndex > 0 ? holds[hold.SelectedIndex - 1] : null;
            // Either keys or a held button, never both, and a button cannot be held for itself.
            if ((mods.Count == 0) == (starter == null) || starter == trigger) return;
            var dlg = new ActionPickerWindow((starter is { } s0 ? "Hold " + ControlCatalog.Title(s0, scope.Device) : string.Join(" + ", mods.Select(KeyName))) + " + " + ControlCatalog.Title(trigger, scope.Device), null,
                nested: true, allowRing: false) {       // nested: no presses, gestures or macros, which run after the keys are back
                 Owner = Window.GetWindow(rightPane) };
            if (dlg.ShowDialog() != true || dlg.Result == null || dlg.Result.Kind == ActionKinds.Passthrough) return;
            var result = dlg.Result;
            EditModifiers(list =>
            {
                list.RemoveAll(x => Here(x) && x.Trigger == trigger && x.Modifiers.ToHashSet().SetEquals(mods) && x.Hold == starter);
                list.Add(new ModifierBinding { Trigger = trigger, Modifiers = mods, Hold = starter, Action = result, Device = scope.Device, App = scope.App });
                return true;
            });
        }));
        s.Children.Add(add);
        modifierPane.Children.Clear();
        modifierPane.Children.Add(Ui.Card(s, 18));
    }

    private string Summary(ActionSpec a) => Perch.Macros.MacroCatalog.IsMacro(a) ? Perch.Macros.MacroCatalog.Title(ctx.Host.Config, a) : ActionPickerWindow.Describe(a);

    private void Refresh()
    {
        RefreshModifiers();
        controls = ComputeControls();
        if (selected == null || controls.All(c => c.Trigger != selected)) selected = controls.FirstOrDefault()?.Trigger;
        diagram?.SetState(IsCustomised, selected);

        rightPane.Children.Clear();
        var config = ctx.Host.Config;
        var scope = Scope;
        var changed = controls.Count(c => IsCustomised(c.Trigger));

        var head = new Grid { Margin = new Thickness(4, 0, 4, 8) };
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var count = Ui.Text($"{controls.Count} controls", 13, FontWeights.SemiBold, wrap: false);
        var chip = Ui.Chip(changed == 0 ? "All default" : $"{changed} changed", changed == 0 ? StatusTone.Neutral : StatusTone.Info);
        Grid.SetColumn(chip, 1);
        head.Children.Add(count); head.Children.Add(chip);
        rightPane.Children.Add(head);

        var list = new StackPanel();
        foreach (var c in controls) list.Children.Add(ListRow(config, scope, c));
        var listCard = Ui.Card(list, 6);
        rightPane.Children.Add(listCard);

        var current = controls.FirstOrDefault(c => c.Trigger == selected);
        if (current != null) rightPane.Children.Add(Inspector(config, scope, current).WithMargin(0, 14, 0, 0));
    }

    private FrameworkElement Badge(Ctl c, bool customised, double size)
    {
        var disc = new Border { Width = size, Height = size, CornerRadius = new CornerRadius(size / 2), VerticalAlignment = VerticalAlignment.Center };
        if (customised) disc.SetResourceReference(Border.BackgroundProperty, "AccentFillColorDefaultBrush");
        else disc.SetResourceReference(Border.BackgroundProperty, "ControlFillColorSecondaryBrush");
        FrameworkElement glyph;
        if (c.Label != null) glyph = new System.Windows.Controls.TextBlock { Text = c.Label, FontSize = size * 0.46, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        else glyph = new SymbolIcon(c.Symbol switch { "up" => SymbolRegular.ChevronUp24, "down" => SymbolRegular.ChevronDown24, "left" => SymbolRegular.ChevronLeft24, "right" => SymbolRegular.ChevronRight24, _ => SymbolRegular.Circle24 }) { FontSize = size * 0.5, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        if (customised) glyph.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, "TextOnAccentFillColorPrimaryBrush");
        else glyph.SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, "TextFillColorPrimaryBrush");
        if (glyph is System.Windows.Controls.TextBlock tb) { if (customised) tb.SetResourceReference(System.Windows.Controls.TextBlock.ForegroundProperty, "TextOnAccentFillColorPrimaryBrush"); else tb.SetResourceReference(System.Windows.Controls.TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush"); }
        disc.Child = glyph;
        return disc;
    }

    /// <summary>What a control does here, in words, and whether that is its own setting (true) or inherited / default (false).</summary>
    private (string Summary, string From, bool Own) Describe(AppConfig config, BindingScope scope, Trigger t)
    {
        var own = config.OwnBindings(scope).FirstOrDefault(b => b.Trigger == t);
        if (own != null) return (Describe(own.Action), "", true);
        var source = config.BindingSource(t, scope);
        if (source != null)
        {
            var eff = config.OwnBindings(source.Value).First(b => b.Trigger == t);
            return (Describe(eff.Action), "From " + ScopeName(source.Value), false);
        }
        return ("Normal behaviour", "", false);
    }

    private UIElement ListRow(AppConfig config, BindingScope scope, Ctl c)
    {
        var (summary, from, own) = Describe(config, scope, c.Trigger);
        var isSelected = c.Trigger == selected;

        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(10, 0, 0, 0) };
        text.Children.Add(Ui.Text(c.Name, 13, null, wrap: false));
        var sub = Ui.Text(string.IsNullOrEmpty(from) ? summary : $"{summary} · {from}", 12, null, secondary: true, wrap: false);
        sub.TextTrimming = TextTrimming.CharacterEllipsis;
        if (own) sub.SetResourceReference(System.Windows.Controls.TextBlock.ForegroundProperty, "AccentTextFillColorPrimaryBrush");
        text.Children.Add(sub);

        var inner = new DockPanel { LastChildFill = true };
        var badge = Badge(c, own, 26);
        DockPanel.SetDock(badge, Dock.Left);
        inner.Children.Add(badge);
        inner.Children.Add(text);

        // The list row is a button of its own: it answers the press, the pointer and the keyboard like every other tappable surface.
        var row = new PressSurface { Radius = 8, Content = inner, Padding = new Thickness(10, 7, 10, 7), Margin = new Thickness(0, 1, 0, 1), HorizontalContentAlignment = HorizontalAlignment.Stretch };
        if (isSelected) { row.FillKey = PerchTheme.Chip; row.EdgeKey = PerchTheme.Accent; }
        row.Describe(c.Name + ", " + summary, isSelected ? "Selected" : "Shows what it does and how to change it");
        row.Click += (_, _) => { selected = c.Trigger; Refresh(); };
        return row;
    }

    /// <summary>The chosen control, large, with the ways to change it.</summary>
    private FrameworkElement Inspector(AppConfig config, BindingScope scope, Ctl c)
    {
        var (summary, from, own) = Describe(config, scope, c.Trigger);
        var source = config.BindingSource(c.Trigger, scope);
        var status = own ? "Changed for " + ScopeName(scope) : string.IsNullOrEmpty(from) ? "Default" : from;

        var hero = new Grid();
        hero.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        hero.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var badge = Badge(c, own, 44);
        var names = new StackPanel { Margin = new Thickness(12, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        names.Children.Add(Ui.Text(c.Name, 16, FontWeights.SemiBold));
        names.Children.Add(Ui.Chip(status, own ? StatusTone.Info : StatusTone.Neutral).WithMargin(0, 5, 0, 0));
        Grid.SetColumn(badge, 0); Grid.SetColumn(names, 1);
        hero.Children.Add(badge); hero.Children.Add(names);

        var stack = new StackPanel();
        stack.Children.Add(hero);
        stack.Children.Add(Ui.Text(summary, 13, null, secondary: false).WithMargin(0, 14, 0, 0));
        var effective = config.OwnBindings(scope).FirstOrDefault(b => b.Trigger == c.Trigger)?.Action ?? config.EffectiveBinding(c.Trigger, scope)?.Action;
        if (effective != null && Perch.Pointer.Core.PointerActions.ChoiceOf(effective) is { } pointerChoice)
            stack.Children.Add(Ui.Caption(Perch.Pointer.Core.PointerActions.Hint(pointerChoice, Perch.Pointer.Core.PointerActions.ModeOf(effective))).WithMargin(0, 6, 0, 0));

        var info = new Control(c.Trigger, c.Name);
        var buttons = new List<UIElement> { Ui.ButtonFor("Change…", () => Change(info), SymbolRegular.Edit24, accent: true) };
        if (own) buttons.Add(Ui.ButtonFor("Clear", () => Clear(info)));
        else if (!scope.IsEverything && source != null) buttons.Add(Ui.ButtonFor("Leave alone", () => Edit(info, own2 => { own2.Add(new ButtonBinding(c.Trigger, new ActionSpec(ActionKinds.Passthrough))); return true; })));
        var row = new WrapPanel { Margin = new Thickness(0, 12, 0, 0) };
        foreach (var b in buttons) { ((FrameworkElement)b).Margin = new Thickness(0, 0, 8, 6); row.Children.Add(b); }
        stack.Children.Add(row);

        if (c.IsCritical && own)
            stack.Children.Add(Ui.Notice($"This replaces {c.Name.ToLowerInvariant()} on this mouse. Keep another way to click.", StatusTone.Warning).WithMargin(0, 6, 0, 0));
        return Ui.Card(stack, 16).Anchor("device.actions-ring");
    }

    private sealed record Control(Trigger Trigger, string Title);

    private static IEnumerable<ControlInfo> ControlsToShow(AppConfig config, BindingScope scope)
    {
        var shown = ControlCatalog.For(scope.Device).ToList();
        foreach (var s in config.ScopeChain(scope))
            foreach (var b in config.OwnBindings(s))
                if (shown.All(c => c.Trigger != b.Trigger)) shown.Add(new ControlInfo(b.Trigger, ControlCatalog.Title(b.Trigger, scope.Device)));
        return shown;
    }

    private static string ScopeName(BindingScope s)
    {
        if (s.IsEverything) return "Everything";
        if (s.Device != null && s.App != null) return $"{DeviceKinds.Title(s.Device)} in {s.App}";
        return s.App ?? DeviceKinds.Title(s.Device);
    }

    private string Describe(ActionSpec a)
    {
        if (a.Kind == ActionKinds.Passthrough) return "Leave alone here";
        if (Perch.Macros.MacroCatalog.IsMacro(a)) return Perch.Macros.MacroCatalog.Title(ctx.Host.Config, a);
        var title = ActionPickerWindow.Describe(a);
        return ActionPlanner.IsRunnable(a) ? title : title + "  (not on Windows yet)";
    }

    private void Change(Control c)
    {
        var scope = Scope;
        var config = ctx.Host.Config;
        var current = config.OwnBindings(scope).FirstOrDefault(b => b.Trigger == c.Trigger)?.Action ?? config.EffectiveBinding(c.Trigger, scope)?.Action;
        var slowPercent = Math.Round(Perch.Pointer.Core.PointerConfig.PointerSpeed(config, DeviceKind).Factor * 100);
        var isTrackball = DeviceKind is DeviceKinds.IstPro or DeviceKinds.Huge;
        var dlg = new ActionPickerWindow(c.Title, current, Perch.Macros.MacroCatalog.List(ctx.Host), globalSlowPercent: slowPercent, allowRing: ActionsRingSpec.CanOpenFrom(c.Trigger), isTrackball: isTrackball) { Owner = Window.GetWindow(rightPane) };
        if (dlg.ShowDialog() != true || dlg.Result == null) return;
        var result = dlg.Result;
        Edit(c, own => { own.RemoveAll(b => b.Trigger == c.Trigger); own.Add(new ButtonBinding(c.Trigger, result)); return true; });
    }

    /// <summary>Puts a control back to its normal behaviour at once, and offers Undo (the binding comes back as it was).</summary>
    private void Clear(Control c)
    {
        var scope = Scope;
        var removed = ctx.Host.Config.OwnBindings(scope).Where(b => b.Trigger == c.Trigger).ToList();
        if (removed.Count == 0) return;
        Edit(c, own => own.RemoveAll(b => b.Trigger == c.Trigger) > 0);
        UndoableEdit.Offer(ctx.Host, $"Cleared {c.Title}", back =>
        {
            var own = back.OwnBindings(scope).ToList();
            own.RemoveAll(b => b.Trigger == c.Trigger);
            own.AddRange(removed);
            back.SetOwnBindings(own, scope, scope.App);
        }, afterUndo: () => Refresh());
    }

    private void Edit(Control c, Func<List<ButtonBinding>, bool> change)
    {
        var clone = ConfigStore.Decode(ConfigStore.Encode(ctx.Host.Config));
        var scope = Scope;
        var own = clone.OwnBindings(scope).ToList();
        if (!change(own)) return;
        clone.SetOwnBindings(own, scope, scope.App);
        ctx.Host.UpdateConfig(clone);
        Log.Info($"Edited {c.Title} in {ScopeName(scope)}");
        Refresh();
    }
}
