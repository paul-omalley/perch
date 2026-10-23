using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

/// <summary>The break timer state machine: tick, adjust, expire, the elapsed count, end and restart.</summary>
public class BreakTimerTests
{
    [Fact]
    public void ItStartsIdleAndCountsDownFromTheMinutesChosen()
    {
        var t = new BreakTimer();
        Assert.Equal(BreakPhase.Idle, t.Phase);
        Assert.False(t.IsActive);
        t.Start(10, 1000);
        Assert.Equal(BreakPhase.Running, t.Phase);
        Assert.Equal(600, t.Remaining(1000));
        Assert.Equal(300, t.Remaining(1300), 6);
        Assert.Equal("10:00", t.Headline(1000));
        Assert.Equal("10:00", t.Headline(1000.5));         // the display rounds up to the next whole second, so 10:00 shows for the first second
        Assert.Equal("9:59", t.Headline(1001));
        Assert.Equal("5:00", t.Headline(1300));
        Assert.Null(t.Subline(1300, true));
    }

    [Fact]
    public void ItExpiresOnceAtZeroAndThenCountsUp()
    {
        var t = new BreakTimer();
        t.Start(1, 0);
        Assert.Equal(BreakTick.Nothing, t.Tick(59.9));
        Assert.Equal(BreakPhase.Running, t.Phase);
        Assert.Equal(BreakTick.JustExpired, t.Tick(60));
        Assert.Equal(BreakPhase.Expired, t.Phase);
        Assert.Equal(BreakTick.Nothing, t.Tick(61));                 // only once, so the sound plays once
        Assert.Equal(0, t.Remaining(61));
        Assert.Equal(5, t.Elapsed(65), 6);
        Assert.Equal("Break over", t.Headline(65));
        Assert.Equal("+0:05", t.Subline(65, true));
        Assert.Null(t.Subline(65, false));                           // the setting off: no count up
        Assert.Equal("+1:05:05", t.Subline(60 + 3905, true));
    }

    [Fact]
    public void TheSoundIsDueOnceAtExpiry()
    {
        var t = new BreakTimer();
        t.Start(1, 0);
        Assert.False(t.TakeSound());
        t.Tick(60);
        Assert.True(t.TakeSound());
        Assert.False(t.TakeSound());
    }

    [Fact]
    public void ALateTickStillExpiresIt()
    {
        var t = new BreakTimer();
        t.Start(2, 0);
        Assert.Equal(BreakTick.JustExpired, t.Tick(500));            // the PC slept through it
        Assert.Equal(380, t.Elapsed(500), 6);
    }

    [Fact]
    public void MinutesAreAddedAndTakenOffOneAtATime()
    {
        var t = new BreakTimer();
        t.Start(5, 0);
        t.Adjust(1, 10);
        Assert.Equal(350, t.Remaining(10), 6);
        t.Adjust(-1, 10);
        t.Adjust(-1, 10);
        Assert.Equal(230, t.Remaining(10), 6);
        Assert.Equal("3:50", t.Headline(10));
    }

    [Fact]
    public void TakingMinutesOffNeverRunsTheBreakOutByAccident()
    {
        var t = new BreakTimer();
        t.Start(5, 0);
        t.Adjust(-1, 0);
        Assert.Equal(240, t.Remaining(0), 6);
        t.Adjust(-9, 0);
        Assert.Equal(60, t.Remaining(0), 6);                          // stops at a minute
        t.Adjust(-1, 0);
        Assert.Equal(60, t.Remaining(0), 6);
        t.Adjust(1, 0);
        Assert.Equal(120, t.Remaining(0), 6);
        var shortOne = new BreakTimer(); shortOne.Start(1, 0);
        shortOne.Adjust(-1, 40);                                      // 20 seconds left: left alone
        Assert.Equal(20, shortOne.Remaining(40), 6);
        Assert.Equal(BreakPhase.Running, shortOne.Phase);
    }

    [Fact]
    public void AddingStopsAtThreeHours()
    {
        var t = new BreakTimer();
        t.Start(180, 0);
        t.Adjust(1, 0);
        Assert.Equal(180 * 60, t.Remaining(0), 6);
        t.Start(179, 0);
        t.Adjust(5, 0);
        Assert.Equal(180 * 60, t.Remaining(0), 6);
        Assert.Equal("3:00:00", t.Headline(0));
    }

    [Fact]
    public void MinutesStartedWithAreHeldToOneToOneHundredAndEighty()
    {
        var t = new BreakTimer();
        t.Start(0, 0); Assert.Equal(60, t.Remaining(0));
        t.Start(5000, 0); Assert.Equal(180 * 60, t.Remaining(0));
        t.Start(-4, 0); Assert.Equal(60, t.Remaining(0));
    }

    [Fact]
    public void AfterBreakOverAMinuteCanBeAddedToRestartButNotTakenOff()
    {
        var t = new BreakTimer();
        t.Start(1, 0);
        t.Tick(70);
        t.Adjust(-1, 70);
        Assert.Equal(BreakPhase.Expired, t.Phase);
        t.Adjust(2, 100);
        Assert.Equal(BreakPhase.Running, t.Phase);
        Assert.Equal(120, t.Remaining(100), 6);
        Assert.Equal(BreakTick.JustExpired, t.Tick(220));              // and it can run out again, with its sound
        Assert.True(t.TakeSound());
    }

    [Fact]
    public void AdjustingAnIdleTimerDoesNothing()
    {
        var t = new BreakTimer();
        t.Adjust(3, 0);
        Assert.Equal(BreakPhase.Idle, t.Phase);
        Assert.Equal(0, t.Remaining(0));
    }

    [Fact]
    public void EndStopsItAndStartingAgainWhileItRunsEndsIt()
    {
        var t = new BreakTimer();
        Assert.True(t.StartOrEnd(5, 0));
        Assert.True(t.IsActive);
        Assert.False(t.StartOrEnd(5, 1));                              // pressed again while it runs
        Assert.Equal(BreakPhase.Idle, t.Phase);
        Assert.True(t.StartOrEnd(2, 2));                               // and a new one starts clean
        Assert.Equal(120, t.Remaining(2), 6);
        t.Tick(200);
        Assert.Equal(BreakPhase.Expired, t.Phase);
        Assert.False(t.StartOrEnd(2, 201));                            // pressed again after Break over: ends it
        t.End();
        Assert.Equal(0, t.Elapsed(300));
    }

    [Fact]
    public void ARestartAfterEndForgetsTheOldSound()
    {
        var t = new BreakTimer();
        t.Start(1, 0); t.Tick(60);
        t.End();
        Assert.False(t.TakeSound());
        t.Start(1, 100);
        Assert.False(t.TakeSound());
    }

    [Theory]
    [InlineData(0, "0:00")]
    [InlineData(0.2, "0:01")]
    [InlineData(59, "0:59")]
    [InlineData(597.5, "9:58")]
    [InlineData(600, "10:00")]
    [InlineData(3599, "59:59")]
    [InlineData(3600, "1:00:00")]
    [InlineData(3900, "1:05:00")]
    [InlineData(-5, "0:00")]
    public void TheClockText(double seconds, string text) => Assert.Equal(text, BreakTimer.Clock(seconds));

    [Theory]
    [InlineData(0, "0:00")]
    [InlineData(0.9, "0:00")]
    [InlineData(61.5, "1:01")]
    [InlineData(3661, "1:01:01")]
    public void TheCountUpText(double seconds, string text) => Assert.Equal(text, BreakTimer.ClockUp(seconds));

    [Theory]
    [InlineData("Up", 1)]
    [InlineData("Add", 1)]
    [InlineData("OemPlus", 1)]
    [InlineData("Down", -1)]
    [InlineData("Subtract", -1)]
    [InlineData("OemMinus", -1)]
    [InlineData("Left", 0)]
    [InlineData("Escape", 0)]
    public void TheAdjustKeys(string key, int minutes) => Assert.Equal(minutes, BreakTimer.MinutesForKey(key));

    [Fact]
    public void TextIsLightOnADarkBackgroundAndDarkOnALightOne()
    {
        Assert.True(BreakTimer.UseLightText(new RGBA(0, 0, 0)));
        Assert.True(BreakTimer.UseLightText(new RGBA(0.1, 0.1, 0.3)));
        Assert.False(BreakTimer.UseLightText(new RGBA(1, 1, 1)));
        Assert.False(BreakTimer.UseLightText(new RGBA(1, 0.9, 0)));
    }
}
