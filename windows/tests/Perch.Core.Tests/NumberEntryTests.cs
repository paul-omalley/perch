using Perch.Core.Devices;
using Xunit;

namespace Perch.Core.Tests;

/// <summary>The number typed beside a slider: read leniently, kept in range, moved to the step. The Mac app has the same cases in Swift.</summary>
public class NumberEntryTests
{
    [Theory]
    [InlineData("95", 95)]
    [InlineData("  95  ", 95)]
    [InlineData("0.5", 0.5)]
    [InlineData(".5", 0.5)]
    [InlineData("5.", 5)]
    [InlineData("-0.25", -0.25)]
    [InlineData("+3", 3)]
    [InlineData("−2", -2)]                  // a real minus sign
    [InlineData("0", 0)]
    [InlineData("-0", 0)]
    public void PlainNumbers(string typed, double expected) => Assert.Equal(expected, NumberEntry.Parse(typed));

    [Theory]
    [InlineData("95%", 95)]
    [InlineData("95 %", 95)]
    [InlineData("1.5 s", 1.5)]
    [InlineData("1.5s", 1.5)]
    [InlineData("1.5 sec", 1.5)]
    [InlineData("2 seconds", 2)]
    [InlineData("500 ms", 500)]
    [InlineData("12 pt", 12)]
    [InlineData("12pt", 12)]
    [InlineData("240 px", 240)]
    [InlineData("3x", 3)]
    [InlineData("3 ×", 3)]
    [InlineData("800 DPI", 800)]
    [InlineData("1600dpi", 1600)]
    [InlineData("20 mm", 20)]
    [InlineData("5 min", 5)]
    [InlineData("20 counts", 20)]
    [InlineData("0.75 X", 0.75)]
    public void UnitsAndPercentSignsAreIgnored(string typed, double expected) => Assert.Equal(expected, NumberEntry.Parse(typed));

    [Theory]
    [InlineData("1,600", 1600)]
    [InlineData("12,500", 12500)]
    [InlineData("1,000,000", 1000000)]
    [InlineData("1,600 DPI", 1600)]
    [InlineData("1 600", 1600)]                  // spaces are dropped, so this is 1600
    [InlineData("1,600.5", 1600.5)]
    [InlineData("1.600,5", 1600.5)]
    [InlineData("1.600.000", 1600000)]
    public void ThousandsSeparatorsAreDropped(string typed, double expected) => Assert.Equal(expected, NumberEntry.Parse(typed));

    [Theory]
    [InlineData("0,5", 0.5)]
    [InlineData("12,5", 12.5)]
    [InlineData("1,5 s", 1.5)]
    [InlineData("3,14", 3.14)]
    [InlineData("1,50", 1.5)]
    [InlineData("0,500", 0.5)]                   // a leading zero is never a thousands group
    [InlineData(",5", 0.5)]
    [InlineData("1600,5", 1600.5)]
    public void ADecimalCommaIsADecimalPoint(string typed, double expected) => Assert.Equal(expected, NumberEntry.Parse(typed));

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("abc")]
    [InlineData("s")]
    [InlineData("%")]
    [InlineData("ms")]
    [InlineData("-")]
    [InlineData(".")]
    [InlineData(",")]
    [InlineData("1.2.3")]
    [InlineData("1,6,00")]
    [InlineData("12abc")]
    [InlineData("abc12")]
    [InlineData("1e5")]
    [InlineData("--5")]
    [InlineData("5 6 x y")]
    [InlineData("Click or Esc")]
    public void EmptyOrNonsenseIsNotANumber(string? typed) => Assert.Null(NumberEntry.Parse(typed));

    [Fact]
    public void AValueInRangeOnTheStepIsTakenAsTyped()
    {
        Assert.Equal((95.0, (string?)null), NumberEntry.Apply(95, 10, 95, 5));
        Assert.Equal((0.5, (string?)null), NumberEntry.Apply(0.5, 0.05, 1.5, 0.05));
        Assert.Equal((10.0, (string?)null), NumberEntry.Apply(10, 10, 95, 5));
    }

    [Fact]
    public void AboveTheTopIsLimitedToTheTop()
    {
        Assert.Equal((95.0, "Limited to 95"), NumberEntry.Apply(100, 10, 95, 5));
        Assert.Equal((95.0, "Limited to 95"), NumberEntry.Apply(1e12, 10, 95, 5));
        Assert.Equal((8.0, "Limited to 8"), NumberEntry.Apply(12, 1.25, 8, 0.25));
    }

    [Fact]
    public void BelowTheBottomIsLimitedToTheBottom()
    {
        Assert.Equal((10.0, "Limited to 10"), NumberEntry.Apply(3, 10, 95, 5));
        Assert.Equal((10.0, "Limited to 10"), NumberEntry.Apply(-50, 10, 95, 5));
        Assert.Equal((0.05, "Limited to 0.05"), NumberEntry.Apply(0, 0.05, 1.5, 0.05));
    }

    [Fact]
    public void ANumberBetweenStepsRoundsToTheNearest()
    {
        Assert.Equal((0.5, "Rounded to 0.5"), NumberEntry.Apply(0.52, 0.05, 1.5, 0.05));
        Assert.Equal((0.5, "Rounded to 0.5"), NumberEntry.Apply(0.4800001, 0.05, 1.5, 0.05));
        Assert.Equal((70.0, "Rounded to 70"), NumberEntry.Apply(72, 10, 95, 5));
        Assert.Equal((75.0, "Rounded to 75"), NumberEntry.Apply(73, 10, 95, 5));
        Assert.Equal((2.5, "Rounded to 2.5"), NumberEntry.Apply(2.6, 1, 4, 0.5));
        Assert.Equal((130.0, "Rounded to 130"), NumberEntry.Apply(127, 60, 400, 10));
    }

    [Fact]
    public void ATieGoesUp()
    {
        Assert.Equal((0.3, "Rounded to 0.3"), NumberEntry.Apply(0.275, 0.05, 1.5, 0.05));
        Assert.Equal((75.0, "Rounded to 75"), NumberEntry.Apply(72.5, 10, 95, 5));
        Assert.Equal((2.0, "Rounded to 2"), NumberEntry.Apply(1.75, 1, 4, 0.5));
    }

    [Fact]
    public void StepsAreCountedFromTheLowerBoundNotFromZero()
    {
        // 5, 15, 25 ... 95: the lower bound is not a multiple of the step.
        Assert.Equal((25.0, "Rounded to 25"), NumberEntry.Apply(22, 5, 100, 10));
        Assert.Equal((15.0, "Rounded to 15"), NumberEntry.Apply(19, 5, 100, 10));
        Assert.Equal((5.0, (string?)null), NumberEntry.Apply(5, 5, 100, 10));
        // 1.25, 1.5 ... 8
        Assert.Equal((2.25, "Rounded to 2.25"), NumberEntry.Apply(2.2, 1.25, 8, 0.25));
        // 0.3 to 5 in tenths
        Assert.Equal((0.4, "Rounded to 0.4"), NumberEntry.Apply(0.42, 0.3, 5, 0.1));
    }

    [Fact]
    public void ATopThatIsNotOnTheStepNeverGivesAValueAboveIt()
    {
        // 5, 15 ... 95; 100 is the top but not on the grid. 100 rounds to 105, which is past it, so it comes down a step.
        Assert.Equal((95.0, "Limited to 95"), NumberEntry.Apply(1000, 5, 100, 10));
        Assert.Equal((95.0, "Rounded to 95"), NumberEntry.Apply(100, 5, 100, 10));
    }

    [Fact]
    public void FloatingPointStepsComeOutClean()
    {
        // 0.05 steps: 0.05 + 6 * 0.05 is 0.35000000000000003 in binary floating point.
        var (v, note) = NumberEntry.Apply(0.35, 0.05, 1.5, 0.05);
        Assert.Equal(0.35, v);
        Assert.Null(note);
        var (v2, n2) = NumberEntry.Apply(0.37, 0.05, 1.5, 0.05);
        Assert.Equal(0.35, v2);
        Assert.Equal("Rounded to 0.35", n2);
        Assert.Equal(0.1 + 0.2, NumberEntry.Apply(0.1 + 0.2, 0, 1, 0).Value);                  // no step: exactly as typed
        Assert.Equal(1.0, NumberEntry.Apply(0.99999999999, 0, 1.5, 0.1).Value);               // inside the tolerance of a step
    }

    [Fact]
    public void ANegativeRangeKeepsItsSign()
    {
        Assert.Equal((-0.25, "Rounded to -0.25"), NumberEntry.Apply(-0.27, -0.5, 0.5, 0.05));
        Assert.Equal((-0.5, "Limited to -0.5"), NumberEntry.Apply(-3, -0.5, 0.5, 0.05));
        Assert.Equal((0.5, "Limited to 0.5"), NumberEntry.Apply(3, -0.5, 0.5, 0.05));
        Assert.Equal((0.0, (string?)null), NumberEntry.Apply(0, -0.5, 0.5, 0.05));
        Assert.Equal((-10.0, "Rounded to -10"), NumberEntry.Apply(-9, -20, -5, 10));
    }

    [Fact]
    public void LargeValuesAreHandled()
    {
        Assert.Equal((65535.0, (string?)null), NumberEntry.Apply(65535, 0, 65535, 1));
        Assert.Equal((65535.0, "Limited to 65535"), NumberEntry.Apply(1e9, 0, 65535, 1));
        Assert.Equal((1_000_000.0, "Rounded to 1000000"), NumberEntry.Apply(999_996, 0, 2_000_000, 10));
        Assert.Equal((12.0, "Rounded to 12"), NumberEntry.Apply(11.6, 1, 180, 1));
    }

    [Fact]
    public void NoStepMeansNoRounding()
    {
        Assert.Equal((12.3456, (string?)null), NumberEntry.Apply(12.3456, 0, 100, 0));
        Assert.Equal((100.0, "Limited to 100"), NumberEntry.Apply(101, 0, 100, 0));
    }

    [Fact]
    public void ABackwardRangeIsReadTheRightWayRound()
    {
        Assert.Equal((10.0, "Limited to 10"), NumberEntry.Apply(50, 10, 0, 1));
    }

    [Fact]
    public void ResolveParsesThenApplies()
    {
        Assert.Equal((95.0, "Limited to 95"), NumberEntry.Resolve("100%", 10, 95, 5));
        Assert.Equal((0.5, "Rounded to 0.5"), NumberEntry.Resolve("0,52 s", 0.05, 1.5, 0.05));
        Assert.Equal((1600.0, (string?)null), NumberEntry.Resolve("1,600 DPI", 400, 3200, 100));
        Assert.Null(NumberEntry.Resolve("", 10, 95, 5));
        Assert.Null(NumberEntry.Resolve("nope", 10, 95, 5));
    }

    [Theory]
    [InlineData(95, "95")]
    [InlineData(0.5, "0.5")]
    [InlineData(-0.25, "-0.25")]
    [InlineData(0.30000000000000004, "0.3")]
    [InlineData(1600, "1600")]
    [InlineData(-0.0000001, "0")]
    public void ValuesAreWrittenWithoutTrailingZeros(double v, string expected) => Assert.Equal(expected, NumberEntry.Format(v));
}
