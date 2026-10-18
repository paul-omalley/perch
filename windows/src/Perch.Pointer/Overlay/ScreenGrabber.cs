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

    /// <summary>Copy the rectangle (virtual desktop pixels). Returns false if Windows would not (and logs it once).</summary>
    public bool Grab(int x, int y, int w, int h)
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
