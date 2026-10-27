using Perch.Macros.Core;
using Xunit;

namespace Perch.Macros.Tests;

/// <summary>
/// What the automation API's macro jobs stand on: starting a macro once without ever stopping one that is playing, the answer a full player gives (the old macro.run said "Started" whatever happened),
/// which step is playing, and that stopping lets go of everything held, last pressed first. A fake player: nothing here types or clicks.
/// </summary>
public class ApiRunTests
{
    private static Macro Mac(string id, params MacroStep[] steps) => new() { Id = id, Name = id, Mode = MacroModes.Once, Steps = steps.ToList() };
    private static string Id(int n) => $"00000000-0000-4000-8000-{n:D12}";

    [Fact]
    public void StartOnceStartsOneRunThatCannotBeHeld()
    {
        var d = new MacroDispatcher();
        var start = Assert.Single(d.StartOnce(Mac(T.Id1, T.Tap(T.A)), "api:run"));
        Assert.Equal(MacroCommandKind.Start, start.Kind);
        Assert.False(start.ControlHeld);
        Assert.Equal(MacroDownOutcome.Started, d.LastOutcome);
        Assert.Contains(T.Id1, d.RunningMacroIds);
    }

    [Fact]
    public void StartOnceNeverStopsOrRestartsAMacroThatIsPlaying()
    {
        var d = new MacroDispatcher();
        var toggle = new Macro { Id = T.Id1, Name = "T", Mode = MacroModes.Toggle, IfRunning = MacroIfRunning.Restart, Steps = { T.W(100) } };
        d.StartOnce(toggle, "api:run");
        Assert.Empty(d.StartOnce(toggle, "api:run"));              // a press would stop it (toggle) or restart it: the API refuses
        Assert.Equal(MacroDownOutcome.Ignored, d.LastOutcome);
        Assert.Equal(1, d.ActiveCount);
    }

    [Fact]
    public void ANinthMacroIsBusyButASecondRunOfThePlayingOneIsNotCountedTwice()
    {
        var d = new MacroDispatcher();
        for (var i = 1; i <= MacroLimits.MaxConcurrentRuns; i++) Assert.Single(d.StartOnce(Mac(Id(i), T.W(100)), "api:run"));
        Assert.Empty(d.StartOnce(Mac(Id(99), T.W(100)), "api:run"));
        Assert.Equal(MacroDownOutcome.Busy, d.LastOutcome);
        Assert.Equal(MacroLimits.MaxConcurrentRuns, d.ActiveCount);
    }

    [Fact]
    public void AMacroThatIsBeingStoppedMayStartAgainAfterItHasLetGo()
    {
        var d = new MacroDispatcher();
        var first = Assert.Single(d.StartOnce(Mac(T.Id1, T.W(100)), "api:run"));
        d.Stop(T.Id1);
        Assert.DoesNotContain(T.Id1, d.RunningMacroIds);
        var again = Assert.Single(d.StartOnce(Mac(T.Id1, T.W(100)), "api:run"));
        Assert.Equal(first.RunId, again.WaitForRunId);              // it waits for the old run to finish letting go
    }

    [Fact]
    public void ThePressOfAControlSaysWhatItDid()
    {
        var d = new MacroDispatcher();
        var ignore = Mac(T.Id1, T.W(100));
        d.Down(ignore, "mouse:6", false);
        Assert.Equal(MacroDownOutcome.Started, d.LastOutcome);
        d.Down(ignore, "mouse:6", false);
        Assert.Equal(MacroDownOutcome.Ignored, d.LastOutcome);
        var stop = new Macro { Id = T.Id2, Name = "S", Mode = MacroModes.Once, IfRunning = MacroIfRunning.Stop, Steps = { T.W(100) } };
        d.Down(stop, "mouse:7", false); d.Down(stop, "mouse:7", false);
        Assert.Equal(MacroDownOutcome.Stopped, d.LastOutcome);
        var d2 = new MacroDispatcher();
        for (var i = 1; i <= MacroLimits.MaxConcurrentRuns; i++) d2.Down(Mac(Id(i), T.W(100)), "k" + i, false);
        Assert.Empty(d2.Down(Mac(Id(99), T.W(100)), "k99", false));
        Assert.Equal(MacroDownOutcome.Busy, d2.LastOutcome);
    }

    [Fact]
    public void EachOperationKnowsTheStepItCameFrom()
    {
        var m = Mac(T.Id1, T.Tap(T.A), MacroStep.TextStep(""), MacroStep.Mouse(MouseButtons.Left, MouseActions.Click, 2), T.W(10));
        var planned = MacroPlanner.PassSteps(m);
        Assert.Equal(new[] { 0, 0, 2, 2, 2, 2, 3 }, planned.Select(p => p.Step).ToArray());
        Assert.Equal(MacroPlanner.PassOps(m), planned.Select(p => p.Op).ToList());
    }

    [Fact]
    public void TheCursorSaysWhichStepIsPlayingAndMinusOneBetweenPasses()
    {
        var m = new Macro { Id = T.Id1, Name = "R", Mode = MacroModes.RepeatCount, RepeatCount = 2, GapMs = 0, Steps = { T.Tap(T.A), T.W(50) } };
        var cursor = new MacroCursor(m, controlHeld: false);
        var seen = new List<int>();
        long clock = 0;
        while (cursor.TryNext(clock, out var op)) { seen.Add(cursor.CurrentStep); if (op.Kind == MacroOpKind.Wait) clock += op.Ms; }
        Assert.Equal(new[] { 0, 0, 1, -1, 0, 0, 1 }, seen);          // key down, key up, wait, the pause between passes, then the same again
        Assert.Equal(2, cursor.PassesCompleted);
    }

    [Fact]
    public void StoppingLetsGoOfEverythingHeldLastPressedFirst()
    {
        var m = Mac(T.Id1, T.Down(T.Shift), MacroStep.Mouse(MouseButtons.Left, MouseActions.Down), T.W(5000), T.Up(T.Shift));
        var cursor = new MacroCursor(m, controlHeld: false);
        Assert.True(cursor.TryNext(0, out _));                       // shift down
        Assert.True(cursor.TryNext(0, out _));                       // button down
        cursor.Stop();                                               // what a job's cancel and "macro stop" do, from another thread
        var letGo = new List<MacroOp>();
        while (cursor.TryNext(10, out var op)) letGo.Add(op);
        Assert.Equal(new[] { MacroOpKind.MouseUp, MacroOpKind.KeyUp }, letGo.Select(o => o.Kind).ToArray());
        Assert.True(cursor.StopRequested);
        Assert.Empty(cursor.Held);
    }

    [Fact]
    public void ARunThatReachesTheCapEndsByTheCapNotByAStop()
    {
        var m = new Macro { Id = T.Id1, Name = "T", Mode = MacroModes.Toggle, Steps = { T.Down(T.A), T.W(50_000) } };
        var cursor = new MacroCursor(m, controlHeld: false);
        long clock = 0;
        while (cursor.TryNext(clock, out var op)) if (op.Kind == MacroOpKind.Wait) clock += op.Ms;
        Assert.True(cursor.EndedByCap);
        Assert.False(cursor.StopRequested);
    }
}

/// <summary>What changed in the macro list, for macro.changed about edits the API did not make (mirrors MacroChangesTests in MacroApiTests.swift).</summary>
public class MacroChangesTests
{
    private static Dictionary<string, (string Name, string Json)> List(params (string Id, string Name, string Json)[] macros) => macros.ToDictionary(m => m.Id, m => (m.Name, m.Json));
    private static string J(string name, int wait = 10) => $$"""{"id":"x","name":"{{name}}","steps":[{"type":"wait","ms":{{wait}}}]}""";

    [Fact]
    public void ANewAGoneAndAChangedMacroAreSaidSo()
    {
        var old = List(("a", "A", J("A")), ("b", "B", J("B")), ("c", "C", J("C")));
        var now = List(("a", "A", J("A")), ("b", "B", J("B", 20)), ("d", "D", J("D")));
        Assert.Equal(new[] { new MacroChange("b", "update", "B"), new MacroChange("c", "delete", "C"), new MacroChange("d", "create", "D") }, MacroChanges.Diff(old, now));
    }

    [Fact]
    public void AChangeOfNameAloneIsARename()
    {
        Assert.Equal(new[] { new MacroChange("a", "rename", "Alpha") }, MacroChanges.Diff(List(("a", "A", J("A"))), List(("a", "Alpha", J("Alpha")))));
        Assert.Equal(new[] { new MacroChange("a", "update", "Alpha") }, MacroChanges.Diff(List(("a", "A", J("A"))), List(("a", "Alpha", J("Alpha", 99)))));
    }

    [Fact]
    public void NothingChangedIsNothingAndIdsAreComparedInLowerCase()
    {
        Assert.Empty(MacroChanges.Diff(List(("a", "A", J("A"))), List(("a", "A", J("A")))));
        Assert.Empty(MacroChanges.Diff(List(("A", "A", J("A"))), List(("a", "A", J("A")))));
    }

    [Fact]
    public void ACreateThatIsThenEditedStaysACreateAndADeleteWins()
    {
        var created = new MacroChange("a", "create", "New");
        Assert.Equal(new MacroChange("a", "create", "Named"), MacroChanges.Merge(created, new MacroChange("a", "rename", "Named")));
        Assert.Equal("delete", MacroChanges.Merge(created, new MacroChange("a", "delete", "Named")).Action);
        Assert.Equal("update", MacroChanges.Merge(new MacroChange("a", "update", "A"), new MacroChange("a", "update", "A")).Action);
    }
}
