using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class ScrollModeTests
{
    private static ScrollModeController Make(Action<ScrollSettings>? tweak = null)
    {
        var s = new ScrollSettings { Speed = 1, LockAxis = false };
        tweak?.Invoke(s);
        var c = new ScrollModeController();
        c.Configure(s);
        return c;
    }

    [Fact]
    public void OffMeansNothingIsSent()
    {
        var c = Make();
        c.Motion.AddRaw(5, 5, 0);
        Assert.True(c.Tick(0.01).IsZero);
    }

    [Fact]
    public void BallMovementBecomesWheelUnitsTwoPerPixel()
    {
        var c = Make();
        c.SetActive(true, held: true, 0);
        c.Motion.AddRaw(3, -5, 0.01);
        var u = c.Tick(0.02);
        Assert.Equal(6, u.Horizontal);
        Assert.Equal(-10, u.Vertical);
        Assert.True(c.Tick(0.03).IsZero);        // drained
    }

    [Fact]
    public void SlowRollingStillScrollsInSmallSteps()
    {
        var c = Make(s => s.Speed = 0.35);
        c.SetActive(true, true, 0);
        var total = 0;
        for (var i = 0; i < 100; i++) { c.Motion.AddRaw(0, 1, i * 0.01); total += c.Tick(i * 0.01 + 0.005).Vertical; }
        Assert.InRange(total, 68, 72);           // 100 counts x 0.35 px x 2 units
    }

    [Fact]
    public void SwitchingOffDropsAnythingQueued()
    {
        var c = Make();
        c.SetActive(true, true, 0);
        c.Motion.AddRaw(9, 9, 0.01);
        c.SetActive(false, false, 0.02);
        c.SetActive(true, true, 0.03);
        Assert.True(c.Tick(0.04).IsZero);
    }

    [Fact]
    public void TheHookDeltasAreUsedOnlyWhenRawCountsAreNotFlowing()
    {
        var m = new MotionMerger();
        m.AddHook(4, 0);
        Assert.Equal((4.0, 0.0), m.Drain(1.0));            // no raw counts at all: the hook's movement is used
        m.AddRaw(2, 0, 2.0); m.AddHook(4, 0);
        Assert.Equal((2.0, 0.0), m.Drain(2.01));           // raw counts present: the hook's are ignored, nothing counted twice
        m.AddHook(4, 0);
        Assert.Equal((0.0, 0.0), m.Drain(2.05));           // raw still fresh but quiet: the hook's are ignored
        m.AddHook(4, 0);
        Assert.Equal((4.0, 0.0), m.Drain(5.0));            // raw has stopped for good: the hook takes over again
    }

    [Fact]
    public void AHeldScrollModeWhoseBallHasBeenStillForThirtySecondsEnds()
    {
        var c = Make();
        c.SetActive(true, held: true, 0);
        Assert.False(c.IdleExpired(20));
        Assert.True(c.IdleExpired(31));
    }

    [Fact]
    public void AToggledScrollModeGetsMoreTimeButNotForever()
    {
        var c = Make();
        c.SetActive(true, held: false, 0);
        Assert.False(c.IdleExpired(60));
        Assert.True(c.IdleExpired(121));
    }

    [Fact]
    public void MovementKeepsItAlive()
    {
        var c = Make();
        c.SetActive(true, held: true, 0);
        for (var t = 5.0; t < 100; t += 5) { c.Motion.AddRaw(1, 1, t); c.Tick(t); }
        Assert.False(c.IdleExpired(100));
    }

    [Fact]
    public void AnInactiveScrollModeNeverReportsIdle()
    {
        Assert.False(Make().IdleExpired(1000));
    }
}
