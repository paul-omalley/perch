using System.Text;
using Perch.Platform;
using Perch.Platform.Native;

namespace Perch.Input;

/// <summary>Watches which app is in front (its process name, lower case, for example "chrome.exe") by polling four times a second.</summary>
public sealed class ForegroundTracker : IDisposable
{
    private readonly System.Threading.Timer timer;
    private string? current;
    private IntPtr lastHwnd;
    private uint lastPid;

    public event Action<string?>? Changed;
    public string? Current => current;

    public ForegroundTracker() { timer = new System.Threading.Timer(_ => Poll(), null, 0, 250); }

    private void Poll()
    {
        try
        {
            var hwnd = Win32.GetForegroundWindow();
            if (hwnd == IntPtr.Zero) return;
            Win32.GetWindowThreadProcessId(hwnd, out var pid);
            if (pid == (uint)Environment.ProcessId) return;      // Perch's own window in front does not change the app a profile applies to
            if (hwnd == lastHwnd && pid == lastPid) return;
            lastHwnd = hwnd; lastPid = pid;
            // An elevated or protected app cannot be identified; treat it as unknown so the wrong app's profile never applies.
            var name = ProcessName(pid) ?? "(unknown)";
            if (name == current) return;
            current = name;
            Changed?.Invoke(name);
        }
        catch (Exception e) { Log.Warn("Foreground poll failed: " + e.Message); }
    }

    private static string? ProcessName(uint pid)
    {
        var h = Win32.OpenProcess(0x1000, false, pid);          // PROCESS_QUERY_LIMITED_INFORMATION
        if (h == IntPtr.Zero) return null;
        try
        {
            var sb = new StringBuilder(1024);
            var size = (uint)sb.Capacity;
            return Win32.QueryFullProcessImageName(h, 0, sb, ref size) ? Path.GetFileName(sb.ToString()).ToLowerInvariant() : null;
        }
        finally { Win32.CloseHandle(h); }
    }

    public void Dispose() => timer.Dispose();
}
