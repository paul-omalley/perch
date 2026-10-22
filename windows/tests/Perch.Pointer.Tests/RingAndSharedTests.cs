using System.Text.Json;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class RingAndSharedTests
{
    [Fact]
    public void RingSettingsReadTheMacsFileAndKeepWhatTheyDoNotKnow()
    {
        var c = ConfigStore.Decode("{\"version\":2,\"bindings\":[],\"ring\":{\"alwaysOn\":true,\"shape\":\"squircle\",\"hide\":\"whenResting\",\"magnifierKey\":\"optionRight\",\"magnifierScrollZoom\":\"withShift\",\"fromTheFuture\":7}}");
        var r = PointerConfig.Ring(c);
        Assert.True(r.AlwaysOn);
        Assert.Equal(RingShape.Squircle, r.Shape);
        Assert.Equal(HideBehavior.WhenResting, r.Hide);
        Assert.Equal(MagnifierKey.OptionRight, r.MagnifierKey);
        Assert.Equal(40, r.Diameter);                 // the default fills what the file does not say
        PointerConfig.UpdateRing(c, x => x.Glow = 8);
        var back = ConfigStore.Encode(c);
        Assert.Contains("\"fromTheFuture\"", back);
        Assert.Contains("\"whenResting\"", back);
        Assert.Equal(8, PointerConfig.Ring(ConfigStore.Decode(back)).Glow);
    }

    [Fact]
    public void TheRingLeavesTheCycleWhileItIsOnAllTheTime()
    {
        var e = new EffectSettings { Selected = { EffectKind.Ring } };
        Assert.Equal(new[] { EffectKind.Vignette, EffectKind.Magnifier, EffectKind.Ring }, e.Cycle(false));
        Assert.Equal(new[] { EffectKind.Vignette, EffectKind.Magnifier }, e.Cycle(true));
        Assert.Equal(new[] { EffectKind.Vignette }, new EffectSettings { Selected = { } }.Also(x => x.Selected.Clear()).Also(x => x.Selected.Add(EffectKind.Ring)).Cycle(true));
    }

    [Fact]
    public void TheOldScrollFlagBecomesAMode()
    {
        static EffectSettings Read(string json) => ConfigJson.Deserialize<EffectSettings>(json)!;
        Assert.Equal(ScrollZoomMode.WhileOpen, Read("{\"magnifierScrollZoom\":true}").MagnifierScrollMode);
        Assert.Equal(ScrollZoomMode.WithShift, Read("{\"magnifierScrollZoom\":false}").MagnifierScrollMode);
        Assert.Equal(ScrollZoomMode.Off, Read("{\"magnifierScrollMode\":\"off\",\"magnifierScrollZoom\":true}").MagnifierScrollMode);
        Assert.False(ScrollZoomMode.WithShift.Takes(shift: false));
        Assert.True(ScrollZoomMode.WithShift.Takes(shift: true));
        Assert.True(ScrollZoomMode.WhileOpen.Takes(shift: false));
    }

    [Fact]
    public void ChangingSharedEffectsEditsTheSharedSectionNotAMouse()
    {
        var c = new AppConfig();
        PointerConfig.UpdateEffects(c, null, e => e.Magnification = 3);
        Assert.Equal(3, PointerConfig.SharedEffects(c).Magnification);
        Assert.False(PointerConfig.HasOwnSettings(c, "istPro"));
        Assert.Equal(3, PointerConfig.Effects(c, "istPro").Magnification);
        PointerConfig.UpdateEffects(c, "istPro", e => e.Magnification = 5);
        Assert.Equal(3, PointerConfig.SharedEffects(c).Magnification);
        Assert.Equal(5, PointerConfig.Effects(c, "istPro").Magnification);
    }

    [Fact]
    public void AMouseUsesTheSharedWheelUntilItChoosesItsOwn()
    {
        var c = new AppConfig();
        PointerConfig.UpdateSharedWheel(c, w => { w.ScrollDirection = ScrollDirectionPreference.Natural; w.SmoothScroll = new SmoothScrollSettings(true); });
        Assert.Equal(ScrollDirectionPreference.Natural, PointerConfig.ScrollDirection(c, "istPro"));
        Assert.True(PointerConfig.SmoothScroll(c, "istPro")!.Enabled);
        PointerConfig.SetScrollDirection(c, "istPro", ScrollDirectionPreference.FollowSystem);    // opting out of the shared choice
        Assert.Equal(ScrollDirectionPreference.FollowSystem, PointerConfig.ScrollDirection(c, "istPro"));
        PointerConfig.SetSmoothScroll(c, "istPro", new SmoothScrollSettings());                     // off, all defaults, but opting out
        Assert.False(PointerConfig.SmoothScroll(c, "istPro")!.Enabled);
        Assert.Equal(ScrollDirectionPreference.Natural, PointerConfig.ScrollDirection(c, "huge"));
    }

    [Fact]
    public void WithNoSharedChoiceFollowSystemIsJustNoChoice()
    {
        var c = new AppConfig();
        PointerConfig.SetScrollDirection(c, "istPro", ScrollDirectionPreference.Natural);
        PointerConfig.SetScrollDirection(c, "istPro", ScrollDirectionPreference.FollowSystem);
        Assert.Empty(PointerConfig.DeviceSettingsKinds(c));
    }

    [Fact]
    public void TheSharedWheelPolicyReachesMiceWithNoEntryButNeverTheTrackpad()
    {
        var c = new AppConfig();
        PointerConfig.UpdateSharedWheel(c, w => w.ScrollDirection = ScrollDirectionPreference.Natural);
        var policies = WheelPolicies.Build(c);
        Assert.True(WheelPolicies.Find(policies, "istPro", out _)!.FlipVertical);
        Assert.Null(WheelPolicies.Find(policies, "trackpad", out _));
        Assert.Null(WheelPolicies.Find(policies, null, out _));
    }

    [Fact]
    public void AMouseThatOptedOutKeepsItsOwnEmptyPolicy()
    {
        var c = new AppConfig();
        PointerConfig.UpdateSharedWheel(c, w => w.ScrollDirection = ScrollDirectionPreference.Natural);
        PointerConfig.SetScrollDirection(c, "istPro", ScrollDirectionPreference.FollowSystem);
        var policies = WheelPolicies.Build(c);
        Assert.False(WheelPolicies.Find(policies, "istPro", out _)!.FlipVertical);
        Assert.True(WheelPolicies.Find(policies, "huge", out _)!.FlipVertical);
    }

    [Fact]
    public void TheRingTiltDipsTheButtonsSide()
    {
        Assert.True(RingSettings.Tilt(left: true, right: false) < 0);
        Assert.True(RingSettings.Tilt(left: false, right: true) > 0);
        Assert.Equal(0, RingSettings.Tilt(true, true));
    }

    [Fact]
    public void TheRingHidesAsItsSettingSays()
    {
        var r = new RingSettings { Hide = HideBehavior.WhenResting };
        Assert.Equal(r.Opacity, r.AlphaFor(0.2));
        Assert.Equal(0, r.AlphaFor(1));
        r.Hide = HideBehavior.WhenMoving;
        Assert.Equal(0, r.AlphaFor(0.1));
        Assert.Equal(r.Opacity, r.AlphaFor(1));
    }

    [Fact]
    public void ClampingKeepsAHandEditedFileSane()
    {
        var r = new RingSettings { Diameter = 5000, Opacity = 0, MagnifierScale = 99 }.Clamped();
        Assert.Equal(400, r.Diameter);
        Assert.Equal(0.1, r.Opacity);
        Assert.Equal(RingSettings.MaxMagnification, r.MagnifierScale);
    }
}

internal static class AlsoExtension
{
    public static T Also<T>(this T value, Action<T> change) { change(value); return value; }
}

public class RingMathTests
{
    [Theory]
    [InlineData(RingShape.Circle)] [InlineData(RingShape.Squircle)] [InlineData(RingShape.Square)] [InlineData(RingShape.Rhombus)]
    public void EveryShapeReachesTheTopAndTheSidesAndStaysWithinItsRadius(RingShape shape)
    {
        var pts = RingMath.Outline(shape, 20, 96);
        Assert.Equal(96, pts.Length);
        Assert.Equal(0, pts[0].X, 6);
        Assert.Equal(-20, pts[0].Y, 6);                     // the first point is the top
        Assert.Equal(20, pts[24].X, 6);                     // a quarter of the way round is the right
        Assert.All(pts, p => Assert.InRange(Math.Max(Math.Abs(p.X), Math.Abs(p.Y)), 0, 20.0001));
    }

    [Fact]
    public void ASquareFillsMoreOfItsCornersThanACircle()
    {
        double Corner(RingShape s) { var p = RingMath.Outline(s, 20, 96)[12]; return Math.Sqrt(p.X * p.X + p.Y * p.Y); }   // 45 degrees
        Assert.True(Corner(RingShape.Square) > Corner(RingShape.Squircle));
        Assert.True(Corner(RingShape.Squircle) > Corner(RingShape.Circle));
        Assert.True(Corner(RingShape.Rhombus) < Corner(RingShape.Circle));
    }

    [Fact]
    public void TiltingLeftMakesTheLeftSideSmallerAndNarrowsTheRing()
    {
        var flat = RingMath.Outline(RingShape.Circle, 20, 96);
        var tilted = RingMath.Tilt(flat, RingSettings.Tilt(left: true, right: false), RingMath.PerspectiveDistance(20));
        double Height(PointD[] p, Func<PointD, bool> side) => p.Where(side).Max(q => q.Y) - p.Where(side).Min(q => q.Y);
        Assert.True(Height(tilted, q => q.X < -5) < Height(tilted, q => q.X > 5));      // the left side went away from the viewer
        Assert.True(tilted.Max(q => q.X) - tilted.Min(q => q.X) < 40);                  // and the whole ring is narrower
        Assert.Same(flat, RingMath.Tilt(flat, 0, 100));
    }

    [Fact]
    public void ARightClickDipsTheRightSide()
    {
        var tilted = RingMath.Tilt(RingMath.Outline(RingShape.Circle, 20, 96), RingSettings.Tilt(false, true), RingMath.PerspectiveDistance(20));
        double Height(Func<PointD, bool> side) => tilted.Where(side).Max(q => q.Y) - tilted.Where(side).Min(q => q.Y);
        Assert.True(Height(q => q.X > 5) < Height(q => q.X < -5));
    }

    [Fact]
    public void ASpringSettlesOnItsTargetAndOvershootsWhenLoose()
    {
        var s = new Spring(1) { Target = 0.8, Stiffness = 360, Damping = 17 };
        var low = 1.0;
        for (var i = 0; i < 600; i++) { s.Step(1.0 / 60); low = Math.Min(low, s.Value); }
        Assert.True(s.Settled);
        Assert.Equal(0.8, s.Value, 3);
        Assert.True(low <= 0.8 + 1e-9);
    }

    [Fact]
    public void TheMotionAimsAtTheShrunkenTiltedRingWhileAButtonIsDownAndFlatWhenItIsLetGo()
    {
        var m = new RingMotion();
        var s = new RingSettings();
        m.Aim(s, left: true, right: false);
        for (var i = 0; i < 120; i++) m.Step(1.0 / 60);
        Assert.Equal(s.PressedScale, m.Scale.Value, 2);
        Assert.True(m.Tilt.Value < -20);
        m.Aim(s, false, false);
        for (var i = 0; i < 240; i++) m.Step(1.0 / 60);
        Assert.Equal(1, m.Scale.Value, 2);
        Assert.Equal(0, m.Tilt.Value, 1);
        Assert.True(m.Settled);
    }

    [Fact]
    public void NoClickBehaviourLeavesTheRingAlone()
    {
        var m = new RingMotion();
        m.Aim(new RingSettings { ClickBehavior = ClickBehavior.None }, true, false);
        Assert.Equal(1, m.Scale.Target);
        Assert.Equal(0, m.Tilt.Target);
    }
}

public class ZoomKeptAsSettingTests
{
    [Fact]
    public void OnlyAMouseWithEffectSettingsOfItsOwnKeepsAZoomThere()
    {
        var c = new AppConfig();
        Assert.False(PointerConfig.HasOwnEffects(c, "istPro"));
        PointerConfig.UpdateGate(c, "istPro", g => g.StartDistance = 30);          // a gate copy is not an effects copy
        Assert.False(PointerConfig.HasOwnEffects(c, "istPro"));
        PointerConfig.UpdateEffects(c, "istPro", e => e.Magnification = 3);
        Assert.True(PointerConfig.HasOwnEffects(c, "istPro"));
        Assert.False(PointerConfig.HasOwnEffects(c, null));
    }
}
