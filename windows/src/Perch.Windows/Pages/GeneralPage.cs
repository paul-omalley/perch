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
    private static UIElement TrayPictureRow(IReadOnlyList<TrayPicture> pictures, IReadOnlyList<TrayAwakeStyle> styles)
    {
        System.Windows.Controls.Image Preview() => new() { Width = 28, Height = 28, Margin = new Thickness(0, 0, 10, 0), SnapsToDevicePixels = true, UseLayoutRounding = true };
        var pictureView = Preview(); var awakeView = Preview();
        foreach (var view in new[] { pictureView, awakeView }) System.Windows.Media.RenderOptions.SetBitmapScalingMode(view, System.Windows.Media.BitmapScalingMode.HighQuality);
        void Redraw()
        {
            var light = PerchTheme.Mode == PaletteMode.Light;
            pictureView.Source = Bitmap(TrayIconFactory.Preview(AppearanceSettings.TrayPicture, TrayAwakeStyle.None, light, 56));
            awakeView.Source = Bitmap(TrayIconFactory.Preview(AppearanceSettings.TrayPicture, AppearanceSettings.AwakeStyle == TrayAwakeStyle.None ? TrayAwakeStyle.OnCup : AppearanceSettings.AwakeStyle, light, 56));
            awakeView.Opacity = AppearanceSettings.AwakeStyle == TrayAwakeStyle.None ? 0.35 : 1;
        }
        Redraw();

        var pictureBox = new System.Windows.Controls.ComboBox { Width = 200 };
        foreach (var p in pictures) pictureBox.Items.Add(TrayPictures.Title(p));
        pictureBox.SelectedIndex = Math.Max(0, pictures.ToList().IndexOf(AppearanceSettings.TrayPicture));
        pictureBox.SelectionChanged += (_, _) =>
        {
            if (pictureBox.SelectedIndex < 0) return;
            AppearanceSettings.SetTrayPicture(pictures[pictureBox.SelectedIndex]);
            Redraw();
        };

        var styleBox = new System.Windows.Controls.ComboBox { Width = 200 };
        foreach (var t in styles) styleBox.Items.Add(TrayAwakeStyles.Title(t));
        styleBox.SelectedIndex = Math.Max(0, styles.ToList().IndexOf(AppearanceSettings.AwakeStyle));
        styleBox.SelectionChanged += (_, _) =>
        {
            if (styleBox.SelectedIndex < 0) return;
            AppearanceSettings.SetAwakeStyle(styles[styleBox.SelectedIndex]);
            Redraw();
        };

        var pictureRow = Ui.Row("Tray icon picture", "The picture near the clock: Bird (the default), Bird on mouse, Colour bird, Mouse, Trackball or Keyboard. One-colour pictures turn white or dark to suit the taskbar. A preference of this PC.",
            new System.Windows.Controls.StackPanel { Orientation = System.Windows.Controls.Orientation.Horizontal, Children = { pictureView, pictureBox } });
        var awakeRow = Ui.Row("Tray icon when Keep Awake is on", "How the icon near the clock shows that Keep Awake is on.",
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
        var styles = new[] { TrayAwakeStyle.OnCup, TrayAwakeStyle.CupBadge, TrayAwakeStyle.Solid, TrayAwakeStyle.None };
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
            TrayPictureRow(pictures, styles).Anchor("settings.menubar"),
        };
        var files = new List<UIElement>
        {
            Ui.Row("Configuration file", host.ConfigPath, Ui.Horizontal(
                Ui.ButtonFor("Reload", () =>
                {
                    try { host.UpdateConfig(ConfigStore.Decode(File.ReadAllText(host.ConfigPath)), save: false); }
                    catch (Exception e) { System.Windows.MessageBox.Show("Could not read the file: " + e.Message, "Perch"); }
                }, SymbolRegular.ArrowSync24),
                Ui.ButtonFor("Open folder", () => OpenFolder(Paths.DataDir), SymbolRegular.Folder24))).Anchor("settings.config"),
            Ui.Row("Logs", Paths.LogFile, Ui.ButtonFor("Open folder", () => OpenFolder(Paths.LogDir), SymbolRegular.Folder24)),
        };
        var about = Ui.Text($"Perch for Windows {Diagnose.Version}", 14);
        var note = Ui.Caption("The Windows side of Perch. It reads and writes the same config.json as the Mac app. ELECOM Mouse Assistant can stay installed (its drivers are used) but must not be running at the same time.");
        return Ui.ScrollPage(Ui.FormColumn, Ui.PageHeader("Perch Settings", "Settings for Perch itself."),
            Ui.Section("App", null, rows.ToArray()),
            Ui.Section("Files", null, files.ToArray()),
            Ui.Section("About", null, Ui.Stack(6, about, note)));
    }

    private static void OpenFolder(string path)
    {
        try { Directory.CreateDirectory(path); Process.Start(new ProcessStartInfo("explorer.exe", "\"" + path + "\"") { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) { Log.Error("Could not open " + path, e); }
    }
}
