using System.Diagnostics;
using System.Globalization;
using Microsoft.Win32;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Input;
using Perch.Macros.Core;
using Perch.Platform;
using Perch.Platform.Native;

namespace Perch.Macros;

/// <summary>Carries out a planned action. The app can hand its own runner in (see <see cref="MacroActions.Runner"/>) so macros use the very same code as a plain binding.</summary>
public interface IMacroActionRunner
{
    /// <summary>Run the plan once, as a plain binding would when its control is pressed. Called on a macro's own thread.</summary>
    void Run(ActionPlan plan);
}

/// <summary>How the <c>action</c> steps of a macro are run.</summary>
public static class MacroActions
{
    /// <summary>
    /// Set this to the app's own action runner (the one that runs a plain shortcut, system, media, launch or typeText binding) so an
    /// <c>action</c> step takes exactly the same path. If it is not set, a built-in runner that does the same things is used.
    /// </summary>
    public static IMacroActionRunner? Runner { get; set; }

    /// <summary>Run one action step. Only the kinds the format allows run; never <c>shell</c>, never another macro.</summary>
    internal static void Run(ActionSpec spec)
    {
        if (!MacroKinds.IsAllowedStepAction(spec.Kind)) { Log.Warn("A macro step used an action kind a macro may not run: skipped"); return; }
        var plan = ActionPlanner.Plan(spec);
        if (plan is FeaturePlan or ShellPlan or PressPlan) { Log.Warn("A macro step used an action a macro may not run: skipped"); return; }
        try { (Runner ?? BuiltIn.Instance).Run(plan); }
        catch (Exception e) { Log.Error("A macro action failed", e); }
    }

    /// <summary>The same set of plans the app's runner and the gesture runner handle, built on the shared planner.</summary>
    private sealed class BuiltIn : IMacroActionRunner
    {
        public static readonly BuiltIn Instance = new();

        public void Run(ActionPlan plan)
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
                case TypeTextPlan t: InputSender.TypeText(t.Text); break;
                case HelperPlan h: Helper(h.Name); break;
                // A shell command, a short and long press and another macro are never run from a macro.
            }
        }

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
}
