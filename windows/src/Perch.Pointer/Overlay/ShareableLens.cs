using System.Runtime.InteropServices;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Overlay;

/// <summary>
/// The live lens's picture, drawn by Windows' own Magnification control in a small click-through window that follows the pointer.
/// Because nothing has to be left out of screen capture, a screen share of the whole display shows it. The control is told to leave
/// out itself, the rim windows, and every window that asks to be kept out of captures (the teleprompter, say), so magnifying never
/// puts a private window into a share.
/// </summary>
internal sealed class ShareableLens : IDisposable
{
    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] private struct POINT { public int X, Y; }
    private delegate bool EnumProc(IntPtr hwnd, IntPtr param);

    [DllImport("Magnification.dll")] private static extern bool MagInitialize();
    [DllImport("Magnification.dll")] private static extern bool MagSetWindowSource(IntPtr hwnd, RECT rect);
    [DllImport("Magnification.dll")] private static extern bool MagSetWindowTransform(IntPtr hwnd, float[] matrix);
    [DllImport("Magnification.dll")] private static extern bool MagSetWindowFilterList(IntPtr hwnd, int mode, int count, IntPtr[] windows);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr CreateWindowEx(int exStyle, string cls, string? name, int style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);
    [DllImport("user32.dll")] private static extern bool DestroyWindow(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern bool SetLayeredWindowAttributes(IntPtr hwnd, int key, byte alpha, int flags);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, int flags);
    [DllImport("user32.dll")] private static extern bool InvalidateRect(IntPtr hwnd, IntPtr rect, bool erase);
    [DllImport("user32.dll")] private static extern int SetWindowRgn(IntPtr hwnd, IntPtr region, bool redraw);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc callback, IntPtr param);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern bool GetWindowDisplayAffinity(IntPtr hwnd, out uint affinity);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateEllipticRgn(int left, int top, int right, int bottom);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateRoundRectRgn(int left, int top, int right, int bottom, int width, int height);
    [DllImport("gdi32.dll")] private static extern IntPtr CreatePolygonRgn(POINT[] points, int count, int mode);

    private const int WS_CHILD = 0x40000000, WS_VISIBLE = 0x10000000, WS_POPUP = unchecked((int)0x80000000), MS_SHOWMAGNIFIEDCURSOR = 0x1;
    // Layered, transparent to the mouse, tool window, never activated, topmost.
    private const int ExStyle = 0x80000 | 0x20 | 0x80 | 0x08000000 | 0x8;
    private const int SWP_NOSIZE = 0x1, SWP_NOZORDER = 0x4, SWP_NOACTIVATE = 0x10, SWP_SHOWWINDOW = 0x40;

    private static bool? available;
    /// <summary>Every lens's own windows, so that two lenses open together do not magnify each other. UI thread only.</summary>
    private static readonly Dictionary<ShareableLens, IntPtr[]> open = new();

    private readonly IntPtr host, control;
    private readonly LensShape shape;
    private readonly double cornerShare;
    private int size;
    private double level;
    private byte alpha;
    private IntPtr[] leftOut = Array.Empty<IntPtr>();
    private int sourceSide, childOffset = int.MinValue;
    private bool shown;

    private ShareableLens(IntPtr host, IntPtr control, LensShape shape, double cornerShare)
    {
        this.host = host; this.control = control; this.shape = shape; this.cornerShare = cornerShare;
    }

    /// <summary>A lens, or null when Windows cannot make one (the caller then falls back to copying the screen).</summary>
    public static ShareableLens? TryCreate(LensShape shape, double cornerShare, bool showPointer)
    {
        try
        {
            available ??= MagInitialize();
            if (available != true) return null;
            var host = CreateWindowEx(ExStyle, "Static", null, WS_POPUP, 0, 0, 1, 1, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
            if (host == IntPtr.Zero) return null;
            SetLayeredWindowAttributes(host, 0, 0, 2);
            var control = CreateWindowEx(0, "Magnifier", null, WS_CHILD | WS_VISIBLE | (showPointer ? MS_SHOWMAGNIFIEDCURSOR : 0), 0, 0, 1, 1, host, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
            if (control == IntPtr.Zero) { DestroyWindow(host); return null; }
            var lens = new ShareableLens(host, control, shape, cornerShare);
            // Check that it can actually draw and leave windows out, before anything relies on it.
            if (MagSetWindowTransform(control, Matrix(2)) && MagSetWindowSource(control, new RECT { Right = 1, Bottom = 1 }) && lens.LeaveOut(Array.Empty<IntPtr>())) return lens;
            Log.Warn("Windows made a magnifier that would not work; copying the screen instead");
            lens.Dispose();
            return null;
        }
        catch (Exception e) { Log.Warn("Could not make a shareable magnifier: " + e.Message); return null; }
    }

    private static float[] Matrix(float z) => new[] { z, 0, 0, 0, z, 0, 0, 0, 1 };

    /// <summary>Put the lens around the pointer, in screen pixels, so the point under the pointer stays put.</summary>
    /// <param name="redraw">Whether to draw the picture afresh (the frame rate decides while the pointer rests).</param>
    public void Update(PointD pointer, int diameter, double magnification, double opacity, IReadOnlyList<IntPtr> ownWindows, bool redraw)
    {
        diameter = Math.Max(diameter, 2);
        if (diameter != size) { Resize(diameter); redraw = true; }
        if (magnification != level)
        {
            level = magnification;
            MagSetWindowTransform(control, Matrix((float)level));
            redraw = true;
        }
        Place(diameter);
        // Before anything is drawn, so a new private window never is. If Windows will not leave one out, show nothing at all.
        if (!LeaveOut(ownWindows)) opacity = 0;
        int x = (int)Math.Round(pointer.X), y = (int)Math.Round(pointer.Y), half = sourceSide / 2;
        if (redraw) MagSetWindowSource(control, new RECT { Left = x - half, Top = y - half, Right = x - half + sourceSide, Bottom = y - half + sourceSide });
        SetWindowPos(host, IntPtr.Zero, x - size / 2, y - size / 2, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        Fade(opacity);
        if (redraw) InvalidateRect(control, IntPtr.Zero, false);
    }

    public void Fade(double opacity)
    {
        var a = (byte)Math.Round(Math.Clamp(opacity, 0, 1) * 255);
        if (a != alpha) { alpha = a; SetLayeredWindowAttributes(host, 0, a, 2); }
    }

    /// <summary>
    /// The control draws a whole number of source pixels scaled by the level, which rarely matches the lens exactly. Offsetting it
    /// inside its window puts the pixel under the pointer at the lens's centre, so a click lands where it looks.
    /// </summary>
    private void Place(int diameter)
    {
        var half = (int)Math.Ceiling(diameter / 2.0 / level) + 1;
        sourceSide = half * 2;
        var drawn = (int)Math.Ceiling(sourceSide * level);
        var offset = diameter / 2 - (int)Math.Round(half * level);
        if (offset == childOffset) return;
        childOffset = offset;
        SetWindowPos(control, IntPtr.Zero, offset, offset, drawn, drawn, SWP_NOZORDER | SWP_NOACTIVATE);
    }

    /// <summary>Show the lens on top, then raise the rim windows above it.</summary>
    public void Show(IReadOnlyList<IntPtr> rims)
    {
        if (shown) return;
        shown = true;
        var top = new IntPtr(-1);
        SetWindowPos(host, top, 0, 0, 0, 0, 0x1 | 0x2 | SWP_NOACTIVATE | SWP_SHOWWINDOW);
        foreach (var rim in rims) SetWindowPos(rim, top, 0, 0, 0, 0, 0x1 | 0x2 | SWP_NOACTIVATE);
    }

    private void Resize(int diameter)
    {
        size = diameter;
        SetWindowPos(host, IntPtr.Zero, 0, 0, size, size, 0x2 | SWP_NOZORDER | SWP_NOACTIVATE);
        childOffset = int.MinValue;
        var half = size / 2.0;
        IntPtr region;
        if (shape == LensShape.Circle) region = CreateEllipticRgn(0, 0, size, size);
        else if (shape.Outline() is { } outline)
        {
            var points = RingMath.Outline(outline, half, 96).Select(p => new POINT { X = (int)Math.Round(half + p.X), Y = (int)Math.Round(half + p.Y) }).ToArray();
            region = CreatePolygonRgn(points, points.Length, 1);
        }
        else
        {
            var corner = (int)Math.Round(size * cornerShare);
            region = CreateRoundRectRgn(0, 0, size + 1, size + 1, corner, corner);
        }
        SetWindowRgn(host, region, true);               // Windows owns the region from here
    }

    private bool LeaveOut(IReadOnlyList<IntPtr> ownWindows)
    {
        open[this] = ownWindows.Prepend(host).ToArray();
        var list = open.Values.SelectMany(w => w).ToList();
        EnumWindows((hwnd, _) =>
        {
            if (IsWindowVisible(hwnd) && GetWindowDisplayAffinity(hwnd, out var affinity) && affinity != 0) list.Add(hwnd);
            return true;
        }, IntPtr.Zero);
        if (list.SequenceEqual(leftOut)) return true;
        var wanted = list.ToArray();
        if (!MagSetWindowFilterList(control, 0, wanted.Length, wanted)) { Log.Warn("Windows would not leave windows out of the magnifier; hiding the lens"); return false; }
        leftOut = wanted;                               // remembered only once accepted, so a refusal is tried again
        return true;
    }

    public void Dispose()
    {
        open.Remove(this);
        DestroyWindow(host);
    }
}
