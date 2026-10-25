namespace Perch.Core.Tray;

/// <summary>
/// Builds the bytes of a Windows .ico file from drawn pictures, one entry for every size. Each entry is the classic 32 bit bitmap with alpha (read
/// by every Windows version, unlike a PNG entry), so <c>new Icon(stream, size)</c> picks the entry that matches the size Windows wants.
/// </summary>
public static class IcoWriter
{
    public static byte[] Write(IReadOnlyList<Pixmap> images)
    {
        if (images.Count == 0) throw new ArgumentException("An icon needs at least one picture.", nameof(images));
        using var ms = new MemoryStream();
        using var w = new BinaryWriter(ms);
        // ICONDIR
        w.Write((ushort)0); w.Write((ushort)1); w.Write((ushort)images.Count);
        var entries = new List<(int Size, byte[] Dib)>();
        foreach (var image in images) entries.Add((image.Width, Dib(image)));
        var offset = 6 + 16 * images.Count;
        for (var i = 0; i < images.Count; i++)
        {
            var (size, dib) = entries[i];
            w.Write((byte)(size >= 256 ? 0 : size)); w.Write((byte)(images[i].Height >= 256 ? 0 : images[i].Height));
            w.Write((byte)0); w.Write((byte)0);               // no palette, reserved
            w.Write((ushort)1); w.Write((ushort)32);          // one plane, 32 bits
            w.Write((uint)dib.Length); w.Write((uint)offset);
            offset += dib.Length;
        }
        foreach (var (_, dib) in entries) w.Write(dib);
        w.Flush();
        return ms.ToArray();
    }

    /// <summary>The picture of one entry: a BITMAPINFOHEADER (twice the height, for the picture and its mask), the pixels bottom row first, and an empty mask.</summary>
    private static byte[] Dib(Pixmap image)
    {
        int width = image.Width, height = image.Height;
        var maskStride = (width + 31) / 32 * 4;
        using var ms = new MemoryStream();
        using var w = new BinaryWriter(ms);
        w.Write(40u); w.Write(width); w.Write(height * 2); w.Write((ushort)1); w.Write((ushort)32);
        w.Write(0u); w.Write((uint)(width * height * 4 + maskStride * height)); w.Write(0); w.Write(0); w.Write(0u); w.Write(0u);
        var bgra = image.ToStraightBgra();
        for (var y = height - 1; y >= 0; y--) w.Write(bgra, y * width * 4, width * 4);
        w.Write(new byte[maskStride * height]);
        w.Flush();
        return ms.ToArray();
    }
}
