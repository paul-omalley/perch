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
        void Redraw()
        {
            var light = PerchTheme.Mode == PaletteMode.Light;
            var picture = AppearanceSettings.TrayPicture;
            pictureView.Source = Bitmap(TrayIconFactory.Preview(picture, TrayAwakeStyle.None, light, 56));
            var shown = AppearanceSettings.AwakeStyle == TrayAwakeStyle.None ? TrayAwakeStyles.Offered(picture)[0] : AppearanceSettings.AwakeStyle;
            awakeView.Source = Bitmap(TrayIconFactory.Preview(picture, shown, light, 56));
            awakeView.Opacity = AppearanceSettings.AwakeStyle == TrayAwakeStyle.None ? 0.35 : 1;
        }
        Redraw();

        // The Keep Awake list follows the picture, as on the Mac: a zip bag fills with coffee beans or stays as it is, so it offers just those two, and any other
        // saved style reads as Coffee beans there. Choosing a picture never changes the saved style; only choosing a style does.
        var styles = TrayAwakeStyles.Offered(AppearanceSettings.TrayPicture);
        var styleBox = new System.Windows.Controls.ComboBox { Width = 200 };
        var filling = false;
        void FillStyles()
        {
            filling = true;
            styles = TrayAwakeStyles.Offered(AppearanceSettings.TrayPicture);
            styleBox.Items.Clear();
            foreach (var t in styles) styleBox.Items.Add(TrayAwakeStyles.Title(t));
            styleBox.SelectedIndex = Math.Max(0, styles.ToList().IndexOf(TrayAwakeStyles.Effective(AppearanceSettings.TrayPicture, AppearanceSettings.AwakeStyle)));
            filling = false;
        }
        FillStyles();
        styleBox.SelectionChanged += (_, _) =>
        {
            if (filling || styleBox.SelectedIndex < 0) return;
            AppearanceSettings.SetAwakeStyle(styles[styleBox.SelectedIndex]);
            Redraw();
        };

        var pictureBox = new System.Windows.Controls.ComboBox { Width = 200 };
        foreach (var p in pictures) pictureBox.Items.Add(TrayPictures.Title(p));
        pictureBox.SelectedIndex = Math.Max(0, pictures.ToList().IndexOf(AppearanceSettings.TrayPicture));
        pictureBox.SelectionChanged += (_, _) =>
        {
            if (pictureBox.SelectedIndex < 0) return;
            AppearanceSettings.SetTrayPicture(pictures[pictureBox.SelectedIndex]);
            FillStyles();
            Redraw();
        };

        var pictureRow = Ui.Row("Tray icon picture", "The picture near the clock: Bird (the default), Bird on mouse, Colour bird, Zip bag, Zip bag (colour), Mouse, Trackball or Keyboard. One-colour pictures turn white or dark to suit the taskbar. A preference of this PC.",
            new System.Windows.Controls.StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, Children = { pictureView, pictureBox } });
        var awakeRow = Ui.Row("Tray icon when Keep Awake is on", "How the icon near the clock shows that Keep Awake is on. The zip bags fill with coffee beans.",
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
            Ui.Section("Files", null, files.ToArray()),
            Ui.Section("About", null,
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
