using System.Runtime.InteropServices;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.PointerTools;

/// <summary>A small picture of one display for the Mouse Jump map: a plain GDI copy of the screen, shrunk as it is copied. Windows needs no permission for this.</summary>
internal static class ScreenPreview
{
    [DllImport("gdi32.dll")] private static extern bool StretchBlt(IntPtr dest, int x, int y, int w, int h, IntPtr src, int sx, int sy, int sw, int sh, uint rop);
    [DllImport("gdi32.dll")] private static extern int SetStretchBltMode(IntPtr dc, int mode);
    [DllImport("gdi32.dll")] private static extern bool SetBrushOrgEx(IntPtr dc, int x, int y, IntPtr old);

    private const int HALFTONE = 4;

    /// <summary>The rectangle of the virtual desktop (physical pixels) as a picture <paramref name="width"/> by <paramref name="height"/> pixels, or null if it could not be copied.
    /// Take it before the map window is shown, so the map is not in the picture. The pointer is not part of it.</summary>
    public static BitmapSource? Capture(RectD source, int width, int height)
    {
        if (width < 1 || height < 1 || width > 8192 || height > 8192 || source.Width < 1 || source.Height < 1) return null;
        IntPtr screen = IntPtr.Zero, mem = IntPtr.Zero, dib = IntPtr.Zero, old = IntPtr.Zero;
        try
        {
            screen = PointerNative.GetDC(IntPtr.Zero);
            if (screen == IntPtr.Zero) return null;
            mem = PointerNative.CreateCompatibleDC(screen);
            if (mem == IntPtr.Zero) return null;
            var header = new BITMAPINFOHEADER { Size = (uint)Marshal.SizeOf<BITMAPINFOHEADER>(), Width = width, Height = -height, Planes = 1, BitCount = 32 };
            dib = PointerNative.CreateDIBSection(mem, ref header, 0, out var bits, IntPtr.Zero, 0);
            if (dib == IntPtr.Zero) return null;
            old = PointerNative.SelectObject(mem, dib);
            SetStretchBltMode(mem, HALFTONE);
            SetBrushOrgEx(mem, 0, 0, IntPtr.Zero);
            if (!StretchBlt(mem, 0, 0, width, height, screen, (int)source.X, (int)source.Y, (int)source.Width, (int)source.Height, PointerNative.SRCCOPY | PointerNative.CAPTUREBLT)) return null;
            var pixels = new byte[width * height * 4];
            Marshal.Copy(bits, pixels, 0, pixels.Length);
            var image = BitmapSource.Create(width, height, 96, 96, PixelFormats.Bgr32, null, pixels, width * 4);
            image.Freeze();
            return image;
        }
        catch (Exception e)
        {
            Log.Warn("Could not copy a display for the Mouse Jump map: " + e.Message);
            return null;
        }
        finally
        {
            if (mem != IntPtr.Zero && old != IntPtr.Zero) PointerNative.SelectObject(mem, old);
            if (dib != IntPtr.Zero) PointerNative.DeleteObject(dib);
            if (mem != IntPtr.Zero) PointerNative.DeleteDC(mem);
            if (screen != IntPtr.Zero) PointerNative.ReleaseDC(IntPtr.Zero, screen);
        }
    }
}
