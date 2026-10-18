using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class GestureControllerTests
{
    private sealed class FakeOutput : IGestureOutput
    {
        public List<string> Log = new();
        public List<ActionSpec> Fired = new();
        public bool Frozen;
        public void BeginFeedback() => Log.Add("begin");
        public void AddMovement(double dx, double dy) { }
        public void UpdateFeedback(GestureDirection? direction, string? title, bool cancelled = false) => Log.Add($"update {direction?.Key() ?? "-"} {title ?? "-"}{(cancelled ? " cancelled" : "")}");
        public void FinishFeedback(double labelLingerSeconds) => Log.Add($"finish {labelLingerSeconds}");
        public void SetPointerFrozen(bool frozen) { Frozen = frozen; }
        public void Fire(ActionSpec action) { Fired.Add(action); Log.Add("fire " + action.Kind); }
        public string? TitleOf(ActionSpec? action) => action?.SystemAction ?? action?.Kind;
    }

    private static GestureSpec Spec(bool feedback)
    {
        var s = new GestureSpec { Threshold = 100, ShowFeedback = feedback };
        s.Actions["tap"] = new ActionSpec(ActionKinds.MouseClick) { Button = 3 };
        s.Actions["up"] = new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" };
        s.Actions["right"] = new ActionSpec(ActionKinds.Shortcut) { Target = "ctrl+right" };
        return s;
    }

    private static void Roll(GestureController g, double dx, double dy, double t0 = 0, int steps = 20)
    {
        for (var i = 0; i < steps; i++) g.Moved(dx / steps, dy / steps, t0 + i * 0.01);
    }

    [Fact]
    public void WithFeedbackASwipeIsPreviewedAndRunsOnRelease()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("b", Spec(true), 0);
        Assert.True(o.Frozen);
        Roll(g, 0, -150);
        Assert.Empty(o.Fired);                                  // not yet
        Assert.Contains("update up missionControl", o.Log);
        var outcome = g.End("b");
        Assert.Equal(GestureDirection.Up, outcome!.Value.Direction);
        Assert.Single(o.Fired);
        Assert.Equal("system", o.Fired[0].Kind);
        Assert.False(o.Frozen);
        Assert.Contains("finish 0.4", o.Log);
    }

    [Fact]
    public void ATapRunsTheTapAction()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("b", Spec(true), 0);
        Roll(g, 6, -4);
        g.End("b");
        Assert.Equal("mouseClick", o.Fired.Single().Kind);
    }

    [Fact]
    public void ACancelledGestureRunsNothingAndSaysSo()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("b", Spec(true), 0);
        Roll(g, 160, -160);
        var outcome = g.End("b");
        Assert.True(outcome!.Value.IsCancelled);
        Assert.Empty(o.Fired);
        Assert.Contains("update - - cancelled", o.Log);
    }

    [Fact]
    public void ASwipeWithNoActionShowsNoActionAndRunsNothing()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("b", Spec(true), 0);
        Roll(g, 0, 150);
        g.End("b");
        Assert.Contains("update down No action", o.Log);
        Assert.Empty(o.Fired);
    }

    [Fact]
    public void WithoutFeedbackTheActionRunsAsSoonAsTheSwipeIsLongEnoughAndThenCanRepeat()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("b", Spec(false), 0);
        Assert.DoesNotContain("begin", o.Log);
        Roll(g, 0, -150, 0);
        Assert.Single(o.Fired);                                 // ran before the release
        Roll(g, 150, 0, 0.5);                                   // swipe the other way without letting go
        Assert.Equal(2, o.Fired.Count);
        g.End("b");
        Assert.Equal(2, o.Fired.Count);                         // letting go afterwards is not a tap
    }

    [Fact]
    public void RollingOnTheSameWayDoesNotRunItAgainButAPauseDoes()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("b", Spec(false), 0);
        Roll(g, 0, -150, 0, 30);          // 0 to 0.29 s: one run
        Roll(g, 0, -150, 0.30, 30);       // continuous rolling the same way: no second run
        Assert.Single(o.Fired);
        Roll(g, 0, -150, 2.0, 30);        // after a pause it counts again
        Assert.Equal(2, o.Fired.Count);
    }

    [Fact]
    public void OnlyTheButtonThatStartedItCanEndIt()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("a", Spec(true), 0);
        Assert.Null(g.End("b"));
        Assert.True(g.IsActive);
        Assert.NotNull(g.End("a"));
        Assert.False(g.IsActive);
    }

    [Fact]
    public void ASecondGestureCannotStartWhileOneIsHeld()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("a", Spec(true), 0);
        g.Begin("b", Spec(false), 1);
        Assert.Null(g.End("b"));
        Assert.Equal(1, o.Log.Count(l => l == "begin"));
    }

    [Fact]
    public void ThePointerOnlyFreezesWhenTheGestureAsksForIt()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        var spec = Spec(true); spec.FreezePointer = false;
        g.Begin("a", spec, 0);
        Assert.False(o.Frozen);
    }

    [Fact]
    public void AGestureWhoseReleaseWasLostEndsItselfWithoutRunningAnything()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("a", Spec(true), 0);
        Roll(g, 0, -150);
        g.Tick(20);
        Assert.True(g.IsActive);
        g.Tick(40);
        Assert.False(g.IsActive);
        Assert.False(o.Frozen);
        Assert.Empty(o.Fired);
    }

    [Fact]
    public void CancelDropsItAtOnce()
    {
        var o = new FakeOutput(); var g = new GestureController(o);
        g.Begin("a", Spec(true), 0);
        g.Cancel();
        Assert.False(g.IsActive);
        Assert.False(o.Frozen);
        Assert.Contains("finish 0", o.Log);
    }
}
