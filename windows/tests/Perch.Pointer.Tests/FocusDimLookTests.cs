using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>Focus Dim's styles: what each one draws, the blur amount, the fall back to dimming, and the cut around bright windows.</summary>
public class FocusDimLookTests
{
    [Fact]
    public void DimIsTheColourLayerAlone()
    {
        var look = FocusDimLook.For(DimStyle.Dim, 0.55, 20, blurWorks: true);
        Assert.Equal(0.55, look.TintOpacity);
        Assert.False(look.UsesBlur);
    }

    [Fact]
    public void BlurIsTheFrostedLayerWithAWhisperOfColour()
    {
        var look = FocusDimLook.For(DimStyle.Blur, 0.55, 30, blurWorks: true);
        Assert.Equal(FocusDimLook.BlurOnlyTint, look.TintOpacity);
        Assert.True(look.UsesBlur);
        Assert.Equal(1.0, look.BlurOpacity);
    }

    [Fact]
    public void DimAndBlurIsBoth()
    {
        var look = FocusDimLook.For(DimStyle.DimAndBlur, 0.4, 4, blurWorks: true);
        Assert.Equal(0.4, look.TintOpacity);
        Assert.True(look.UsesBlur);
    }

    [Theory]
    [InlineData(DimStyle.Blur)]
    [InlineData(DimStyle.DimAndBlur)]
    public void WhenWindowsWillNotBlurTheLookIsTheDimming(DimStyle style)
    {
        var look = FocusDimLook.For(style, 0.7, 10, blurWorks: false);
        Assert.Equal(0.7, look.TintOpacity);
        Assert.False(look.UsesBlur);
    }

    [Fact]
    public void TheBlurAmountSetsHowMuchOfTheFrostShowsFromAQuarterToAll()
    {
        Assert.Equal(FocusDimLook.LeastBlurShown, FocusDimLook.BlurShown(1), 6);
        Assert.Equal(1.0, FocusDimLook.BlurShown(30), 6);
        Assert.True(FocusDimLook.BlurShown(4) < FocusDimLook.BlurShown(15));
        Assert.Equal(FocusDimLook.BlurShown(1), FocusDimLook.BlurShown(-5));      // held to the range
        Assert.Equal(FocusDimLook.BlurShown(30), FocusDimLook.BlurShown(900));
    }

    [Fact]
    public void OnlyTheBlurStylesNeedTheFrostedLayer()
    {
        Assert.False(FocusDimLook.NeedsBlur(DimStyle.Dim));
        Assert.True(FocusDimLook.NeedsBlur(DimStyle.Blur));
        Assert.True(FocusDimLook.NeedsBlur(DimStyle.DimAndBlur));
    }

    [Fact]
    public void StylesHaveTheMacsTitles()
    {
        Assert.Equal("Dim", DimStyle.Dim.Title());
        Assert.Equal("Blur", DimStyle.Blur.Title());
        Assert.Equal("Dim and blur", DimStyle.DimAndBlur.Title());
    }

    [Fact]
    public void BrightWindowsAreCutInsideTheMonitorsOwnPixels()
    {
        // A second monitor that starts at x = 1920: a window across the seam is clipped to this monitor and moved to its own corner.
        var holes = FocusDimLook.HolesIn(new[] { (1800.0, 100.0, 400.0, 300.0), (2000.5, 50.2, 100.0, 100.0) }, 1920, 0, 1920, 1080);
        Assert.Equal((0, 100, 280, 400), holes[0]);
        Assert.Equal((80, 50, 181, 151), holes[1]);
    }

    [Fact]
    public void WindowsOffTheMonitorOrEmptyAreLeftOut()
    {
        var holes = FocusDimLook.HolesIn(new[] { (0.0, 0.0, 500.0, 500.0), (5000.0, 0.0, 100.0, 100.0), (100.0, 100.0, 0.0, 50.0), (2000.0, 2000.0, 100.0, 100.0) }, 1920, 0, 1920, 1080);
        Assert.Empty(holes);
    }

    [Fact]
    public void AStyleChosenOnTheMacKeepsItsNameInTheFile()
    {
        var s = new DesktopSettings { DimStyle = DimStyle.DimAndBlur, DimBlurRadius = 12 };
        var json = ConfigJson.Serialize(s);
        Assert.Contains("\"dimAndBlur\"", json);
        var back = ConfigJson.Deserialize<DesktopSettings>(json)!;
        Assert.Equal(DimStyle.DimAndBlur, back.DimStyle);
        Assert.Equal(12, back.DimBlurRadius);
        Assert.Equal(30, new DesktopSettings { DimBlurRadius = 99 }.Clamped().DimBlurRadius);
    }

    // ---- the frosted layer as rectangles: the area outside the bright windows

    private static int Area((int Left, int Top, int Right, int Bottom) r) => (r.Right - r.Left) * (r.Bottom - r.Top);

    private static bool Overlap((int Left, int Top, int Right, int Bottom) a, (int Left, int Top, int Right, int Bottom) b) =>
        a.Left < b.Right && b.Left < a.Right && a.Top < b.Bottom && b.Top < a.Bottom;

    [Fact]
    public void NoHolesGivesTheWholeMonitor()
    {
        var rects = FocusDimLook.Complement(new List<(int, int, int, int)>(), 1920, 1080);
        Assert.Equal(new[] { (0, 0, 1920, 1080) }, rects);
    }

    [Fact]
    public void NullHolesMeansNothingIsFrosted()
    {
        Assert.Empty(FocusDimLook.BlurRectsIn(null, 0, 0, 1920, 1080));
    }

    [Fact]
    public void AHoleInTheMiddleGivesFourRectanglesThatTileTheRest()
    {
        var rects = FocusDimLook.Complement(new[] { (100, 200, 300, 400) }, 1000, 600);
        Assert.Equal(4, rects.Count);
        Assert.Contains((0, 0, 1000, 200), rects);        // above
        Assert.Contains((0, 200, 100, 400), rects);       // left
        Assert.Contains((300, 200, 1000, 400), rects);    // right
        Assert.Contains((0, 400, 1000, 600), rects);      // below
        Assert.Equal(1000 * 600 - 200 * 200, rects.Sum(Area));
    }

    [Fact]
    public void AHoleInACornerGivesTwoRectangles()
    {
        var rects = FocusDimLook.Complement(new[] { (0, 0, 300, 200) }, 1000, 600);
        Assert.Equal(2, rects.Count);
        Assert.Equal(1000 * 600 - 300 * 200, rects.Sum(Area));
        Assert.DoesNotContain(rects, r => Overlap(r, (0, 0, 300, 200)));
    }

    [Fact]
    public void AHoleOnAnEdgeGivesThreeRectangles()
    {
        var rects = FocusDimLook.Complement(new[] { (400, 0, 600, 200) }, 1000, 600);   // touching the top edge only
        Assert.Equal(3, rects.Count);
        Assert.Equal(1000 * 600 - 200 * 200, rects.Sum(Area));
        var sides = FocusDimLook.Complement(new[] { (0, 100, 300, 500) }, 1000, 600);   // touching the left edge only
        Assert.Equal(3, sides.Count);
    }

    [Fact]
    public void AHoleThatCoversTheMonitorLeavesNothing()
    {
        Assert.Empty(FocusDimLook.Complement(new[] { (0, 0, 1000, 600) }, 1000, 600));
        Assert.Empty(FocusDimLook.Complement(new[] { (-50, -50, 5000, 5000) }, 1000, 600));
        Assert.Empty(FocusDimLook.Complement(new[] { (0, 0, 500, 600), (500, 0, 1000, 600) }, 1000, 600));   // two halves together
    }

    [Fact]
    public void OverlappingHolesAreOneBrightArea()
    {
        var holes = new[] { (100, 100, 400, 400), (300, 300, 700, 500) };
        var rects = FocusDimLook.Complement(holes, 1000, 600);
        var union = 300 * 300 + 400 * 200 - 100 * 100;
        Assert.Equal(1000 * 600 - union, rects.Sum(Area));
        AssertTilesTheRest(rects, holes, 1000, 600);
    }

    [Fact]
    public void HolesOutsideTheMonitorOrEmptyChangeNothing()
    {
        var rects = FocusDimLook.Complement(new[] { (2000, 0, 2100, 100), (-300, -300, -10, -10), (50, 50, 50, 90), (60, 60, 20, 20) }, 1000, 600);
        Assert.Equal(new[] { (0, 0, 1000, 600) }, rects);
    }

    [Fact]
    public void AHolePartlyOffTheMonitorIsClipped()
    {
        var rects = FocusDimLook.Complement(new[] { (900, 500, 1500, 900) }, 1000, 600);
        Assert.Equal(1000 * 600 - 100 * 100, rects.Sum(Area));
        Assert.DoesNotContain(rects, r => r.Right > 1000 || r.Bottom > 600 || r.Left < 0 || r.Top < 0);
    }

    [Fact]
    public void ABrightWindowOnASecondMonitorIsFoundInThatMonitorsOwnPixels()
    {
        // A window across the seam of a monitor that starts at x = 1920 leaves its right part bright and everything else frosted.
        var rects = FocusDimLook.BlurRectsIn(new[] { (1800.0, 100.0, 400.0, 300.0) }, 1920, 0, 1920, 1080);
        Assert.Equal(1920 * 1080 - 280 * 300, rects.Sum(Area));
        Assert.DoesNotContain(rects, r => Overlap(r, (0, 100, 280, 400)));
    }

    [Fact]
    public void FractionalWindowEdgesAreRoundedOutwardSoNoFrostTouchesTheWindow()
    {
        var rects = FocusDimLook.BlurRectsIn(new[] { (100.4, 50.6, 200.2, 100.3) }, 0, 0, 1000, 600);
        // The window covers x 100.4 to 300.6 and y 50.6 to 150.9, so the bright box is 100..301 by 50..151.
        Assert.DoesNotContain(rects, r => Overlap(r, (100, 50, 301, 151)));
        Assert.Equal(1000 * 600 - 201 * 101, rects.Sum(Area));
    }

    [Fact]
    public void TheHoleMarginKeepsTheFrostAPixelBackFromTheWindow()
    {
        var holes = new[] { (100.0, 100.0, 200.0, 200.0) };
        var plain = FocusDimLook.BlurRectsIn(holes, 0, 0, 1000, 600, margin: 0);
        var padded = FocusDimLook.BlurRectsIn(holes, 0, 0, 1000, 600, margin: 1);
        Assert.Equal(1000 * 600 - 200 * 200, plain.Sum(Area));
        Assert.Equal(1000 * 600 - 202 * 202, padded.Sum(Area));
        Assert.DoesNotContain(padded, r => Overlap(r, (99, 99, 301, 301)));
        Assert.Equal(0, FocusDimLook.BlurHoleMargin);       // off until the acrylic edge is seen to bleed on a PC
    }

    [Fact]
    public void TwoSeparateWindowsKeepTheRectangleCountSmall()
    {
        // A window and the taskbar along the bottom: the band sweep (with equal gaps joined down the screen) keeps this to a handful.
        var rects = FocusDimLook.Complement(new[] { (200, 100, 1200, 900), (0, 1040, 1920, 1080) }, 1920, 1080);
        Assert.True(rects.Count <= 5, "got " + rects.Count);
        AssertTilesTheRest(rects, new[] { (200, 100, 1200, 900), (0, 1040, 1920, 1080) }, 1920, 1080);
    }

    [Fact]
    public void AnythingYouThrowAtItTilesExactlyTheAreaOutsideTheHoles()
    {
        var random = new Random(20261025);
        for (var round = 0; round < 400; round++)
        {
            int width = random.Next(1, 41), height = random.Next(1, 31);
            var holes = new List<(int, int, int, int)>();
            for (var i = random.Next(0, 7); i > 0; i--)
            {
                // Some holes reach outside, some are empty or flipped, to be sure those are ignored.
                int l = random.Next(-10, width + 10), t = random.Next(-10, height + 10);
                holes.Add((l, t, l + random.Next(-3, 25), t + random.Next(-3, 20)));
            }
            var rects = FocusDimLook.Complement(holes, width, height);
            AssertTilesTheRest(rects, holes, width, height);
            Assert.DoesNotContain(rects, r => Area(r) <= 0);
        }
    }

    /// <summary>Every pixel is covered by exactly one box when no hole covers it and by none when one does (so: areas add up, boxes never overlap, none touches a hole).</summary>
    private static void AssertTilesTheRest(List<(int Left, int Top, int Right, int Bottom)> rects, IEnumerable<(int Left, int Top, int Right, int Bottom)> holes, int width, int height)
    {
        var holeList = holes.ToList();
        var covered = new int[width, height];
        foreach (var r in rects)
        {
            Assert.True(r.Left >= 0 && r.Top >= 0 && r.Right <= width && r.Bottom <= height, "a box leaves the monitor: " + r);
            for (var x = r.Left; x < r.Right; x++)
                for (var y = r.Top; y < r.Bottom; y++) covered[x, y]++;
        }
        long union = 0, boxArea = rects.Sum(r => (long)Area(r));
        for (var x = 0; x < width; x++)
            for (var y = 0; y < height; y++)
            {
                var inHole = holeList.Any(h => x >= h.Left && x < h.Right && y >= h.Top && y < h.Bottom);
                if (inHole) union++;
                Assert.Equal(inHole ? 0 : 1, covered[x, y]);
            }
        Assert.Equal((long)width * height - union, boxArea);
    }
}
