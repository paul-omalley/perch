using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests;

public class GestureStepperTests
{
    private sealed class FakeGestureOutput : IGestureOutput
    {
        public int HapticTicks;
        public int FrozenChanges;
        public bool Frozen;
        public List<ActionSpec> Fired = new();
        public void BeginFeedback() { }
        public void AddMovement(double dx, double dy) { }
        public void UpdateFeedback(GestureDirection? direction, string? title, bool cancelled = false) { }
        public void FinishFeedback(double labelLingerSeconds) { }
        public void SetPointerFrozen(bool frozen) { Frozen = frozen; FrozenChanges++; }
        public void Fire(ActionSpec action) => Fired.Add(action);
        public string? TitleOf(ActionSpec? action) => action?.Kind;
        public void TickHaptic() => HapticTicks++;
    }

    [Fact]
    public void MouseGestureStepsImmediatelyWithHapticsAndSupportsTap()
    {
        var output = new FakeGestureOutput();
        var controller = new GestureController(output);
        var spec = new GestureSpec
        {
            Style = "mouse",
            Threshold = 100,
            FreezePointer = true,
            Actions = new Dictionary<string, ActionSpec>
            {
                ["tap"] = new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" },
                ["right"] = new ActionSpec(ActionKinds.Shortcut) { Target = "alt+tab" },
            },
        };

        var owner = new Trigger(Trigger.Control, 0xC3);
        controller.Begin(owner, spec, 0.0);
        Assert.True(output.Frozen);
        controller.Moved(110, 5, 0.05); // inside settle window (0.12s): ignored
        Assert.Empty(output.Fired);
        controller.Moved(110, 5, 0.20);
        Assert.Single(output.Fired);
        Assert.Equal("alt+tab", output.Fired[0].Target);
        Assert.Equal(1, output.HapticTicks);
        var endAfterSwipe = controller.End(owner, 0.25);
        Assert.True(endAfterSwipe?.IsCancelled);
        Assert.Single(output.Fired); // tap does not fire after swipe

        // Quick tap without moving fires tap action.
        controller.Begin(owner, spec, 1.0);
        var tapOutcome = controller.End(owner, 1.1);
        Assert.Equal(GestureOutcome.Kind.Tap, tapOutcome?.Result);
        Assert.Equal(2, output.Fired.Count);
        Assert.Equal("missionControl", output.Fired[1].SystemAction);
    }

    [Fact]
    public void PresetsUseWindowsAltShiftTabAndSpeedLabelsWork()
    {
        var appNav = GesturePresets.Actions(GesturePreset.ApplicationNavigation);
        Assert.Equal("alt+shift+tab", appNav["left"].Target);
        Assert.Equal(GesturePreset.ApplicationNavigation, GesturePresets.Matching(appNav));
        Assert.Equal("Slow", GestureSpeed.Title(200));
        Assert.Equal("Fast", GestureSpeed.Title(60));
        Assert.Contains("120 counts", GestureSpeed.Label(120));
    }

    [Fact]
    public void BindingCodecStoresMouseStyleAndOmitsBallStyle()
    {
        var ctx = new ActionContext { Support = _ => null };
        var mouse = BindingCodec.BuildAction(new JsonObject { ["kind"] = "gesture", ["style"] = "mouse", ["threshold"] = 120 }, ctx);
        Assert.True(mouse.Ok);
        Assert.Equal("mouse", mouse.Action!["gesture"]!["style"]!.GetValue<string>());
        Assert.Equal("mouse", BindingCodec.ActionView(mouse.Action!, ctx)["style"]!.GetValue<string>());

        var ball = BindingCodec.BuildAction(new JsonObject { ["kind"] = "gesture", ["style"] = "ball" }, ctx);
        Assert.True(ball.Ok);
        Assert.Null(ball.Action!["gesture"]!["style"]);
        Assert.Null(BindingCodec.ActionView(ball.Action!, ctx)["style"]);

        var bad = BindingCodec.BuildAction(new JsonObject { ["kind"] = "gesture", ["style"] = "trackpad" }, ctx);
        Assert.False(bad.Ok);

        // PointerActions.ForGesture also omits style when Ball.
        var fromBall = PointerActions.ForGesture(new GestureSpec { Style = "ball", Threshold = 100 });
        Assert.DoesNotContain("\"style\"", fromBall.Gesture!.Value.GetRawText());
        var fromMouse = PointerActions.ForGesture(new GestureSpec { Style = "mouse", Threshold = 120 });
        Assert.Contains("\"mouse\"", fromMouse.Gesture!.Value.GetRawText());
    }
}
