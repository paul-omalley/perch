namespace Perch.Pointer.Core;

// Mirror's pictures. A camera can hand over 4-byte BGRA pixels, or the NV12 and YUY2 pictures most webcams really make. Reading YUV bytes as BGRA gives the
// green and pink picture, so Mirror works out what a frame really is from the size of its buffer (a driver can say BGRA and still send YUV) and converts
// NV12 and YUY2 itself. Everything here is pure, so it is tested anywhere.

/// <summary>What the bytes of a camera frame really are.</summary>
public enum FramePixelLayout
{
    /// <summary>4 bytes a pixel: blue, green, red, alpha.</summary>
    Bgra,
    /// <summary>A full-size brightness plane, then one plane of interleaved blue and red differences at half the width and height.</summary>
    Nv12,
    /// <summary>Packed Y, U, Y, V: 4 bytes for every 2 pixels.</summary>
    Yuy2,
    /// <summary>Some other format the Windows converter should handle (it is asked to make BGRA).</summary>
    Other,
    /// <summary>The buffer is too small for the format it claims: the frame cannot be read safely.</summary>
    Unknown,
}

public static class CameraFrameMath
{
    /// <summary>The bytes an NV12 picture needs with no padding: the brightness plane and the half-size colour plane.</summary>
    public static long Nv12Bytes(int width, int height) => (long)width * height + 2L * ((width + 1) / 2) * ((height + 1) / 2);

    /// <summary>
    /// What a frame really is. <paramref name="reported"/> is the pixel format Windows names for it ("Bgra8", "Nv12", "Yuy2" or anything else) and
    /// <paramref name="capacity"/> the real size of its buffer in bytes. A buffer that is too small for BGRA is YUV whatever the name says.
    /// </summary>
    public static FramePixelLayout Detect(string? reported, int width, int height, long capacity)
    {
        if (width <= 0 || height <= 0) return FramePixelLayout.Unknown;
        var bgra = (long)width * height * 4;
        var yuy2 = (long)((width + 1) / 2 * 4) * height;
        var nv12 = Nv12Bytes(width, height);
        switch ((reported ?? "").Trim().ToUpperInvariant())
        {
            case "NV12": return capacity >= nv12 ? FramePixelLayout.Nv12 : FramePixelLayout.Unknown;
            case "YUY2": return capacity >= yuy2 ? FramePixelLayout.Yuy2 : FramePixelLayout.Unknown;
            case "BGRA8":
            case "":
                if (capacity >= bgra) return FramePixelLayout.Bgra;
                if (capacity >= yuy2) return FramePixelLayout.Yuy2;            // said BGRA, but only has room for 2 bytes a pixel
                if (capacity >= nv12) return FramePixelLayout.Nv12;            // ... or for 1.5
                return FramePixelLayout.Unknown;
            default: return FramePixelLayout.Other;
        }
    }

    /// <summary>Webcams make HD pictures with the BT.709 colour matrix and smaller ones with BT.601.</summary>
    public static bool UsesBt709(int height) => height >= 720;

    /// <summary>Copy BGRA rows into a packed buffer (stride = width * 4) and make every pixel opaque, so nothing downstream can be fooled by an alpha channel the camera left at 0.</summary>
    public static void CopyBgra(ReadOnlySpan<byte> src, int srcStride, int width, int height, byte[] dst)
    {
        var row = width * 4;
        if (srcStride < row) throw new ArgumentException("The stride is smaller than a row", nameof(srcStride));
        Need(dst, row * height);
        if ((long)srcStride * (height - 1) + row > src.Length) throw new ArgumentException("The buffer is too small for a BGRA picture of this size");
        for (var y = 0; y < height; y++)
        {
            src.Slice(y * srcStride, row).CopyTo(dst.AsSpan(y * row, row));
            var o = y * row;
            for (var x = 3; x < row; x += 4) dst[o + x] = 255;
        }
    }

    /// <summary>
    /// NV12 to packed BGRA (limited range, as cameras send it). The brightness plane starts at <paramref name="src"/>[0] with <paramref name="yStride"/> bytes a row;
    /// the colour plane starts at <paramref name="uvOffset"/> with <paramref name="uvStride"/> bytes a row. Alpha is 255.
    /// </summary>
    public static void Nv12ToBgra(ReadOnlySpan<byte> src, int width, int height, int yStride, int uvOffset, int uvStride, byte[] dst, bool bt709)
    {
        Need(dst, width * height * 4);
        var uvRows = (height + 1) / 2;
        if (yStride < width || uvStride < (width + 1) / 2 * 2 || uvOffset < 0) throw new ArgumentException("A stride is smaller than a row");
        if ((long)yStride * (height - 1) + width > src.Length || (long)uvOffset + (long)uvStride * (uvRows - 1) + (width + 1) / 2 * 2 > src.Length)
            throw new ArgumentException("The buffer is too small for an NV12 picture of this size");
        for (var y = 0; y < height; y++)
        {
            var yRow = y * yStride;
            var uvRow = uvOffset + (y >> 1) * uvStride;
            var o = y * width * 4;
            for (var x = 0; x < width; x++)
            {
                var uv = uvRow + (x & ~1);
                Put(dst, o + x * 4, src[yRow + x], src[uv], src[uv + 1], bt709);
            }
        }
    }

    /// <summary>YUY2 (Y, U, Y, V) to packed BGRA, limited range. <paramref name="stride"/> is the bytes a row. Alpha is 255.</summary>
    public static void Yuy2ToBgra(ReadOnlySpan<byte> src, int width, int height, int stride, byte[] dst, bool bt709)
    {
        Need(dst, width * height * 4);
        var pairBytes = (width + 1) / 2 * 4;
        if (stride < pairBytes) throw new ArgumentException("The stride is smaller than a row", nameof(stride));
        if ((long)stride * (height - 1) + pairBytes > src.Length) throw new ArgumentException("The buffer is too small for a YUY2 picture of this size");
        for (var y = 0; y < height; y++)
        {
            var row = y * stride;
            var o = y * width * 4;
            for (var x = 0; x < width; x++)
            {
                var pair = row + (x >> 1) * 4;
                Put(dst, o + x * 4, src[pair + ((x & 1) * 2)], src[pair + 1], src[pair + 3], bt709);
            }
        }
    }

    private static void Need(byte[] dst, int length)
    {
        if (dst.Length < length) throw new ArgumentException("The destination is too small", nameof(dst));
    }

    private static void Put(byte[] dst, int at, int y, int u, int v, bool bt709)
    {
        var c = 298 * (y - 16) + 128;
        var d = u - 128; var e = v - 128;
        int r, g, b;
        if (bt709) { r = c + 459 * e; g = c - 55 * d - 136 * e; b = c + 541 * d; }
        else { r = c + 409 * e; g = c - 100 * d - 208 * e; b = c + 516 * d; }
        dst[at] = Clamp(b >> 8); dst[at + 1] = Clamp(g >> 8); dst[at + 2] = Clamp(r >> 8); dst[at + 3] = 255;
    }

    private static byte Clamp(int v) => v < 0 ? (byte)0 : v > 255 ? (byte)255 : (byte)v;
}
