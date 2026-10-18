using Perch.Macros.Core;
using Xunit;

namespace Perch.Macros.Tests;

public class RecorderTests
{
    private const ulong Ms = 1_000_000;

    private static string Show(IEnumerable<MacroStep> steps) => string.Join(" ", steps.Select(s => s.Type switch
    {
        StepTypes.Wait => $"w{s.Ms}",
        StepTypes.Key => (s.GetActionName() == "down" ? "v" : s.GetActionName() == "up" ? "^" : "t") + s.Usage!.Value.ToString("X"),
        _ => "?",
    }));

    [Fact]
    public void KeysBecomeKeyStepsAndGapsBecomeWaits()
    {
        var r = new MacroRecorderLogic(keepTiming: true);
        Assert.True(r.Add(T.A, true, 1000 * Ms));
        Assert.True(r.Add(T.A, false, 1100 * Ms));
        Assert.True(r.Add(T.B, true, 1500 * Ms));
        Assert.True(r.Add(T.B, false, 1560 * Ms));
        Assert.Equal("v4 w100 ^4 w400 v5 w60 ^5", Show(r.Finish()));
    }

    [Fact]
    public void ThereIsNoWaitBeforeTheFirstKey()
    {
        var r = new MacroRecorderLogic(true);
        r.Add(T.A, true, 5_000_000 * Ms);
        Assert.Equal("v4 ^4", Show(r.Finish()));
    }

    [Theory]
    [InlineData(94, 90)]
    [InlineData(95, 100)]
    [InlineData(96, 100)]
    [InlineData(104, 100)]
    [InlineData(105, 110)]
    [InlineData(1234, 1230)]
    public void GapsAreRoundedToTenMilliseconds(int gapMs, int expected)
    {
        var r = new MacroRecorderLogic(true);
        r.Add(T.A, true, 0);
        r.Add(T.A, false, (ulong)gapMs * Ms);
        Assert.Equal(expected, r.Finish().First(s => s.Type == StepTypes.Wait).Ms);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(4)]
    public void GapsUnderFiveMillisecondsAreDropped(int gapMs)
    {
        var r = new MacroRecorderLogic(true);
        r.Add(T.A, true, 0);
        r.Add(T.B, true, (ulong)gapMs * Ms);
        Assert.Equal("v4 v5 ^5 ^4", Show(r.Finish()));
    }

    [Fact]
    public void AGapOverAMinuteIsCapped()
    {
        var r = new MacroRecorderLogic(true);
        r.Add(T.A, true, 0);
        r.Add(T.A, false, 100_000 * Ms);
        Assert.Equal(60000, r.Finish().First(s => s.Type == StepTypes.Wait).Ms);
    }

    [Fact]
    public void WithoutKeepMyTimingTheGapIsAlwaysFiftyMilliseconds()
    {
        var r = new MacroRecorderLogic(keepTiming: false);
        r.Add(T.A, true, 0);
        r.Add(T.A, false, 3 * Ms);
        r.Add(T.B, true, 9000 * Ms);
        r.Add(T.B, false, 9001 * Ms);
        Assert.Equal("v4 w50 ^4 w50 v5 w50 ^5", Show(r.Finish()));
    }

    [Fact]
    public void KeyRepeatWhileHeldIsNotRecorded()
    {
        var r = new MacroRecorderLogic(true);
        Assert.True(r.Add(T.A, true, 0));
        Assert.False(r.Add(T.A, true, 30 * Ms));
        Assert.False(r.Add(T.A, true, 60 * Ms));
        Assert.True(r.Add(T.A, false, 100 * Ms));
        Assert.Equal("v4 w100 ^4", Show(r.Finish()));
    }

    [Fact]
    public void AReleaseOfAKeyPressedBeforeRecordingIsIgnored()
    {
        var r = new MacroRecorderLogic(true);
        Assert.False(r.Add(T.Enter, false, 0));
        Assert.Equal(0, r.Count);
    }

    [Fact]
    public void KeysWindowsCannotPlayAreIgnored()
    {
        var r = new MacroRecorderLogic(true);
        Assert.False(r.Add(0x66, true, 0));
        Assert.False(r.Add(0, true, 0));
        Assert.False(r.Add(0x400, true, 0));
        Assert.Equal(0, r.Count);
    }

    [Fact]
    public void AKeyStillHeldWhenRecordingStopsIsLetGo()
    {
        var r = new MacroRecorderLogic(true);
        r.Add(T.Ctrl, true, 0);
        r.Add(T.Shift, true, 100 * Ms);
        Assert.Equal("vE0 w100 vE1 ^E1 ^E0", Show(r.Finish()));
    }

    [Fact]
    public void FinishingDoesNotChangeTheRecording()
    {
        var r = new MacroRecorderLogic(true);
        r.Add(T.A, true, 0);
        Assert.Equal(1, r.Count);
        var first = r.Finish();
        Assert.Equal(1, r.Count);
        Assert.NotSame(first[0], r.Finish()[0]);
    }

    [Fact]
    public void ARecordingStopsWhenItIsFullAndStillEndsClean()
    {
        var r = new MacroRecorderLogic(true, maxSteps: 6);
        ulong t = 0;
        Assert.True(r.Add(T.A, true, t += 100 * Ms));          // 1
        Assert.True(r.Add(T.B, true, t += 100 * Ms));          // wait + key = 3
        Assert.True(r.Add(T.B, false, t += 100 * Ms));         // 5
        Assert.False(r.Add(T.Enter, true, t += 100 * Ms));     // would need 2 more and 2 releases: no room
        Assert.True(r.IsFull);
        var steps = r.Finish();
        Assert.True(steps.Count <= 6);
        Assert.Equal("^4", Show(steps.TakeLast(1)));
    }

    [Fact]
    public void TheFullLimitIsFiveHundredSteps()
    {
        var r = new MacroRecorderLogic(false);
        ulong t = 0;
        for (var i = 0; i < 400; i++) { r.Add(T.A, true, t += Ms); r.Add(T.A, false, t += Ms); }
        Assert.True(r.IsFull);
        Assert.True(r.Finish().Count <= MacroLimits.MaxSteps);
        Assert.InRange(r.Count, 490, 500);
    }

    [Fact]
    public void ARecordedMacroIsValidAndPlaysTheKeysBack()
    {
        var r = new MacroRecorderLogic(true);
        r.Add(T.Ctrl, true, 0);
        r.Add(T.A, true, 50 * Ms);
        r.Add(T.A, false, 120 * Ms);
        r.Add(T.Ctrl, false, 200 * Ms);
        var m = T.Once(r.Finish().ToArray());
        Assert.Empty(MacroValidator.Validate(m));
        Assert.Equal("vE0 w50 v4 w70 ^4 w80 ^E0", T.Describe(MacroSimulator.Ops(m)));
    }
}
