using Microsoft.Win32;
using Perch.Core;

namespace Perch.Windows;

/// <summary>"Open Perch at login": one value under HKCU\...\Run, no admin needed.</summary>
internal static class Startup
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    private const string ValueName = "Perch";

    public static bool IsEnabled
    {
        get
        {
            using var run = Registry.CurrentUser.OpenSubKey(RunKey);
            using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey);
            return StartupEntry.WillStart(run?.GetValue(ValueName) as string, approved?.GetValue(ValueName) as byte[], File.Exists);
        }
    }

    public static void Set(bool enabled)
    {
        using var k = Registry.CurrentUser.CreateSubKey(RunKey);
        if (enabled) k.SetValue(ValueName, Command);
        else k.DeleteValue(ValueName, throwOnMissingValue: false);
        // Turning it on here also undoes a "Disabled" set in Task Manager or Windows Settings.
        using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey, writable: true);
        approved?.DeleteValue(ValueName, throwOnMissingValue: false);
    }

    /// <summary>An entry left pointing at a copy of Perch that has since gone is moved to this one. A test copy leaves it alone.</summary>
    public static void Repair()
    {
        if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("PERCH_REGISTRY_DIR"))) return;
        using var k = Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
        if (StartupEntry.ExePath(k?.GetValue(ValueName) as string) is { } path && !File.Exists(path)) k!.SetValue(ValueName, Command);
    }

    private static string Command => "\"" + Environment.ProcessPath + "\"";
}
