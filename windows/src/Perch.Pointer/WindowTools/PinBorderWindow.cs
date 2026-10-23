using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;

namespace Perch.Pointer.WindowTools;

/// <summary>
/// The thin coloured border around a pinned window: a click-through, non-activating, topmost window that is moved and sized with SetWindowPos (physical
/// pixels, so mixed scaling cannot throw it) and kept just above the pinned window in the stack. <see cref="Follow"/> is called often; it only touches
/// Windows when the pinned window moved, was resized or the stack changed. It is never pinned or captured by Perch itself (it belongs to Perch's process).
/// </summary>
internal sealed class PinBorderWindow : Window
{
    private const uint SWP_HIDEWINDOW = 0x80;
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(IntPtr hwnd);

    private readonly IntPtr target;
    private readonly Border ring = new() { IsHitTestVisible = false, Background = null, CornerRadius = new CornerRadius(2) };
    private IntPtr hwnd;
    private RectD lastFrame;
    private int lastThickness;
    private bool shownNow;

    public PinBorderWindow(IntPtr target, RGBA colour)
    {
        this.target = target;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        ShowActivated = false;
        Topmost = true;
        Focusable = false;
        IsHitTestVisible = false;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = -32000; Top = -32000; Width = 1; Height = 1;
        Content = ring;
        SetColour(colour);
        hwnd = new WindowInteropHelper(this).EnsureHandle();
        PointerNative.MakeOverlay(hwnd);
    }

    public void SetColour(RGBA c)
    {
        const byte a = 255;                            // the colour is solid, as on the Mac (its alpha is not used)
        byte B(double v) => (byte)Math.Round(Math.Min(Math.Max(v, 0), 1) * 255);
        var brush = new SolidColorBrush(Color.FromArgb(a, B(c.R), B(c.G), B(c.B)));
        brush.Freeze();
        ring.BorderBrush = brush;
    }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        lastFrame = default;                       // put it back where it belongs on the next follow
    }

    /// <summary>Move to the pinned window. Returns false when that window no longer exists (the border should be dropped).</summary>
    public bool Follow()
    {
        if (!WindowNative.IsWindow(target)) return false;
        var frame = WindowNative.IsWindowVisible(target) ? WindowNative.Frame(target) : null;
        if (frame is not { } f)
        {
            if (shownNow) { Win32.SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, PointerNative.SWP_NOMOVE | PointerNative.SWP_NOSIZE | PointerNative.SWP_NOACTIVATE | WindowNative.SWP_NOZORDER | SWP_HIDEWINDOW); shownNow = false; }
            return true;
        }

        var dpi = GetDpiForWindow(target);
        var scale = dpi > 0 ? dpi / 96.0 : 1.0;
        var thickness = PinBorderGeometry.ThicknessPx(scale);
        var above = WindowNative.Above(target);
        var inPlace = above == hwnd;                                 // the border is already the window just above the pinned one
        if (shownNow && inPlace && f == lastFrame && thickness == lastThickness) return true;

        if (!shownNow) Show();
        var o = PinBorderGeometry.Overlay(f, thickness);
        var insertAfter = inPlace ? IntPtr.Zero : above == IntPtr.Zero ? WindowNative.HWND_TOPMOST : above;
        var flags = PointerNative.SWP_NOACTIVATE | PointerNative.SWP_SHOWWINDOW | (inPlace ? WindowNative.SWP_NOZORDER : 0u);
        Win32.SetWindowPos(hwnd, insertAfter, (int)o.X, (int)o.Y, (int)o.Width, (int)o.Height, flags);
        var own = VisualTreeHelper.GetDpi(this).DpiScaleX;
        ring.BorderThickness = new Thickness(thickness / Math.Max(own, 0.5));
        lastFrame = f; lastThickness = thickness; shownNow = true;
        return true;
    }

    public void CloseQuietly()
    {
        try { Close(); }
        catch (Exception e) { Log.Warn("Could not close a pin border: " + e.Message); }
    }
}
