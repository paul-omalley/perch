using System.Text.Json;
using Perch.Core.Tray;
using Perch.Platform;
using Wpf.Ui.Appearance;
using Wpf.Ui.Controls;

namespace Perch.Windows.Shell;

public enum AppearanceMode { System, Light, Dark }

/// <summary>The Windows-only settings that are not part of the shared config: light or dark, mostly. Kept in settings.json beside the config.</summary>
internal static class AppearanceSettings
{
    private static string File_ => Path.Combine(Paths.DataDir, "windows-settings.json");
    public static AppearanceMode Mode { get; private set; } = AppearanceMode.System;
    public static TrayAwakeStyle AwakeStyle { get; private set; } = TrayAwakeStyles.Default;

    /// <summary>The picture in the tray (Bird, Bird on mouse, Colour bird, Zip bag, Zip bag (colour), Mouse, Trackball or Keyboard). A preference of this PC, like the Mac's <c>menuBarIcon</c>: never synced.</summary>
    public static TrayPicture TrayPicture { get; private set; } = TrayPictures.Default;

    /// <summary>Raised (on whichever thread changed it) when the tray picture or its Keep Awake mark was changed, so the tray icon can redraw at once.</summary>
    public static event Action? TrayIconChanged;

    // Automation (per PC, never synced): the control server, perch:// links, and whether links may run any command.
    public static bool AutomationEnabled { get; private set; } = true;
    public static bool LinksEnabled { get; private set; } = true;
    public static bool LinksRunAny { get; private set; }
    public static event Action? AutomationChanged;

    /// <summary>True once the Welcome window has been dismissed (or Start using Perch pressed): it greets a first run only once. A preference of this PC, never synced.</summary>
    public static bool WelcomeShown { get; private set; }

    /// <summary>What Search was used to open lately (entry ids, newest first). A per-PC preference, never synced.</summary>
    public static Perch.Core.Search.SearchRecents SearchRecents
    {
        get => Perch.Core.Search.SearchRecents.FromEncoded(searchRecentsText);
        set { searchRecentsText = value.Encoded; Save(); }
    }
    private static string searchRecentsText = "";
    public static Perch.Pointer.Core.AutomationSwitches AutomationSwitches => new(AutomationEnabled, LinksEnabled, LinksRunAny);

    public static void Load()
    {
        try
        {
            if (File.Exists(File_))
            {
                var d = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(File_));
                if (d != null && d.TryGetValue("appearance", out var m) && Enum.TryParse<AppearanceMode>(m, true, out var mode)) Mode = mode;
                if (d != null && d.TryGetValue("awakeIcon", out var a)) AwakeStyle = TrayAwakeStyles.Parse(a);
                if (d != null && d.TryGetValue("trayPicture", out var tp)) TrayPicture = TrayPictures.Parse(tp);
                if (d != null && d.TryGetValue("automation", out var au) && bool.TryParse(au, out var auto)) AutomationEnabled = auto;
                if (d != null && d.TryGetValue("automationLinks", out var al) && bool.TryParse(al, out var links)) LinksEnabled = links;
                if (d != null && d.TryGetValue("automationLinksAny", out var aa) && bool.TryParse(aa, out var any)) LinksRunAny = any;
                if (d != null && d.TryGetValue("searchRecents", out var sr)) searchRecentsText = sr;
                if (d != null && d.TryGetValue("welcomeShown", out var ws) && bool.TryParse(ws, out var shown)) WelcomeShown = shown;
            }
        }
        catch (Exception e) { Log.Warn("Could not read windows-settings.json: " + e.Message); }
    }

    public static void Set(AppearanceMode mode)
    {
        Mode = mode;
        Save();
        Apply();
    }

    public static void SetWelcomeShown(bool shown)
    {
        WelcomeShown = shown;
        Save();
    }

    public static void SetAwakeStyle(TrayAwakeStyle style)
    {
        AwakeStyle = style;
        Save();
        TrayIconChanged?.Invoke();
    }

    public static void SetTrayPicture(TrayPicture picture)
    {
        TrayPicture = picture;
        Save();
        TrayIconChanged?.Invoke();
    }

    public static void SetAutomation(bool? enabled = null, bool? links = null, bool? linksRunAny = null)
    {
        if (enabled is { } e) AutomationEnabled = e;
        if (links is { } l) LinksEnabled = l;
        if (linksRunAny is { } a) LinksRunAny = a;
        Save();
        AutomationChanged?.Invoke();
    }

    private static void Save()
    {
        try
        {
            Directory.CreateDirectory(Paths.DataDir);
            File.WriteAllText(File_, JsonSerializer.Serialize(new Dictionary<string, string> { ["appearance"] = Mode.ToString(), ["awakeIcon"] = AwakeStyle.ToString(), ["trayPicture"] = TrayPictures.Id(TrayPicture),
                ["automation"] = AutomationEnabled.ToString(), ["automationLinks"] = LinksEnabled.ToString(), ["automationLinksAny"] = LinksRunAny.ToString(), ["searchRecents"] = searchRecentsText, ["welcomeShown"] = WelcomeShown.ToString() }));
        }
        catch (Exception e) { Log.Warn("Could not save windows-settings.json: " + e.Message); }
    }

    /// <summary>Apply light, dark or the system's choice, with Mica behind the windows.</summary>
    public static void Apply()
    {
        try
        {
            switch (Mode)
            {
                case AppearanceMode.Light: ApplicationThemeManager.Apply(ApplicationTheme.Light, WindowBackdropType.Mica, true); break;
                case AppearanceMode.Dark: ApplicationThemeManager.Apply(ApplicationTheme.Dark, WindowBackdropType.Mica, true); break;
                default: ApplicationThemeManager.ApplySystemTheme(true); break;
            }
        }
        catch (Exception e) { Log.Warn("Could not apply the theme: " + e.Message); }
    }
}
