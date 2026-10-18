using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class SlowPointerTests
{
    private static readonly IReadOnlyList<RectD> Screen = new[] { new RectD(0, 0, 3000, 2000) };

    /// <summary>
    /// A pretend system: the real cursor sits where we last put it, and each hardware move is reported as the cursor plus whole
    /// pixels, as the hook reports it. Returns where the cursor ends up.
    /// </summary>
    private sealed class Rig
    {
        public readonly SlowPointer Slow = new();
        public int CursorX, CursorY;
        public Rig(int x, int y) { CursorX = x; CursorY = y; Slow.Begin(new PointD(x, y)); }

        public SlowResult Move(int dx, int dy, double factor)
        {
            var r = Slow.Apply(CursorX + dx, CursorY + dy, CursorX, CursorY, factor, Screen);
            CursorX = r.X; CursorY = r.Y;       // SetCursorPos
            return r;
        }
    }

    [Fact]
    public void ScalesMovementExactlyWithNoDeadZone()
    {
        var rig = new Rig(1000, 500);
        // 1000 events of 1 px: 1000 px of hardware movement at 30 percent is 300 px.
        for (var i = 0; i < 1000; i++) rig.Move(1, 0, 0.3);
        Assert.Equal(1300, rig.CursorX);
        Assert.Equal(500, rig.CursorY);
    }

    [Fact]
    public void SingleSmallStepsStillMoveThePointerEventually()
    {
        // A 1 px step at 30 percent rounds to nothing on its own; the fraction is carried so the pointer is never stuck.
        var rig = new Rig(1000, 500);
        for (var i = 0; i < 10; i++) rig.Move(1, 0, 0.3);
        Assert.Equal(1003, rig.CursorX);
    }

    [Fact]
    public void RoundingEachMoveAloneWouldLoseTheMovement()
    {
        var lost = Enumerable.Range(0, 1000).Sum(_ => (int)Math.Round(1 * 0.3));
        Assert.Equal(0, lost);
    }

    [Fact]
    public void MovingLeftMovesLeftAndRightMovesRight()
    {
        var left = new Rig(1500, 500);
        for (var i = 0; i < 50; i++) left.Move(-2, 0, 0.5);
        Assert.True(left.CursorX < 1500);
        var right = new Rig(1500, 500);
        for (var i = 0; i < 50; i++) right.Move(2, 0, 0.5);
        Assert.True(right.CursorX > 1500);
    }

    [Fact]
    public void BothAxesAreScaled()
    {
        var rig = new Rig(100, 100);
        for (var i = 0; i < 20; i++) rig.Move(2, -4, 0.25);
        Assert.Equal(110, rig.CursorX);
        Assert.Equal(80, rig.CursorY);
        for (var i = 0; i < 100; i++) rig.Move(0, -4, 0.25);
        Assert.True(rig.CursorY >= 0);      // never off the top
    }

    [Fact]
    public void FactorOneFollowsTheOriginalExactly()
    {
        var rig = new Rig(1000, 500);
        for (var i = 0; i < 10; i++) rig.Move(3, 0, 1);
        Assert.Equal(1030, rig.CursorX);
    }

    [Fact]
    public void FactorZeroParksThePointer()
    {
        var rig = new Rig(1000, 500);
        for (var i = 0; i < 10; i++) rig.Move(7, 3, 0);
        Assert.Equal(1000, rig.CursorX);
        Assert.Equal(500, rig.CursorY);
    }

    [Fact]
    public void AnotherDevicesMovementResyncsTheVirtualCursor()
    {
        var rig = new Rig(1000, 500);
        rig.Move(4, 0, 0.5);
        // Something else (a touchpad, a program) moves the real cursor.
        rig.CursorX = 2000; rig.CursorY = 900;
        var next = rig.Move(10, 0, 0.5);
        Assert.True(next.Resynced);
        Assert.Equal(2005, next.X);
        Assert.Equal(900, next.Y);
    }

    [Fact]
    public void WithoutAMoveFromElsewhereItDoesNotResync()
    {
        var rig = new Rig(1000, 500);
        Assert.False(rig.Move(4, 0, 0.5).Resynced);
        Assert.False(rig.Move(4, 0, 0.5).Resynced);
    }

    [Fact]
    public void StaysOnScreen()
    {
        var rig = new Rig(5, 500);
        for (var i = 0; i < 100; i++) rig.Move(-10, 0, 0.5);
        Assert.True(rig.CursorX >= 0);
        var edge = new Rig(2990, 500);
        for (var i = 0; i < 100; i++) edge.Move(10, 0, 0.5);
        Assert.True(edge.CursorX <= 2999);
    }

    [Fact]
    public void CanCrossBetweenScreensThatTouch()
    {
        IReadOnlyList<RectD> two = new[] { new RectD(0, 0, 1920, 1080), new RectD(1920, 0, 1920, 1080) };
        var s = new SlowPointer();
        s.Begin(new PointD(1900, 500));
        var x = 1900;
        for (var i = 0; i < 100; i++) x = s.Apply(x + 2, 500, x, 500, 1.0, two).X;
        Assert.True(x > 1950);
    }

    [Fact]
    public void ThePixelResultFollowsTheRoundedVirtualPosition()
    {
        var rig = new Rig(100, 100);
        var total = 0;
        for (var i = 0; i < 100; i++) { var before = rig.CursorX; rig.Move(1, 0, 0.5); total += rig.CursorX - before; }
        Assert.Equal(50, total);      // 100 px at 50 percent
    }

    [Fact]
    public void EndClearsTheState()
    {
        var s = new SlowPointer();
        s.Begin(new PointD(1, 1));
        s.End();
        Assert.False(s.IsActive);
    }

    [Fact]
    public void AMoveBeforeBeginStartsFromTheCursor()
    {
        var s = new SlowPointer();
        var r = s.Apply(110, 100, 100, 100, 0.5, Screen);
        Assert.Equal(105, r.X);
        Assert.True(s.IsActive);
    }
}
