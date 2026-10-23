using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.WindowTools;

/// <summary>
/// <c>Perch.exe --window-tools-check &lt;prefix&gt;</c>: the pure self check (<see cref="WindowToolsCheck"/>) plus a read-only look at this PC's displays and how many
/// windows capture would offer. It never moves, pins, opens or closes a window, and it writes no window titles to the report.
/// </summary>
public static class WindowToolsDiagnostics
{
    public static int Run(string prefix, out string reportPath, string version)
    {
        IReadOnlyList<WorkDisplay>? displays = null;
        IReadOnlyList<OpenWindow>? windows = null;
        try { displays = WindowNative.Displays(); } catch (Exception e) { Log.Warn("Window tools check could not read the displays: " + e.Message); }
        try { windows = WindowNative.OpenWindows(); } catch (Exception e) { Log.Warn("Window tools check could not list the windows: " + e.Message); }
        return WindowToolsCheck.Run(prefix, out reportPath, displays, windows, version);
    }
}
