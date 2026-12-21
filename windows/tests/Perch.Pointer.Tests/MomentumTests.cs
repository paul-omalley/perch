using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Momentum;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests;

public class MomentumTests
{
    [Fact]
    public void GlideConservesDistanceAcrossTickRates()
    {
        var tuning = MomentumTuning.ForPreset(MomentumPreset.HeavyBall);
        var speed = MomentumGlide.LaunchSpeed(600, tuning);
        Assert.True(speed > 0);

        int Total(double dt)
        {
            var g = new MomentumGlide(tuning);
            g.Launch(speed, 0);
            var sum = 0;
            for (var i = 0; i < 2000 && g.IsActive; i++)
                if (g.Tick(dt) is { } step) sum += step.Dx;
            return sum;
        }

        var fast = Total(1.0 / 120.0);
        var slow = Total(1.0 / 30.0);
        Assert.InRange(fast, 595, 605);
        Assert.InRange(slow, 595, 605);
    }

    [Fact]
    public void EdgeRulesSlideAndBounce()
    {
        var bounds = new[] { new RectD(0, 0, 1920, 1080) };
        var slide = MomentumEdgeRules.Resolve(new PointD(1915, 100), new PointD(20, 10), new PointD(200, 100), bounds, MomentumEdge.Slide);
        Assert.Equal(0, slide.Velocity.X);
        Assert.Equal(100, slide.Velocity.Y);

        var bounce = MomentumEdgeRules.Resolve(new PointD(1915, 100), new PointD(20, 10), new PointD(200, 100), bounds, MomentumEdge.Bounce);
        Assert.Equal(-100, bounce.Velocity.X);
        Assert.Equal(100, bounce.Velocity.Y);
    }

    [Fact]
    public void HighResWheelFlywheelRequiresThreeSustainedNotches()
    {
        var fw = new WheelFlywheel();
        var smooth = new SmoothScrollSettings(true, 0.4, 1.0, 0.3);
        var mom = new ScrollMomentum { Enabled = true, Tuning = new MomentumTuning(MomentumPreset.Custom, 0.6, 0.5, 0.7) };

        // 8 tiny high-res steps summing to 2.0 notches at brisk speed must NOT engage glide yet.
        for (var i = 0; i < 8; i++)
            fw.AddNotches(0.25, 0, i * 0.01, smooth, mom);
        Assert.False(fw.IsGlideEngaged);

        // 6 more high-res steps (total 3.5 notches >= 3.0) engage flywheel glide.
        for (var i = 8; i < 14; i++)
            fw.AddNotches(0.25, 0, i * 0.01, smooth, mom);
        Assert.True(fw.IsGlideEngaged);
    }

    [Fact]
    public void TrackpadScrollNeverLaunchesWithoutObservedWheelEvents()
    {
        var vel = new ReleaseVelocity(0, 800, false, true, 0.01);
        var mom = new ScrollMomentum { Enabled = true };
        Assert.Null(TrackpadScrollRules.Launch(vel, mom, appDisabled: false, sawWheelDuringGesture: false));
        Assert.NotNull(TrackpadScrollRules.Launch(vel, mom, appDisabled: false, sawWheelDuringGesture: true));
    }

    [Fact]
    public void ConfigInheritanceOptOutAndTuningPathWork()
    {
        var cfg = AppConfig.Starter();
        PointerConfig.EditMomentum(cfg, null, m =>
        {
            m.Scroll.Enabled = true;
            m.Scroll.Tuning.Choose(MomentumPreset.Silky);
        });
        Assert.True(PointerConfig.Momentum(cfg, "mxMaster4").Scroll.Enabled);
        Assert.False(PointerConfig.Momentum(cfg, "trackpad").Scroll.Enabled);

        PointerConfig.SetMomentumOnTrackpad(cfg, true);
        Assert.True(PointerConfig.Momentum(cfg, "trackpad").Scroll.Enabled);
        Assert.Equal(MomentumPreset.Silky, PointerConfig.Momentum(cfg, "trackpad").Scroll.Tuning.Preset);

        // Opting a mouse out keeps its own default record so it does not fall back to shared.
        PointerConfig.EditMomentum(cfg, "mxMaster4", m =>
        {
            m.Scroll.Enabled = false;
            m.Scroll.Tuning.Choose(MomentumPreset.Custom);
        });
        Assert.False(PointerConfig.Momentum(cfg, "mxMaster4").Scroll.Enabled);
        Assert.NotNull(PointerConfig.OwnMomentum(cfg, "mxMaster4"));

        // Coast launch policy respects sensitivity and quiet period.
        var pad = new CursorMomentum { Enabled = true };
        var ctx = new LaunchContext(PadLive: true, FingersDown: false, ButtonHeld: false, SecondsSinceMouseMotion: 1.0, AppDisabled: false, Busy: false);
        Assert.NotNull(CoastLaunchPolicy.Launch(new ReleaseVelocity(1200, 0, false, true, 0.01), ctx, pad));
        Assert.Null(CoastLaunchPolicy.Launch(new ReleaseVelocity(1200, 0, false, true, 0.01), ctx with { SecondsSinceMouseMotion = 0.05 }, pad));
    }

    [Fact]
    public void MomentumPresetsAndAppListRulesWork()
    {
        var t = new MomentumTuning();
        t.Choose(MomentumPreset.LightBall);
        Assert.Equal(0.4, t.Glide);
        t.MoveGlide(0.404); // rounds to 0.40 -> unchanged, stays LightBall
        Assert.Equal(MomentumPreset.LightBall, t.Preset);
        t.MoveGlide(0.55);
        Assert.Equal(MomentumPreset.Custom, t.Preset);

        var apps = MomentumAppList.Adding("notepad.exe", Array.Empty<string>());
        Assert.True(MomentumAppList.Contains("NOTEPAD.EXE", apps));
        apps = MomentumAppList.Removing("notepad.exe", apps);
        Assert.Empty(apps);
    }

    [Fact]
    public void MomentumEnablementHelpersReflectConfig()
    {
        static bool AnyEnabled(AppConfig c) =>
            MomentumPadRules.MomentumWantsPad(c)
            || WheelFlywheelRules.AnyEnabled(c)
            || PointerConfig.SharedWheel(c).Momentum?.Scroll.Enabled == true
            || PointerConfig.DeviceSettingsKinds(c).Any(k => PointerConfig.OwnMomentum(c, k) is { } m && (m.Cursor.Enabled || m.Scroll.Enabled));

        var def = AppConfig.Starter();
        Assert.False(MomentumPadRules.MomentumWantsPad(def));
        Assert.False(WheelFlywheelRules.AnyEnabled(def));
        Assert.False(AnyEnabled(def));

        var coast = AppConfig.Starter();
        PointerConfig.EditMomentum(coast, "trackpad", m => m.Cursor.Enabled = true);
        Assert.True(MomentumPadRules.MomentumWantsPad(coast));
        Assert.True(AnyEnabled(coast));

        var scroll = AppConfig.Starter();
        PointerConfig.EditMomentum(scroll, null, m => m.Scroll.Enabled = true);
        Assert.True(AnyEnabled(scroll));

        var flywheel = AppConfig.Starter();
        PointerConfig.SetSmoothScroll(flywheel, "mxMaster4", new SmoothScrollSettings { Enabled = true });
        PointerConfig.EditMomentum(flywheel, "mxMaster4", m => m.Scroll.Enabled = true);
        Assert.True(WheelFlywheelRules.AnyEnabled(flywheel));
        Assert.True(AnyEnabled(flywheel));
    }
}
