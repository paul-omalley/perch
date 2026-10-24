using Perch.Core.Design;
using Xunit;

namespace Perch.Core.Tests;

/// <summary>The Mac's HapticRulesTests, case for case.</summary>
public class HapticRulesTests
{
    [Fact]
    public void OnlyTheFourMomentsExist()
    {
        Assert.Equal(
            new[] { HapticMoment.SnapToStep, HapticMoment.SnapToDefault, HapticMoment.CommandCompleted, HapticMoment.Undo }.ToHashSet(),
            Enum.GetValues<HapticMoment>().ToHashSet());
    }

    [Fact]
    public void LandingOnAValueIsFirmerThanFinishingACommand()
    {
        Assert.Equal(HapticFeel.Snap, HapticRules.Feel(HapticMoment.SnapToStep));
        Assert.Equal(HapticFeel.Snap, HapticRules.Feel(HapticMoment.SnapToDefault));
        Assert.Equal(HapticFeel.Tick, HapticRules.Feel(HapticMoment.CommandCompleted));
        Assert.Equal(HapticFeel.Tick, HapticRules.Feel(HapticMoment.Undo));
    }

    [Fact]
    public void OffMeansNeverAndOnMeansOncePerBurst()
    {
        var now = DateTimeOffset.UtcNow;
        Assert.False(HapticRules.ShouldFire(false, null, now));
        Assert.True(HapticRules.ShouldFire(true, null, now));
        Assert.False(HapticRules.ShouldFire(true, now.AddSeconds(-0.05), now));
        Assert.True(HapticRules.ShouldFire(true, now.AddSeconds(-0.2), now));
    }

    [Fact]
    public void ItIsOnByDefaultUnderAStableKey()
    {
        Assert.True(HapticRules.DefaultEnabled);
        Assert.Equal("hapticFeedback", HapticRules.DefaultsKey);
    }

    [Fact]
    public void ArrivingAtTheDefaultNeedsToHaveBeenElsewhere()
    {
        Assert.True(HapticRules.ArrivedAtDefault(50, 40, 40));
        Assert.False(HapticRules.ArrivedAtDefault(40, 40, 40));      // nudged but unchanged: nothing
        Assert.False(HapticRules.ArrivedAtDefault(40, 45, 40));      // leaving it: nothing
        Assert.False(HapticRules.ArrivedAtDefault(30, 35, 40));      // passing nothing: nothing
    }

    [Fact]
    public void ATypedValueThatHadToMoveIsASnap()
    {
        Assert.True(HapticRules.SnappedToStep(1234, 1200));
        Assert.False(HapticRules.SnappedToStep(1200, 1200));
    }

    [Fact]
    public void ACommandCompletesWhenTheSwitchFlips()
    {
        Assert.True(HapticRules.Completed(false, true));
        Assert.True(HapticRules.Completed(true, false));
        Assert.False(HapticRules.Completed(true, true));
    }
}
