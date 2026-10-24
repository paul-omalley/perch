using System.Text.Json;
using Perch.Platform;
using Wpf.Ui.Appearance;
using Wpf.Ui.Controls;

namespace Perch.Windows.Shell;

public enum AppearanceMode { System, Light, Dark }

/// <summary>How the tray icon shows that Keep Awake is on.</summary>
public enum TrayAwakeStyle { OnCup, CupBadge, Solid, None }

/// <summary>The Windows-only settings that are not part of the shared config: light or dark, mostly. Kept in settings.json beside the config.</summary>
internal static class AppearanceSettings
{
    private static string File_ => Path.Combine(Paths.DataDir, "windows-settings.json");
    public static AppearanceMode Mode { get; private set; } = AppearanceMode.System;
    public static TrayAwakeStyle AwakeStyle { get; private set; } = TrayAwakeStyle.OnCup;

    // Automation (per PC, never synced): the control server, perch:// links, and whether links may run any command.
    public static bool AutomationEnabled { get; private set; } = true;
    public static bool LinksEnabled { get; private set; } = true;
    public static bool LinksRunAny { get; private set; }
    public static event Action? AutomationChanged;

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
                if (d != null && d.TryGetValue("awakeIcon", out var a) && Enum.TryParse<TrayAwakeStyle>(a, true, out var style)) AwakeStyle = style;
                if (d != null && d.TryGetValue("automation", out var au) && bool.TryParse(au, out var auto)) AutomationEnabled = auto;
                if (d != null && d.TryGetValue("automationLinks", out var al) && bool.TryParse(al, out var links)) LinksEnabled = links;
                if (d != null && d.TryGetValue("automationLinksAny", out var aa) && bool.TryParse(aa, out var any)) LinksRunAny = any;
                if (d != null && d.TryGetValue("searchRecents", out var sr)) searchRecentsText = sr;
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

    public static void SetAwakeStyle(TrayAwakeStyle style)
    {
        AwakeStyle = style;
        Save();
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
            File.WriteAllText(File_, JsonSerializer.Serialize(new Dictionary<string, string> { ["appearance"] = Mode.ToString(), ["awakeIcon"] = AwakeStyle.ToString(),
                ["automation"] = AutomationEnabled.ToString(), ["automationLinks"] = LinksEnabled.ToString(), ["automationLinksAny"] = LinksRunAny.ToString(), ["searchRecents"] = searchRecentsText }));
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
