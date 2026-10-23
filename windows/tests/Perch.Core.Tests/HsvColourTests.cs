using Perch.Core.Colours;
using Xunit;

namespace Perch.Core.Tests;

public class HsvColourTests
{
    [Theory]
    [InlineData("#FF0000", 0, 1, 1)]
    [InlineData("#00FF00", 120, 1, 1)]
    [InlineData("#0000FF", 240, 1, 1)]
    [InlineData("#FFFF00", 60, 1, 1)]
    [InlineData("#00FFFF", 180, 1, 1)]
    [InlineData("#FF00FF", 300, 1, 1)]
    [InlineData("#FFFFFF", 0, 0, 1)]
    [InlineData("#000000", 0, 0, 0)]
    public void KnownColoursHaveTheExpectedHsv(string hex, double h, double s, double v)
    {
        var c = HsvColour.FromHex(hex)!.Value;
        Assert.Equal(h, c.H, 6);
        Assert.Equal(s, c.S, 6);
        Assert.Equal(v, c.V, 6);
    }

    [Theory]
    [InlineData(0, "#FF0000")]
    [InlineData(60, "#FFFF00")]
    [InlineData(120, "#00FF00")]
    [InlineData(180, "#00FFFF")]
    [InlineData(240, "#0000FF")]
    [InlineData(300, "#FF00FF")]
    [InlineData(360, "#FF0000")]
    [InlineData(-60, "#FF00FF")]
    public void HueStripStopsMakeTheRainbow(double hue, string hex) => Assert.Equal(hex, new HsvColour(hue, 1, 1).ToHex());

    [Fact]
    public void HalfSaturationAndBrightnessGiveAMutedColour() => Assert.Equal("#804040", new HsvColour(0, 0.5, 0.5).ToHex());

    [Fact]
    public void EveryHexColourSurvivesAHexToHsvToHexRoundTrip()
    {
        // A grid over the whole cube, plus a spread of pseudo-random colours, including the ring's default #FFC71A.
        var colours = new List<string> { "#FFC71A", "#3399FF", "#FF4D4D", "#123456", "#FEDCBA" };
        for (var r = 0; r < 256; r += 15) for (var g = 0; g < 256; g += 15) for (var b = 0; b < 256; b += 15) colours.Add($"#{r:X2}{g:X2}{b:X2}");
        var rng = new Random(7);
        for (var i = 0; i < 20000; i++) colours.Add($"#{rng.Next(0x1000000):X6}");
        foreach (var hex in colours) Assert.Equal(hex, HsvColour.FromHex(hex)!.Value.ToHex());
    }

    [Fact]
    public void GreysKeepTheHueTheyWereGivenSoTheStripDoesNotJump()
    {
        var grey = HsvColour.FromHex("#808080", keepHue: 200)!.Value;
        Assert.Equal(200, grey.H, 6);
        Assert.Equal(0, grey.S, 6);
        Assert.Equal("#808080", grey.ToHex());
    }

    [Theory]
    [InlineData("#abc", "#AABBCC")]
    [InlineData("abc", "#AABBCC")]
    [InlineData("  #ffc71a ", "#FFC71A")]
    [InlineData("FFC71A", "#FFC71A")]
    public void HexIsReadInTheUsualWays(string typed, string expected) => Assert.Equal(expected, HsvColour.FromHex(typed)!.Value.ToHex());

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("#")]
    [InlineData("#12")]
    [InlineData("#12345")]
    [InlineData("#1234567")]
    [InlineData("#GGGGGG")]
    [InlineData("red")]
    [InlineData("#12 456")]
    public void NonColoursAreRefused(string? typed)
    {
        Assert.Null(HsvColour.FromHex(typed));
        Assert.Null(HsvColour.ParseHex(typed));
    }

    [Fact]
    public void ValuesOutsideTheRangeAreHeldInside()
    {
        Assert.Equal(new HsvColour(10, 1, 1).ToHex(), new HsvColour(10, 5, 5).ToHex());
        Assert.Equal("#000000", new HsvColour(10, 1, -3).ToHex());
        var c = new HsvColour(0, 0, 0).AtSquare(2, -1);
        Assert.Equal(1, c.S);
        Assert.Equal(1, c.V);
        var d = new HsvColour(0, 0, 0).AtSquare(-2, 5);
        Assert.Equal(0, d.S);
        Assert.Equal(0, d.V);
        Assert.Equal(0, new HsvColour(double.NaN, 1, 1).WithHue(double.NaN).H);
    }

    [Fact]
    public void TheSquareMapsSaturationAcrossAndBrightnessUp()
    {
        var c = new HsvColour(210, 0.25, 0.75);
        var (x, y) = c.SquarePoint();
        Assert.Equal(0.25, x, 9);
        Assert.Equal(0.25, y, 9);                    // brightness 0.75 is a quarter of the way down
        var back = c.AtSquare(x, y);
        Assert.Equal(c.S, back.S, 9);
        Assert.Equal(c.V, back.V, 9);
        Assert.Equal(210, back.H, 9);
        Assert.Equal((1.0, 0.0), new HsvColour(0, 1, 1).SquarePoint());
        Assert.Equal((0.0, 1.0), new HsvColour(0, 0, 0).SquarePoint());
    }

    [Fact]
    public void HueWrapsAroundTheCircle()
    {
        Assert.Equal(10, HsvColour.WrapHue(370), 9);
        Assert.Equal(350, HsvColour.WrapHue(-10), 9);
        Assert.Equal(0, HsvColour.WrapHue(720), 9);
    }

    [Fact]
    public void ABytesRoundTripMatchesTheHex()
    {
        var (r, g, b) = HsvColour.FromHex("#FFC71A")!.Value.ToBytes();
        Assert.Equal((255, 199, 26), (r, g, b));
    }
}
