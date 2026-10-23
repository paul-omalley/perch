using Perch.Logitech.Core;
using Xunit;

namespace Perch.Logitech.Tests;

/// <summary>Typing a DPI: the same cases as the Mac app's DPISnapTests.</summary>
public class DpiSnapTests
{
    private static readonly int[] Hundreds = Enumerable.Range(1, 80).Select(i => i * 100).ToArray();      // 100 to 8000
    private static readonly int[] Logitech = { 200, 400, 800, 1000, 1600, 3200, 4000 };

    [Fact]
    public void AnExactValueIsTaken()
    {
        var s = DpiList.Snap("1600", Hundreds);
        Assert.Equal(1600, s?.Value);
        Assert.True(s?.Exact);
    }

    [Fact]
    public void AValueBetweenStepsSnapsToTheNearest()
    {
        var s = DpiList.Snap("1650", Logitech);
        Assert.Equal(1600, s?.Value);
        Assert.False(s?.Exact);
        var between = DpiList.Snap("2500", Logitech)?.Value;
        Assert.True(between == 3200 || between == 1600);
        Assert.Equal(1200, DpiList.Snap("1234", Hundreds)?.Value);
    }

    [Fact]
    public void OutOfRangeGoesToTheEnds()
    {
        Assert.Equal(8000, DpiList.Snap("99999", Hundreds)?.Value);
        Assert.Equal(100, DpiList.Snap("5", Hundreds)?.Value);
    }

    [Fact]
    public void UnitsAndSeparatorsAreIgnored()
    {
        Assert.Equal(1600, DpiList.Snap("1,600", Hundreds)?.Value);
        Assert.Equal(800, DpiList.Snap("800 dpi", Hundreds)?.Value);
    }

    [Fact]
    public void NoNumberOrNoListIsNothing()
    {
        Assert.Null(DpiList.Snap("fast", Hundreds));
        Assert.Null(DpiList.Snap("", Hundreds));
        Assert.Null(DpiList.Snap(null, Hundreds));
        Assert.Null(DpiList.Snap("800", Array.Empty<int>()));
    }

    [Fact]
    public void ATieGoesToTheLowerValue()
    {
        Assert.Equal(1000, DpiList.Snap("1300", new[] { 1000, 1600 })?.Value);        // exactly halfway: the first one in the list
    }
}
