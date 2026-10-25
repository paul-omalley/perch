using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.WindowTools;

/// <summary>The programs that are running now, for the Buttons page's "Add app" list, and a program's own name from its file. Asks Windows; the choosing is in <see cref="AppProfiles"/>.</summary>
public static class RunningApps
{
    /// <summary>The running programs that have a window worth choosing and no profile yet, by name. Empty if Windows would not list them.</summary>
    public static IReadOnlyList<AppChoice> List(IEnumerable<string>? alreadyProfiled = null)
    {
        try { return AppProfiles.Running(WindowNative.OpenWindows(), exe => WindowNative.AppNameOf(exe), alreadyProfiled); }
        catch (Exception e)
        {
            Log.Warn("Could not list the running apps: " + e.Message);
            return Array.Empty<AppChoice>();
        }
    }

    /// <summary>A program's own name (its description), or null when the file has none or cannot be read.</summary>
    public static string? NameOf(string exePath)
    {
        try { return WindowNative.AppNameOf(exePath); }
        catch (Exception) { return null; }
    }
}
