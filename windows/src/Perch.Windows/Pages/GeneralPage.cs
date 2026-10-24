using System.Diagnostics;
using System.Windows;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Windows.Shell;
using Wpf.Ui.Controls;

namespace Perch.Windows.Pages;

/// <summary>Settings that are about the app, not a device: start with Windows, light or dark, the config file, the logs.</summary>
internal sealed class GeneralPage : PerchPage
{
    public override string Id => "general";
    public override string Title => "Perch Settings";
    public override SymbolRegular Icon => SymbolRegular.Settings24;
    public override int Order => 1000;

    public override FrameworkElement Build(PageContext ctx)
    {
        var host = ctx.Host;
        var modes = new[] { AppearanceMode.System, AppearanceMode.Light, AppearanceMode.Dark };
        var styles = new[] { TrayAwakeStyle.OnCup, TrayAwakeStyle.CupBadge, TrayAwakeStyle.Solid, TrayAwakeStyle.None };
        var rows = new List<UIElement>
        {
            Ui.ToggleRow("Open Perch at login", "Adds Perch to your Windows start-up apps. It opens quietly in the tray.", Startup.IsEnabled, on =>
            {
                try { Startup.Set(on); } catch (Exception e) { Log.Error("Could not change Start with Windows", e); }
            }).Anchor("settings.login"),
            Ui.ComboRow("Appearance", "Follows Windows by default.", modes, Array.IndexOf(modes, AppearanceSettings.Mode),
                        m => m switch { AppearanceMode.System => "Match Windows", AppearanceMode.Light => "Light", _ => "Dark" },
                        m => AppearanceSettings.Set(m)).Anchor("settings.appearance"),
            Ui.ComboRow("Tray icon when Keep Awake is on", "How the icon near the clock shows that Keep Awake is on.", styles, Array.IndexOf(styles, AppearanceSettings.AwakeStyle),
                        t => t switch { TrayAwakeStyle.OnCup => "On a cup", TrayAwakeStyle.CupBadge => "Cup badge", TrayAwakeStyle.Solid => "Solid amber", _ => "No change" },
                        t => AppearanceSettings.SetAwakeStyle(t)),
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
