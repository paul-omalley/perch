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
}
