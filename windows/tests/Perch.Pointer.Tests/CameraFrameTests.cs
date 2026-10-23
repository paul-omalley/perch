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
}
