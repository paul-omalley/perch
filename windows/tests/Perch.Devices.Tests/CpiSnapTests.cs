using Perch.Core.Devices;
using Perch.Devices.Core;
using Xunit;

namespace Perch.Devices.Tests;

/// <summary>Typing a CPI for an IST Pro stage: it snaps to a hundred, inside the mouse's range.</summary>
public class CpiSnapTests
{
    [Fact]
    public void StageValuesSnapToTheHundred()
    {
        var cpi = ElecomIstPro.CpiChoices;
        Assert.Equal(1500, NumberSnap.Snap("1,500 CPI", cpi)?.Value);
        Assert.True(NumberSnap.Snap("1500", cpi)?.Exact);
        Assert.Equal(1200, NumberSnap.Snap("1234", cpi)?.Value);
        Assert.False(NumberSnap.Snap("1234", cpi)?.Exact);
    }

    [Fact]
    public void OutOfRangeGoesToTheEndsOfTheRange()
    {
        var cpi = ElecomIstPro.CpiChoices;
        Assert.Equal(ElecomIstPro.CpiMax, NumberSnap.Snap("20000", cpi)?.Value);
        Assert.Equal(ElecomIstPro.CpiMin, NumberSnap.Snap("5", cpi)?.Value);
        Assert.Null(NumberSnap.Snap("fast", cpi));
    }
}
