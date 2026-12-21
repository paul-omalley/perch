using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests;

public class ActionsRingTests
{
    private static readonly ActionContext Ctx = new()
    {
        Macros = new[] { ("m1", "Deploy") },
        ParseShortcut = s => s == "ctrl+c" ? new JsonObject { ["keyCode"] = 8, ["modifiers"] = new JsonArray("control") } : null,
        DescribeShortcut = _ => "ctrl+c",
        Support = _ => null,
    };

    [Fact]
    public void GeometryUsesWindowsYDownClockwiseFromTop()
    {
        var g = new ActionsRingGeometry(8, Radius: 110, DeadZone: 28, HysteresisDegrees: 6);
        Assert.Null(g.Slot(0, 0, null));
        Assert.Null(g.Slot(10, -10, null));
        Assert.Equal(0, g.Slot(0, -60, null));   // straight up (negative y)
        Assert.Equal(2, g.Slot(60, 0, null));    // right
        Assert.Equal(4, g.Slot(0, 60, null));    // down (positive y)
        Assert.Equal(6, g.Slot(-60, 0, null));   // left
        Assert.Equal(1, g.Slot(45, -45, null));  // top-right
        Assert.Equal(7, g.Slot(-45, -45, null)); // top-left

        var top = g.BubbleCentre(0);
        Assert.Equal(0, top.X, 4);
        Assert.Equal(-110, top.Y, 4);
        var right = g.BubbleCentre(2);
        Assert.Equal(110, right.X, 4);
        Assert.Equal(0, right.Y, 4);
    }

    [Fact]
    public void GeometryHysteresisAndClamping()
    {
        var g = new ActionsRingGeometry(4, Radius: 110, DeadZone: 28, HysteresisDegrees: 6);
        // Right boundary of slot 0 (width 90, half 45, hysteresis 6 -> holds until 51 degrees)
        var rad50 = 50 * Math.PI / 180;
        Assert.Equal(0, g.Slot(60 * Math.Sin(rad50), -60 * Math.Cos(rad50), previous: 0));
        var rad53 = 53 * Math.PI / 180;
        Assert.Equal(1, g.Slot(60 * Math.Sin(rad53), -60 * Math.Cos(rad53), previous: 0));

        var clamped = g.Centre(new PointD(10, 5), new RectD(0, 0, 1000, 800));
        Assert.Equal(150, clamped.X, 4);
        Assert.Equal(150, clamped.Y, 4);
    }

    [Fact]
    public void SpecDefaultsNestingOneShotAndCanOpenFrom()
    {
        var def = ActionsRingSpec.OptionsPlusDefaults();
        Assert.Equal(8, def.Slots.Count);
        Assert.Equal("Actions Ring, 8 actions", def.Summary);

        Assert.True(ActionsRingSpec.AllowedInSlot("macro"));
        Assert.True(ActionsRingSpec.AllowedInSlot(ActionKinds.None));
        Assert.False(ActionsRingSpec.AllowedInSlot(ActionKinds.Gesture));
        Assert.False(ActionsRingSpec.AllowedInSlot(ActionKinds.Press));
        Assert.False(ActionsRingSpec.AllowedInSlot(ActionKinds.Ring));
        Assert.False(ActionsRingSpec.AllowedInSlot(ActionKinds.Passthrough));

        Assert.False(ActionsRingSpec.CanOpenFrom(Trigger.WheelNotch(WheelDirection.Up)));
        Assert.False(ActionsRingSpec.CanOpenFrom(new Trigger("gesture", 1)));
        Assert.False(ActionsRingSpec.CanOpenFrom(new Trigger(Trigger.Control, 0xF001)));
        Assert.False(ActionsRingSpec.CanOpenFrom(new Trigger(Trigger.Control, 0xF002)));
        Assert.True(ActionsRingSpec.CanOpenFrom(new Trigger(Trigger.Control, 0x1A0)));
        Assert.True(ActionsRingSpec.CanOpenFrom(Trigger.Button(3)));

        var holdEffect = new ActionSpec(ActionKinds.Effects) { Mode = "hold" };
        Assert.Equal("toggle", ActionsRingSpec.OneShot(holdEffect)!.Mode);
        var lens = new ActionSpec(ActionKinds.System) { SystemAction = "ringLens" };
        Assert.Equal("ringLensToggle", ActionsRingSpec.OneShot(lens)!.SystemAction);
        Assert.Null(ActionsRingSpec.OneShot(new ActionSpec(ActionKinds.None)));
    }

    [Fact]
    public void SessionAndHoldEmitThrottledTicksAndSupportInterrupt()
    {
        var spec = ActionsRingSpec.OptionsPlusDefaults();
        var session = new ActionsRingSession(spec, new PointD(500, 400), new RectD(0, 0, 1000, 800), 1.0, haptics: true);
        var hold = new ActionsRingHold();
        var owner = new Trigger(Trigger.Control, 0x1A0);
        Assert.True(hold.Open(session, owner, "mxMaster4"));
        Assert.False(hold.Open(session, owner, "mxMaster4"));

        var ev1 = hold.Move(new PointD(500, 320), 1.01);
        Assert.Equal(new ActionsRingEvent.Highlight(0), ev1[0]);
        Assert.Equal(new ActionsRingEvent.Tick(ActionsRingHaptics.HoverWaveform), ev1[1]);

        // Inside MinimumGap (0.03s): highlight changes, no second tick.
        var ev2 = hold.Move(new PointD(580, 400), 1.02);
        Assert.Single(ev2);
        Assert.Equal(new ActionsRingEvent.Highlight(2), ev2[0]);

        // After MinimumGap: tick fires again.
        var ev3 = hold.Move(new PointD(500, 480), 1.10);
        Assert.Equal(2, ev3.Count);
        Assert.Equal(new ActionsRingEvent.Highlight(4), ev3[0]);

        Assert.True(hold.Interrupt(owner));
        var outcome = hold.Release(owner);
        Assert.IsType<ActionsRingOutcome.Cancelled>(outcome);
        Assert.False(hold.IsOpen);

        // Normal release returns selected slot.
        var s2 = new ActionsRingSession(spec, new PointD(500, 400), new RectD(0, 0, 1000, 800), 2.0, haptics: false);
        Assert.True(hold.Open(s2, owner, "mxMaster4"));
        hold.Move(new PointD(500, 320), 2.1);
        var run = Assert.IsType<ActionsRingOutcome.Run>(hold.Release(owner));
        Assert.Equal(0, run.Slot);
    }

    [Fact]
    public void BindingCodecRoundTripsRingAllowsMacrosAndRejectsInvalid()
    {
        var input = new JsonObject
        {
            ["kind"] = "ring",
            ["slots"] = new JsonArray(
                new JsonObject { ["kind"] = "macro", ["target"] = "Deploy" },
                new JsonObject { ["kind"] = "none" },
                new JsonObject { ["kind"] = "shortcut", ["shortcut"] = "ctrl+c" }),
        };
        var built = BindingCodec.BuildAction(input, Ctx);
        Assert.True(built.Ok);
        var stored = built.Action!.AsObject();
        var slots = stored["ring"]!["slots"]!.AsArray();
        Assert.Equal(3, slots.Count);
        Assert.Equal("macro", slots[0]!["kind"]!.GetValue<string>());
        Assert.Equal("none", slots[1]!["kind"]!.GetValue<string>());

        var view = BindingCodec.ActionView(stored, Ctx);
        Assert.Equal("ring", view["kind"]!.GetValue<string>());
        Assert.Equal("Actions Ring, 2 actions", view["title"]!.GetValue<string>());
        Assert.Equal(3, view["slots"]!.AsArray().Count);

        // Empty slots rejected, 9 slots rejected, nested ring rejected.
        Assert.False(BindingCodec.BuildAction(new JsonObject { ["kind"] = "ring", ["slots"] = new JsonArray() }, Ctx).Ok);
        var nine = new JsonArray(Enumerable.Range(0, 9).Select(_ => (JsonNode?)new JsonObject { ["kind"] = "none" }).ToArray());
        Assert.False(BindingCodec.BuildAction(new JsonObject { ["kind"] = "ring", ["slots"] = nine }, Ctx).Ok);
        var nested = new JsonObject { ["kind"] = "ring", ["slots"] = new JsonArray(new JsonObject { ["kind"] = "ring", ["slots"] = new JsonArray(new JsonObject { ["kind"] = "none" }) }) };
        Assert.False(BindingCodec.BuildAction(nested, Ctx).Ok);

        // Gesture still forbids macro.
        var gestureMacro = new JsonObject { ["kind"] = "gesture", ["actions"] = new JsonObject { ["up"] = new JsonObject { ["kind"] = "macro", ["target"] = "Deploy" } } };
        Assert.False(BindingCodec.BuildAction(gestureMacro, Ctx).Ok);

        // Sensitivity walks ring slots.
        var sens = new JsonObject { ["kind"] = "ring", ["ring"] = new JsonObject { ["slots"] = new JsonArray(new JsonObject { ["kind"] = "shell", ["target"] = "echo hi" }) } };
        Assert.True(BindingCodec.IsSensitive(sens));
    }
}
