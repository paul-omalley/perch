using Microsoft.Win32;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>Explorer's desktop windows, reached through Win32 (see <see cref="IDesktopShell"/>).</summary>
internal sealed class WindowsDesktopShell : IDesktopShell
{
    private const string AdvancedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced";

    public DesktopObservation Observe()
    {
        var roots = new List<DesktopWindow>();
        // The desktop's own windows first: Progman, and every WorkerW (a slideshow or a live wallpaper moves the icon view into one).
        PresentingNative.EnumWindows((h, _) =>
        {
            if (DesktopTree.IsDesktopHost(PresentingNative.ClassOf(h))) roots.Add(Read(h, 0, 6));
            return true;
        }, IntPtr.Zero);
        // Windows 11 24H2 can arrange these differently: if no icon view turned up there, look inside every top-level window.
        if (DesktopTree.Analyse(new DesktopObservation { Roots = roots }).DefView == null)
        {
            var extra = new List<DesktopWindow>();
            PresentingNative.EnumWindows((h, _) =>
            {
                if (roots.Any(r => r.Handle == h.ToInt64())) return true;
                var w = Read(h, 0, 4);
                if (w.Descendants().Any(d => d.Class == DesktopTree.DefViewClass)) extra.Add(w);
                return true;
            }, IntPtr.Zero);
            roots.AddRange(extra);
        }
        return new DesktopObservation { Roots = roots, HideIcons = ReadHideIcons(), WindowsBuild = Environment.OSVersion.Version.Build };
    }

    private static DesktopWindow Read(IntPtr hwnd, int depth, int maxDepth)
    {
        var w = new DesktopWindow { Handle = hwnd.ToInt64(), Class = PresentingNative.ClassOf(hwnd), Visible = PresentingNative.IsWindowVisible(hwnd), StyleVisible = PresentingNative.HasVisibleStyle(hwnd) };
        if (depth >= maxDepth) return w;
        var child = IntPtr.Zero;
        while ((child = PresentingNative.FindWindowExW(hwnd, child, null, null)) != IntPtr.Zero)
            w.Children.Add(Read(child, depth + 1, maxDepth));
        return w;
    }

    public static int? ReadHideIcons()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(AdvancedKey);
            return key?.GetValue("HideIcons") is int v ? v : null;
        }
        catch { return null; }
    }

    public bool SendToggleCommand(long defView) => PresentingNative.SendCommandTimeout(new IntPtr(defView), DesktopTree.ToggleIconsCommand);
    public void SetWindowVisible(long window, bool visible) => PresentingNative.SetShownSafely(new IntPtr(window), visible);
    public void Sleep(int milliseconds) => Thread.Sleep(milliseconds);

    /// <summary>The Windows version for a report: the marketing name, build and revision.</summary>
    public static string WindowsVersionText()
    {
        try
        {
            using var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion");
            var product = key?.GetValue("ProductName") as string ?? "Windows";
            var display = key?.GetValue("DisplayVersion") as string ?? key?.GetValue("ReleaseId") as string ?? "";
            var build = key?.GetValue("CurrentBuildNumber") as string ?? Environment.OSVersion.Version.Build.ToString();
            var ubr = key?.GetValue("UBR") is int u ? "." + u : "";
            return $"{product} {display} (build {build}{ubr}), 64-bit process: {Environment.Is64BitProcess}";
        }
        catch { return Environment.OSVersion.VersionString; }
    }
}

/// <summary>The note on disk that says Perch hid the icons.</summary>
internal sealed class FileIconMarker : IDesktopIconMarker
{
    private static string MarkerPath => System.IO.Path.Combine(Paths.DataDir, "desktop-icons-hidden");
    public bool Exists => File.Exists(MarkerPath);
    public void Write()
    {
        Directory.CreateDirectory(Paths.DataDir);
        File.WriteAllText(MarkerPath, DateTime.Now.ToString("O"));
    }
    public void Clear() { try { if (File.Exists(MarkerPath)) File.Delete(MarkerPath); } catch (Exception e) { Log.Warn("Could not remove the hidden-icons note: " + e.Message); } }
}

/// <summary><c>Perch.exe --desktop-check &lt;prefix&gt; [--try]</c>: writes what Explorer's desktop windows look like on this PC and what Hide Desktop makes of them. With --try it also hides the icons and shows them again once, through the same code the toggle uses.</summary>
public static class DesktopDiagnostics
{
    public static int Run(string prefix, bool tryIt, out string reportPath, string version)
    {
        reportPath = prefix + "-report.txt";
        var shell = new WindowsDesktopShell();
        var marker = new FileIconMarker();
        var tried = new List<(string, DesktopIconResult?, DesktopView)>();
        var code = 0;
        try
        {
            var before = shell.Observe();
            if (tryIt)
            {
                // Use a controller with no note on disk of its own, but log every step, and leave things as they were found.
                var control = new DesktopIconController(shell, new NoMarker(), m => Log.Info("Desktop check: " + m));
                var hide = control.Hide();
                tried.Add(("Hide the icons", hide, DesktopTree.Analyse(shell.Observe())));
                var show = control.Show();
                tried.Add(("Show the icons again", show, DesktopTree.Analyse(shell.Observe())));
                if (!hide.Ok || !show.Ok) code = 1;
            }
            var text = DesktopReport.Build(version, DateTime.Now, WindowsDesktopShell.WindowsVersionText(), before, tried, marker.Exists ? "present (Perch thinks it hid them)" : "none");
            Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(reportPath))!);
            File.WriteAllText(reportPath, text);
        }
        catch (Exception e)
        {
            Log.Warn("Desktop check failed: " + e.Message);
            try { File.WriteAllText(reportPath, "The desktop check could not finish: " + e + Environment.NewLine); } catch { }
            code = 2;
        }
        return code;
    }

    private sealed class NoMarker : IDesktopIconMarker
    {
        public bool Exists => false;
        public void Write() { }
        public void Clear() { }
    }
}
