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

public class KeystrokesTests
{
    [Fact]
    public void SettingsReadTheMacsFileAndKeepWhatTheyDoNotKnow()
    {
        var c = ConfigStore.Decode("{\"version\":2,\"bindings\":[],\"keystrokes\":{\"enabled\":true,\"style\":\"flat\",\"position\":\"topCenter\",\"soundPack\":\"Oreo\",\"fromTheFuture\":1}}");
        var k = PointerConfig.Keystrokes(c);
        Assert.True(k.Enabled);
        Assert.Equal(KeyCapStyle.Flat, k.Style);
        Assert.Equal(ScreenPosition.TopCenter, k.Position);
        Assert.Equal("Oreo", k.SoundPack);
        Assert.Equal(KeyCapSize.Medium, k.Size);
        PointerConfig.UpdateKeystrokes(c, x => x.SoundEnabled = true);
        var back = ConfigStore.Encode(c);
        Assert.Contains("\"fromTheFuture\"", back);
        Assert.Contains("\"topCenter\"", back);
        Assert.True(PointerConfig.Keystrokes(ConfigStore.Decode(back)).SoundEnabled);
    }

    [Fact]
    public void ClampingHoldsRanges()
    {
        var c = new KeystrokeSettings { Duration = 99, Opacity = 0, SoundVolume = 5, Spacing = -3 }.Clamped();
        Assert.Equal(5, c.Duration); Assert.Equal(0.3, c.Opacity); Assert.Equal(1, c.SoundVolume); Assert.Equal(0, c.Spacing);
    }

    [Fact]
    public void LettersAndSpecialKeysGetTheRightCaps()
    {
        Assert.Equal("U", KeyCaps.Cap(0x55, "u").Title);
        Assert.Equal("backspace", KeyCaps.Cap(0x08, null).Title);
        Assert.Equal(KeyCapKind.Escape, KeyCaps.Cap(0x1B, null).Kind);
        Assert.Equal("F1", KeyCaps.Cap(0x70, null).Title);
        Assert.Equal("←", KeyCaps.Cap(0x25, null).Symbol);
        Assert.True(KeyCaps.Cap(0x20, " ").Width > 3);
        Assert.Equal("ctrl", KeyCaps.ModifierCap(0xA2)!.Title);
        Assert.Equal("shift", KeyCaps.ModifierCap(0xA1)!.Title);
        Assert.Null(KeyCaps.ModifierCap(0x41));
    }

    [Fact]
    public void LeftAndRightModifiersAreOneKey()
    {
        Assert.Equal(KeyCaps.Ctrl, KeyCaps.Normalize(0xA3));
        Assert.True(KeyCaps.IsModifier(0x5C));
        Assert.True(KeyCaps.IsShortcutModifier(0xA4));
        Assert.False(KeyCaps.IsShortcutModifier(0xA0));
    }

    [Fact]
    public void AShortcutShowsItsModifiersThenTheKeyAndGoesAwayAfterTheDuration()
    {
        var m = new KeystrokeModel { Duration = 1 };
        m.Modifier(0xA2, true, 0);
        m.KeyDown(0x43, "c", 0.1);
        Assert.Equal(new[] { "ctrl", "C" }, m.Display(0.2)!.Caps.Select(c => c.Title));
        m.KeyDown(0x43, "c", 0.3, isRepeat: true);
        m.Modifier(0xA2, false, 0.4);
        Assert.NotNull(m.Display(1.0));
        Assert.Null(m.Display(1.4));
    }

    [Fact]
    public void ModifiersDrawInOrderAndStayWhileHeld()
    {
        var m = new KeystrokeModel { Duration = 1 };
        m.Modifier(0x5B, true, 0);
        m.Modifier(0xA2, true, 0.1);
        Assert.Equal(new[] { "ctrl", "win" }, m.Display(30)!.Caps.Select(c => c.Title));
        m.Modifier(0x5B, false, 31);
        Assert.Equal(new[] { "ctrl" }, m.Display(31.1)!.Caps.Select(c => c.Title));
        m.Modifier(0xA2, false, 32);
        Assert.NotNull(m.Display(32.5));
        Assert.Null(m.Display(33.5));
    }

    [Fact]
    public void PlainTypingReplacesTheLastKeyAndShortcutsOnlyIgnoresIt()
    {
        var m = new KeystrokeModel();
        m.KeyDown(0x41, "a", 0);
        var first = m.Display(0.1)!;
        m.KeyDown(0x42, "b", 0.5);
        var second = m.Display(0.6)!;
        Assert.Equal(new[] { "B" }, second.Caps.Select(c => c.Title));
        Assert.True(second.Generation > first.Generation);

        var s = new KeystrokeModel { Mode = KeystrokeDisplayMode.Shortcuts };
        s.KeyDown(0x41, "a", 0);
        Assert.Null(s.Display(0.1));
        s.Modifier(0xA0, true, 1);
        s.KeyDown(0x41, "A", 1.1);
        Assert.Null(s.Display(1.2));                                  // shift alone is typing
        s.Modifier(0xA0, false, 1.3);
        s.Modifier(0xA2, true, 2);
        Assert.Null(s.Display(2.1));                                  // modifiers alone are not a shortcut
        s.KeyDown(0x55, "u", 2.2);
        Assert.Equal(new[] { "ctrl", "U" }, s.Display(2.3)!.Caps.Select(c => c.Title));
    }

    [Fact]
    public void SoundsAreSharedOutTheSameWayEveryTimeAndPanToTheirSide()
    {
        var pack = new KeyboardSoundPacks.Pack { Keys = Enumerable.Range(1, 20).Append(3676).ToList(), Large = new() { 5, 18, 7, 20 } };
        Assert.Equal(5, KeyboardSoundPacks.Sound(0x20, pack));
        Assert.Equal(18, KeyboardSoundPacks.Sound(0x0D, pack));
        var a = KeyboardSoundPacks.Sound(0x41, pack)!.Value;
        Assert.Equal(a, KeyboardSoundPacks.Sound(0x41, pack));
        Assert.DoesNotContain(a, new[] { 5, 18, 7, 20, 3676 });
        Assert.Null(KeyboardSoundPacks.Sound(0x41, new KeyboardSoundPacks.Pack()));
        Assert.True(KeyboardSoundPacks.Pan(0x51, 1) < 0);            // Q is on the left
        Assert.True(KeyboardSoundPacks.Pan(0x50, 1) > 0);            // P is on the right
        Assert.Equal(0, KeyboardSoundPacks.Pan(0x51, 0));
    }
}

public class LensShapeTests
{
    [Fact]
    public void EveryRingShapeHasItsOwnLens()
    {
        Assert.Equal(LensShape.Circle, LensShapes.Matching(RingShape.Circle));
        Assert.Equal(LensShape.RoundedSquare, LensShapes.Matching(RingShape.Square));
        Assert.Equal(LensShape.Squircle, LensShapes.Matching(RingShape.Squircle));
        Assert.Equal(LensShape.Rhombus, LensShapes.Matching(RingShape.Rhombus));
        Assert.Equal(RingShape.Squircle, LensShape.Squircle.Outline());
        Assert.Null(LensShape.Circle.Outline());
    }
}


public class KeystrokesSwitchOnTests
{
    [Fact]
    public void BothPartsOffComeBackOn()
    {
        var on = new KeystrokeSettings { Enabled = false, ShowKeys = false, SoundEnabled = false }.SwitchedOn();
        Assert.True(on.Enabled && on.ShowKeys && on.SoundEnabled);
    }

    [Fact]
    public void APartThatIsStillOnIsLeftAlone()
    {
        var silent = new KeystrokeSettings { Enabled = false, ShowKeys = true, SoundEnabled = false }.SwitchedOn();
        Assert.True(silent.Enabled && silent.ShowKeys && !silent.SoundEnabled);
        var keysOff = new KeystrokeSettings { Enabled = false, ShowKeys = false, SoundEnabled = true }.SwitchedOn();
        Assert.True(keysOff.Enabled && !keysOff.ShowKeys && keysOff.SoundEnabled);
    }

    [Fact]
    public void AlreadyOnChangesNothing()
    {
        var s = new KeystrokeSettings { Enabled = true };
        var on = s.SwitchedOn();
        Assert.True(on.Enabled);
        Assert.Equal(s.ShowKeys, on.ShowKeys);
        Assert.Equal(s.SoundEnabled, on.SoundEnabled);
    }

    [Fact]
    public void ToggleOnThroughTheConfigBringsBothBack()
    {
        var c = ConfigStore.Decode("{}");
        PointerConfig.UpdateKeystrokes(c, k => { k.Enabled = false; k.ShowKeys = false; k.SoundEnabled = false; });
        var k0 = PointerConfig.Keystrokes(c);
        var back = k0.SwitchedOn();
        PointerConfig.UpdateKeystrokes(c, k => { k.Enabled = back.Enabled; k.ShowKeys = back.ShowKeys; k.SoundEnabled = back.SoundEnabled; });
        var k1 = PointerConfig.Keystrokes(c);
        Assert.True(k1.Enabled && k1.ShowKeys && k1.SoundEnabled);
    }
}

public class ReturnBellTests
{
    [Fact]
    public void ReturnAndEnterRingIt()
    {
        Assert.True(KeyboardSoundPacks.IsReturnKey(0x0D));
        Assert.False(KeyboardSoundPacks.IsReturnKey(0x20));
        Assert.False(KeyboardSoundPacks.IsReturnKey(0x08));
        Assert.False(KeyboardSoundPacks.IsReturnKey(0));
    }

    [Fact]
    public void OffByDefaultAndSurvivesAnOldConfig()
    {
        Assert.False(new KeystrokeSettings().ReturnBell);
        var c = ConfigStore.Decode("{}");
        PointerConfig.UpdateKeystrokes(c, k => k.SoundEnabled = true);
        var old = PointerConfig.Keystrokes(ConfigStore.Decode(ConfigStore.Encode(c)));
        Assert.False(old.ReturnBell);
        Assert.True(old.SoundEnabled);
        PointerConfig.UpdateKeystrokes(c, k => k.ReturnBell = true);
        Assert.True(PointerConfig.Keystrokes(ConfigStore.Decode(ConfigStore.Encode(c))).ReturnBell);
    }
}
