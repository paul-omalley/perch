using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class CameraFrameTests
{
    private static void Near((int B, int G, int R) want, byte[] bgra, int pixel, int tolerance = 2)
    {
        var o = pixel * 4;
        Assert.InRange(bgra[o], want.B - tolerance, want.B + tolerance);
        Assert.InRange(bgra[o + 1], want.G - tolerance, want.G + tolerance);
        Assert.InRange(bgra[o + 2], want.R - tolerance, want.R + tolerance);
        Assert.Equal(255, bgra[o + 3]);
    }

    // Known colours in limited-range YUV (Y, U, V) and what they should come out as, for BT.601 (standard definition) and BT.709 (HD).
    public static IEnumerable<object[]> Colours601() => new[]
    {
        new object[] { "black", 16, 128, 128, 0, 0, 0 },
        new object[] { "white", 235, 128, 128, 255, 255, 255 },
        new object[] { "grey", 126, 128, 128, 128, 128, 128 },
        new object[] { "red", 81, 90, 240, 255, 0, 0 },
        new object[] { "green", 145, 54, 34, 0, 255, 0 },
        new object[] { "blue", 41, 240, 110, 0, 0, 255 },
    };

    public static IEnumerable<object[]> Colours709() => new[]
    {
        new object[] { "black", 16, 128, 128, 0, 0, 0 },
        new object[] { "white", 235, 128, 128, 255, 255, 255 },
        new object[] { "red", 63, 102, 240, 255, 0, 0 },
        new object[] { "green", 173, 42, 26, 0, 255, 0 },
        new object[] { "blue", 32, 240, 118, 0, 0, 255 },
    };

    [Theory, MemberData(nameof(Colours601))]
    public void Yuy2GivesTheKnownColourFor601(string name, int y, int u, int v, int r, int g, int b)
    {
        var dst = new byte[2 * 4];
        CameraFrameMath.Yuy2ToBgra(new byte[] { (byte)y, (byte)u, (byte)y, (byte)v }, 2, 1, 4, dst, bt709: false);
        Assert.NotEmpty(name); Near((b, g, r), dst, 0); Near((b, g, r), dst, 1);
    }

    [Theory, MemberData(nameof(Colours709))]
    public void Nv12GivesTheKnownColourFor709(string name, int y, int u, int v, int r, int g, int b)
    {
        var dst = new byte[2 * 2 * 4];
        CameraFrameMath.Nv12ToBgra(new byte[] { (byte)y, (byte)y, (byte)y, (byte)y, (byte)u, (byte)v }, 2, 2, 2, 4, 2, dst, bt709: true);
        Assert.NotEmpty(name);
        for (var p = 0; p < 4; p++) Near((b, g, r), dst, p);
    }

    [Fact]
    public void Nv12ColourIsSharedByEachTwoByTwoBlockAndHonoursPadding()
    {
        // 4x2 picture, rows padded to 6 bytes: the left block is red, the right block blue (601). The padding holds junk that must be ignored.
        var src = new byte[6 * 2 + 6];
        byte[] row = { 81, 81, 41, 41, 0xEE, 0xEE };
        row.CopyTo(src, 0); row.CopyTo(src, 6);
        new byte[] { 90, 240, 240, 110, 0xEE, 0xEE }.CopyTo(src, 12);
        var dst = new byte[4 * 2 * 4];
        CameraFrameMath.Nv12ToBgra(src, 4, 2, 6, 12, 6, dst, bt709: false);
        foreach (var p in new[] { 0, 1, 4, 5 }) Near((0, 0, 255), dst, p);
        foreach (var p in new[] { 2, 3, 6, 7 }) Near((255, 0, 0), dst, p);
    }

    [Fact]
    public void Yuy2PairsShareTheirColourAndHonourPadding()
    {
        // 4x1, 12-byte rows: red pair then blue pair.
        var src = new byte[] { 81, 90, 81, 240, 41, 240, 41, 110, 0xEE, 0xEE, 0xEE, 0xEE };
        var dst = new byte[4 * 4];
        CameraFrameMath.Yuy2ToBgra(src, 4, 1, 12, dst, bt709: false);
        Near((0, 0, 255), dst, 0); Near((0, 0, 255), dst, 1);
        Near((255, 0, 0), dst, 2); Near((255, 0, 0), dst, 3);
    }

    [Fact]
    public void OddSizesAreAccepted()
    {
        var dst = new byte[3 * 3 * 4];
        var nv12 = new byte[3 * 3 + 2 * 2 * 2];
        Array.Fill(nv12, (byte)128);
        CameraFrameMath.Nv12ToBgra(nv12, 3, 3, 3, 9, 4, dst, bt709: false);
        Near((130, 130, 130), dst, 8, tolerance: 4);
    }

    [Fact]
    public void ShortBuffersAreRefusedRatherThanReadPastTheEnd()
    {
        Assert.Throws<ArgumentException>(() => CameraFrameMath.Nv12ToBgra(new byte[10], 4, 4, 4, 16, 4, new byte[64], false));
        Assert.Throws<ArgumentException>(() => CameraFrameMath.Yuy2ToBgra(new byte[10], 4, 4, 8, new byte[64], false));
        Assert.Throws<ArgumentException>(() => CameraFrameMath.CopyBgra(new byte[10], 16, 4, 4, new byte[64]));
    }

    [Fact]
    public void CopyingBgraDropsTheRowPaddingAndMakesEveryPixelOpaque()
    {
        // 2x2 pixels with 12-byte rows (4 bytes of padding) and alpha left at 0 by the camera.
        var src = new byte[]
        {
            10, 20, 30, 0, 40, 50, 60, 0, 9, 9, 9, 9,
            70, 80, 90, 0, 100, 110, 120, 0, 9, 9, 9, 9,
        };
        var dst = new byte[16];
        CameraFrameMath.CopyBgra(src, 12, 2, 2, dst);
        Assert.Equal(new byte[] { 10, 20, 30, 255, 40, 50, 60, 255, 70, 80, 90, 255, 100, 110, 120, 255 }, dst);
    }

    [Fact]
    public void ABufferTooSmallForBgraIsYuvWhateverTheNameSays()
    {
        const int w = 1280, h = 720;
        Assert.Equal(FramePixelLayout.Bgra, CameraFrameMath.Detect("Bgra8", w, h, w * h * 4));
        Assert.Equal(FramePixelLayout.Yuy2, CameraFrameMath.Detect("Bgra8", w, h, w * h * 2));
        Assert.Equal(FramePixelLayout.Nv12, CameraFrameMath.Detect("Bgra8", w, h, w * h * 3 / 2));
        Assert.Equal(FramePixelLayout.Unknown, CameraFrameMath.Detect("Bgra8", w, h, w * h));
    }

    [Fact]
    public void HonestYuvFormatsAreTrustedAndOthersGoToTheWindowsConverter()
    {
        const int w = 640, h = 480;
        Assert.Equal(FramePixelLayout.Nv12, CameraFrameMath.Detect("Nv12", w, h, w * h * 3 / 2 + 4096));
        Assert.Equal(FramePixelLayout.Yuy2, CameraFrameMath.Detect("Yuy2", w, h, w * h * 2));
        Assert.Equal(FramePixelLayout.Unknown, CameraFrameMath.Detect("Nv12", w, h, 100));
        Assert.Equal(FramePixelLayout.Other, CameraFrameMath.Detect("Rgba8", w, h, w * h * 4));
        Assert.Equal(FramePixelLayout.Unknown, CameraFrameMath.Detect("Bgra8", 0, 480, 1000));
    }

    [Fact]
    public void HdPicturesUseTheHdColourMatrix()
    {
        Assert.False(CameraFrameMath.UsesBt709(480));
        Assert.True(CameraFrameMath.UsesBt709(720));
        Assert.True(CameraFrameMath.UsesBt709(1080));
    }

    private static byte[] Solid(int w, int h, byte b, byte g, byte r)
    {
        var a = new byte[w * h * 4];
        for (var i = 0; i < w * h; i++) { a[i * 4] = b; a[i * 4 + 1] = g; a[i * 4 + 2] = r; a[i * 4 + 3] = 255; }
        return a;
    }

    [Fact]
    public void AnOrdinarySceneLooksPlausible()
    {
        var c = CameraFrameMath.CheckColour(Solid(64, 48, 88, 97, 110), 64, 48);
        Assert.False(c.Suspect);
        Assert.Equal((88, 97, 110), (c.MeanB, c.MeanG, c.MeanR));
        Assert.Equal("colour check: mean B 88, G 97, R 110, chroma ok", c.Describe());
        Assert.False(CameraFrameMath.CheckColour(Solid(64, 48, 90, 110, 160), 64, 48).Suspect);   // warm skin tones are not suspect
    }

    [Fact]
    public void GreenAndMagentaPicturesAreSuspect()
    {
        Assert.True(CameraFrameMath.CheckColour(Solid(64, 48, 60, 200, 70), 64, 48).Suspect);      // green
        Assert.True(CameraFrameMath.CheckColour(Solid(64, 48, 200, 60, 200), 64, 48).Suspect);     // pink / magenta
        Assert.True(CameraFrameMath.CheckColour(Solid(64, 48, 200, 90, 80), 64, 48).Suspect);      // mostly blue
        Assert.True(CameraFrameMath.CheckColour(Solid(64, 48, 40, 50, 200), 64, 48).Suspect);      // mostly red
        Assert.Contains("suspect", CameraFrameMath.CheckColour(Solid(64, 48, 60, 200, 70), 64, 48).Describe());
    }

    [Fact]
    public void BlackAndWhitePicturesAreSuspectAndGreyIsNot()
    {
        Assert.True(CameraFrameMath.CheckColour(Solid(32, 32, 0, 0, 0), 32, 32).Suspect);
        Assert.True(CameraFrameMath.CheckColour(Solid(32, 32, 255, 255, 255), 32, 32).Suspect);
        Assert.False(CameraFrameMath.CheckColour(Solid(32, 32, 128, 128, 128), 32, 32).Suspect);
        Assert.True(CameraFrameMath.CheckColour(Array.Empty<byte>(), 0, 0).Suspect);
    }

    [Fact]
    public void YuvReadAsBgraIsCaughtButTheRealConversionIsNot()
    {
        // A grey-ish NV12 picture (Y 120, U and V 128) is neutral when converted; its raw bytes read as BGRA are not a plausible picture.
        const int w = 64, h = 48;
        var nv12 = new byte[w * h * 3 / 2];
        Array.Fill(nv12, (byte)120, 0, w * h);
        Array.Fill(nv12, (byte)128, w * h, w * h / 2);
        var good = new byte[w * h * 4];
        CameraFrameMath.Nv12ToBgra(nv12, w, h, w, w * h, w, good, false);
        Assert.False(CameraFrameMath.CheckColour(good, w, h).Suspect);
        // The same picture with a green cast (U and V both low) is what the wrong reading looks like.
        Array.Fill(nv12, (byte)16, w * h, w * h / 2);
        CameraFrameMath.Nv12ToBgra(nv12, w, h, w, w * h, w, good, false);
        Assert.True(CameraFrameMath.CheckColour(good, w, h).Suspect);
    }

    [Fact]
    public void Nv12SizeWithStridesCountsPaddingOnBothPlanes()
    {
        Assert.Equal(1280L * 720 + 1280L * 360, CameraFrameMath.Nv12BytesWithStrides(720, 1280, 1280));
        Assert.Equal(1344L * 720 + 1344L * 360, CameraFrameMath.Nv12BytesWithStrides(720, 1344, 1344));
        Assert.Equal(4L * 3 + 4L * 2, CameraFrameMath.Nv12BytesWithStrides(3, 4, 4));
    }

    /// <summary>A smooth NV12 scene (warm gradient: brightness rises left to right and top to bottom, blue difference falls and red difference rises across) with the colour plane at <paramref name="uvOffset"/>.</summary>
    private static byte[] Nv12Scene(int w, int h, int yStride, int uvOffset, int uvStride, int total)
    {
        var a = new byte[total];
        for (var y = 0; y < h; y++)
            for (var x = 0; x < w; x++) a[y * yStride + x] = (byte)(50 + x * 120 / w + y * 60 / h);
        for (var y = 0; y < h / 2; y++)
            for (var x = 0; x < w; x += 2)
            {
                a[uvOffset + y * uvStride + x] = (byte)(150 - x * 40 / w);
                a[uvOffset + y * uvStride + x + 1] = (byte)(110 + x * 40 / w + y * 20 / (h / 2));
            }
        return a;
    }

    [Fact]
    public void AFullFrameDescribedAsASmallerPictureIsReadAsTheFullFrame()
    {
        // The camera sends 1920x1080 NV12 (3110400 bytes, row length 1920) but Windows describes 1280x720 with the colour plane where a 720-row frame would put it.
        var frame = Nv12Scene(1920, 1080, 1920, 1920 * 1080, 1920, 1920 * 1080 * 3 / 2);
        var scores = CameraFrameMath.ScoreNv12(frame, 1280, 720, 1920, 1920 * 720, 1920);
        Assert.Equal("C", scores[0].Candidate.Name);
        Assert.Equal((1920, 1080), (scores[0].Candidate.Width, scores[0].Candidate.Height));
        Assert.False(scores[0].Colour.Suspect);
        Assert.InRange(scores[0].MeanU, 100, 160); Assert.InRange(scores[0].MeanV, 100, 160);
        Assert.Contains(scores, sc => sc.Candidate.Name == "A" && sc.Score > scores[0].Score + 0.5);
    }

    [Fact]
    public void ACorrectlyDescribedFrameKeepsItsDescription()
    {
        const int w = 1280, h = 720;
        var frame = Nv12Scene(w, h, w, w * h, w, w * h * 3 / 2);
        var scores = CameraFrameMath.ScoreNv12(frame, w, h, w, w * h, w);
        Assert.Equal("A", scores[0].Candidate.Name);
        Assert.False(scores[0].Colour.Suspect);
        // A frame with row padding (1344 bytes a row, colour plane after 768 rows) is also read as described.
        var padded = Nv12Scene(w, h, 1344, 1344 * 768, 1344, 1344 * 768 * 3 / 2);
        Assert.Equal("A", CameraFrameMath.ScoreNv12(padded, w, h, 1344, 1344 * 768, 1344)[0].Candidate.Name);
    }

    [Fact]
    public void ATightlyPackedFrameWithAWrongDescriptionIsReadPacked()
    {
        const int w = 1280, h = 720;
        var frame = Nv12Scene(w, h, w, w * h, w, w * h * 3 / 2);
        var scores = CameraFrameMath.ScoreNv12(frame, w, h, 2560, 2560 * 720, 2560);
        Assert.Equal("B", scores[0].Candidate.Name);
        Assert.False(scores[0].Colour.Suspect);
    }

    [Fact]
    public void CandidatesNeverReadPastTheBuffer()
    {
        foreach (var c in CameraFrameMath.Nv12Candidates(1280, 720, 1920, 1920 * 720, 1920, 3110400))
            Assert.True(c.Consumed <= 3110400, c.Name);
        Assert.Empty(CameraFrameMath.Nv12Candidates(1280, 720, 1920, 1920 * 720, 1920, 1000));
    }
}
