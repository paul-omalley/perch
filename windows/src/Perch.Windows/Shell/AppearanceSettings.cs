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

    public static void Load()
    {
        try
        {
            if (File.Exists(File_))
            {
                var d = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(File_));
                if (d != null && d.TryGetValue("appearance", out var m) && Enum.TryParse<AppearanceMode>(m, true, out var mode)) Mode = mode;
                if (d != null && d.TryGetValue("awakeIcon", out var a) && Enum.TryParse<TrayAwakeStyle>(a, true, out var style)) AwakeStyle = style;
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

    private static void Save()
    {
        try
        {
            Directory.CreateDirectory(Paths.DataDir);
            File.WriteAllText(File_, JsonSerializer.Serialize(new Dictionary<string, string> { ["appearance"] = Mode.ToString(), ["awakeIcon"] = AwakeStyle.ToString() }));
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
