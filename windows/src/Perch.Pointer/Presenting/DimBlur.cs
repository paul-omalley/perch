using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Perch.Input;
using Perch.Platform;

namespace Perch.Pointer.Presenting;

/// <summary>
/// One frosted window, a piece of the frosted layer under Focus Dim's tint. Windows's blur accent (<c>SetWindowCompositionAttribute</c>: acrylic where Windows has
/// it, the plain blur-behind otherwise) frosts the whole rectangle of the window it is set on and ignores a window region, so the frost cannot be cut around the
/// bright windows. Instead <see cref="DimLayers"/> works the area outside the bright windows out as a few non-overlapping rectangles
/// (<see cref="Perch.Pointer.Core.FocusDimLook.BlurRectsIn"/>) and gives each one of these, placed with SetWindowPos in one batch together with the tint pieces.
/// A piece is a plain Win32 window (<see cref="NativeFill"/>), not WPF, so moving or resizing it costs the compositor nothing and makes WPF rebuild no render target
/// (the WPF windows flickered and left artefacts while resized every frame). The recipe is the one the WPF window used: the glass is extended over the whole
/// frame so the black the window paints is clear, then the accent is switched on, and the window is layered so its alpha sets how much of the frost shows.
/// Set the environment variable <c>PERCH_DIM_WPF_BLUR=1</c> to make the pieces WPF windows again (the previous, slower recipe) if the plain ones do not frost on some PC.
/// If Windows refuses the accent, <see cref="Create"/> returns null and Focus Dim carries on with the dimming alone.
/// </summary>
internal sealed class BlurPiece
{
    [StructLayout(LayoutKind.Sequential)]
    private struct AccentPolicy { public int AccentState, AccentFlags; public uint GradientColor; public int AnimationId; }

    [StructLayout(LayoutKind.Sequential)]
    private struct CompositionAttributeData { public int Attribute; public IntPtr Data; public int SizeOfData; }

    [StructLayout(LayoutKind.Sequential)]
    private struct Margins { public int Left, Right, Top, Bottom; }

    [DllImport("user32.dll")] private static extern int SetWindowCompositionAttribute(IntPtr hwnd, ref CompositionAttributeData data);
    [DllImport("dwmapi.dll")] private static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref Margins margins);

    private const int WcaAccentPolicy = 19, AccentBlurBehind = 3, AccentAcrylicBlurBehind = 4;
    private const int AcrylicBuild = 17134;           // Windows 10 version 1803
    private const uint SwpNoMove = 0x2, SwpNoSize = 0x1, SwpNoZOrder = 0x4, SwpNoActivate = 0x10, SwpHideWindow = 0x80;

    private static readonly bool useWpf = Environment.GetEnvironmentVariable("PERCH_DIM_WPF_BLUR") == "1";

    private readonly Window? wpf;
    public IntPtr Hwnd { get; }
    public bool Shown;
    public (int Left, int Top, int Right, int Bottom) Rect;   // in monitor pixels; only meaningful while Shown
    public int Alpha = -1;                                      // the window alpha last set (-1: never)

    private BlurPiece(IntPtr hwnd, Window? window) { Hwnd = hwnd; wpf = window; }

    /// <summary>A new, hidden frosted window, or null if Windows would not blur it.</summary>
    public static BlurPiece? Create(MonitorInfo monitor)
    {
        if (useWpf) return CreateWpf(monitor);
        IntPtr hwnd = IntPtr.Zero;
        try
        {
            hwnd = NativeFill.MakeFrost();
            var all = new Margins { Left = -1, Right = -1, Top = -1, Bottom = -1 };
            try { DwmExtendFrameIntoClientArea(hwnd, ref all); } catch (Exception e) { Log.Warn("Focus Dim blur: could not extend the glass: " + e.Message); }
            if (TurnOnBlur(hwnd)) return new BlurPiece(hwnd, null);
        }
        catch (Exception e) { Log.Warn("Focus Dim blur: a frosted window could not be made: " + e.Message); }
        if (hwnd != IntPtr.Zero) NativeFill.Destroy(hwnd);
        return null;
    }

    private static BlurPiece? CreateWpf(MonitorInfo monitor)
    {
        var window = new Window
        {
            WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, AllowsTransparency = false, Background = Brushes.Transparent,
            ShowInTaskbar = false, ShowActivated = false, Topmost = true, Focusable = false, IsHitTestVisible = false,
            WindowStartupLocation = WindowStartupLocation.Manual, Left = monitor.X, Top = monitor.Y, Width = 1, Height = 1,
        };
        var hwnd = new WindowInteropHelper(window).EnsureHandle();
        PointerNative.MakeOverlay(hwnd);
        if (HwndSource.FromHwnd(hwnd)?.CompositionTarget is { } target) target.BackgroundColor = Colors.Transparent;
        var all = new Margins { Left = -1, Right = -1, Top = -1, Bottom = -1 };
        try { DwmExtendFrameIntoClientArea(hwnd, ref all); } catch (Exception e) { Log.Warn("Focus Dim blur: could not extend the glass: " + e.Message); }
        if (!TurnOnBlur(hwnd))
        {
            try { window.Close(); } catch { /* it never showed */ }
            return null;
        }
        window.Show();
        PointerNative.SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, SwpNoMove | SwpNoSize | SwpNoZOrder | SwpNoActivate | SwpHideWindow);
        // The WPF window is not layered until it is given an alpha.
        var style = PointerNative.GetWindowLong(hwnd, PointerNative.GWL_EXSTYLE);
        PointerNative.SetWindowLong(hwnd, PointerNative.GWL_EXSTYLE, style | PointerNative.WS_EX_LAYERED);
        return new BlurPiece(hwnd, window);
    }

    private static bool TurnOnBlur(IntPtr hwnd)
    {
        try
        {
            // Acrylic first (a nearly clear tint, so the dimming colour above is the only colour), then the plain blur-behind.
            var tries = Environment.OSVersion.Version.Build >= AcrylicBuild ? new[] { AccentAcrylicBlurBehind, AccentBlurBehind } : new[] { AccentBlurBehind };
            foreach (var state in tries)
                if (SetAccent(hwnd, state)) return true;
        }
        catch (Exception e) { Log.Warn("Focus Dim blur is not available: " + e.Message); }
        return false;
    }

    private static bool SetAccent(IntPtr hwnd, int state)
    {
        var accent = new AccentPolicy { AccentState = state, AccentFlags = 0, GradientColor = 0x01000000, AnimationId = 0 };
        var size = Marshal.SizeOf<AccentPolicy>();
        var memory = Marshal.AllocHGlobal(size);
        try
        {
            Marshal.StructureToPtr(accent, memory, false);
            var data = new CompositionAttributeData { Attribute = WcaAccentPolicy, Data = memory, SizeOfData = size };
            return SetWindowCompositionAttribute(hwnd, ref data) != 0;
        }
        finally { Marshal.FreeHGlobal(memory); }
    }

    /// <summary>How much of the frost shows through this window, 0 to 255 (the window's alpha). Only written when it changed.</summary>
    public void SetAlpha(byte alpha)
    {
        if (Alpha == alpha) return;
        Alpha = alpha;
        try { NativeFill.SetAlpha(Hwnd, alpha); }
        catch (Exception e) { Log.Warn("Focus Dim blur: could not set how much shows: " + e.Message); }
    }

    public void Close()
    {
        try
        {
            if (wpf != null) wpf.Close();
            else NativeFill.Destroy(Hwnd);
        }
        catch (Exception e) { Log.Warn("Could not close a Focus Dim blur window: " + e.Message); }
    }
}
