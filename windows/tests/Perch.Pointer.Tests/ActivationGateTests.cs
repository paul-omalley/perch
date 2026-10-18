using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

// These pin down the behaviour observed in Logi Options+ (research guide 6.6): the gate opens after more than 20 raw counts or more
// than 0.5 s; a release at or below 0.5 s is a short press; a second short press inside 1.0 s is a double press.
public class ActivationGateTests
{
    [Fact]
    public void NothingHappensOnButtonDown()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0);
        Assert.True(gate.IsDown);
        Assert.False(gate.IsActive);
    }

    [Fact]
    public void OpensOnceMovementExceeds20Counts()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0);
        Assert.False(gate.Motion(10, 10, 0.05));    // sqrt(200) = 14.1
        Assert.True(gate.Motion(15, 15, 0.10));     // sqrt(650) = 25.5
        Assert.True(gate.IsActive);
    }

    [Fact]
    public void DistanceMustBeStrictlyGreaterThan20()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0);
        Assert.False(gate.Motion(20, 0, 0.01));      // exactly 20.0 does not open the gate
        Assert.False(gate.IsActive);
        Assert.True(gate.Motion(1, 0, 0.02));        // any further movement tips it over
        Assert.True(gate.IsActive);
    }

    [Fact]
    public void DistanceAccumulatesAsTheRootOfSummedSquares()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0);
        Assert.False(gate.Motion(12, 0, 0.01));     // 12
        Assert.False(gate.Motion(0, 12, 0.02));     // 16.97
        Assert.True(gate.Motion(12, 0, 0.03));      // 20.78
    }

    [Fact]
    public void AStillHoldOpensTheGateAfterHalfASecond()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(10);
        Assert.False(gate.Tick(10.40));
        Assert.False(gate.Tick(10.50));              // exactly 0.5 is not "longer than"
        Assert.True(gate.Tick(10.52));
        Assert.True(gate.IsActive);
    }

    [Fact]
    public void OpeningReportsOnce()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0);
        Assert.True(gate.Tick(0.6));
        Assert.False(gate.Tick(0.7));
        Assert.False(gate.Motion(50, 50, 0.8));
    }

    [Fact]
    public void ReleaseAfterTheGateOpenedIsActive()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0);
        gate.Motion(30, 0, 0.1);
        Assert.Equal(ActivationGate.Release.Active, gate.ButtonUp(0.3));
        Assert.False(gate.IsDown);
        Assert.False(gate.IsActive);
    }

    [Fact]
    public void AQuickTapIsAClick()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0);
        gate.Motion(3, 3, 0.05);
        Assert.Equal(ActivationGate.Release.Click, gate.ButtonUp(0.2));
    }

    [Fact]
    public void AReleaseAtExactlyHalfASecondIsStillAShortPress()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0);
        Assert.Equal(ActivationGate.Release.Click, gate.ButtonUp(0.5));
    }

    [Fact]
    public void AHoldThatCrossedHalfASecondBetweenTicksStillCountsAsActive()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0);
        Assert.Equal(ActivationGate.Release.Active, gate.ButtonUp(0.55));
    }

    [Fact]
    public void TwoShortPressesInsideOneSecondMakeADoublePress()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0); Assert.Equal(ActivationGate.Release.Click, gate.ButtonUp(0.1));
        gate.ButtonDown(0.4); Assert.Equal(ActivationGate.Release.DoublePress, gate.ButtonUp(0.5));
    }

    [Fact]
    public void TwoShortPressesMoreThanOneSecondApartDoNot()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0); Assert.Equal(ActivationGate.Release.Click, gate.ButtonUp(0.1));
        gate.ButtonDown(1.2); Assert.Equal(ActivationGate.Release.Click, gate.ButtonUp(1.3));
    }

    [Fact]
    public void TheCounterResetsAfterADoublePress()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0); Assert.Equal(ActivationGate.Release.Click, gate.ButtonUp(0.1));
        gate.ButtonDown(0.3); Assert.Equal(ActivationGate.Release.DoublePress, gate.ButtonUp(0.4));
        // A third quick press starts a fresh pair rather than chaining.
        gate.ButtonDown(0.6); Assert.Equal(ActivationGate.Release.Click, gate.ButtonUp(0.7));
    }

    [Fact]
    public void ALongHoldInBetweenDoesNotCountAsAShortPress()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0); Assert.Equal(ActivationGate.Release.Click, gate.ButtonUp(0.1));
        gate.ButtonDown(0.3); gate.Motion(40, 0, 0.4);
        Assert.Equal(ActivationGate.Release.Active, gate.ButtonUp(0.6));
    }

    [Fact]
    public void ReleaseWhenNotDownIsNone()
    {
        var gate = new ActivationGate();
        Assert.Equal(ActivationGate.Release.None, gate.ButtonUp(1));
    }

    [Fact]
    public void CustomThresholdsAreHonoured()
    {
        var gate = new ActivationGate(new GateConfig { StartDistance = 5, HoldThreshold = 0.1, DoublePressWindow = 0.3 });
        gate.ButtonDown(0);
        Assert.True(gate.Motion(6, 0, 0.01));
    }

    [Fact]
    public void ResetDropsEverythingIncludingAPendingFirstPress()
    {
        var gate = new ActivationGate();
        gate.ButtonDown(0); gate.ButtonUp(0.1);
        gate.Reset();
        gate.ButtonDown(0.2);
        Assert.Equal(ActivationGate.Release.Click, gate.ButtonUp(0.3));   // not a double press: the first was forgotten
    }

    [Fact]
    public void MotionAccumulatorSumsAndDrains()
    {
        var acc = new MotionAccumulator();
        acc.Add(3, -2);
        acc.Add(4, 5);
        var d = acc.Drain();
        Assert.True(d.Dx == 7 && d.Dy == 3);
        var again = acc.Drain();
        Assert.True(again.Dx == 0 && again.Dy == 0);
    }
}
