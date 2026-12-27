using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class ScreenCoverTests
{
    [Fact]
    public void BoxesStayOnTheDisplayAndBigEnough()
    {
        Assert.Equal(new CoverBox(0.9, 0, 0.1, CoverBox.MinSide), new CoverBox(2, -1, 0.1, 0).Clamped());
        Assert.Equal(new CoverBox(0, 0, 1, 1), new CoverBox(double.NaN, 0, 5, 5).Clamped());
    }

    [Fact]
    public void ADragInAnyDirectionMakesTheSameBox()
    {
        var a = CoverBox.Between(new PointD(0.25, 0.25), new PointD(0.75, 0.5));
        Assert.Equal(a, CoverBox.Between(new PointD(0.75, 0.5), new PointD(0.25, 0.25)));
        Assert.Equal(new CoverBox(0.25, 0.25, 0.5, 0.25), a);
    }

    [Fact]
    public void MovingAndResizingStopAtTheEdges()
    {
        var box = new CoverBox(0.5, 0.5, 0.25, 0.25);
        Assert.Equal(new CoverBox(0.75, 0, 0.25, 0.25), box.MovedBy(1, -1));
        Assert.Equal(new CoverBox(0.5, 0.5, 0.5, CoverBox.MinSide), box.ResizedBy(1, -1));
    }

    [Fact]
    public void LayoutsRoundTripAndFollowARearrangedDisplay()
    {
        var layouts = new CoverLayouts();
        layouts.Set(CoverLayouts.Key(0, 0, 1920, 1080), new[] { new CoverBox(0.25, 0.25, 0.5, 0.5) });
        var again = CoverLayouts.Parse(layouts.ToJson());
        Assert.Single(again.For("1920x1080@0,0"));
        Assert.Single(again.For("1920x1080@-1920,0"));
        Assert.Empty(again.For("2560x1440@0,0"));
        // A second display of the same size does not borrow from the first while it is still there.
        Assert.Empty(again.For("1920x1080@1920,0", new[] { "1920x1080@0,0", "1920x1080@1920,0" }));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("nonsense")]
    [InlineData("[1]")]
    [InlineData("{\"1x1@0,0\":[[1,2],\"x\"]}")]
    public void BadFilesGiveNoBoxes(string? json) => Assert.Empty(CoverLayouts.Parse(json).For("1x1@0,0"));
}
