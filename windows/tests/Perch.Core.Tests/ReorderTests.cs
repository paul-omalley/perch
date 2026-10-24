using Perch.Core.Design;
using Xunit;

namespace Perch.Core.Tests;

/// <summary>The Mac's ReorderTests, case for case. The last Mac case (a whole drag against HomeSettings.Move) is in Perch.Pointer.Tests (HomeTests).</summary>
public class ReorderTests
{
    // Five rows 40 tall with 8 between them: tops at 0, 48, 96, 144, 192.
    private static readonly double[] H = { 40, 40, 40, 40, 40 };
    private const double Gap = 8;

    [Fact]
    public void OriginsAndTotal()
    {
        Assert.Equal(new double[] { 0, 48, 96, 144, 192 }, ReorderMath.Origins(H, Gap));
        Assert.Equal(232, ReorderMath.TotalHeight(H, Gap));
        Assert.Equal(0, ReorderMath.TotalHeight(Array.Empty<double>(), Gap));
    }

    [Fact]
    public void ADragThatHasNotCrossedAMiddleStaysPut()
    {
        Assert.Equal(2, ReorderMath.TargetIndex(2, 0, H, Gap));
        Assert.Equal(2, ReorderMath.TargetIndex(2, 20, H, Gap));
        Assert.Equal(2, ReorderMath.TargetIndex(2, -20, H, Gap));
    }

    [Fact]
    public void CrossingTheMiddleOfTheNeighbourMovesTheSlot()
    {
        // Row 2's middle is at 116; the row below has its middle at 164. 48 down puts it exactly there, which is not yet past it.
        Assert.Equal(2, ReorderMath.TargetIndex(2, 47, H, Gap));
        Assert.Equal(3, ReorderMath.TargetIndex(2, 49, H, Gap));
        Assert.Equal(1, ReorderMath.TargetIndex(2, -49, H, Gap));
        Assert.Equal(4, ReorderMath.TargetIndex(2, 500, H, Gap));
        Assert.Equal(0, ReorderMath.TargetIndex(2, -500, H, Gap));
    }

    [Fact]
    public void RowsOfDifferentHeights()
    {
        var tall = new double[] { 30, 100, 30 };
        // The first row dragged past the middle of the tall one (30 + gap + 50 = 88 from the top, minus its own middle 15).
        Assert.Equal(0, ReorderMath.TargetIndex(0, 70, tall, Gap));
        Assert.Equal(1, ReorderMath.TargetIndex(0, 80, tall, Gap));
        Assert.Equal(2, ReorderMath.TargetIndex(0, 200, tall, Gap));
    }

    [Fact]
    public void OthersMakeRoomForTheDraggedRow()
    {
        // Row 1 hovering over slot 3: rows 2 and 3 move up by one row and a gap; the rest do not move.
        const double room = 48.0;
        Assert.Equal(0, ReorderMath.Shift(0, 1, 3, H, Gap));
        Assert.Equal(0, ReorderMath.Shift(1, 1, 3, H, Gap));
        Assert.Equal(-room, ReorderMath.Shift(2, 1, 3, H, Gap));
        Assert.Equal(-room, ReorderMath.Shift(3, 1, 3, H, Gap));
        Assert.Equal(0, ReorderMath.Shift(4, 1, 3, H, Gap));
        // And upward: row 3 over slot 1 pushes rows 1 and 2 down.
        Assert.Equal(room, ReorderMath.Shift(1, 3, 1, H, Gap));
        Assert.Equal(room, ReorderMath.Shift(2, 3, 1, H, Gap));
        Assert.Equal(0, ReorderMath.Shift(0, 3, 1, H, Gap));
        Assert.Equal(0, ReorderMath.Shift(4, 3, 1, H, Gap));
    }

    [Fact]
    public void NoGapOpensWhenItHasNotMoved()
    {
        for (var i = 0; i < H.Length; i++) Assert.Equal(0, ReorderMath.Shift(i, 2, 2, H, Gap));
    }

    [Fact]
    public void TheGapAndTheSettlePlaceAgree()
    {
        // Whatever the heights, the rows that moved out of the way and the row that settled into the gap together fill the same space.
        var mixed = new double[] { 30, 70, 40, 55, 20 };
        var indices = Enumerable.Range(0, mixed.Length).ToList();
        for (var from = 0; from < mixed.Length; from++)
        {
            for (var target = 0; target < mixed.Length; target++)
            {
                var settle = ReorderMath.SettleOffset(from, target, mixed, Gap);
                var moved = indices.Select(i => ReorderMath.Shift(i, from, target, mixed, Gap)).ToArray();
                // After the drop the dragged row's top is origin(from) + settle, and equals the top the new order gives that slot.
                var order = ReorderMath.Moved(indices, from, target);
                var newHeights = order.Select(i => mixed[i]).ToArray();
                var newTops = ReorderMath.Origins(newHeights, Gap);
                var oldTops = ReorderMath.Origins(mixed, Gap);
                Assert.True(Math.Abs(oldTops[from] + settle - newTops[target]) < 1e-9);
                // Every other row's resting top in the new order is where its shift put it.
                for (var slot = 0; slot < order.Count; slot++)
                {
                    var original = order[slot];
                    if (original == from) continue;
                    Assert.True(Math.Abs(oldTops[original] + moved[original] - newTops[slot]) < 1e-9, $"row {original} of {from}->{target}");
                }
            }
        }
    }

    [Fact]
    public void SettleOffsetIsTheDistanceToTheSlot()
    {
        Assert.Equal(96, ReorderMath.SettleOffset(1, 3, H, Gap));
        Assert.Equal(-96, ReorderMath.SettleOffset(3, 1, H, Gap));
        Assert.Equal(0, ReorderMath.SettleOffset(2, 2, H, Gap));
        Assert.Equal(0, ReorderMath.SettleOffset(9, 1, H, Gap));
    }

    [Fact]
    public void TheDraggedRowCannotLeaveTheList()
    {
        Assert.Equal(-96, ReorderMath.Clamped(-999, 2, H, Gap));
        Assert.Equal(96, ReorderMath.Clamped(999, 2, H, Gap));
        Assert.Equal(30, ReorderMath.Clamped(30, 2, H, Gap));
        Assert.Equal(0, ReorderMath.Clamped(5, 7, H, Gap));
    }

    [Fact]
    public void MovedAndStepBehaveLikeAListMove()
    {
        Assert.Equal(new[] { "b", "c", "a", "d" }, ReorderMath.Moved(new[] { "a", "b", "c", "d" }, 0, 2));
        Assert.Equal(new[] { "a", "d", "b", "c" }, ReorderMath.Moved(new[] { "a", "b", "c", "d" }, 3, 1));
        Assert.Equal(new[] { "a", "b" }, ReorderMath.Moved(new[] { "a", "b" }, 1, 1));
        Assert.Equal(new[] { "a", "b" }, ReorderMath.Moved(new[] { "a", "b" }, 5, 0));
        Assert.Null(ReorderMath.Step(0, -1, 3));
        Assert.Null(ReorderMath.Step(2, 1, 3));
        Assert.Equal(2, ReorderMath.Step(1, 1, 3));
        Assert.Equal(0, ReorderMath.Step(1, -1, 3));
        Assert.Null(ReorderMath.Step(1, 0, 3));
    }

    [Fact]
    public void ADropLeavesTheRowWhereTheHandLeftIt()
    {
        // The hand let go 70 down; the slot is 96 down. After the list is rearranged the row is drawn 26 above its new place and eases down.
        Assert.Equal(-26, ReorderMath.CarryOver(70, 96));
        Assert.Equal(0, ReorderMath.CarryOver(96, 96));
    }

    [Fact]
    public void TheAnnouncementSaysWhereItWent()
    {
        Assert.Equal("Moved Coding to position 2 of 5", ReorderMath.Announcement("Coding", 1, 5));
    }
}
