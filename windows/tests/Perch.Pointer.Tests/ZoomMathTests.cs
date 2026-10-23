using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The still zoom's maths: the point under the pointer stays under it, the picture always covers the display, levels step and stop.</summary>
public class ZoomMathTests
{
    private const double W = 1920, H = 1080;

    [Theory]
    [InlineData(0, 0)]
    [InlineData(960, 540)]
    [InlineData(1919, 1079)]
    [InlineData(1500, 300)]
    [InlineData(37, 900)]
    public void ThePointUnderThePointerIsItsOwnScreenPointAtEveryLevel(double x, double y)
    {
        var p = new PointD(x, y);
        foreach (var level in new[] { 1.25, 2, 3.5, 8 })
        {
            var under = ZoomView.ForPointer(W, H, level, p).ToPicture(p);
            Assert.Equal(x, under.X, 6);
            Assert.Equal(y, under.Y, 6);
        }
    }

    [Fact]
    public void ZoomingAroundThePointerKeepsThePointUnderIt()
    {
        var p = new PointD(1500, 300);
        var a = ZoomView.ForPointer(W, H, 2, p);
        var b = a.Stepped(4, p);
        Assert.Equal(3, b.Level);
        Assert.Equal(a.ToPicture(p).X, b.ToPicture(p).X, 6);
        Assert.Equal(a.ToPicture(p).Y, b.ToPicture(p).Y, 6);
    }

    [Fact]
    public void AnchoredZoomOnAFreeViewKeepsThePointToo()
    {
        var free = new ZoomView(W, H, 2, 300, 200);
        var anchor = new PointD(700, 400);
        var before = free.ToPicture(anchor);
        var after = free.WithLevel(4, anchor);
        Assert.Equal(before.X, after.ToPicture(anchor).X, 6);
        Assert.Equal(before.Y, after.ToPicture(anchor).Y, 6);
    }

    [Fact]
    public void NearAnEdgeTheViewIsHeldSoThePictureStillCoversTheDisplay()
    {
        var view = new ZoomView(W, H, 2, 900, 500).WithLevel(2, new PointD(1900, 1070)).WithLevel(8, new PointD(1919, 1079));
        Assert.True(view.OriginX >= 0 && view.OriginY >= 0);
        Assert.True(view.OriginX + view.ViewWidth <= W + 1e-9);
        Assert.True(view.OriginY + view.ViewHeight <= H + 1e-9);
    }

    [Fact]
    public void ClampedPullsAnOriginBackInsideThePicture()
    {
        var c = new ZoomView(W, H, 2, -50, 99999).Clamped();
        Assert.Equal(0, c.OriginX);
        Assert.Equal(H - H / 2, c.OriginY);
        Assert.Equal(new ZoomView(W, H, 1, 0, 0), new ZoomView(W, H, 1, 123, 456).Clamped());       // at 1x the whole picture shows
        var nan = new ZoomView(W, H, double.NaN, double.NaN, double.NaN).Clamped();
        Assert.Equal(1, nan.Level);
        Assert.Equal(0, nan.OriginX);
    }

    [Fact]
    public void PanningFollowsThePointerFromEdgeToEdge()
    {
        var left = ZoomView.ForPointer(W, H, 4, new PointD(0, 0));
        var right = ZoomView.ForPointer(W, H, 4, new PointD(W, H));
        Assert.Equal(0, left.OriginX);
        Assert.Equal(W - W / 4, right.OriginX, 6);
        Assert.Equal(H - H / 4, right.OriginY, 6);
        var mid = left.PannedTo(new PointD(W / 2, H / 2));
        Assert.Equal((W - W / 4) / 2, mid.OriginX, 6);
        Assert.Equal(4, mid.Level);
        Assert.Equal(new RectD(mid.OriginX, mid.OriginY, W / 4, H / 4), mid.Visible);
    }

    [Fact]
    public void ToDisplayIsTheInverseOfToPicture()
    {
        var v = ZoomView.ForPointer(W, H, 2.5, new PointD(400, 700));
        var p = new PointD(1234, 567);
        var round = v.ToDisplay(v.ToPicture(p));
        Assert.Equal(p.X, round.X, 6);
        Assert.Equal(p.Y, round.Y, 6);
    }

    [Fact]
    public void LevelsStepByAQuarterAndStopAtTheLimits()
    {
        Assert.Equal(2.25, ZoomView.StepLevel(2, 1));
        Assert.Equal(1.75, ZoomView.StepLevel(2, -1));
        Assert.Equal(3, ZoomView.StepLevel(2, 4));
        Assert.Equal(1, ZoomView.StepLevel(1, -1));
        Assert.Equal(1, ZoomView.StepLevel(1.2, -5));
        Assert.Equal(8, ZoomView.StepLevel(8, 1));
        Assert.Equal(8, ZoomView.StepLevel(7.9, 3));
        Assert.Equal(1, ZoomView.ClampLevel(double.NaN));
        Assert.Equal(1, ZoomView.ClampLevel(-4));
        Assert.Equal(8, ZoomView.ClampLevel(100));
    }

    [Theory]
    [InlineData(120, 1)]
    [InlineData(240, 2)]
    [InlineData(-120, -1)]
    [InlineData(-360, -3)]
    [InlineData(30, 1)]                // a small turn of a smooth wheel is still a notch
    [InlineData(-30, -1)]
    [InlineData(0, 0)]
    public void WheelTurnsBecomeWholeNotches(int delta, int notches) => Assert.Equal(notches, ZoomView.NotchesFromWheel(delta));

    [Fact]
    public void TheZoomStartsAtTheSettingAndStepsFromThere()
    {
        var level = ZoomView.ClampLevel(new ZoomToolsSettings { ZoomStartLevel = 3 }.Clamped().ZoomStartLevel);
        Assert.Equal(3, level);
        Assert.Equal(3.25, ZoomView.StepLevel(level, 1));
    }

    [Fact]
    public void TheEaseGlidesAndLandsOnTheTarget()
    {
        var a = ZoomAnimation.Begin(1, 3, 10, animate: true);
        Assert.False(a.Done(10.01));
        Assert.Equal(1, a.Value(10), 6);
        var mid = a.Value(10 + ZoomAnimation.DefaultDuration / 2);
        Assert.InRange(mid, 1.5, 3);                          // ease-out: past halfway at half the time
        Assert.Equal(3, a.Value(10 + ZoomAnimation.DefaultDuration), 6);
        Assert.True(a.Done(11));
        Assert.Equal(3, a.Value(99));
        Assert.True(Enumerable.Range(0, 20).Select(i => a.Value(10 + i * 0.01)).Zip(Enumerable.Range(1, 19).Select(i => a.Value(10 + i * 0.01)), (x, y) => y >= x).All(ok => ok));
    }

    [Fact]
    public void WithAnimationOffTheLevelJumps()
    {
        var a = ZoomAnimation.Begin(1, 3, 0, animate: false);
        Assert.True(a.Done(0));
        Assert.Equal(3, a.Value(0));
        Assert.True(ZoomAnimation.Begin(2, 2, 0, animate: true).Done(0));
    }
}
