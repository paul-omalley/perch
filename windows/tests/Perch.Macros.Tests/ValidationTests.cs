using Perch.Core.Config;
using Perch.Macros.Core;
using Xunit;

namespace Perch.Macros.Tests;

public class ValidationTests
{
    [Theory]
    [InlineData(null, 10)]
    [InlineData(0, 10)]
    [InlineData(-5, 10)]
    [InlineData(9, 10)]
    [InlineData(10, 10)]
    [InlineData(250, 250)]
    [InlineData(60000, 60000)]
    [InlineData(60001, 60000)]
    [InlineData(1_000_000, 60000)]
    public void WaitsAreClampedToTenAndSixtyThousand(int? ms, int expected)
    {
        var m = T.Once(new MacroStep { Type = StepTypes.Wait, Ms = ms });
        Assert.Equal(expected, MacroValidator.Normalise(m).Steps[0].Ms);
        var op = Assert.Single(MacroPlanner.StepOps(m.Steps[0]));
        Assert.Equal(expected, op.Ms);
    }

    [Theory]
    [InlineData(null, 1)]
    [InlineData(0, 1)]
    [InlineData(-3, 1)]
    [InlineData(1, 1)]
    [InlineData(7, 7)]
    [InlineData(1000, 1000)]
    [InlineData(1001, 1000)]
    [InlineData(99999, 1000)]
    public void RepeatCountIsClampedToOneAndAThousand(int? count, int expected)
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A));
        m.RepeatCount = count;
        Assert.Equal(expected, MacroValidator.Normalise(m).RepeatCount);
        Assert.Equal(expected, m.EffectiveRepeatCount);
    }

    [Theory]
    [InlineData(null, null)]
    [InlineData(-1, 0)]
    [InlineData(0, 0)]
    [InlineData(5, 5)]
    [InlineData(60000, 60000)]
    [InlineData(70000, 60000)]
    public void GapIsClampedToZeroAndSixtyThousand(int? gap, int? expected)
    {
        var m = T.M(MacroModes.RepeatCount, T.Tap(T.A));
        m.GapMs = gap;
        Assert.Equal(expected, MacroValidator.Normalise(m).GapMs);
    }

    [Fact]
    public void UnknownModesPlayOnceAndUnknownIfRunningIgnores()
    {
        var m = T.M("spin", T.Tap(T.A));
        m.IfRunning = "explode";
        var n = MacroValidator.Normalise(m);
        Assert.Equal(MacroModes.Once, n.Mode);
        Assert.Equal(MacroIfRunning.Ignore, n.IfRunning);
        Assert.Equal(MacroModes.Once, m.EffectiveMode);
    }

    [Fact]
    public void ModesAreReadIgnoringCase()
    {
        Assert.Equal(MacroModes.RepeatWhileHeld, MacroModes.Normalise("REPEATWHILEHELD"));
        Assert.Equal(MacroModes.Once, MacroModes.Normalise(null));
    }

    [Fact]
    public void MoreThanFiveHundredStepsAreCutAndReported()
    {
        var m = T.Once(Enumerable.Range(0, 520).Select(_ => T.Tap(T.A)).ToArray());
        Assert.Equal(500, MacroValidator.Normalise(m).Steps.Count);
        Assert.Contains(MacroValidator.Validate(m), p => p.Contains("500"));
        Assert.Equal(1000, MacroPlanner.PassOps(m).Count);   // 500 taps of two operations each
    }

    [Fact]
    public void ExactlyFiveHundredStepsIsFine()
    {
        var m = T.Once(Enumerable.Range(0, 500).Select(_ => T.Tap(T.A)).ToArray());
        Assert.Equal(500, MacroValidator.Normalise(m).Steps.Count);
        Assert.Empty(MacroValidator.Validate(m));
    }

    [Fact]
    public void AMacroWithNoStepsIsReported()
    {
        Assert.Contains(MacroValidator.Validate(T.Once()), p => p.Contains("at least one step"));
    }

    [Theory]
    [InlineData(0, false)]
    [InlineData(3, false)]
    [InlineData(0x04, true)]
    [InlineData(0x65, true)]
    [InlineData(0xE0, true)]
    [InlineData(0xE7, true)]
    [InlineData(0xE8, false)]
    [InlineData(0x100, false)]
    [InlineData(-1, false)]
    public void KeyUsagesMustBeKeyboardUsages(int usage, bool keyboard)
    {
        Assert.Equal(keyboard, UsageKeys.IsKeyboardUsage(usage));
        if (!keyboard)
        {
            Assert.NotNull(MacroValidator.StepProblem(T.Tap(usage)));
            Assert.Empty(MacroPlanner.StepOps(T.Tap(usage)));
        }
    }

    [Fact]
    public void AKeyStepWithoutAKeyIsAProblem()
    {
        Assert.NotNull(MacroValidator.StepProblem(new MacroStep { Type = StepTypes.Key }));
    }

    [Fact]
    public void AKeyWindowsCannotPressIsReportedAndSkipped()
    {
        var step = T.Tap(0x66);   // Power: in the keyboard range, but not a key Windows reports with a scan code
        Assert.Contains("cannot press", MacroValidator.StepProblem(step));
        Assert.Empty(MacroPlanner.StepOps(step));
    }

    [Fact]
    public void AKeyStepWithoutAnActionTaps()
    {
        var step = new MacroStep { Type = StepTypes.Key, Usage = T.A };
        Assert.Null(MacroValidator.StepProblem(step));
        Assert.Equal("v4 ^4", T.Describe(MacroPlanner.StepOps(step)));
        Assert.Equal("tap", MacroValidator.Normalise(T.Once(step)).Steps[0].GetActionName());
    }

    [Fact]
    public void AKeyStepWithAnUnknownActionIsSkipped()
    {
        var step = T.Tap(T.A);
        step.SetActionName("smash");
        Assert.NotNull(MacroValidator.StepProblem(step));
        Assert.Empty(MacroPlanner.StepOps(step));
    }

    [Theory]
    [InlineData(null, 1)]
    [InlineData(0, 1)]
    [InlineData(1, 1)]
    [InlineData(2, 2)]
    [InlineData(3, 3)]
    [InlineData(4, 3)]
    [InlineData(50, 3)]
    public void ClickCountIsOneToThree(int? count, int clicks)
    {
        var step = MacroStep.Mouse(MouseButtons.Left, MouseActions.Click, count);
        Assert.Equal(clicks * 2, MacroPlanner.StepOps(step).Count);
        if (count.HasValue) Assert.Equal(clicks, MacroValidator.Normalise(T.Once(step)).Steps[0].Count);
    }

    [Fact]
    public void AnUnknownMouseButtonIsReportedAndSkipped()
    {
        var step = MacroStep.Mouse("thumb");
        Assert.NotNull(MacroValidator.StepProblem(step));
        Assert.Empty(MacroPlanner.StepOps(step));
    }

    [Fact]
    public void ScrollIsClampedAndAZeroScrollIsReported()
    {
        var big = MacroStep.Scroll(500, -500);
        var op = Assert.Single(MacroPlanner.StepOps(big));
        Assert.Equal(100, op.X);
        Assert.Equal(-100, op.Y);
        var n = MacroValidator.Normalise(T.Once(big)).Steps[0];
        Assert.Equal(100, n.X);
        Assert.Equal(-100, n.Y);
        Assert.NotNull(MacroValidator.StepProblem(MacroStep.Scroll(0, 0)));
        Assert.Empty(MacroPlanner.StepOps(MacroStep.Scroll(0, 0)));
        Assert.Empty(MacroPlanner.StepOps(MacroStep.Scroll(double.NaN, double.NaN)));
    }

    [Theory]
    [InlineData(ActionKinds.Shortcut, true)]
    [InlineData(ActionKinds.System, true)]
    [InlineData(ActionKinds.Media, true)]
    [InlineData(ActionKinds.Launch, true)]
    [InlineData(ActionKinds.TypeText, true)]
    [InlineData(ActionKinds.MouseClick, true)]
    [InlineData(ActionKinds.ScrollStep, true)]
    [InlineData(ActionKinds.Shell, false)]
    [InlineData("macro", false)]
    [InlineData(ActionKinds.Press, false)]
    [InlineData(ActionKinds.Gesture, false)]
    [InlineData(ActionKinds.ScrollMode, false)]
    [InlineData(ActionKinds.Effects, false)]
    [InlineData(ActionKinds.None, false)]
    [InlineData("anythingElse", false)]
    public void OnlyTheAllowedActionKindsMayBeStepActions(string kind, bool allowed)
    {
        Assert.Equal(allowed, MacroKinds.IsAllowedStepAction(kind));
        var spec = new ActionSpec(kind) { Target = "ctrl+c", SystemAction = "lock", MediaKey = "mute", Direction = "up" };
        var step = MacroStep.RunAction(spec);
        if (!allowed)
        {
            Assert.Empty(MacroPlanner.StepOps(step));
            Assert.NotNull(MacroValidator.StepProblem(step));
        }
    }

    [Fact]
    public void AShellActionIsNeverRunByAMacro()
    {
        var step = MacroStep.RunAction(new ActionSpec(ActionKinds.Shell) { Target = "calc.exe" });
        Assert.Empty(MacroPlanner.StepOps(step));
        Assert.Contains("cannot run", MacroValidator.StepProblem(step));
    }

    [Fact]
    public void AnotherMacroIsNeverRunByAMacro()
    {
        var step = MacroStep.RunAction(MacroKinds.SpecFor(T.Id2));
        Assert.Empty(MacroPlanner.StepOps(step));
        Assert.NotNull(MacroValidator.StepProblem(step));
    }

    [Fact]
    public void AnActionThatDoesNothingOnWindowsIsSkipped()
    {
        var step = MacroStep.RunAction(new ActionSpec(ActionKinds.Shortcut) { KeyCode = 8, Modifiers = new List<string> { "command" } });   // a Mac shortcut with no Windows meaning
        Assert.Empty(MacroPlanner.StepOps(step));
        Assert.Contains("nothing on Windows", MacroValidator.StepProblem(step));
    }

    [Fact]
    public void AnActionStepWithNoActionIsAProblem()
    {
        Assert.NotNull(MacroValidator.StepProblem(new MacroStep { Type = StepTypes.Action }));
    }

    [Theory]
    [InlineData("5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11", true)]
    [InlineData("5B0B0D4E-0C1A-4D7E-9A77-6B4F0F9A2C11", false)]
    [InlineData("not-a-uuid", false)]
    [InlineData("", false)]
    [InlineData(null, false)]
    public void IdsAreLowerCaseUuids(string? id, bool valid) => Assert.Equal(valid, MacroValidator.IsValidId(id));

    [Fact]
    public void NormaliseMakesAMissingIdAndNameButChangesNothingElse()
    {
        var m = new Macro { Mode = MacroModes.Toggle, Steps = { T.Tap(T.A) } };
        var n = MacroValidator.Normalise(m);
        Assert.True(MacroValidator.IsValidId(n.Id));
        Assert.Equal("Macro", n.Name);
        Assert.Equal("", m.Id);
        Assert.Equal(MacroModes.Toggle, n.Mode);
    }

    [Fact]
    public void NormaliseKeepsAnExistingIdEvenIfItIsNotAUuid()
    {
        var m = T.Once(T.Tap(T.A));
        m.Id = "Legacy-ID";
        Assert.Equal("Legacy-ID", MacroValidator.Normalise(m).Id);
        Assert.Contains(MacroValidator.Validate(m), p => p.Contains("UUID"));
    }

    [Fact]
    public void NormaliseKeepsUnknownStepsAndMembers()
    {
        var m = ConfigJson.Deserialize<Macro>("""{"id":"x","name":"n","extra1":1,"steps":[{"type":"warp","level":9},{"type":"wait","ms":1}]}""")!;
        var n = MacroValidator.Normalise(m);
        Assert.Equal("warp", n.Steps[0].Type);
        Assert.Equal(9, n.Steps[0].Extra!["level"].GetInt32());
        Assert.Equal(1, n.Extra!["extra1"].GetInt32());
        Assert.Equal(10, n.Steps[1].Ms);
        Assert.Equal(1, m.Steps[1].Ms);   // the original is untouched
    }

    [Fact]
    public void AMacroWithoutANameIsReported()
    {
        var m = T.Once(T.Tap(T.A));
        m.Name = "  ";
        Assert.Contains(MacroValidator.Validate(m), p => p.Contains("name"));
    }

    [Fact]
    public void AGoodMacroHasNoProblems()
    {
        var m = T.Once(T.Down(T.Ctrl), T.Tap(T.A), T.Up(T.Ctrl), T.W(50), MacroStep.TextStep("hi"), MacroStep.Mouse(), MacroStep.Scroll(0, -2));
        Assert.Empty(MacroValidator.Validate(m));
    }
}
