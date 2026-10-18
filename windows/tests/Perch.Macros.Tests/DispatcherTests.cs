using Perch.Macros.Core;
using Xunit;

namespace Perch.Macros.Tests;

public class DispatcherTests
{
    private static Macro Mac(string id, string mode = MacroModes.Once, string? ifRunning = null) =>
        new() { Id = id, Name = id, Mode = mode, IfRunning = ifRunning, Steps = { T.Tap(T.A) } };

    private static string Id(int n) => $"00000000-0000-4000-8000-{n:D12}";

    [Fact]
    public void ADownStartsARun()
    {
        var d = new MacroDispatcher();
        var cmds = d.Down(Mac(T.Id1), "mouse:6", instant: false);
        var start = Assert.Single(cmds);
        Assert.Equal(MacroCommandKind.Start, start.Kind);
        Assert.True(start.ControlHeld);
        Assert.Null(start.WaitForRunId);
        Assert.True(d.IsRunning(T.Id1));
        Assert.Equal(1, d.ActiveCount);
    }

    [Fact]
    public void AnInstantTriggerCannotBeHeld()
    {
        var d = new MacroDispatcher();
        var start = Assert.Single(d.Down(Mac(T.Id1, MacroModes.RepeatWhileHeld), "wheel:0", instant: true));
        Assert.False(start.ControlHeld);
        Assert.Empty(d.Up("wheel:0"));
    }

    [Fact]
    public void LettingGoReleasesTheRunThatControlStarted()
    {
        var d = new MacroDispatcher();
        var start = d.Down(Mac(T.Id1, MacroModes.RepeatWhileHeld), "mouse:6", false)[0];
        var up = Assert.Single(d.Up("mouse:6"));
        Assert.Equal(MacroCommandKind.Release, up.Kind);
        Assert.Equal(start.RunId, up.RunId);
        Assert.Empty(d.Up("mouse:6"));                     // only once
    }

    [Fact]
    public void LettingGoOfAnotherControlDoesNothing()
    {
        var d = new MacroDispatcher();
        d.Down(Mac(T.Id1, MacroModes.RepeatWhileHeld), "mouse:6", false);
        Assert.Empty(d.Up("mouse:7"));
    }

    [Fact]
    public void IgnoreMeansAPressWhileRunningDoesNothing()
    {
        var d = new MacroDispatcher();
        var m = Mac(T.Id1, ifRunning: MacroIfRunning.Ignore);
        d.Down(m, "a", false);
        Assert.Empty(d.Down(m, "b", false));
        Assert.Equal(1, d.ActiveCount);
    }

    [Fact]
    public void TheDefaultIsToIgnore()
    {
        var d = new MacroDispatcher();
        var m = Mac(T.Id1);
        d.Down(m, "a", false);
        Assert.Empty(d.Down(m, "a", false));
    }

    [Fact]
    public void StopMeansAPressWhileRunningStopsIt()
    {
        var d = new MacroDispatcher();
        var m = Mac(T.Id1, ifRunning: MacroIfRunning.Stop);
        var run = d.Down(m, "a", false)[0].RunId;
        var cmds = d.Down(m, "a", false);
        var cancel = Assert.Single(cmds);
        Assert.Equal(MacroCommandKind.Cancel, cancel.Kind);
        Assert.Equal(run, cancel.RunId);
        Assert.False(d.IsRunning(T.Id1));
    }

    [Fact]
    public void RestartStopsTheOldRunAndStartsANewOneAfterIt()
    {
        var d = new MacroDispatcher();
        var m = Mac(T.Id1, ifRunning: MacroIfRunning.Restart);
        var first = d.Down(m, "a", false)[0].RunId;
        var cmds = d.Down(m, "b", false);
        Assert.Equal(2, cmds.Count);
        Assert.Equal(MacroCommandKind.Cancel, cmds[0].Kind);
        Assert.Equal(first, cmds[0].RunId);
        Assert.Equal(MacroCommandKind.Start, cmds[1].Kind);
        Assert.NotEqual(first, cmds[1].RunId);
        Assert.Equal(first, cmds[1].WaitForRunId);
    }

    [Theory]
    [InlineData(MacroIfRunning.Ignore)]
    [InlineData(MacroIfRunning.Restart)]
    [InlineData(MacroIfRunning.Stop)]
    public void AToggleAlwaysMeansStop(string ifRunning)
    {
        var d = new MacroDispatcher();
        var m = Mac(T.Id1, MacroModes.Toggle, ifRunning);
        var run = d.Down(m, "a", false)[0].RunId;
        var cmds = d.Down(m, "a", false);
        var cancel = Assert.Single(cmds);
        Assert.Equal(MacroCommandKind.Cancel, cancel.Kind);
        Assert.Equal(run, cancel.RunId);
    }

    [Fact]
    public void AfterARunFinishesAPressStartsANewOne()
    {
        var d = new MacroDispatcher();
        var m = Mac(T.Id1);
        var run = d.Down(m, "a", false)[0].RunId;
        d.Finished(run);
        Assert.Equal(0, d.ActiveCount);
        var again = Assert.Single(d.Down(m, "a", false));
        Assert.Equal(MacroCommandKind.Start, again.Kind);
        Assert.Null(again.WaitForRunId);
    }

    [Fact]
    public void ANewPressWhileTheOldRunIsStillLettingGoWaitsForIt()
    {
        var d = new MacroDispatcher();
        var m = Mac(T.Id1, MacroModes.Toggle);
        var run = d.Down(m, "a", false)[0].RunId;
        d.Down(m, "a", false);                              // stops it; it has not finished yet
        var start = Assert.Single(d.Down(m, "a", false));
        Assert.Equal(MacroCommandKind.Start, start.Kind);
        Assert.Equal(run, start.WaitForRunId);
    }

    [Fact]
    public void AtMostEightMacrosRunAtOnce()
    {
        var d = new MacroDispatcher();
        for (var i = 1; i <= 8; i++) Assert.Single(d.Down(Mac(Id(i)), "c" + i, false));
        Assert.Equal(8, d.ActiveCount);
        Assert.Empty(d.Down(Mac(Id(9)), "c9", false));
        Assert.Equal(8, d.ActiveCount);
        Assert.False(d.IsRunning(Id(9)));
    }

    [Fact]
    public void AFinishedRunMakesRoomForAnother()
    {
        var d = new MacroDispatcher();
        var runs = new List<int>();
        for (var i = 1; i <= 8; i++) runs.Add(d.Down(Mac(Id(i)), "c" + i, false)[0].RunId);
        Assert.Empty(d.Down(Mac(Id(9)), "c9", false));
        d.Finished(runs[3]);
        Assert.Single(d.Down(Mac(Id(9)), "c9", false));
    }

    [Fact]
    public void RestartingAtTheLimitStillWorks()
    {
        var d = new MacroDispatcher();
        for (var i = 2; i <= 8; i++) d.Down(Mac(Id(i)), "c" + i, false);
        var m = Mac(Id(1), ifRunning: MacroIfRunning.Restart);
        d.Down(m, "x", false);
        Assert.Equal(8, d.ActiveCount);
        var cmds = d.Down(m, "x", false);
        Assert.Equal(new[] { MacroCommandKind.Cancel, MacroCommandKind.Start }, cmds.Select(c => c.Kind).ToArray());
        Assert.NotNull(cmds[1].WaitForRunId);                          // the new run waits for the old one, so only eight ever play
        Assert.Empty(d.Down(Mac(Id(9)), "c9", false));                 // and nothing else gets in meanwhile
    }

    [Fact]
    public void TheSameMacroIsOneRunNotMany()
    {
        var d = new MacroDispatcher();
        var m = Mac(T.Id1);
        for (var i = 0; i < 20; i++) d.Down(m, "a", false);
        Assert.Equal(1, d.ActiveCount);
    }

    [Fact]
    public void StopAllCancelsEveryRunOnce()
    {
        var d = new MacroDispatcher();
        d.Down(Mac(Id(1)), "a", false);
        d.Down(Mac(Id(2)), "b", false);
        var cmds = d.StopAll();
        Assert.Equal(2, cmds.Count);
        Assert.All(cmds, c => Assert.Equal(MacroCommandKind.Cancel, c.Kind));
        Assert.Empty(d.StopAll());
    }

    [Fact]
    public void StopOneMacroLeavesTheOthers()
    {
        var d = new MacroDispatcher();
        d.Down(Mac(Id(1)), "a", false);
        d.Down(Mac(Id(2)), "b", false);
        Assert.Single(d.Stop(Id(1)));
        Assert.False(d.IsRunning(Id(1)));
        Assert.True(d.IsRunning(Id(2)));
    }

    [Fact]
    public void IdsAreComparedIgnoringCase()
    {
        var d = new MacroDispatcher();
        d.Down(Mac(T.Id1), "a", false);
        Assert.True(d.IsRunning(T.Id1.ToUpperInvariant()));
    }

    [Fact]
    public void ARunReleasedByItsOwnControlIsNotReleasedAgainByAnother()
    {
        var d = new MacroDispatcher();
        var m = Mac(T.Id1, MacroModes.RepeatWhileHeld, MacroIfRunning.Restart);
        d.Down(m, "a", false);
        var cmds = d.Down(m, "b", false);                  // restarted by a second control: it now owns the run
        Assert.Empty(d.Up("a"));
        Assert.Single(d.Up("b"));
        Assert.Equal(2, cmds.Count);
    }
}
