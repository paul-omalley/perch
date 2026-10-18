using Microsoft.Win32;

namespace Perch.Windows;

/// <summary>"Start with Windows": one value under HKCU\...\Run, no admin needed.</summary>
internal static class Startup
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "Perch";

    public static bool IsEnabled
    {
        get
        {
            using var k = Registry.CurrentUser.OpenSubKey(RunKey);
            return k?.GetValue(ValueName) is string s && s.Length > 0;
        }
    }

    public static void Set(bool enabled)
    {
        using var k = Registry.CurrentUser.CreateSubKey(RunKey);
        if (enabled) k.SetValue(ValueName, "\"" + Environment.ProcessPath + "\"");
        else k.DeleteValue(ValueName, throwOnMissingValue: false);
    }
}
