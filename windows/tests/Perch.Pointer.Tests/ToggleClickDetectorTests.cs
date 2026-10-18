using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class ToggleClickDetectorTests
{
    private static ToggleClickDetector Make(double window = 0.4) => new(window);

    [Fact]
    public void TheFirstClickTurnsTheEffectOnImmediately()
    {
        var d = Make();
        Assert.Equal(ToggleClickDetector.Action.TurnOn, d.Click(0));
        Assert.True(d.IsOn);
    }

    [Fact]
    public void ASingleClickWhileOnTurnsItOffButOnlyAfterTheWindow()
    {
        var d = Make();
        d.Click(0);
        Assert.Equal(ToggleClickDetector.Action.None, d.Click(5));      // deferred
        Assert.True(d.IsOn);                                              // still showing
        Assert.True(d.HasPendingOff);
        Assert.Equal(ToggleClickDetector.Action.None, d.Tick(5.2));     // window not over yet
        Assert.Equal(ToggleClickDetector.Action.TurnOff, d.Tick(5.41));
        Assert.False(d.IsOn);
        Assert.False(d.HasPendingOff);
    }

    [Fact]
    public void ADoubleClickFromOffTurnsOnThenCyclesAndStaysOn()
    {
        var d = Make();
        Assert.Equal(ToggleClickDetector.Action.TurnOn, d.Click(0));
        Assert.Equal(ToggleClickDetector.Action.Cycle, d.Click(0.2));
        Assert.True(d.IsOn);
        Assert.Equal(ToggleClickDetector.Action.None, d.Tick(1));       // nothing pending
        Assert.True(d.IsOn);
    }

    [Fact]
    public void ADoubleClickWhileOnCyclesAndDoesNotTurnOff()
    {
        var d = Make();
        d.Click(0);
        Assert.Equal(ToggleClickDetector.Action.None, d.Click(5));      // first click of the pair: off is pending
        Assert.Equal(ToggleClickDetector.Action.Cycle, d.Click(5.2));   // second click cancels the pending off
        Assert.False(d.HasPendingOff);
        Assert.Equal(ToggleClickDetector.Action.None, d.Tick(6));
        Assert.True(d.IsOn);
    }

    [Fact]
    public void TwoClicksFurtherApartThanTheWindowAreTwoSingleClicks()
    {
        var d = Make();
        Assert.Equal(ToggleClickDetector.Action.TurnOn, d.Click(0));
        Assert.Equal(ToggleClickDetector.Action.None, d.Click(1));      // first click of a new pair, off pending
        Assert.Equal(ToggleClickDetector.Action.TurnOff, d.Tick(1.5));
        Assert.Equal(ToggleClickDetector.Action.TurnOn, d.Click(3));
    }

    [Fact]
    public void ATurnOffCanFireWithNoFurtherClicks()
    {
        var d = Make();
        d.Click(0);
        d.Click(10);
        Assert.Equal(ToggleClickDetector.Action.TurnOff, d.Tick(10.5));
        Assert.Equal(ToggleClickDetector.Action.None, d.Tick(11));
    }

    [Fact]
    public void AThirdQuickClickStartsAFreshPairRatherThanChaining()
    {
        var d = Make();
        Assert.Equal(ToggleClickDetector.Action.TurnOn, d.Click(0));
        Assert.Equal(ToggleClickDetector.Action.Cycle, d.Click(0.1));
        Assert.Equal(ToggleClickDetector.Action.None, d.Click(0.2));    // fresh first click while on: off is pending
        Assert.Equal(ToggleClickDetector.Action.TurnOff, d.Tick(0.7));
    }

    [Fact]
    public void ResetClearsEverything()
    {
        var d = Make();
        d.Click(0);
        d.Click(5);
        d.Reset();
        Assert.False(d.IsOn);
        Assert.False(d.HasPendingOff);
        Assert.Equal(ToggleClickDetector.Action.TurnOn, d.Click(6));
    }

    [Fact]
    public void ACustomWindowIsHonoured()
    {
        var d = Make(1.0);
        d.Click(0);
        Assert.Equal(ToggleClickDetector.Action.Cycle, d.Click(0.8));
    }
}
