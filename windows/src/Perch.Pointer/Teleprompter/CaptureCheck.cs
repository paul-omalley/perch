using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Perch.Input;
using Perch.Pointer.Core.Teleprompter;
using Perch.Pointer.Overlay;
using Perch.Pointer.Presenting;

namespace Perch.Pointer.Teleprompter;

/// <summary>Honest runtime probe for <c>WDA_EXCLUDEFROMCAPTURE</c> support on this Windows machine.</summary>
internal static class CaptureCheck
{
    public sealed record Result(bool Hidden, bool Visible, bool ExclusionWasOn, string Message);

    public static async Task<Result> RunAsync(bool excludeSetting, IntPtr existingHwnd)
    {
        if (Environment.OSVersion.Version.Build < 19041)
        {
            return new Result(false, true, excludeSetting,
                "This Windows version is older than Windows 10 2004 (build 19041), so windows cannot be hidden from screen sharing. Keep the teleprompter on a display that is not shared.");
        }

        if (existingHwnd != IntPtr.Zero)
        {
            var applied = PointerNative.SetWindowDisplayAffinity(existingHwnd, excludeSetting ? PointerNative.WDA_EXCLUDEFROMCAPTURE : 0u);
            if (!applied)
            {
                return new Result(false, true, excludeSetting,
                    "Windows did not accept the screen-sharing exclusion flag on the teleprompter window. Keep it on a display that is not shared.");
            }
            if (!excludeSetting)
            {
                return new Result(false, true, false,
                    "Hide from screen sharing is turned off, so the teleprompter window will appear in screen shares. Turn the setting on and test again.");
            }
            await Task.Yield();
            return new Result(true, false, true,
                "Windows accepted WDA_EXCLUDEFROMCAPTURE on the teleprompter window. Some capture tools behave differently, so try a short test share before presenting.");
        }

        // Probe with a tiny off-taskbar magenta window that is closed immediately after checking the API call.
        var probe = new Window
        {
            Style = null,      // the theme style would crash a plain window as it is shown
            Width = 80,
            Height = 40,
            Left = 40,
            Top = 40,
            WindowStyle = WindowStyle.None,
            ShowInTaskbar = false,
            ShowActivated = false,
            Topmost = true,
            Background = new SolidColorBrush(Color.FromRgb(255, 0, 255)),
        };
        try
        {
            probe.Show();
            var hwnd = new WindowInteropHelper(probe).Handle;
            var ok = PointerNative.SetWindowDisplayAffinity(hwnd, excludeSetting ? PointerNative.WDA_EXCLUDEFROMCAPTURE : 0u);
            if (!ok)
            {
                return new Result(false, true, excludeSetting,
                    "Windows did not accept the screen-sharing exclusion flag. Keep the teleprompter on a display that is not shared.");
            }
            if (!excludeSetting)
            {
                return new Result(false, true, false,
                    "Hide from screen sharing is turned off, so the teleprompter window will appear in screen shares. Turn the setting on and test again.");
            }
            await Task.Delay(50);
            return new Result(true, false, true,
                "Windows accepted WDA_EXCLUDEFROMCAPTURE (build " + Environment.OSVersion.Version.Build + "). Some capture tools behave differently, so try a short test share before presenting.");
        }
        catch
        {
            return new Result(false, false, excludeSetting, "The test could not run on this PC. Try again once Perch is idle.");
        }
        finally
        {
            try { probe.Close(); } catch { }
        }
    }
}
