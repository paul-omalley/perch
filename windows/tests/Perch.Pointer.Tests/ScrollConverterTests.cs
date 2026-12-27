using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class ScrollConverterTests
{
    private static ScrollSettings Free() => new() { Speed = 1, Horizontal = true, LockAxis = false };

    [Fact]
    public void OneForOneAtSpeedOne()
    {
        var c = new ScrollConverter();
        var r = c.Convert(3, -5, Free());
        Assert.True(r.Horizontal == 3 && r.Vertical == -5);
    }

    [Fact]
    public void SpeedScalesTheOutput()
    {
        var c = new ScrollConverter();
        var s = Free(); s.Speed = 2;
        var r = c.Convert(3, 4, s);
        Assert.True(r.Horizontal == 6 && r.Vertical == 8);
    }

    [Fact]
    public void SlowRollingStillScrollsViaTheCarriedRemainder()
    {
        var c = new ScrollConverter();
        var s = Free(); s.Speed = 0.5;
        var total = 0;
        for (var i = 0; i < 20; i++) total += c.Convert(0, 1, s).Vertical;
        Assert.Equal(10, total);
    }

    [Fact]
    public void FractionalInputAccumulates()
    {
        var c = new ScrollConverter();
        var total = 0;
        for (var i = 0; i < 100; i++) total += c.Convert(0, 0.1, Free()).Vertical;
        Assert.Equal(10, total);
    }

    [Fact]
    public void AxisLockKeepsOnlyTheDominantAxis()
    {
        var c = new ScrollConverter();
        var s = Free(); s.LockAxis = true;
        var a = c.Convert(1, 6, s);
        Assert.True(a.Horizontal == 0 && a.Vertical == 6);
        var b = c.Convert(7, 2, s);
        Assert.True(b.Horizontal == 0 && b.Vertical == 2);      // the first direction is kept until released
        c.Unlock();
        var after = c.Convert(7, 2, s);
        Assert.True(after.Horizontal == 7 && after.Vertical == 0);
    }

    [Fact]
    public void HorizontalCanBeTurnedOff()
    {
        var c = new ScrollConverter();
        var s = Free(); s.Horizontal = false;
        var r = c.Convert(9, 4, s);
        Assert.True(r.Horizontal == 0 && r.Vertical == 4);
    }

    [Fact]
    public void InversionFlipsEachAxisIndependently()
    {
        var c = new ScrollConverter();
        var s = Free(); s.InvertVertical = true;
        var r = c.Convert(3, 5, s);
        Assert.True(r.Horizontal == 3 && r.Vertical == -5);
        var t = Free(); t.InvertHorizontal = true;
        var d = new ScrollConverter();
        var q = d.Convert(3, 5, t);
        Assert.True(q.Horizontal == -3 && q.Vertical == 5);
    }

    [Fact]
    public void InvertedSlowRollingAlsoDoesNotStall()
    {
        var c = new ScrollConverter();
        var s = Free(); s.Speed = 0.5; s.InvertVertical = true;
        var total = 0;
        for (var i = 0; i < 20; i++) total += c.Convert(0, 1, s).Vertical;
        Assert.Equal(-10, total);
    }

    [Fact]
    public void ResetDropsTheRemainder()
    {
        var c = new ScrollConverter();
        var s = Free(); s.Speed = 0.6;
        c.Convert(0, 1, s);
        c.Reset();
        Assert.Equal(0, c.Convert(0, 1, s).Vertical);
    }
}
