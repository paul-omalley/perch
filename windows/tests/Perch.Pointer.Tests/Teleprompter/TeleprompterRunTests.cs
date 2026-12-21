using Perch.Pointer.Core.Teleprompter;
using Xunit;

namespace Perch.Pointer.Tests.Teleprompter;

// A port of the Mac's TeleprompterRunTests.swift.
public class TeleprompterRunTests
{
    private static TeleprompterRun Pacing(double at = 0) { var r = new TeleprompterRun(); r.SetMode(TeleprompterMode.Pace); r.LoadScript(at); r.Play(); return r; }

    [Fact]
    public void FreshScriptStartsPausedAtGivenPosition()
    {
        var run = new TeleprompterRun();
        Assert.True(run.Position == 0 && !run.IsRunning && run.Mode == TeleprompterMode.Manual);
        run.SetMode(TeleprompterMode.Pace); run.Play(); run.LoadScript(42);
        Assert.True(!run.IsRunning && run.Position == 42);
        run.LoadScript(0);
        Assert.True(run.Position == 0 && !run.IsRunning);
    }

    [Fact]
    public void PlayRunsPaceAndPauseFreezesIt()
    {
        var run = Pacing();
        run.Advance(10, 150, 1000); Assert.Equal(25.0, run.Position);
        run.Pause(); run.Advance(10, 150, 1000); Assert.Equal(25.0, run.Position);
        run.TogglePlay(); Assert.True(run.IsRunning);
        run.Advance(4, 150, 1000); Assert.Equal(35.0, run.Position);
        run.TogglePlay(); Assert.False(run.IsRunning);
    }

    [Fact]
    public void PauseDoesNotBlockNudgeAndManualAndVoiceNeverAutoAdvance()
    {
        var run = Pacing(20);
        run.Pause(); run.Nudge(5, 100); Assert.Equal(25, run.Position);
        run.Nudge(-10, 100); Assert.Equal(15, run.Position); Assert.False(run.IsRunning);
        run.SetMode(TeleprompterMode.Voice); run.Nudge(3, 100); Assert.Equal(18, run.Position);
        var manual = new TeleprompterRun(); manual.LoadScript(5); manual.Play();
        manual.Advance(60, 300, 1000); Assert.Equal(5, manual.Position); Assert.True(manual.IsRunning);
        manual.Nudge(2, 1000); Assert.Equal(7, manual.Position);
        var voice = new TeleprompterRun(); voice.SetMode(TeleprompterMode.Voice); voice.Play(); voice.Advance(60, 300, 1000);
        Assert.Equal(0, voice.Position);
    }

    [Fact]
    public void EndOfScriptStopsRunningEvenAfterAHugeGap()
    {
        var run = Pacing(95);
        run.Advance(10, 150, 100); Assert.Equal(100, run.Position); Assert.False(run.IsRunning);
        run.Advance(10, 150, 100); Assert.Equal(100, run.Position);
        var sleep = Pacing(); sleep.Advance(1e12, 300, 500); Assert.Equal(500, sleep.Position); Assert.False(sleep.IsRunning);
        var overflow = Pacing(); overflow.Advance(double.MaxValue, 300, 500); Assert.Equal(500, overflow.Position); Assert.False(overflow.IsRunning);
    }

    [Fact]
    public void ToggleVoiceRemembersPreviousMode()
    {
        var run = new TeleprompterRun(); run.SetMode(TeleprompterMode.Pace); run.ToggleVoice();
        Assert.Equal(TeleprompterMode.Voice, run.Mode); Assert.Equal(TeleprompterMode.Pace, run.ModeBeforeVoice);
        run.ToggleVoice(); Assert.Equal(TeleprompterMode.Pace, run.Mode);
        var fresh = new TeleprompterRun(); fresh.ToggleVoice(); Assert.Equal(TeleprompterMode.Voice, fresh.Mode);
        fresh.ToggleVoice(); Assert.Equal(TeleprompterMode.Manual, fresh.Mode);
        var direct = new TeleprompterRun(); direct.SetMode(TeleprompterMode.Pace); direct.SetMode(TeleprompterMode.Voice); direct.SetMode(TeleprompterMode.Voice); direct.ToggleVoice();
        Assert.Equal(TeleprompterMode.Pace, direct.Mode);
    }

    [Fact]
    public void ZeroWordsAndBadNumbersNeverCorruptThePosition()
    {
        var run = Pacing();
        run.Advance(10, 150, 0); Assert.Equal(0, run.Position);
        run.Nudge(5, 0); run.Seek(7, 0); run.Advance(10, 150, -3); Assert.Equal(0, run.Position);
        var c = new TeleprompterRun();
        c.Nudge(-50, 100); Assert.Equal(0, c.Position);
        c.Nudge(500, 100); Assert.Equal(100, c.Position);
        c.Seek(-5, 100); Assert.Equal(0, c.Position);
        c.Seek(250, 100); Assert.Equal(100, c.Position);
        c.Seek(37.5, 100); Assert.Equal(37.5, c.Position);
        c.LoadScript(-9); Assert.Equal(0, c.Position);
        var b = Pacing(10);
        foreach (var dt in new[] { -5, double.NaN, double.PositiveInfinity, double.NegativeInfinity }) b.Advance(dt, 150, 100);
        Assert.Equal(10, b.Position); Assert.True(b.IsRunning);
        b.Nudge(double.NaN, 100); b.Nudge(double.PositiveInfinity, 100); b.Seek(double.NaN, 100); b.Seek(double.PositiveInfinity, 100);
        Assert.Equal(10, b.Position);
        b.LoadScript(double.NaN); Assert.Equal(0, b.Position);
    }

    [Fact]
    public void WpmIsClampedInsideAdvance()
    {
        foreach (var (wpm, expected) in new[] { (0, 60.0), (-500, 60.0), (10_000, 300.0), (int.MaxValue, 300.0), (int.MinValue, 60.0) })
        {
            var r = Pacing(); r.Advance(60, wpm, 1000); Assert.Equal(expected, r.Position);
        }
    }

    [Fact]
    public void PaceMaths()
    {
        Assert.Equal(150, TeleprompterRun.WpmForFinishingIn(2, 300));
        Assert.Equal(60, TeleprompterRun.WpmForFinishingIn(10, 10));
        Assert.Equal(300, TeleprompterRun.WpmForFinishingIn(1, 5000));
        Assert.Equal(300, TeleprompterRun.WpmForFinishingIn(0, 300));
        Assert.Equal(60, TeleprompterRun.WpmForFinishingIn(-4, 300));
        Assert.Equal(60, TeleprompterRun.WpmForFinishingIn(2, 0));
        Assert.Equal(60, TeleprompterRun.WpmForFinishingIn(2, -10));
        Assert.Equal(150, TeleprompterRun.WpmForFinishingIn(double.NaN, 300));
        Assert.Equal(60, TeleprompterRun.WpmForFinishingIn(double.PositiveInfinity, 300));
        Assert.Equal(300, TeleprompterRun.WpmForFinishingIn(1e-300, int.MaxValue));
        Assert.Equal(300, TeleprompterRun.Stepped(295, 3));
        Assert.Equal(60, TeleprompterRun.Stepped(65, -3));
        Assert.Equal(155, TeleprompterRun.Stepped(150, 1));
        Assert.Equal(140, TeleprompterRun.Stepped(150, -2));
        Assert.Equal(150, TeleprompterRun.Stepped(150, 0));
        Assert.Equal(300, TeleprompterRun.Stepped(150, int.MaxValue));
        Assert.Equal(60, TeleprompterRun.Stepped(150, int.MinValue));
        Assert.Equal(300, TeleprompterRun.Stepped(int.MaxValue, 1));
        Assert.Equal(300, TeleprompterRun.Stepped(1000, -1));
        Assert.Equal(new TeleprompterRun(), new TeleprompterRun());
        var a = new TeleprompterRun(); a.Nudge(1, 10);
        Assert.NotEqual(new TeleprompterRun(), a);
    }
}
