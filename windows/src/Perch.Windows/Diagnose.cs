using System.Diagnostics;
using System.Reflection;
using System.Text;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Core.Elecom;
using Perch.Windows.Elecom;
using Perch.Windows.Engine;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Perch.Platform.Native;

namespace Perch.Windows;

/// <summary>Reads this process's USER, GDI, and OS handle counts for diagnostics and leak watchdogs.</summary>
internal static class HandleStats
{
    private const uint GR_GDIOBJECTS = 0;
    private const uint GR_USEROBJECTS = 1;

    [DllImport("user32.dll")]
    private static extern uint GetGuiResources(IntPtr hProcess, uint uiFlags);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();

    public static (uint User, uint Gdi, int Os) Read()
    {
        uint user = 0, gdi = 0;
        int os = 0;
        try
        {
            var proc = GetCurrentProcess();
            gdi = GetGuiResources(proc, GR_GDIOBJECTS);
            user = GetGuiResources(proc, GR_USEROBJECTS);
        }
        catch { }
        try
        {
            using var p = Process.GetCurrentProcess();
            os = p.HandleCount;
        }
        catch { }
        return (user, gdi, os);
    }

    /// <summary>The most USER and GDI objects this process has held at once, so a burst that has already been released still shows.</summary>
    public static (uint User, uint Gdi) ReadPeaks()
    {
        const uint GR_GDIOBJECTS_PEAK = 2, GR_USEROBJECTS_PEAK = 4;
        try
        {
            var proc = GetCurrentProcess();
            return (GetGuiResources(proc, GR_USEROBJECTS_PEAK), GetGuiResources(proc, GR_GDIOBJECTS_PEAK));
        }
        catch { return (0, 0); }
    }

    private delegate bool EnumProc(IntPtr hwnd, IntPtr state);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc proc, IntPtr state);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string? className, string? title);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassNameW(IntPtr hwnd, StringBuilder name, int max);

    /// <summary>This process's top-level and message-only windows counted by class, the commonest first. Tells a window leak from a leak of hooks, cursors or menus.</summary>
    public static string Windows()
    {
        var counts = new Dictionary<string, int>();
        void Count(IntPtr hwnd)
        {
            GetWindowThreadProcessId(hwnd, out var pid);
            if (pid != (uint)Environment.ProcessId) return;
            var name = new StringBuilder(256);
            GetClassNameW(hwnd, name, name.Capacity);
            var key = name.ToString().Split(';', '.').FirstOrDefault(part => part.Length > 0) ?? "?";
            counts[key] = counts.GetValueOrDefault(key) + 1;
        }
        try
        {
            EnumWindows((hwnd, _) => { Count(hwnd); return true; }, IntPtr.Zero);
            var messageOnly = new IntPtr(-3);
            var next = IntPtr.Zero;
            for (var i = 0; i < 20000 && (next = FindWindowExW(messageOnly, next, null, null)) != IntPtr.Zero; i++) Count(next);
        }
        catch { return "unknown"; }
        return string.Join(", ", counts.OrderByDescending(c => c.Value).Take(5).Select(c => $"{c.Key}={c.Value}"));
    }

    public static string Summary()
    {
        var (u, g, os) = Read();
        return $"handles: USER={u}, GDI={g}, OS={os}";
    }
}

/// <summary>A plain-text report of what Perch can see on this PC, for bring-up and bug reports. Reads only; changes nothing.</summary>
internal static class Diagnose
{
    public static string Version => Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "2.37.0";

    public static string Build(PerchEngine? engine)
    {
        Perch.Logitech.Core.LogitechRegistration.RegisterKinds();
        RuntimeHelpers.RunClassConstructor(typeof(Perch.Pointer.PointerFeature).TypeHandle);

        var sb = new StringBuilder();
        void L(string s = "") => sb.AppendLine(s);

        L($"Perch for Windows {Version}   {DateTime.Now:yyyy-MM-dd HH:mm:ss}");
        L($"Windows {Environment.OSVersion.Version}, 64-bit process: {Environment.Is64BitProcess}, elevated: {IsElevated()}");
        L($"Process {HandleStats.Summary()}");
        L($"Config: {Paths.ConfigFile}  (exists: {File.Exists(Paths.ConfigFile)})");
        L($"Log: {Paths.LogFile}");
        L();

        L("== ELECOM");
        var maRunning = ElecomEngine.MouseAssistantRunning();
        L($"Mouse Assistant running: {maRunning}");
        var dll = Paths.ElecomAgentDll;
        L($"ElecomAgentService.dll: {(File.Exists(dll) ? "found, version " + FileVersionInfo.GetVersionInfo(dll).FileVersion : "NOT FOUND at " + dll)}");
        if (engine != null) L($"Engine status: {engine.ElecomStatus}");
        else
        {
            using var link = new ElecomLink();
            var err = link.Initialize(dll);
            L(err == null ? "Link to the ELECOM virtual bus: OK" : "Link to the ELECOM virtual bus: " + err);
            if (err == null)
                foreach (var path in Win32.EnumerateInterfaces(ElecomDriverConfig.FilterInterface))
                    L(link.GetDeviceInfo(path, out var vid, out var pid, out var rev) ? $"  filter {vid:X4}:{pid:X4} rev {rev}  {path}" : $"  filter (no info)  {path}");
        }
        L();

        L("== Mice and keyboards Perch knows by vendor");
        Win32.HidD_GetHidGuid(out var hid);
        foreach (var path in Win32.EnumerateInterfaces(hid).OrderBy(p => p))
        {
            if (!Win32.TryDescribeHid(path, out var vid, out var pid, out var page, out var usage, out _)) continue;
            var name = vid switch { 0x056E => "ELECOM", 0x046D => "Logitech", 0x4F57 => "QK", 0x3434 => "Keychron", 0x258A => "SinoWealth/Glorious", _ => null };
            if (name == null) continue;
            L($"  {name,-20} {vid:X4}:{pid:X4}  page {page:X4}/{usage:X4}");
        }
        L();

        var config = engine?.Config;
        if (config == null)
        {
            // Read only: a report must never create the user's config file.
            try { config = File.Exists(Paths.ConfigFile) ? ConfigStore.Decode(File.ReadAllText(Paths.ConfigFile)) : AppConfig.Starter(); }
            catch (Exception e) { L("Config unreadable: " + e.Message); }
        }
        if (config != null)
        {
            L("== IST Pro bindings in force (any app)");
            var resolved = config.Resolve(DeviceKinds.IstPro, null);
            foreach (var (trigger, binding) in resolved.Pairs.OrderBy(p => p.Key.Kind).ThenBy(p => p.Key.Value))
            {
                var plan = ActionPlanner.Plan(binding.Action);
                var verdict = plan is UnavailablePlan u ? "NOT AVAILABLE: " + u.Reason : "ok";
                L($"  {trigger,-14} {Perch.Core.Catalog.ActionCatalog.Title(binding.Action),-40} {verdict}");
            }
            var bound = ElecomDriverConfig.BoundButtons(resolved, ActionPlanner.IsRunnable).ToList();
            L("  buttons Perch will run from the ELECOM driver: " + (bound.Count > 0 ? string.Join(", ", bound.Select(n => "button " + (n + 1))) : "none"));
        }
        if (engine != null)
        {
            L();
            L($"Hooks installed: {engine.HooksInstalled}   paused: {engine.IsPaused}   foreground app: {engine.CurrentApp}");
        }
        return sb.ToString();
    }

    /// <summary>Whether Perch runs as administrator (the API's doctor reports it).</summary>
    internal static bool IsElevatedNow() => IsElevated();

    private static bool IsElevated()
    {
        try { return new System.Security.Principal.WindowsPrincipal(System.Security.Principal.WindowsIdentity.GetCurrent()).IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator); }
        catch { return false; }
    }
}
