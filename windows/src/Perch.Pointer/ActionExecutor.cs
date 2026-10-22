using System.Diagnostics;
using System.Globalization;
using Microsoft.Win32;
using Perch.Core.Actions;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Native;

namespace Perch.Pointer;

/// <summary>
/// Runs one action as an instant press and release, for the actions a gesture holds (a swipe up that opens Task View, a tap that
/// clicks Back). The app's own action runner is internal to the app, so this is the same set again, built on the shared planner:
/// anything the planner can make a plan for runs here the way it does there. Actions that hold the pointer or show an effect
/// (effects, slow pointer, scroll mode) act as toggles inside a gesture, as on the Mac, and are handed back to the caller.
/// </summary>
internal static class ActionExecutor
{
    /// <summary>Run the plan. Returns the plan if it is one of this feature's own kinds, so the caller can run it with its handler.</summary>
    public static FeaturePlan? Run(ActionSpec spec)
    {
        try
        {
            var plan = ActionPlanner.Plan(spec);
            if (plan is FeaturePlan fp) return fp;
            Run(plan);
        }
        catch (Exception e) { Log.Error("Gesture action failed", e); }
        return null;
    }

    private static void Run(ActionPlan plan)
    {
        switch (plan)
        {
            case NothingPlan: break;
            case UnavailablePlan u: Log.Info("Action not available: " + u.Reason); break;
            case ChordPlan c: InputSender.Tap(c.Keys); break;
            case SequencePlan s: foreach (var chord in s.Chords) InputSender.Tap(chord); break;
            case ClickPlan k: InputSender.Click(k.Button, k.Count); break;
            case WheelPlan w: InputSender.Wheel(w.Dx, w.Dy); break;
            case MediaPlan m: InputSender.Tap(new[] { m.Vk }); break;
            case LaunchPlan l: Process.Start(new ProcessStartInfo(Environment.ExpandEnvironmentVariables(l.Target)) { UseShellExecute = true })?.Dispose(); break;
            case ShellPlan sh: Process.Start(new ProcessStartInfo("cmd.exe", "/c " + sh.Command) { UseShellExecute = false, CreateNoWindow = true })?.Dispose(); break;
            case TypeTextPlan t: InputSender.TypeText(t.Text); break;
            case HelperPlan h: Helper(h.Name); break;
            case PressPlan p: if ((p.Short ?? p.Long) is { } half) Run(half); break;   // a press-and-hold inside a gesture can only run its short half
        }
    }

    /// <summary>A short name for an action, for the gesture's floating label.</summary>
    public static string? Title(ActionSpec? action) => action == null ? null : ActionCatalog.Title(action);

    private static void Helper(string name)
    {
        switch (name)
        {
            case "lock": Win32.LockWorkStation(); break;
            case "typeDate": InputSender.TypeText(DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)); break;
            case "typeDateTime": InputSender.TypeText(DateTime.Now.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture)); break;
            case "typeDateLong": InputSender.TypeText(DateTime.Now.ToString("d MMMM yyyy", CultureInfo.GetCultureInfo("en-AU"))); break;
            case "toggleDarkMode": ToggleDarkMode(); break;
            case "sleepDisplay": Win32.SendMessageTimeoutPtr(new IntPtr(0xFFFF), 0x0112, new IntPtr(0xF170), new IntPtr(2), 0x2, 1000, out _); break;
            case "screenSaver": Win32.SendMessageTimeoutPtr(Win32.GetDesktopWindow(), 0x0112, new IntPtr(0xF140), IntPtr.Zero, 0x2, 1000, out _); break;
            case "centreWindow": CentreForegroundWindow(); break;
            default:
                if (!WindowLayoutRunner.Run(name)) Log.Warn("Unknown helper: " + name);
                break;
        }
    }

    private static void ToggleDarkMode()
    {
        const string key = @"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";
        using var k = Registry.CurrentUser.OpenSubKey(key, writable: true);
        if (k == null) return;
        var light = (k.GetValue("AppsUseLightTheme") as int? ?? 1) == 1;
        var value = light ? 0 : 1;
        k.SetValue("AppsUseLightTheme", value, RegistryValueKind.DWord);
        k.SetValue("SystemUsesLightTheme", value, RegistryValueKind.DWord);
        Win32.SendMessageTimeout(new IntPtr(0xFFFF), 0x001A, IntPtr.Zero, "ImmersiveColorSet", 0x2, 1000, out _);   // WM_SETTINGCHANGE
    }

    private static void CentreForegroundWindow()
    {
        var hwnd = Win32.GetForegroundWindow();
        if (hwnd == IntPtr.Zero || Win32.IsZoomed(hwnd) || !Win32.GetWindowRect(hwnd, out var r)) return;
        var monitor = Win32.MonitorFromWindow(hwnd, 2);   // MONITOR_DEFAULTTONEAREST
        var info = new MONITORINFO { Size = System.Runtime.InteropServices.Marshal.SizeOf<MONITORINFO>() };
        if (!Win32.GetMonitorInfo(monitor, ref info)) return;
        var w = r.Right - r.Left; var h = r.Bottom - r.Top;
        var x = info.Work.Left + (info.Work.Right - info.Work.Left - w) / 2;
        var y = info.Work.Top + (info.Work.Bottom - info.Work.Top - h) / 2;
        Win32.SetWindowPos(hwnd, IntPtr.Zero, x, y, 0, 0, 0x0001 | 0x0004);   // SWP_NOSIZE | SWP_NOZORDER
    }
}
