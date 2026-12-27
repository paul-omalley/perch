using System.Diagnostics;
using System.Windows;
using Perch.Core.Config;
using Perch.Core.Design;
using Perch.Core.Tray;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Windows.Shell;
using Perch.Windows.Tray;
using Wpf.Ui.Controls;

namespace Perch.Windows.Pages;

/// <summary>Settings that are about the app, not a device: start with Windows, light or dark, the config file, the logs.</summary>
internal sealed class GeneralPage : PerchPage
{
    public override string Id => "general";
    public override string Title => "Perch Settings";
    public override SymbolRegular Icon => SymbolRegular.Settings24;
    public override int Order => 1000;

    /// <summary>
    /// The two tray icon settings, side by side as on the Mac: which picture, and how Keep Awake's mark looks on it. Each has a small preview drawn by the
    /// same code that draws the tray icon (in the ink that suits this page's light or dark), so what is chosen is what will be there.
    /// </summary>
    private static UIElement TrayPictureRow(IReadOnlyList<TrayPicture> pictures)
    {
        System.Windows.Controls.Image Preview() => new() { Width = 28, Height = 28, Margin = new Thickness(0, 0, 10, 0), SnapsToDevicePixels = true, UseLayoutRounding = true };
        var pictureView = Preview(); var awakeView = Preview();
        foreach (var view in new[] { pictureView, awakeView }) System.Windows.Media.RenderOptions.SetBitmapScalingMode(view, System.Windows.Media.BitmapScalingMode.HighQuality);

        var styleBox = new System.Windows.Controls.ComboBox { Width = 200 };
        var updatingStyles = false;
        IReadOnlyList<TrayAwakeStyle> offered = TrayAwakeStyles.Offered(AppearanceSettings.TrayPicture);

        void FillStyles(TrayPicture pic)
        {
            updatingStyles = true;
            try
            {
                offered = TrayAwakeStyles.Offered(pic);
                styleBox.Items.Clear();
                foreach (var t in offered) styleBox.Items.Add(TrayAwakeStyles.Title(t));
                var shown = TrayPictures.IsBag(pic) && AppearanceSettings.AwakeStyle != TrayAwakeStyle.None
                    ? TrayAwakeStyle.Beans
                    : AppearanceSettings.AwakeStyle;
                var idx = offered.ToList().IndexOf(shown);
                styleBox.SelectedIndex = idx >= 0 ? idx : 0;
            }
            finally { updatingStyles = false; }
        }

        void Redraw()
        {
            var light = PerchTheme.Mode == PaletteMode.Light;
            var pic = AppearanceSettings.TrayPicture;
            var style = AppearanceSettings.AwakeStyle;
            pictureView.Source = Bitmap(TrayIconFactory.Preview(pic, TrayAwakeStyle.None, light, 56));
            var previewStyle = style == TrayAwakeStyle.None
                ? (TrayPictures.IsBag(pic) ? TrayAwakeStyle.Beans : TrayAwakeStyle.OnCup)
                : style;
            awakeView.Source = Bitmap(TrayIconFactory.Preview(pic, previewStyle, light, 56));
            awakeView.Opacity = style == TrayAwakeStyle.None ? 0.35 : 1;
        }

        FillStyles(AppearanceSettings.TrayPicture);
        Redraw();

        var pictureBox = new System.Windows.Controls.ComboBox { Width = 200 };
        foreach (var p in pictures) pictureBox.Items.Add(TrayPictures.Title(p));
        pictureBox.SelectedIndex = Math.Max(0, pictures.ToList().IndexOf(AppearanceSettings.TrayPicture));
        pictureBox.SelectionChanged += (_, _) =>
        {
            if (pictureBox.SelectedIndex < 0) return;
            var pic = pictures[pictureBox.SelectedIndex];
            AppearanceSettings.SetTrayPicture(pic);
            FillStyles(pic);
            Redraw();
        };

        styleBox.SelectionChanged += (_, _) =>
        {
            if (updatingStyles || styleBox.SelectedIndex < 0 || styleBox.SelectedIndex >= offered.Count) return;
            AppearanceSettings.SetAwakeStyle(offered[styleBox.SelectedIndex]);
            Redraw();
        };

        var pictureRow = Ui.Row("Tray icon picture", "The picture near the clock: Bird (the default), Bird on mouse, Colour bird, Zip bag, Zip bag (colour), Mouse, Trackball or Keyboard. One-colour pictures turn white or dark to suit the taskbar. A preference of this PC.",
            new System.Windows.Controls.StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, Children = { pictureView, pictureBox } });
        var awakeRow = Ui.Row("Tray icon when Keep Awake is on", "How the icon near the clock shows that Keep Awake is on. Zip bags fill with coffee beans.",
            new System.Windows.Controls.StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, Children = { awakeView, styleBox } });
        var both = new System.Windows.Controls.StackPanel();
        both.Children.Add(pictureRow);
        both.Children.Add(Ui.Divider());
        both.Children.Add(awakeRow);
        return both;
    }

    private static System.Windows.Media.Imaging.BitmapSource Bitmap(Pixmap pixmap)
    {
        var source = System.Windows.Media.Imaging.BitmapSource.Create(pixmap.Width, pixmap.Height, 96, 96, System.Windows.Media.PixelFormats.Pbgra32, null, pixmap.ToPremultipliedBgra(), pixmap.Width * 4);
        source.Freeze();
        return source;
    }

    private static UIElement ColourSeedRow()
    {
        var seeds = Perch.Core.Design.Material.ColourSeeds.All;
        var buttons = new List<PressSurface>();
        var labels = new List<System.Windows.Controls.TextBlock>();
        var row = new System.Windows.Controls.WrapPanel { VerticalAlignment = VerticalAlignment.Center };

        void UpdateSelection()
        {
            for (var i = 0; i < seeds.Count; i++)
            {
                var on = seeds[i] == AppearanceSettings.ColourSeed;
                buttons[i].EdgeKey = on ? PerchTheme.MatPrimary : PerchTheme.MatOutlineVariant;
                buttons[i].FillKey = on ? PerchTheme.MatPrimaryContainer : PerchTheme.MatSurfaceContainerHigh;
                labels[i].SetResourceReference(System.Windows.Controls.TextBlock.ForegroundProperty, on ? PerchTheme.MatOnPrimaryContainer : PerchTheme.MatOnSurface);
                System.Windows.Automation.AutomationProperties.SetItemStatus(buttons[i], on ? "Selected" : "");
            }
        }

        foreach (var seed in seeds)
        {
            var s = seed;
            var hex = Perch.Core.Design.Material.ColourSeeds.FixedHex(s);
            var color = hex is { } h
                ? PerchTheme.ToColor(DesignColour.FromHex(h))
                : PerchTheme.AccentColour;
            var dot = new System.Windows.Shapes.Ellipse
            {
                Width = 14,
                Height = 14,
                Fill = new System.Windows.Media.SolidColorBrush(color),
                Stroke = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromArgb(0x40, 0, 0, 0)),
                StrokeThickness = 1,
                Margin = new Thickness(0, 0, 6, 0),
                VerticalAlignment = VerticalAlignment.Center,
            };
            var label = new System.Windows.Controls.TextBlock
            {
                Text = Perch.Core.Design.Material.ColourSeeds.Title(s),
                FontSize = PerchTypeScale.Caption.Size,
                VerticalAlignment = VerticalAlignment.Center,
            };
            label.SetResourceReference(System.Windows.Controls.TextBlock.ForegroundProperty, PerchTheme.MatOnSurface);
            var inner = new System.Windows.Controls.StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal };
            inner.Children.Add(dot);
            inner.Children.Add(label);
            var btn = new PressSurface
            {
                Radius = 16,
                Padding = new Thickness(10, 6, 12, 6),
                Margin = new Thickness(0, 2, 6, 2),
                Content = inner,
                MorphCornerOnPress = true,
            }.Describe(Perch.Core.Design.Material.ColourSeeds.Title(s), "Uses this colour theme");
            btn.Click += (_, _) =>
            {
                AppearanceSettings.SetColourSeed(s);
                UpdateSelection();
            };
            buttons.Add(btn);
            labels.Add(label);
            row.Children.Add(btn);
        }
        UpdateSelection();
        return Ui.Row("Colour theme", "Builds the full palette from one colour. System accent follows Windows.", row);
    }

    private static UIElement PaletteStyleRow()
    {
        var items = Perch.Core.Design.Material.PaletteStyles.All
            .Select(s => (Value: s, Title: Perch.Core.Design.Material.PaletteStyles.Title(s)))
            .ToArray();
        var group = new MaterialConnectedGroup<Perch.Core.Design.Material.PaletteStyle>(
            items,
            AppearanceSettings.PaletteStyle,
            s => AppearanceSettings.SetPaletteStyle(s));
        return Ui.Row("Palette style", "Vivid keeps bold Material colours; Soft uses a calmer tonal palette.", group);
    }

    private static UIElement FontRow()
    {
        var choices = MaterialFonts.Choices;
        var currentIndex = 0;
        for (var i = 0; i < choices.Count; i++)
        {
            if (string.Equals(choices[i].Id, AppearanceSettings.InterfaceFont, StringComparison.OrdinalIgnoreCase))
            {
                currentIndex = i;
                break;
            }
        }
        var box = new System.Windows.Controls.ComboBox { Width = 240 };
        foreach (var c in choices) box.Items.Add(c.Title);
        box.SelectedIndex = currentIndex;
        box.SelectionChanged += (_, _) =>
        {
            if (box.SelectedIndex < 0 || box.SelectedIndex >= choices.Count) return;
            AppearanceSettings.SetInterfaceFont(choices[box.SelectedIndex].Id);
        };
        return Ui.Row("Interface font", "Roboto Flex is bundled with Perch. Falls back to Segoe UI Variable if unavailable.", box);
    }

    private static FrameworkElement TranslationSection()
    {
        var s = Engine.ShortcutTranslation.Settings;
        void Change(Func<Perch.Core.TranslationSettings, Perch.Core.TranslationSettings> edit) =>
            Engine.ShortcutTranslation.Settings = edit(Engine.ShortcutTranslation.Settings);
        return Ui.Section("Mac-style shortcuts", "Command + a key sends the Windows shortcut listed below. In a terminal, copy and paste still work and Ctrl+C still interrupts. Windows + L still locks the PC, apps run as administrator are not translated, and nor is Perch itself. An editor with a built-in terminal sends Ctrl+C there too.",
            Ui.ToggleRow("Use Mac-style shortcuts", null, s.Enabled, on => Change(x => x with { Enabled = on })),
            Ui.ComboRow("Command key", "Alt sits where Command does on a Mac keyboard.", new[] { false, true }, s.UseAlt ? 1 : 0,
                        alt => alt ? "Alt (left)" : "Windows key", alt => Change(x => x with { UseAlt = alt })),
            Ui.ToggleRow("Command + arrows move to the start or end", "Instead of snapping windows.", s.Arrows, on => Change(x => x with { Arrows = on })),
            Ui.TextRow("Apps to leave alone", "Program names, separated by commas.", s.Exclude, v => Change(x => x with { Exclude = v })),
            KeyList());
    }

    /// <summary>One row for each key, and a box to add another. Redrawn in place after a change.</summary>
    private static FrameworkElement KeyList()
    {
        var list = new System.Windows.Controls.StackPanel();
        void Set(string from, string? to)
        {
            Engine.ShortcutTranslation.Settings = Engine.ShortcutTranslation.Settings.WithChange(from, to);
            Draw();
        }
        void Draw()
        {
            list.Children.Clear();
            var changes = Engine.ShortcutTranslation.Settings.ChangeMap();
            foreach (var from in Perch.Core.TranslationSettings.BuiltinKeys.Concat(changes.Keys).Distinct(StringComparer.OrdinalIgnoreCase))
            {
                var to = changes.TryGetValue(from, out var changed) ? changed : Perch.Core.TranslationSettings.Builtin(from);
                var title = "Command + " + Perch.Core.Actions.ChordText.Describe(from);
                list.Children.Add(Ui.Row(title, to == "none" ? "Left to Windows." : changes.ContainsKey(from) ? "Changed." : null, Ui.Horizontal(
                    new ChordRecorder(to == "none" ? null : to, chord => Set(from, chord ?? "none")),
                    Ui.ButtonFor("Default", () => Set(from, null), SymbolRegular.ArrowReset24))));
            }
            list.Children.Add(Ui.Row("Change another key", "Click, then press the key on its own, or with Shift.", new ChordRecorder(null, pressed =>
            {
                if (pressed == null || pressed.Contains("ctrl+") || pressed.Contains("alt+") || pressed.Contains("win+")) return;
                if (Perch.Core.TranslationSettings.BuiltinKeys.Contains(pressed) || Engine.ShortcutTranslation.Settings.ChangeMap().ContainsKey(pressed)) return;
                // A key Perch already translates starts as "left to Windows"; any other starts as Ctrl with the same key.
                Set(pressed, Perch.Core.TranslationSettings.Builtin(pressed) == "none" ? "ctrl+" + pressed : "none");
            })));
        }
        Draw();
        return list;
    }

    public override FrameworkElement Build(PageContext ctx)
    {
        var host = ctx.Host;
        var modes = new[] { AppearanceMode.System, AppearanceMode.Light, AppearanceMode.Dark };
        var pictures = TrayPictures.All.ToArray();
        var rows = new List<UIElement>
        {
            Ui.ToggleRow("Open Perch at login", "Adds Perch to your Windows start-up apps. It opens quietly in the tray.", Startup.IsEnabled, on =>
            {
                try { Startup.Set(on); } catch (Exception e) { Log.Error("Could not change Start with Windows", e); }
            }).Anchor("settings.login"),
            Ui.ComboRow("Appearance", "Follows Windows by default.", modes, Array.IndexOf(modes, AppearanceSettings.Mode),
                        m => m switch { AppearanceMode.System => "Match Windows", AppearanceMode.Light => "Light", _ => "Dark" },
                        m => AppearanceSettings.Set(m)).Anchor("settings.appearance"),
            ColourSeedRow().Anchor("settings.colour"),
            PaletteStyleRow().Anchor("settings.palette"),
            FontRow().Anchor("settings.font"),
            TrayPictureRow(pictures).Anchor("settings.menubar"),
        };
        var files = new List<UIElement>
        {
            Ui.Row("Configuration file", host.ConfigPath, Ui.Horizontal(
                Ui.ButtonFor("Reload", () =>
                {
                    try { host.UpdateConfig(ConfigStore.Decode(File.ReadAllText(host.ConfigPath)), save: false); }
                    catch (Exception e) { System.Windows.MessageBox.Show("Could not read the file: " + e.Message, "Perch"); }
                }, SymbolRegular.ArrowSync24),
                Ui.ButtonFor("Open in editor", () => OpenInEditor(host.ConfigPath), SymbolRegular.Edit24),
                Ui.ButtonFor("Open folder", () => OpenFolder(Paths.DataDir), SymbolRegular.Folder24))).Anchor("settings.config"),
            Ui.Row("Reset everything to defaults", "Replaces your button bindings and every setting with the defaults. A safety copy of what you have now is saved first, and Undo is offered for ten seconds afterwards.",
                Ui.ButtonFor("Reset everything to defaults...", () => ResetEverything(host), SymbolRegular.ArrowReset24)).Anchor("settings.reset"),
            Ui.Row("Logs", Paths.LogFile, Ui.ButtonFor("Open folder", () => OpenFolder(Paths.LogDir), SymbolRegular.Folder24)),
        };
        var about = Ui.Text($"Perch for Windows {Diagnose.Version}", 14);
        var note = Ui.Caption("The Windows side of Perch. It reads and writes the same config.json as the Mac app. ELECOM Mouse Assistant can stay installed (its drivers are used) but must not be running at the same time.");
        return Ui.ScrollPage(Ui.FormColumn, Ui.PageHeader("Perch Settings", "Settings for Perch itself."),
            Ui.Section("App", null, rows.ToArray()),
            TranslationSection(),
            Ui.Section("Files", null, files.ToArray()),
            Ui.Section("About", null,
                Ui.Row("Updates", "Asks GitHub for a newer version, only when you press this. Nothing is installed without asking.",
                    Ui.ButtonFor("Check for Updates", () => (Application.Current as App)?.CheckForUpdates(), SymbolRegular.ArrowSync24)).Anchor("settings.updates"),
                Ui.Row("Welcome", "Where Perch lives, opening it at login, and what an ELECOM mouse needs. It greets a first run once; this shows it again.",
                    Ui.ButtonFor("Show the welcome window", () => (Application.Current as App)?.ShowWelcome(), SymbolRegular.Info24)).Anchor("settings.welcome"),
                Ui.Stack(6, about, note)));
    }

    /// <summary>
    /// The Mac's "Reset everything to defaults", with its safeguards: it asks first, lets go of anything held down, and (as Backup and Sync do before they change
    /// the config) saves a safety copy first. If the copy cannot be saved nothing is reset. Undo puts that copy back for ten seconds afterwards.
    /// </summary>
    internal static void ResetEverything(IPerchHost host)
    {
        var ask = System.Windows.MessageBox.Show(
            "This replaces your button bindings and every setting with the defaults.\n\nA safety copy of what you have now is saved first, and you can undo it for ten seconds afterwards.",
            "Reset all settings and buttons?", System.Windows.MessageBoxButton.OKCancel, System.Windows.MessageBoxImage.Warning);
        if (ask != System.Windows.MessageBoxResult.OK) return;
        string? copy;
        try { copy = new Perch.Sync.Core.SafetyCopies(Path.Combine(host.DataDir, "safety")).Save(host.Config, "reset"); }
        catch (Exception e) { Log.Warn("Could not save a safety copy before resetting: " + e.Message); copy = null; }
        if (copy == null)
        {
            System.Windows.MessageBox.Show("Perch could not save a safety copy of your settings, so nothing was reset. Check that the Perch data folder can be written to.", "Reset", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Warning);
            return;
        }
        (Application.Current as App)?.Engine.CancelEverything();
        host.UpdateConfig(AppConfig.Starter());
        Log.Info("Reset everything to defaults (safety copy " + copy + ")");
        ToastCenter.OfferUndo("Reset everything to defaults", () =>
        {
            var before = Perch.Sync.Core.SafetyCopies.Load(copy);
            if (before == null) { System.Windows.MessageBox.Show("The safety copy could not be read. It is still here:\n" + copy, "Undo", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Warning); return; }
            host.UpdateConfig(before);
        }, SymbolRegular.ArrowReset24);
    }

    /// <summary>Open the config in the program Windows uses for .json files; if it has none, in Notepad.</summary>
    private static void OpenInEditor(string path)
    {
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })?.Dispose(); return; }
        catch (Exception e) { Log.Info("No program opens .json files, trying Notepad: " + e.Message); }
        try { Process.Start(new ProcessStartInfo("notepad.exe", "\"" + path + "\"") { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) { Log.Error("Could not open " + path, e); }
    }

    private static void OpenFolder(string path)
    {
        try { Directory.CreateDirectory(path); Process.Start(new ProcessStartInfo("explorer.exe", "\"" + path + "\"") { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) { Log.Error("Could not open " + path, e); }
    }
}
