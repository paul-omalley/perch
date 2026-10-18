using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class GestureTests
{
    private static GestureSpec Spec() => new()
    {
        Threshold = 100,
        Actions =
        {
            ["tap"] = new ActionSpec(ActionKinds.MouseClick) { Button = 3 },
            ["up"] = new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" },
            ["right"] = new ActionSpec(ActionKinds.Shortcut) { Target = "ctrl+right" },
        },
    };

    /// <summary>Feed movement in small steps, as the mouse reports it.</summary>
    private static void Roll(GestureRecognizer r, double dx, double dy, int steps = 20)
    {
        for (var i = 0; i < steps; i++) r.Move(dx / steps, dy / steps);
    }

    [Fact]
    public void APressWithHardlyAnyMovementIsATap()
    {
        var spec = Spec();
        var r = new GestureRecognizer(100);
        Roll(r, 10, -8);
        var outcome = r.Outcome(spec);
        Assert.Equal(GestureOutcome.Kind.Tap, outcome.Result);
        Assert.Same(spec.TapAction, outcome.Action);
        Assert.Null(r.Direction);
    }

    [Theory]
    [InlineData(0, -150, GestureDirection.Up)]
    [InlineData(0, 150, GestureDirection.Down)]
    [InlineData(-150, 0, GestureDirection.Left)]
    [InlineData(150, 0, GestureDirection.Right)]
    public void FourClearSwipesAreRecognised(double dx, double dy, GestureDirection expected)
    {
        var r = new GestureRecognizer(100);
        Roll(r, dx, dy);
        Assert.Equal(expected, r.Direction);
    }

    [Fact]
    public void UpIsNegativeYBecauseTheScreensYGrowsDownwards()
    {
        Assert.Equal(GestureDirection.Up, GestureRecognizer.DirectionOf(0, -200, 100));
        Assert.Equal(GestureDirection.Down, GestureRecognizer.DirectionOf(0, 200, 100));
    }

    [Fact]
    public void ASwipeFiresTheActionForItsDirection()
    {
        var spec = Spec();
        var r = new GestureRecognizer(100);
        Roll(r, 0, -180);
        var outcome = r.Outcome(spec);
        Assert.Equal(GestureOutcome.Kind.Swipe, outcome.Result);
        Assert.Equal(GestureDirection.Up, outcome.Direction);
        Assert.Same(spec.ActionFor(GestureDirection.Up), outcome.Action);
    }

    [Fact]
    public void ASwipeWithNoActionAssignedIsRecognisedButDoesNothing()
    {
        var r = new GestureRecognizer(100);
        Roll(r, -180, 0);
        var outcome = r.Outcome(Spec());
        Assert.Equal(GestureDirection.Left, outcome.Direction);
        Assert.Null(outcome.Action);
    }

    [Fact]
    public void ADiagonalIsNotDecisiveSoItCancels()
    {
        var r = new GestureRecognizer(100);
        Roll(r, 160, -160);
        Assert.Null(r.Direction);
        Assert.True(r.Outcome(Spec()).IsCancelled);       // not a tap: the ball moved a lot
    }

    [Fact]
    public void SwipingOutAndRollingBackCancelsInsteadOfFiring()
    {
        var r = new GestureRecognizer(100);
        Roll(r, 0, -150);
        Roll(r, 0, 150);
        Assert.True(r.Outcome(Spec()).IsCancelled);
    }

    [Fact]
    public void MoveReportsWhenTheDirectionBecomesDecisiveOnce()
    {
        var r = new GestureRecognizer(100);
        var changes = 0;
        for (var i = 0; i < 40; i++) if (r.Move(0, -5)) changes++;
        Assert.Equal(1, changes);
        Assert.Equal(GestureDirection.Up, r.Direction);
    }

    [Fact]
    public void RollingBackOutOfASwipeClearsTheDirection()
    {
        var r = new GestureRecognizer(100);
        Roll(r, 0, -150);
        Assert.Equal(GestureDirection.Up, r.Direction);
        var changed = false;
        for (var i = 0; i < 30; i++) if (r.Move(0, 5)) changed = true;
        Assert.True(changed);
        Assert.Null(r.Direction);
    }

    [Fact]
    public void JitterBelowTheThresholdNeverRegistersAStroke()
    {
        var r = new GestureRecognizer(100);
        for (var i = 0; i < 400; i++) r.Move(i % 2 == 0 ? 3 : -3, i % 4 < 2 ? 2 : -2);
        Assert.Null(r.Direction);
    }

    [Fact]
    public void ALowerThresholdNeedsLessMovement()
    {
        var low = new GestureRecognizer(40);
        var high = new GestureRecognizer(200);
        Roll(low, 60, 0);
        Roll(high, 60, 0);
        Assert.Equal(GestureDirection.Right, low.Direction);
        Assert.Null(high.Direction);
    }

    [Fact]
    public void AGestureSurvivesTheConfigFile()
    {
        var spec = Spec();
        spec.Threshold = 140;
        spec.FreezePointer = false;
        var action = new ActionSpec(ActionKinds.Gesture)
        {
            Gesture = JsonSerializer.SerializeToElement(spec, ConfigJson.Options),
        };
        var json = ConfigJson.Serialize(new ButtonBinding(Trigger.Button(3), action));
        var back = ConfigJson.Deserialize<ButtonBinding>(json)!;
        var read = GestureSpec.From(back.Action);
        Assert.Equal(140, read.Threshold);
        Assert.False(read.FreezePointer);
        Assert.True(read.ShowFeedback);
        Assert.Equal("missionControl", read.ActionFor(GestureDirection.Up)!.SystemAction);
        Assert.Equal(3, read.TapAction!.Button);
        Assert.Null(read.ActionFor(GestureDirection.Down));
    }

    [Fact]
    public void AnOlderGestureFileWithMissingFieldsStillLoads()
    {
        var spec = ConfigJson.Deserialize<ActionSpec>("""{"kind":"gesture","gesture":{"actions":{}}}""")!;
        var g = GestureSpec.From(spec);
        Assert.Equal(100, g.Threshold);
        Assert.True(g.FreezePointer);
    }

    [Fact]
    public void AFileSavedWithTheOldStrokePatternsStillLoadsAndKeepsThem()
    {
        var json = """{"kind":"gesture","gesture":{"actions":{"up":{"kind":"system","systemAction":"missionControl"}},"sequences":[{"directions":["up","right"],"action":{"kind":"none"}}]}}""";
        var spec = ConfigJson.Deserialize<ActionSpec>(json)!;
        var g = GestureSpec.From(spec);
        Assert.Equal("missionControl", g.ActionFor(GestureDirection.Up)!.SystemAction);
        Assert.Contains("sequences", ConfigJson.Serialize(g));
    }

    [Fact]
    public void ABadGestureValueIsTheDefaultGestureRatherThanAnError()
    {
        var spec = ConfigJson.Deserialize<ActionSpec>("""{"kind":"gesture","gesture":{"threshold":"lots"}}""")!;
        Assert.Equal(100, GestureSpec.From(spec).Threshold);
        Assert.Equal(100, GestureSpec.From(new ActionSpec(ActionKinds.Gesture)).Threshold);
    }
}
