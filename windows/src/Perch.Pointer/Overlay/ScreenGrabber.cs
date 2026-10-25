using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Perch.Input;
using Perch.Platform;

namespace Perch.Pointer.Overlay;

/// <summary>
/// Copies a rectangle of the screen into a bitmap with GDI (BitBlt from the screen), for the magnifier. The pointer is not part
/// of the copy. One of these is made per lens and disposed with it. Not thread safe: use it on the UI thread.
/// </summary>
internal sealed class ScreenGrabber : IDisposable
{
    private IntPtr screenDc, memDc, dib, bits, oldObject;
    private int width, height;

    /// <summary>The bitmap the last grab went into, and where on the virtual desktop it came from.</summary>
    public WriteableBitmap? Bitmap { get; private set; }
    public int SourceX { get; private set; }
    public int SourceY { get; private set; }

    public int Width => width;
    public int Height => height;

    // The pointer, for a lens that shows it: where it is and what it looks like now.
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    private struct CursorInfo { public int Size, Flags; public IntPtr Cursor; public int X, Y; }

    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    private struct IconInfo { public bool IsIcon; public int HotspotX, HotspotY; public IntPtr Mask, Colour; }

    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool GetCursorInfo(ref CursorInfo info);
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool GetIconInfo(IntPtr icon, out IconInfo info);
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern bool DrawIconEx(IntPtr dc, int x, int y, IntPtr icon, int width, int height, uint step, IntPtr brush, uint flags);
    private const int CursorShowing = 1;
    private const uint DiNormal = 3;

    /// <summary>
    /// Draw the pointer into the copy just made, at its place in the rectangle, at its own size. Nothing is drawn while the pointer is hidden (or has been
    /// swapped for a clear one by Auto Hide Cursor). A failure leaves the copy as it was.
    /// </summary>
    private void DrawPointer(int x, int y)
    {
        var info = new CursorInfo { Size = System.Runtime.InteropServices.Marshal.SizeOf<CursorInfo>() };
        if (!GetCursorInfo(ref info) || (info.Flags & CursorShowing) == 0 || info.Cursor == IntPtr.Zero) return;
        var hotX = 0; var hotY = 0;
        if (GetIconInfo(info.Cursor, out var icon))
        {
            hotX = icon.HotspotX; hotY = icon.HotspotY;
            if (icon.Mask != IntPtr.Zero) PointerNative.DeleteObject(icon.Mask);
            if (icon.Colour != IntPtr.Zero) PointerNative.DeleteObject(icon.Colour);
        }
        DrawIconEx(memDc, info.X - hotX - x, info.Y - hotY - y, info.Cursor, 0, 0, 0, IntPtr.Zero, DiNormal);
    }

    /// <summary>Copy the rectangle (virtual desktop pixels). Returns false if Windows would not (and logs it once). The pointer is drawn into the copy only if asked.</summary>
    public bool Grab(int x, int y, int w, int h, bool withPointer = false)
    {
        if (w <= 0 || h <= 0 || w > 16384 || h > 16384) return false;
        try
        {
            if (screenDc == IntPtr.Zero)
            {
                screenDc = PointerNative.GetDC(IntPtr.Zero);
                memDc = PointerNative.CreateCompatibleDC(screenDc);
                if (screenDc == IntPtr.Zero || memDc == IntPtr.Zero) return false;
            }
            if (dib == IntPtr.Zero || w != width || h != height) Allocate(w, h);
            if (dib == IntPtr.Zero) return false;
            if (!PointerNative.BitBlt(memDc, 0, 0, w, h, screenDc, x, y, PointerNative.SRCCOPY | PointerNative.CAPTUREBLT)) return false;
            if (withPointer) { try { DrawPointer(x, y); } catch (Exception e) { Log.Warn("Could not draw the pointer into the lens: " + e.Message); } }
            Bitmap!.WritePixels(new Int32Rect(0, 0, w, h), bits, w * h * 4, w * 4);
            SourceX = x; SourceY = y;
            return true;
        }
        catch (Exception e)
        {
            Log.Warn("Screen copy failed: " + e.Message);
            return false;
        }
    }

    private void Allocate(int w, int h)
    {
        ReleaseBitmap();
        var header = new BITMAPINFOHEADER { Size = (uint)System.Runtime.InteropServices.Marshal.SizeOf<BITMAPINFOHEADER>(), Width = w, Height = -h, Planes = 1, BitCount = 32 };
        dib = PointerNative.CreateDIBSection(memDc, ref header, 0, out bits, IntPtr.Zero, 0);
        if (dib == IntPtr.Zero) return;
        oldObject = PointerNative.SelectObject(memDc, dib);
        width = w; height = h;
        // Bgr32 ignores the alpha byte, which the screen copy leaves at zero.
        Bitmap = new WriteableBitmap(w, h, 96, 96, PixelFormats.Bgr32, null);
    }

    private void ReleaseBitmap()
    {
        if (memDc != IntPtr.Zero && oldObject != IntPtr.Zero) PointerNative.SelectObject(memDc, oldObject);
        if (dib != IntPtr.Zero) PointerNative.DeleteObject(dib);
        dib = IntPtr.Zero; bits = IntPtr.Zero; oldObject = IntPtr.Zero; width = height = 0;
    }

    public void Dispose()
    {
        ReleaseBitmap();
        if (memDc != IntPtr.Zero) PointerNative.DeleteDC(memDc);
        if (screenDc != IntPtr.Zero) PointerNative.ReleaseDC(IntPtr.Zero, screenDc);
        memDc = screenDc = IntPtr.Zero;
    }
}
