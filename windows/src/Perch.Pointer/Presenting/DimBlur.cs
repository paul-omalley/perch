using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>
/// The frosted layer under Focus Dim's colour layer. Windows's blur accent (<c>SetWindowCompositionAttribute</c>: acrylic where Windows has it, the plain
/// blur-behind otherwise) frosts the whole rectangle of the window it is set on and ignores a window region, so the frost cannot be cut around the bright
/// windows. Instead there is no region at all: for each monitor the area outside the bright windows is worked out as a few non-overlapping rectangles
/// (<see cref="FocusDimLook.BlurRectsIn"/>), and one ordinary (not layered) transparent window per rectangle carries the accent, each placed with
/// <c>SetWindowPos</c> exactly over its rectangle. A small pool of such windows grows and shrinks with the rectangle count; windows not needed are hidden
/// (and a few spares kept, the rest closed). Nothing frosted ever overlaps a bright window, not even by a pixel; <see cref="FocusDimLook.BlurHoleMargin"/>
/// can pull the frost back a further pixel if the acrylic edge is seen to bleed. The windows are click-through, never active, and sit directly under the
/// monitor's dimming colour window (<see cref="Above"/>). During a glide only the rectangles that changed are moved. Nothing here was run on a PC: if Windows
/// refuses the blur, <see cref="Works"/> says so, the windows are closed, and Focus Dim carries on with the dimming alone.
/// </summary>
internal sealed class DimBlur : IDisposable
{
    // ---- Windows

    [StructLayout(LayoutKind.Sequential)]
    private struct AccentPolicy { public int AccentState, AccentFlags; public uint GradientColor; public int AnimationId; }

    [StructLayout(LayoutKind.Sequential)]
    private struct CompositionAttributeData { public int Attribute; public IntPtr Data; public int SizeOfData; }

    [StructLayout(LayoutKind.Sequential)]
    private struct Margins { public int Left, Right, Top, Bottom; }

    [DllImport("user32.dll")] private static extern int SetWindowCompositionAttribute(IntPtr hwnd, ref CompositionAttributeData data);
    [DllImport("user32.dll")] private static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint colour, byte alpha, uint flags);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] private static extern IntPtr GetWindowLong(IntPtr hwnd, int index);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] private static extern IntPtr SetWindowLong(IntPtr hwnd, int index, IntPtr value);
    [DllImport("dwmapi.dll")] private static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref Margins margins);

    private const int WcaAccentPolicy = 19, AccentBlurBehind = 3, AccentAcrylicBlurBehind = 4;
    private const int GwlExStyle = -20;
    private const long WsExLayered = 0x80000;
    private const uint LwaAlpha = 2, SwpNoMove = 0x2, SwpNoSize = 0x1, SwpNoZOrder = 0x4, SwpNoActivate = 0x10, SwpShowWindow = 0x40, SwpHideWindow = 0x80;
    private const int AcrylicBuild = 17134;           // Windows 10 version 1803
    private const int SpareWindows = 4;                // hidden windows kept ready for the next time there are more rectangles

    /// <summary>One frosted window over one rectangle.</summary>
    private sealed class Piece
    {
        public required Window Window;
        public required IntPtr Hwnd;
        public bool Shown;
        public (int Left, int Top, int Right, int Bottom) Rect;   // in monitor pixels; only meaningful while Shown
        public byte Alpha = 255;
    }

    private readonly MonitorInfo monitor;
    private readonly List<Piece> pieces = new();
    private byte alpha = 255;
    private bool disposed;
    private bool warnedLater;

    /// <summary>True once Windows has accepted the blur (tried on the first window, made when this is created).</summary>
    public bool Works { get; private set; }

    /// <summary>The window the frost must sit directly under (the monitor's dimming colour window). Zero puts it at the top of the topmost windows.</summary>
    public IntPtr Above { get; set; } = IntPtr.Zero;

    public DimBlur(MonitorInfo monitor)
    {
        this.monitor = monitor;
        var first = NewPiece();
        Works = first != null;
        if (first != null) pieces.Add(first);
    }

    /// <summary>A new, hidden frosted window, or null if Windows would not blur it.</summary>
    private Piece? NewPiece()
    {
        var window = new Window
        {
            WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, AllowsTransparency = false, Background = Brushes.Transparent,
            ShowInTaskbar = false, ShowActivated = false, Topmost = true, Focusable = false, IsHitTestVisible = false,
            WindowStartupLocation = WindowStartupLocation.Manual, Left = monitor.X, Top = monitor.Y, Width = 1, Height = 1,
        };
        var hwnd = new WindowInteropHelper(window).EnsureHandle();
        PointerNative.MakeOverlay(hwnd);
        // A window that is not layered shows black where WPF draws nothing, unless the glass is extended over all of it and the drawing surface is clear.
        if (HwndSource.FromHwnd(hwnd)?.CompositionTarget is { } target) target.BackgroundColor = Colors.Transparent;
        var all = new Margins { Left = -1, Right = -1, Top = -1, Bottom = -1 };
        try { DwmExtendFrameIntoClientArea(hwnd, ref all); } catch (Exception e) { Log.Warn("Focus Dim blur: could not extend the glass: " + e.Message); }
        if (!TurnOnBlur(hwnd))
        {
            try { window.Close(); } catch { /* it never showed */ }
            return null;
        }
        // WPF only draws a window it has shown; it is hidden again straight away, before anything is painted.
        window.Show();
        PointerNative.SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, SwpNoMove | SwpNoSize | SwpNoZOrder | SwpNoActivate | SwpHideWindow);
        var piece = new Piece { Window = window, Hwnd = hwnd };
        ApplyAlpha(piece);
        return piece;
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

    /// <summary>
    /// Frost everything on the monitor except the bright rectangles (pixels on the virtual desktop). Null shows nothing frosted at all. Windows are only
    /// touched when their rectangle changed, so a glide that moves a bright window moves just the frosted windows beside it.
    /// </summary>
    public void Cut(IEnumerable<(double X, double Y, double W, double H)>? holes)
    {
        if (disposed) return;
        var rects = FocusDimLook.BlurRectsIn(holes, monitor.X, monitor.Y, monitor.Width, monitor.Height);
        while (pieces.Count < rects.Count)
        {
            var piece = NewPiece();
            if (piece == null)
            {
                if (!warnedLater) { warnedLater = true; Log.Warn("Focus Dim: Windows would not blur one more frosted window, so part of the screen is only dimmed"); }
                break;
            }
            pieces.Add(piece);
        }
        for (var i = 0; i < pieces.Count; i++)
        {
            var piece = pieces[i];
            if (i >= rects.Count) { Hide(piece); continue; }
            Place(piece, rects[i]);
        }
        // Keep a few spare hidden windows; close the rest.
        var keep = Math.Max(rects.Count, 1) + SpareWindows;
        while (pieces.Count > keep)
        {
            Close(pieces[^1]);
            pieces.RemoveAt(pieces.Count - 1);
        }
    }

    private void Place(Piece piece, (int Left, int Top, int Right, int Bottom) rect)
    {
        if (piece.Shown && piece.Rect == rect) return;
        var flags = SwpNoActivate | SwpShowWindow;
        // A window already showing keeps its place in the stack; one coming up goes directly under the dimming window.
        if (piece.Shown) flags |= SwpNoZOrder;
        var after = Above != IntPtr.Zero ? Above : PointerNative.HWND_TOPMOST;
        PointerNative.SetWindowPos(piece.Hwnd, after, monitor.X + rect.Left, monitor.Y + rect.Top, rect.Right - rect.Left, rect.Bottom - rect.Top, flags);
        piece.Rect = rect;
        piece.Shown = true;
    }

    private static void Hide(Piece piece)
    {
        if (!piece.Shown) return;
        PointerNative.SetWindowPos(piece.Hwnd, IntPtr.Zero, 0, 0, 0, 0, SwpNoMove | SwpNoSize | SwpNoZOrder | SwpNoActivate | SwpHideWindow);
        piece.Shown = false;
    }

    private static void Close(Piece piece)
    {
        try { piece.Window.Close(); }
        catch (Exception e) { Log.Warn("Could not close a Focus Dim blur window: " + e.Message); }
    }

    /// <summary>How much of the frosted layer shows, 0 to 1. Uses each window's own alpha; if Windows ignores that for a blurred window the layer simply shows in full.</summary>
    public void SetShown(double fraction)
    {
        var a = (byte)Math.Round(Math.Clamp(fraction, 0, 1) * 255);
        if (a == alpha) return;
        alpha = a;
        foreach (var piece in pieces) ApplyAlpha(piece);
    }

    private void ApplyAlpha(Piece piece)
    {
        if (piece.Alpha == alpha) return;
        piece.Alpha = alpha;
        try
        {
            var style = GetWindowLong(piece.Hwnd, GwlExStyle).ToInt64();
            if ((style & WsExLayered) == 0) SetWindowLong(piece.Hwnd, GwlExStyle, new IntPtr(style | WsExLayered));
            SetLayeredWindowAttributes(piece.Hwnd, 0, alpha, LwaAlpha);
        }
        catch (Exception e) { Log.Warn("Focus Dim blur: could not set how much shows: " + e.Message); }
    }

    public void Dispose()
    {
        disposed = true;
        foreach (var piece in pieces) Close(piece);
        pieces.Clear();
    }
}
