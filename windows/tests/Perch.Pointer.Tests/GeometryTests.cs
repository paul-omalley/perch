using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class GeometryTests
{
    private static readonly IReadOnlyList<RectD> Two = new[] { new RectD(0, 0, 1920, 1080), new RectD(1920, 0, 2560, 1440) };

    [Fact]
    public void APointInsideAnyScreenIsUnchanged()
    {
        Assert.Equal(new PointD(100, 100), Geometry.Clamp(new PointD(100, 100), Two));
        Assert.Equal(new PointD(3000, 1300), Geometry.Clamp(new PointD(3000, 1300), Two));
    }

    [Fact]
    public void APointOutsideSnapsToTheNearestEdgeStoppingOnePixelShort()
    {
        Assert.Equal(new PointD(0, 0), Geometry.Clamp(new PointD(-50, -50), Two));
        Assert.Equal(new PointD(4479, 1439), Geometry.Clamp(new PointD(9000, 9000), Two));
    }

    [Fact]
    public void AGapBetweenScreensSnapsToTheNearerOne()
    {
        // The first screen is shorter, so below it is a gap at x 100: the nearest screen is the first one.
        var p = Geometry.Clamp(new PointD(100, 1200), Two);
        Assert.Equal(new PointD(100, 1079), p);
    }

    [Fact]
    public void NoScreensLeavesThePointAlone() => Assert.Equal(new PointD(5, 5), Geometry.Clamp(new PointD(5, 5), Array.Empty<RectD>()));

    [Fact]
    public void ARadiusIsAShareOfTheScreenHeight()
    {
        Assert.Equal(216, Geometry.Radius(40, 1080));
        Assert.Equal(540, Geometry.Radius(100, 1080));
    }

    [Fact]
    public void TheFrameContainingAPointFallsBackToTheFirst()
    {
        Assert.Equal(Two[1], Geometry.FrameContaining(new PointD(2000, 10), Two));
        Assert.Equal(Two[0], Geometry.FrameContaining(new PointD(-5, -5), Two));
        Assert.Null(Geometry.FrameContaining(new PointD(0, 0), Array.Empty<RectD>()));
    }

    [Fact]
    public void ACentreIsTheMiddle() => Assert.Equal(new PointD(960, 540), Two[0].Centre);
}

public class EffectSelectionTests
{
    [Fact]
    public void TickingKeepsTheMacsOrder()
    {
        var list = EffectSelection.Toggle(new[] { EffectKind.Magnifier }, EffectKind.Vignette, true);
        Assert.Equal(new[] { EffectKind.Vignette, EffectKind.Magnifier }, list);
    }

    [Fact]
    public void UntickingTheLastEffectKeepsIt()
    {
        var list = EffectSelection.Toggle(new[] { EffectKind.Magnifier }, EffectKind.Magnifier, false);
        Assert.Equal(new[] { EffectKind.Magnifier }, list);      // the page must show it still on
    }

    [Fact]
    public void UntickingOneOfTwoLeavesTheOther()
    {
        Assert.Equal(new[] { EffectKind.Magnifier }, EffectSelection.Toggle(new[] { EffectKind.Vignette, EffectKind.Magnifier }, EffectKind.Vignette, false));
    }
}
