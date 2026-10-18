using Perch.Core.Config;
using Perch.Macros.Core;
using Xunit;
using S = Perch.Macros.Core.MacroSimulator.Script;

namespace Perch.Macros.Tests;

public class PlaybackTests
{
    private static string Play(Macro m, S? script = null) => T.Describe(MacroSimulator.Ops(m, script));

    // ---- once

    [Fact]
    public void OncePlaysTheStepsInOrder()
    {
        var m = T.Once(T.Down(T.Ctrl), T.Tap(T.A), T.Up(T.Ctrl), T.W(200), T.Tap(T.Enter));
        Assert.Equal("vE0 v4 ^4 ^E0 w200 v28 ^28", Play(m));
    }

    [Fact]
    public void OnceHasNoGapAndNothingAfterward()
    {
        var timed = MacroSimulator.Play(T.Once(T.Tap(T.A), T.W(100), T.Tap(T.B)));
        Assert.Equal(new long[] { 0, 0, 0, 100, 100 }, timed.Select(t => t.AtMs).ToArray());
        Assert.Equal("v4 ^4 w100 v5 ^5", T.Describe(timed.Select(t => t.Op)));
    }

    [Fact]
    public void OnceLetsGoOfAKeyLeftDownAtTheEnd()
    {
        Assert.Equal("vE1 v4 ^4 ^E1", Play(T.Once(T.Down(T.Shift), T.Down(T.A))));
    }

    [Fact]
    public void HeldKeysAreReleasedLastPressedFirst()
    {
        var m = T.Once(T.Down(T.Ctrl), T.Down(T.Shift), T.Down(T.A));
        Assert.Equal("vE0 vE1 v4 ^4 ^E1 ^E0", Play(m));
    }

    [Fact]
    public void AHeldMouseButtonIsReleasedToo()
    {
        var m = T.Once(MacroStep.Mouse(MouseButtons.Left, MouseActions.Down), T.Down(T.A));
        Assert.Equal("mv0 v4 ^4 m^0", Play(m));
    }

    [Fact]
    public void ReleasingEverythingHappensBeforeNothingElse()
    {
        var ops = MacroSimulator.Ops(T.Once(T.Down(T.A), MacroStep.Mouse(MouseButtons.Right, MouseActions.Down)));
        Assert.Equal(new[] { MacroOpKind.KeyDown, MacroOpKind.MouseDown, MacroOpKind.MouseUp, MacroOpKind.KeyUp }, T.Kinds(ops));
    }

    [Fact]
    public void ADownThenUpLeavesNothingToRelease()
    {
        Assert.Equal("v4 w10 ^4", Play(T.Once(T.Down(T.A), T.W(10), T.Up(T.A))));
    }

    [Fact]
    public void PressingTheSameKeyDownTwiceIsReleasedOnce()
    {
        Assert.Equal("v4 v4 ^4", Play(T.Once(T.Down(T.A), T.Down(T.A))));
    }

    [Fact]
    public void AStrayKeyUpIsStillSent()
    {
        Assert.Equal("^4", Play(T.Once(T.Up(T.A))));
    }

    [Fact]
    public void TextWheelAndActionStepsPassThroughInOrder()
    {
        var m = T.Once(MacroStep.TextStep("hello"), MacroStep.Scroll(0, -3), MacroStep.RunAction(new ActionSpec(ActionKinds.MouseClick) { Button = 1 }));
        Assert.Equal(new[] { MacroOpKind.Text, MacroOpKind.Wheel, MacroOpKind.Action }, T.Kinds(MacroSimulator.Ops(m)));
        var ops = MacroSimulator.Ops(m);
        Assert.Equal("hello", ops[0].Text);
        Assert.Equal(-3, ops[1].Y);
        Assert.Equal(ActionKinds.MouseClick, ops[2].Action!.Kind);
    }

    [Fact]
    public void ARecordedTextIsNeverInTheDescriptionOfAnOperation()
    {
        Assert.DoesNotContain("secret", MacroOp.TypeText("secret").ToString());
    }

    [Fact]
    public void UnknownModesPlayOnce()
    {
        Assert.Equal("v4 ^4", Play(T.M("loop-the-loop", T.Tap(T.A))));
    }

    [Fact]
    public void AMacroWithNothingPlayableDoesNothing()
    {
        var m = T.M(MacroModes.Toggle, new MacroStep { Type = "mystery" }, new MacroStep { Type = StepTypes.Text });
        Assert.Empty(MacroSimulator.Play(m));
    }

    [Fact]
    public void ASimulationIsDeterministic()
    {
        var m = T.M(MacroModes.RepeatWhileHeld, T.Down(T.Shift), T.Tap(T.A), T.W(35), T.Up(T.Shift));
        m.GapMs = 15;
        var script = new S { ReleaseAtMs = 333 };
        Assert.Equal(MacroSimulator.Play(m, script), MacroSimulator.Play(m, script));
    }

    // ---- repeatCount

    [Fact]
    public void RepeatCountPlaysThatManyTimesWithTheGapBetween()
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A));
        m.RepeatCount = 3;
        m.GapMs = 100;
        Assert.Equal("v4 ^4 w100 v4 ^4 w100 v4 ^4", Play(m));
    }

    [Fact]
    public void RepeatCountOfOnePlaysOnceWithNoGap()
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A));
        m.RepeatCount = 1;
        m.GapMs = 500;
        Assert.Equal("v4 ^4", Play(m));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(1)]
    [InlineData(4)]
    [InlineData(9)]
    public void ALoopNeverRunsFasterThanOncePerTenMilliseconds(int gap)
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A));
        m.RepeatCount = 4;
        m.GapMs = gap;
        Assert.Equal("v4 ^4 w10 v4 ^4 w10 v4 ^4 w10 v4 ^4", Play(m));
    }

    [Fact]
    public void AGapAboveTheFloorIsKept()
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A));
        m.RepeatCount = 2;
        m.GapMs = 11;
        Assert.Equal("v4 ^4 w11 v4 ^4", Play(m));
    }

    [Fact]
    public void RepeatCountIsCappedAtAThousand()
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A));
        m.RepeatCount = 5000;
        Assert.Equal(1000, MacroSimulator.Ops(m).Count(o => o.Kind == MacroOpKind.KeyDown));
    }

    [Fact]
    public void RepeatCountOfZeroPlaysOnce()
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A));
        m.RepeatCount = 0;
        Assert.Equal("v4 ^4", Play(m));
    }

    [Fact]
    public void RepeatCountTimesAreExact()
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A), T.W(50));
        m.RepeatCount = 3;
        m.GapMs = 25;
        var timed = MacroSimulator.Play(m);
        Assert.Equal("v4 ^4 w50 w25 v4 ^4 w50 w25 v4 ^4 w50", T.Describe(timed.Select(t => t.Op)));
        Assert.Equal(new long[] { 0, 0, 0, 50, 75, 75, 75, 125, 150, 150, 150 }, timed.Select(t => t.AtMs).ToArray());
    }

    // ---- repeatWhileHeld

    private static Macro HeldLoop()
    {
        var m = T.M(MacroModes.RepeatWhileHeld, T.Tap(T.A), T.W(100));
        return m;
    }

    [Fact]
    public void RepeatWhileHeldFinishesTheCurrentPassWhenTheControlIsLetGo()
    {
        // Passes start at 0, 110 and 220 (a 100 ms wait, then the 10 ms floor). The control is let go at 250, inside the third.
        var timed = MacroSimulator.Play(HeldLoop(), new S { ReleaseAtMs = 250 });
        Assert.Equal(3, timed.Count(t => t.Op.Kind == MacroOpKind.KeyDown));
        var last = timed[^1];
        Assert.Equal(MacroOpKind.Wait, last.Op.Kind);   // it ran the third pass to its end (the wait), then stopped
        Assert.Equal(220, last.AtMs);
    }

    [Fact]
    public void RepeatWhileHeldLetGoDuringTheGapStops()
    {
        // The second pass would start at 110; the control is let go at 105, in the gap.
        var timed = MacroSimulator.Play(HeldLoop(), new S { ReleaseAtMs = 105 });
        Assert.Equal(1, timed.Count(t => t.Op.Kind == MacroOpKind.KeyDown));
    }

    [Fact]
    public void RepeatWhileHeldLetGoBeforeItStartsStillPlaysOnePass()
    {
        Assert.Equal("v4 ^4 w100", Play(HeldLoop(), new S { ReleaseAtMs = 0 }));
    }

    [Fact]
    public void RepeatWhileHeldFromAWheelNotchPlaysOnce()
    {
        Assert.Equal("v4 ^4 w100", Play(HeldLoop(), new S { ControlHeld = false }));
    }

    [Fact]
    public void RepeatWhileHeldKeepsGoingUntilTheCapIfNeverLetGo()
    {
        var timed = MacroSimulator.Play(HeldLoop());
        Assert.True(timed[^1].AtMs <= MacroLimits.MaxRunMs);
        Assert.True(timed.Count(t => t.Op.Kind == MacroOpKind.KeyDown) > 5000);
    }

    [Fact]
    public void RepeatWhileHeldUsesTheGap()
    {
        var m = T.M(MacroModes.RepeatWhileHeld, T.Tap(T.A));
        m.GapMs = 40;
        // Passes at 0 and 40; the control is let go at 70, during the second gap, so there is no third.
        Assert.Equal("v4 ^4 w40 v4 ^4 w40", Play(m, new S { ReleaseAtMs = 70 }));
    }

    [Fact]
    public void ARepeatWhileHeldWithOnlyTapsStillPausesBetweenPasses()
    {
        var m = T.M(MacroModes.RepeatWhileHeld, T.Tap(T.A));
        var timed = MacroSimulator.Play(m, new S { ReleaseAtMs = 95 });
        var downs = timed.Where(t => t.Op.Kind == MacroOpKind.KeyDown).Select(t => t.AtMs).ToList();
        Assert.Equal(new long[] { 0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 }.Take(downs.Count).ToArray(), downs.ToArray());
        Assert.InRange(downs.Count, 10, 11);
    }

    // ---- toggle

    [Fact]
    public void ToggleLoopsUntilStopped()
    {
        var m = T.M(MacroModes.Toggle, T.Tap(T.A), T.W(100));
        var timed = MacroSimulator.Play(m, new S { StopAtMs = 500 });
        Assert.Equal(5, timed.Count(t => t.Op.Kind == MacroOpKind.KeyDown));   // passes at 0, 110, 220, 330, 440
        Assert.True(timed[^1].AtMs <= 500);
    }

    [Fact]
    public void ToggleStoppedMidPassReleasesWhatIsHeldAtOnce()
    {
        var m = T.M(MacroModes.Toggle, T.Down(T.A), T.W(1000), T.Up(T.A));
        var timed = MacroSimulator.Play(m, new S { StopAtMs = 300 });
        Assert.Equal("v4 w1000 ^4", T.Describe(timed.Select(t => t.Op)));
        Assert.Equal(300, timed[^1].AtMs);                 // the release comes at the stop, not after the wait
        Assert.Equal(MacroOpKind.KeyUp, timed[^1].Op.Kind);
    }

    [Fact]
    public void AStopBeforeAnythingPlaysNothing()
    {
        Assert.Empty(MacroSimulator.Play(T.M(MacroModes.Toggle, T.Tap(T.A)), new S { StopAtMs = 0 }));
    }

    [Fact]
    public void AToggleWithOnlyTapsStillPausesBetweenPasses()
    {
        var timed = MacroSimulator.Play(T.M(MacroModes.Toggle, T.Tap(T.A)), new S { StopAtMs = 100 });
        Assert.InRange(timed.Count(t => t.Op.Kind == MacroOpKind.KeyDown), 9, 11);
    }

    [Fact]
    public void ToggleWorksForAWheelNotchToo()
    {
        var timed = MacroSimulator.Play(T.M(MacroModes.Toggle, T.Tap(T.A), T.W(50)), new S { ControlHeld = false, StopAtMs = 200 });
        Assert.True(timed.Count(t => t.Op.Kind == MacroOpKind.KeyDown) >= 3);
    }

    [Fact]
    public void ToggleUsesTheGap()
    {
        var m = T.M(MacroModes.Toggle, T.Tap(T.A));
        m.GapMs = 90;
        var downs = MacroSimulator.Play(m, new S { StopAtMs = 250 }).Where(t => t.Op.Kind == MacroOpKind.KeyDown).Select(t => t.AtMs).ToArray();
        Assert.Equal(new long[] { 0, 90, 180 }, downs);
    }

    // ---- the cap, stopping and pausing

    [Fact]
    public void ARunStopsAtTenMinutesAndLetsGo()
    {
        var m = T.M(MacroModes.Toggle, T.Down(T.A), T.W(1000), T.Up(T.A));
        var timed = MacroSimulator.Play(m);
        Assert.All(timed, t => Assert.True(t.AtMs <= MacroLimits.MaxRunMs));
        var ops = timed.Select(t => t.Op).ToList();
        Assert.Equal(ops.Count(o => o.Kind == MacroOpKind.KeyDown), ops.Count(o => o.Kind == MacroOpKind.KeyUp));
    }

    [Fact]
    public void ALongWaitIsShortenedToEndOnTime()
    {
        var m = T.M(MacroModes.Toggle, T.Down(T.A), T.W(60000));
        var timed = MacroSimulator.Play(m);
        Assert.Equal(MacroLimits.MaxRunMs, timed[^2].AtMs + timed[^2].Op.Ms);
        Assert.Equal(MacroOpKind.KeyUp, timed[^1].Op.Kind);
        Assert.Equal(MacroLimits.MaxRunMs, timed[^1].AtMs);
    }

    [Fact]
    public void TheCursorReportsTheCap()
    {
        var c = new MacroCursor(T.M(MacroModes.Toggle, T.Tap(T.A)), true);
        Assert.True(c.TryNext(0, out _));
        Assert.False(c.EndedByCap);
        while (c.TryNext(MacroLimits.MaxRunMs, out _)) { }
        Assert.True(c.EndedByCap);
        Assert.True(c.IsDone);
    }

    [Fact]
    public void StopOnTheCursorReleasesEverythingHeld()
    {
        var c = new MacroCursor(T.M(MacroModes.Toggle, T.Down(T.Ctrl), T.Down(T.A), MacroStep.Mouse(MouseButtons.Middle, MouseActions.Down), T.W(500)), true);
        for (var i = 0; i < 4; i++) Assert.True(c.TryNext(0, out _));      // three downs and the wait
        Assert.Equal(3, c.Held.Count);
        c.Stop();
        var ups = new List<MacroOp>();
        while (c.TryNext(100, out var op)) ups.Add(op);
        Assert.Equal("m^2 ^4 ^E0", T.Describe(ups));
        Assert.Empty(c.Held);
        Assert.True(c.IsDone);
    }

    [Fact]
    public void ACursorThatIsDoneStaysDone()
    {
        var c = new MacroCursor(T.Once(T.Tap(T.A)), true);
        while (c.TryNext(0, out _)) { }
        Assert.False(c.TryNext(0, out _));
        c.Stop();
        Assert.False(c.TryNext(0, out _));
    }

    [Fact]
    public void ACursorCountsPasses()
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A));
        m.RepeatCount = 4;
        var c = new MacroCursor(m, true);
        while (c.TryNext(0, out _)) { }
        Assert.Equal(4, c.PassesCompleted);
    }

    [Fact]
    public void StopsAreIdempotent()
    {
        var c = new MacroCursor(T.M(MacroModes.Toggle, T.Down(T.A), T.W(10)), true);
        Assert.True(c.TryNext(0, out _));
        c.Stop(); c.Stop();
        var ups = new List<MacroOp>();
        while (c.TryNext(0, out var op)) ups.Add(op);
        Assert.Equal("^4", T.Describe(ups));
    }

    [Fact]
    public async Task AStopRequestedFromAnotherThreadIsSeen()
    {
        var c = new MacroCursor(T.M(MacroModes.Toggle, T.Down(T.A), T.W(10)), true);
        Assert.True(c.TryNext(0, out _));
        await Task.Run(c.Stop);
        Assert.True(c.StopRequested);
        Assert.True(c.TryNext(0, out var op));
        Assert.Equal(MacroOpKind.KeyUp, op.Kind);
    }

    // ---- planner details

    [Fact]
    public void KeyStepsMakeDownAndUpOperationsByUsage()
    {
        Assert.Equal("v4 ^4", T.Describe(MacroPlanner.StepOps(T.Tap(T.A))));
        Assert.Equal("v4", T.Describe(MacroPlanner.StepOps(T.Down(T.A))));
        Assert.Equal("^4", T.Describe(MacroPlanner.StepOps(T.Up(T.A))));
    }

    [Fact]
    public void MouseStepsMakeButtonOperations()
    {
        Assert.Equal("mv0 m^0 mv0 m^0", T.Describe(MacroPlanner.StepOps(MacroStep.Mouse(MouseButtons.Left, MouseActions.Click, 2))));
        Assert.Equal("mv3", T.Describe(MacroPlanner.StepOps(MacroStep.Mouse(MouseButtons.Back, MouseActions.Down))));
        Assert.Equal("m^4", T.Describe(MacroPlanner.StepOps(MacroStep.Mouse(MouseButtons.Forward, MouseActions.Up))));
        Assert.Equal("mv2 m^2", T.Describe(MacroPlanner.StepOps(MacroStep.Mouse(MouseButtons.Middle))));
        Assert.Equal("mv1", T.Describe(MacroPlanner.StepOps(MacroStep.Mouse(MouseButtons.Right, MouseActions.Down))));
    }

    [Fact]
    public void ATextStepWithNoTextIsSkipped()
    {
        Assert.Empty(MacroPlanner.StepOps(MacroStep.TextStep("")));
        Assert.Single(MacroPlanner.StepOps(MacroStep.TextStep(" ")));
    }

    [Fact]
    public void ShortcutAndSystemActionsBecomeActionOperations()
    {
        var shortcut = MacroStep.RunAction(new ActionSpec(ActionKinds.Shortcut) { Target = "ctrl+shift+t" });
        var copy = MacroStep.RunAction(new ActionSpec(ActionKinds.Shortcut) { Preset = "copy" });
        var media = MacroStep.RunAction(new ActionSpec(ActionKinds.Media) { MediaKey = "playPause" });
        var typed = MacroStep.RunAction(new ActionSpec(ActionKinds.TypeText) { Target = "hi" });
        var launch = MacroStep.RunAction(new ActionSpec(ActionKinds.Launch) { Target = "notepad.exe" });
        var scroll = MacroStep.RunAction(new ActionSpec(ActionKinds.ScrollStep) { Direction = "down" });
        foreach (var s in new[] { shortcut, copy, media, typed, launch, scroll })
            Assert.Equal(MacroOpKind.Action, Assert.Single(MacroPlanner.StepOps(s)).Kind);
    }

    [Fact]
    public void OnlyFiveHundredStepsOfAHugeMacroPlay()
    {
        var m = T.Once(Enumerable.Range(0, 800).Select(_ => T.W(10)).ToArray());
        Assert.Equal(500, MacroSimulator.Ops(m).Count);
    }
}
