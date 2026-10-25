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


/// <summary>The average blue, green and red of a finished picture, and whether it looks like a real photograph.</summary>
public readonly record struct ColourCheck(int MeanB, int MeanG, int MeanR, bool Suspect, string Reason)
{
    /// <summary>One line for the log, such as "colour check: mean B 88, G 97, R 110, chroma ok".</summary>
    public string Describe() => $"colour check: mean B {MeanB}, G {MeanG}, R {MeanR}, " + (Suspect ? "chroma suspect (" + Reason + ")" : "chroma ok");
}

/// <summary>One way the bytes of an NV12 frame might be laid out: the size of the picture they hold, the brightness plane's row length, and where the colour plane starts and how long its rows are (offsets from the first brightness byte).</summary>
public sealed record Nv12Candidate(string Name, int Width, int Height, int YStride, int UvOffset, int UvStride)
{
    /// <summary>The bytes from the start of the buffer that this layout reads.</summary>
    public long Consumed => Math.Max((long)YStride * (Height - 1) + Width, (long)UvOffset + (long)UvStride * ((Height + 1) / 2 - 1) + (Width + 1) / 2 * 2);
    public string Size => Width + "x" + Height;
}

/// <summary>A candidate's decode, with its averages (brightness, blue difference and red difference as the camera sent them) and a score (lower is better).</summary>
public sealed record Nv12Score(Nv12Candidate Candidate, double Score, int MeanY, int MeanU, int MeanV, ColourCheck Colour)
{
    public string Short => $"{Candidate.Name} {Candidate.Size} {Score:0.00}{(Colour.Suspect ? "!" : "")}";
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


    /// <summary>
    /// A cheap check of a finished packed BGRA picture (about 20000 pixels are sampled), so the log shows whether the colours are plausible. YUV read as BGRA comes out green and
    /// magenta, so a picture is suspect when one channel dominates (more than 1.6 times each of the others), when red and blue together are more than 1.6 times green (magenta),
    /// or when every channel is near 0 or near 255. A real scene can be dull, so this is a hint for the log and for choosing between conversions, never a reason to hide a picture.
    /// </summary>
    public static ColourCheck CheckColour(ReadOnlySpan<byte> bgra, int width, int height)
    {
        var pixels = (long)Math.Min((long)width * height, bgra.Length / 4);
        if (pixels <= 0) return new ColourCheck(0, 0, 0, true, "no pixels");
        var step = (int)Math.Max(1, pixels / 20000);
        long b = 0, g = 0, r = 0, n = 0;
        for (long p = 0; p < pixels; p += step)
        {
            var o = (int)(p * 4);
            b += bgra[o]; g += bgra[o + 1]; r += bgra[o + 2]; n++;
        }
        double mb = (double)b / n, mg = (double)g / n, mr = (double)r / n;
        string? reason = null;
        if (mb < 8 && mg < 8 && mr < 8) reason = "all channels near 0";
        else if (mb > 247 && mg > 247 && mr > 247) reason = "all channels near 255";
        else if (mg > 1.6 * mr && mg > 1.6 * mb) reason = "mostly green";
        else if (mr > 1.6 * mg && mr > 1.6 * mb) reason = "mostly red";
        else if (mb > 1.6 * mg && mb > 1.6 * mr) reason = "mostly blue";
        else if ((mr + mb) / 2 > 1.6 * mg) reason = "magenta";
        return new ColourCheck((int)Math.Round(mb), (int)Math.Round(mg), (int)Math.Round(mr), reason != null, reason ?? "");
    }

    /// <summary>The bytes of the colour plane an NV12 picture needs after its brightness plane, for a given brightness stride and colour stride.</summary>
    public static long Nv12BytesWithStrides(int height, int yStride, int uvStride) => (long)yStride * height + (long)uvStride * ((height + 1) / 2);


    /// <summary>
    /// The layouts an NV12 frame might really have, given what Windows described (the picture size, the brightness row length, where it says the colour plane starts and its row length) and
    /// the real size of the buffer. A driver can describe a 1280x720 picture while the buffer holds a whole 1920x1080 frame, with the colour plane after all 1080 rows.
    /// A = as described; B = tightly packed at the described size; C = the whole frame the buffer holds at the described row length; D = the described size cropped from C's top left.
    /// Only layouts that fit inside <paramref name="capacity"/> are returned.
    /// </summary>
    public static List<Nv12Candidate> Nv12Candidates(int width, int height, int yStride, int uvOffset, int uvStride, long capacity)
    {
        var list = new List<Nv12Candidate>();
        void Add(Nv12Candidate c)
        {
            if (c.Width < 2 || c.Height < 2 || c.YStride < c.Width || c.UvStride < (c.Width + 1) / 2 * 2 || c.UvOffset < (long)c.YStride * (c.Height - 1) + c.Width) return;
            if (c.Consumed > capacity) return;
            if (list.Any(o => o.Width == c.Width && o.Height == c.Height && o.YStride == c.YStride && o.UvOffset == c.UvOffset && o.UvStride == c.UvStride)) return;
            list.Add(c);
        }
        Add(new Nv12Candidate("A", width, height, yStride, uvOffset, uvStride));
        Add(new Nv12Candidate("B", width, height, width, width * height, (width + 1) / 2 * 2));
        if (yStride >= width && yStride > 0)
        {
            var rows = capacity / yStride;
            var fullHeight = (int)(rows * 2 / 3) & ~1;
            if (fullHeight >= 2)
            {
                Add(new Nv12Candidate("C", yStride, fullHeight, yStride, yStride * fullHeight, yStride));
                if (fullHeight >= height) Add(new Nv12Candidate("D", width, height, yStride, yStride * fullHeight, yStride));
            }
        }
        return list;
    }

    /// <summary>
    /// Decode every candidate and score it without knowing the scene (lower is better, best first; ties keep the order A, B, C, D). A real picture is smooth from row to row in brightness and
    /// colour, has colour averages near the middle (128), does not come out green or magenta, and the layout uses all of the buffer. A wrong layout reads colour from brightness rows (or the
    /// reverse) and fails most of these. <paramref name="src"/> starts at the first brightness byte and ends where the buffer does.
    /// </summary>
    public static Nv12Score[] ScoreNv12(ReadOnlySpan<byte> src, int width, int height, int yStride, int uvOffset, int uvStride)
    {
        var candidates = Nv12Candidates(width, height, yStride, uvOffset, uvStride, src.Length);
        var scores = new List<Nv12Score>();
        foreach (var c in candidates)
        {
            var bgra = new byte[c.Width * c.Height * 4];
            Nv12ToBgra(src, c.Width, c.Height, c.YStride, c.UvOffset, c.UvStride, bgra, UsesBt709(c.Height));
            var colour = CheckColour(bgra, c.Width, c.Height);
            var (my, mu, mv) = Nv12Means(src, c);
            var luma = RowRatio(src, c.YStride, 0, 1, c.Width, c.Height);
            var chroma = RowRatio(src, c.UvStride, c.UvOffset, 2, c.Width, (c.Height + 1) / 2);
            var deviation = Math.Max(0, (Math.Abs(mu - 128) + Math.Abs(mv - 128)) / 2.0 - 40) / 20;
            var leftover = Math.Max(0, 1 - (double)c.Consumed / src.Length);
            var aspect = Math.Abs((double)c.Width / c.Height - (double)width / height) > 0.05 ? 0.5 : 0;
            var departure = c.Name == "A" ? 0 : 0.3;                    // the description wins unless another layout is clearly better (a padded frame is described right)
            var score = (colour.Suspect ? 2 : 0) + deviation + luma + chroma + 3 * leftover + aspect + departure;
            scores.Add(new Nv12Score(c, score, my, mu, mv, colour));
        }
        return scores.OrderBy(s => s.Score).ToArray();      // OrderBy is stable, so ties keep the order they were added
    }

    private static (int Y, int U, int V) Nv12Means(ReadOnlySpan<byte> src, Nv12Candidate c)
    {
        long y = 0, u = 0, v = 0, ny = 0, nc = 0;
        var xs = Math.Max(2, c.Width / 64 & ~1); var ys = Math.Max(1, c.Height / 64);
        for (var row = 0; row < c.Height; row += ys)
            for (var x = 0; x < c.Width; x += xs)
            {
                y += src[row * c.YStride + x]; ny++;
                var uv = c.UvOffset + (row >> 1) * c.UvStride + (x & ~1);
                u += src[uv]; v += src[uv + 1]; nc++;
            }
        return ny == 0 ? (0, 0, 0) : ((int)(y / ny), (int)(u / nc), (int)(v / nc));
    }

    /// <summary>How rough a plane is from row to row: the average change between neighbouring rows divided by the average change between rows a third of the picture apart (about 0 for smooth, near 1 for noise). Capped at 1.5.</summary>
    private static double RowRatio(ReadOnlySpan<byte> src, int stride, int offset, int step, int width, int rows)
    {
        var gap = Math.Max(2, rows / 3);
        if (rows <= gap + 1) return 0;
        long near = 0, far = 0, n = 0;
        var ys = Math.Max(1, rows / 64); var xs = Math.Max(step, (width / 64 / step) * step);
        for (var y = 0; y + gap < rows; y += ys)
            for (var x = 0; x < width; x += xs)
            {
                var a = src[offset + y * stride + x];
                near += Math.Abs(a - src[offset + (y + 1) * stride + x]);
                far += Math.Abs(a - src[offset + (y + gap) * stride + x]);
                n++;
            }
        // A plane that does not change down the picture (far is about 0) cannot be rough: the far average is floored at 2 levels so only real row-to-row noise counts.
        return n == 0 ? 0 : Math.Min(1.5, ((double)near / n) / Math.Max((double)far / n, 2.0));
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
