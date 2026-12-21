using System.Diagnostics;
using System.Globalization;
using Microsoft.Win32;
using Perch.Core.Actions;
using Perch.Input;
using Perch.Platform.Native;

namespace Perch.Windows.Actions;

/// <summary>Carries out the plans that run once, on press. Held shortcuts and short/long presses are handled by the engine.</summary>
internal static class ActionRunner
{
    public static void Run(ActionPlan plan)
    {
        try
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
                case LaunchPlan l: Launch(l.Target); break;
                case ShellPlan sh: Shell(sh.Command); break;
                case TypeTextPlan t: InputSender.TypeText(t.Text); break;
                case HelperPlan h: Helper(h.Name); break;
                case PressPlan p: Run((p.Short ?? p.Long)!); break;   // the engine splits short and long; this is only a fallback
            }
        }
        catch (Exception e) { Log.Error("Action failed", e); }
    }

    private static void Launch(string target)
    {
        Process.Start(new ProcessStartInfo(Environment.ExpandEnvironmentVariables(target)) { UseShellExecute = true })?.Dispose();
    }

    private static void Shell(string command)
    {
        Process.Start(new ProcessStartInfo("cmd.exe", "/c " + command) { UseShellExecute = false, CreateNoWindow = true })?.Dispose();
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
            case "openFinder": Launch("explorer.exe"); break;
            case "openDownloads": Launch(DownloadsFolder()); break;
            case "openHome": Launch(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)); break;
            case "teleprompterToggle": OnUi(Perch.Pointer.PointerFeature.TeleprompterToggle); break;
            case "teleprompterPlayPause": OnUi(Perch.Pointer.PointerFeature.TeleprompterTogglePlay); break;
            case "teleprompterFaster": OnUi(Perch.Pointer.PointerFeature.TeleprompterFaster); break;
            case "teleprompterSlower": OnUi(Perch.Pointer.PointerFeature.TeleprompterSlower); break;
            case "teleprompterBack": OnUi(() => Perch.Pointer.PointerFeature.TeleprompterStep(-1)); break;
            case "teleprompterForward": OnUi(() => Perch.Pointer.PointerFeature.TeleprompterStep(1)); break;
            case "teleprompterPrevSection": OnUi(() => Perch.Pointer.PointerFeature.TeleprompterJumpSections(-1)); break;
            case "teleprompterNextSection": OnUi(() => Perch.Pointer.PointerFeature.TeleprompterJumpSections(1)); break;
            default:
                if (!WindowLayoutRunner.Run(name)) Log.Warn("Unknown helper: " + name);
                break;
        }
    }

    private static void OnUi(Action action)
    {
        var d = System.Windows.Application.Current?.Dispatcher;
        if (d == null) return;
        if (d.CheckAccess()) action();
        else d.BeginInvoke(action);
    }

    private static readonly Guid DownloadsFolderId = new("374DE290-123F-4565-9164-39C4925E467B");

    [System.Runtime.InteropServices.DllImport("shell32.dll")]
    private static extern int SHGetKnownFolderPath([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPStruct)] Guid rfid, uint dwFlags, IntPtr hToken, out IntPtr ppszPath);

    private static string DownloadsFolder()
    {
        IntPtr ptr = IntPtr.Zero;
        try
        {
            if (SHGetKnownFolderPath(DownloadsFolderId, 0, IntPtr.Zero, out ptr) == 0 && ptr != IntPtr.Zero)
                return System.Runtime.InteropServices.Marshal.PtrToStringUni(ptr) ?? DefaultDownloads();
        }
        catch (Exception) { }
        finally { if (ptr != IntPtr.Zero) System.Runtime.InteropServices.Marshal.FreeCoTaskMem(ptr); }
        return DefaultDownloads();
    }

    private static string DefaultDownloads() => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");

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
