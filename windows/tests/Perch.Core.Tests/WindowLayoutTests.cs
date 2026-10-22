using Perch.Core.Actions;
using Xunit;

namespace Perch.Core.Tests;

/// <summary>The same cases as the Mac's WindowLayoutTests and WindowThirdsTests, with the same expectations.</summary>
public class WindowLayoutTests
{
    [Fact]
    public void GeometricLayoutsStayWithinOffsetDisplay()
    {
        var area = new LayoutRect(-3440, 25, 3440, 1375);
        var current = new LayoutRect(-3200, 125, 1000, 700);
        foreach (var layout in Enum.GetValues<WindowLayout>())
        {
            if (WindowLayouts.Target(layout, area, current) is not { } rect) continue;
            Assert.True(rect.Width > 0 && rect.Height > 0, layout.ToString());
            Assert.True(rect.MinX >= area.MinX - 0.001 && rect.MaxX <= area.MaxX + 0.001, layout.ToString());
            Assert.True(rect.MinY >= area.MinY - 0.001 && rect.MaxY <= area.MaxY + 0.001, layout.ToString());
        }
    }

    [Fact]
    public void AlmostMaximiseIsCentredWithTwoPointFivePercentMargins()
    {
        var area = new LayoutRect(100, -900, 3000, 1200);
        Assert.Equal(new LayoutRect(175, -870, 2850, 1140), WindowLayouts.Target(WindowLayout.AlmostMaximise, area, default));
        Assert.Equal(area, WindowLayouts.Target(WindowLayout.Maximise, area, default));
    }

    [Fact]
    public void ThirdsAndQuartersHaveExpectedSizes()
    {
        var area = new LayoutRect(0, 0, 3000, 1200);
        Assert.Equal(new LayoutRect(0, 0, 1000, 1200), WindowLayouts.Target(WindowLayout.FirstThird, area, default));
        Assert.Equal(new LayoutRect(1000, 0, 2000, 1200), WindowLayouts.Target(WindowLayout.LastTwoThirds, area, default));
        Assert.Equal(new LayoutRect(500, 0, 2000, 1200), WindowLayouts.Target(WindowLayout.CentreTwoThirds, area, default));
        Assert.Equal(new LayoutRect(1500, 600, 1500, 600), WindowLayouts.Target(WindowLayout.BottomRight, area, default));
    }

    [Fact]
    public void HeightOnlyAndNudgesPreserveSizeWherePossible()
    {
        var area = new LayoutRect(0, 25, 3000, 1200);
        var current = new LayoutRect(500, 125, 800, 600);
        Assert.Equal(new LayoutRect(500, 25, 800, 1200), WindowLayouts.Target(WindowLayout.MaximiseHeight, area, current));
        Assert.Equal(current.OffsetBy(150, 0), WindowLayouts.Target(WindowLayout.MoveRight, area, current));
        Assert.Equal(current.MidX, WindowLayouts.Target(WindowLayout.MakeLarger, area, current)!.Value.MidX);
    }

    [Fact]
    public void ExpandedActionsHaveWindowsAnswers()
    {
        foreach (var id in new[] { "firstThird", "centreThird", "lastThird", "firstTwoThirds", "centreTwoThirds", "lastTwoThirds", "almostMaximise", "maximiseHeight", "restoreWindow", "makeSmaller", "makeLarger", "previousDisplay", "topLeft", "bottomRight" })
        {
            Assert.True(WindowLayouts.ByActionId.ContainsKey(id), id);
            Assert.True(WindowsTable.Map.TryGetValue(id, out var w) && w is WinAction.Helper, id);
        }
    }

    [Fact]
    public void ThirdsFillUsableDisplayWithoutGapOrOverlap()
    {
        foreach (var area in new[] { new LayoutRect(0, 25, 3440, 1375), new LayoutRect(-2560, -120, 2559, 1400) })
        {
            var first = WindowLayouts.FirstTwoThirds(area);
            var last = WindowLayouts.LastThird(area);
            Assert.Equal(area.MinX, first.MinX);
            Assert.Equal(first.MaxX, last.MinX);
            Assert.True(Math.Abs(last.MaxX - area.MaxX) < 0.0001);
            Assert.True(first.MinY == area.MinY && last.MinY == area.MinY);
            Assert.True(first.Height == area.Height && last.Height == area.Height);
            Assert.True(Math.Abs(first.Width - 2 * last.Width) < 0.0001);
        }
    }

    [Fact]
    public void EveryNewLayoutIdIsInTheMacCatalogue()
    {
        foreach (var id in WindowLayouts.ByActionId.Keys) Assert.NotNull(Perch.Core.Catalog.ActionCatalog.Entry(id));
    }

    [Fact]
    public void DisplayMovesKeepThePlaceAndShare()
    {
        var from = new LayoutRect(0, 0, 2000, 1000);
        var to = new LayoutRect(2000, 0, 1000, 500);
        var moved = WindowLayouts.MoveToArea(new LayoutRect(500, 250, 1000, 500), from, to);
        Assert.Equal(new LayoutRect(2250, 125, 500, 250), moved);
    }

    [Fact]
    public void InvisibleResizeBordersAreCompensated()
    {
        // A window whose outer frame is 7 px wider each side and 7 px taller at the bottom than what you see.
        var outer = new LayoutRect(93, 100, 814, 607);
        var visible = new LayoutRect(100, 100, 800, 600);
        var wanted = new LayoutRect(0, 0, 1000, 500);
        Assert.Equal(new LayoutRect(-7, 0, 1014, 507), WindowLayouts.OuterFor(wanted, outer, visible));
    }

    [Fact]
    public void NextAndPreviousDisplayWrapRound()
    {
        Assert.Equal(1, WindowLayouts.NextDisplayIndex(0, 3, true));
        Assert.Equal(0, WindowLayouts.NextDisplayIndex(2, 3, true));
        Assert.Equal(2, WindowLayouts.NextDisplayIndex(0, 3, false));
        Assert.Equal(0, WindowLayouts.NextDisplayIndex(1, 2, false));
    }

    [Fact]
    public void ApproximatelyEqualAllowsTwoPixels()
    {
        var a = new LayoutRect(10, 10, 100, 100);
        Assert.True(WindowLayouts.ApproximatelyEqual(a, new LayoutRect(11, 9, 101, 100)));
        Assert.False(WindowLayouts.ApproximatelyEqual(a, new LayoutRect(13, 10, 100, 100)));
    }
}
