using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Pointer.Core;
using Xunit;

namespace Perch.Pointer.Tests;

public class ConfigTests
{
    private static AppConfig Parse(string json) => ConfigStore.Decode(json);

    private static AppConfig MacFixture()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "fixtures", "mac-config.json");
        return ConfigStore.Decode(File.ReadAllText(path));
    }

    [Fact]
    public void TheMacsEffectOverridesAreReadFromARealFile()
    {
        var c = MacFixture();
        var e = PointerConfig.Effects(c, "usb-258a-0033");
        Assert.Equal(3, e.Magnification);
        Assert.Equal(50, e.MagnifierDiameterPercent);
        Assert.True(e.OnlyCurrentScreen);
        Assert.Equal(PointerMode.HighlightFirst, e.PointerMode);
        Assert.Equal(new[] { EffectKind.Vignette, EffectKind.Magnifier }, e.Selected);
        Assert.Equal(1, e.MagnifierColor.R);
        Assert.Equal(0.8, e.VignetteColor.A);
        Assert.True(PointerConfig.HasOwnSettings(c, "usb-258a-0033"));
    }

    [Fact]
    public void AMouseWithNoOverridesUsesTheSharedOnesOrTheDefaults()
    {
        var c = MacFixture();
        Assert.False(PointerConfig.HasOwnSettings(c, "istPro"));
        var e = PointerConfig.Effects(c, "istPro");
        Assert.Equal(PointerConfig.SharedEffects(c).Magnification, e.Magnification);   // the shared section
        Assert.Equal(0.3, PointerConfig.PointerSpeed(c, "istPro").Factor);
        Assert.Equal(0.35, PointerConfig.Scroll(c, "istPro").Speed);
        Assert.Equal(20, PointerConfig.Gate(c, null).StartDistance);
    }

    [Fact]
    public void TheMacsSmoothScrollAndDirectionAreRead()
    {
        var c = MacFixture();
        Assert.Equal(ScrollDirectionPreference.Traditional, PointerConfig.ScrollDirection(c, "istPro"));
        var smooth = PointerConfig.SmoothScroll(c, "istPro")!;
        Assert.True(smooth.Enabled);
        Assert.Equal(0.4, smooth.Smoothness);
        Assert.Null(PointerConfig.SmoothScroll(c, "mxMaster3S"));
        Assert.Equal(ScrollDirectionPreference.FollowSystem, PointerConfig.ScrollDirection(c, "mxMaster3S"));
    }

    [Fact]
    public void ChangingOneFieldGivesTheMouseItsOwnCopyOfTheSharedSettingsAndKeepsTheRest()
    {
        var c = Parse("""{"bindings":[],"effects":{"magnification":4,"fadeDuration":0.2,"someFutureField":7}}""");
        PointerConfig.UpdateEffects(c, "istPro", e => e.VignetteDiameterPercent = 55);
        var own = PointerConfig.Effects(c, "istPro");
        Assert.Equal(55, own.VignetteDiameterPercent);
        Assert.Equal(4, own.Magnification);                // copied from the shared settings
        Assert.Equal(0.2, own.FadeDuration);
        Assert.Equal(40, PointerConfig.SharedEffects(c).VignetteDiameterPercent);   // the shared ones are untouched
        Assert.Contains("someFutureField", ConfigStore.Encode(c));                  // unknown fields survive a save
    }

    [Fact]
    public void ClearingOwnSettingsGoesBackToTheSharedOnes()
    {
        var c = Parse("""{"bindings":[]}""");
        PointerConfig.UpdateScroll(c, "huge", s => s.Speed = 0.9);
        PointerConfig.UpdateGate(c, "huge", g => g.StartDistance = 33);
        Assert.True(PointerConfig.HasOwnSettings(c, "huge"));
        Assert.Equal(33, PointerConfig.Gate(c, "huge").StartDistance);
        PointerConfig.ClearOwnSettings(c, "huge");
        Assert.False(PointerConfig.HasOwnSettings(c, "huge"));
        Assert.Equal(0.35, PointerConfig.Scroll(c, "huge").Speed);
    }

    [Fact]
    public void OtherDevicesOverridesAndUnknownOverrideFieldsSurvive()
    {
        var c = Parse("""{"bindings":[],"deviceOverrides":{"a":{"scroll":{"speed":0.7},"future":{"x":1}},"b":{"gate":{"startDistance":9}}}}""");
        PointerConfig.UpdateEffects(c, "c", e => e.Freeze = true);
        var text = ConfigStore.Encode(c);
        Assert.Contains("\"future\"", text);
        Assert.Equal(0.7, PointerConfig.Scroll(c, "a").Speed);
        Assert.Equal(9, PointerConfig.Gate(c, "b").StartDistance);
        Assert.True(PointerConfig.Effects(c, "c").Freeze);
    }

    [Fact]
    public void WritingTheWheelSettingsLeavesTheDevicesOtherSettingsAlone()
    {
        var c = Parse("""{"bindings":[],"deviceSettings":{"mxMaster3S":{"dpi":1200,"wheelMode":"freeSpin","hapticsEnabled":true}}}""");
        PointerConfig.SetScrollDirection(c, "mxMaster3S", ScrollDirectionPreference.Natural);
        PointerConfig.SetSmoothScroll(c, "mxMaster3S", new SmoothScrollSettings(true, 0.5));
        var dev = JsonNode.Parse(ConfigStore.Encode(c))!["deviceSettings"]!["mxMaster3S"]!.AsObject();
        Assert.Equal(1200, (int)dev["dpi"]!);
        Assert.Equal("freeSpin", (string)dev["wheelMode"]!);
        Assert.True((bool)dev["hapticsEnabled"]!);
        Assert.Equal("natural", (string)dev["scrollDirection"]!);
        Assert.True((bool)dev["smoothScroll"]!["enabled"]!);
        Assert.Equal(0.5, (double)dev["smoothScroll"]!["smoothness"]!);
    }

    [Fact]
    public void ChoosingADirectionReplacesTheOlderReverseSwitches()
    {
        var c = Parse("""{"bindings":[],"deviceSettings":{"istPro":{"reverseVerticalScroll":true,"reverseHorizontalScroll":true}}}""");
        Assert.True(PointerConfig.ReverseVertical(c, "istPro"));
        PointerConfig.SetScrollDirection(c, "istPro", ScrollDirectionPreference.Traditional);
        Assert.False(PointerConfig.ReverseVertical(c, "istPro"));
        Assert.False(PointerConfig.ReverseHorizontal(c, "istPro"));
        Assert.Equal(ScrollDirectionPreference.Traditional, PointerConfig.ScrollDirection(c, "istPro"));
    }

    [Fact]
    public void FollowingTheSystemAndDefaultSmoothScrollingLeaveNothingBehind()
    {
        var c = Parse("""{"bindings":[]}""");
        PointerConfig.SetScrollDirection(c, "istPro", ScrollDirectionPreference.Natural);
        PointerConfig.SetSmoothScroll(c, "istPro", new SmoothScrollSettings(true));
        Assert.Contains("istPro", PointerConfig.DeviceSettingsKinds(c));
        PointerConfig.SetScrollDirection(c, "istPro", ScrollDirectionPreference.FollowSystem);
        PointerConfig.SetSmoothScroll(c, "istPro", new SmoothScrollSettings());     // all defaults and off
        Assert.DoesNotContain("istPro", PointerConfig.DeviceSettingsKinds(c));       // the empty entry is dropped, as on the Mac
    }

    [Fact]
    public void AColourEditedAsHexKeepsItsAlpha()
    {
        var e = new EffectSettings();
        Assert.Equal("#000000", e.VignetteColor.ToHex());
        Assert.True(e.VignetteColor.TrySetHex("#1A2B3C"));
        Assert.Equal(0.8, e.VignetteColor.A);
        Assert.Equal("#1A2B3C", e.VignetteColor.ToHex());
        Assert.False(e.VignetteColor.TrySetHex("purple"));
        Assert.True(e.VignetteColor.TrySetHex("fc0"));
        Assert.Equal("#FFCC00", e.VignetteColor.ToHex());
    }

    [Fact]
    public void EffectSettingsKeepTheMacsFieldNamesAndValues()
    {
        var json = JsonNode.Parse(ConfigJson.Serialize(new EffectSettings { PointerMode = PointerMode.CursorFirst }))!.AsObject();
        Assert.Equal("cursorFirst", (string)json["pointerMode"]!);
        Assert.Equal("vignette", (string)json["selected"]![0]!);
        Assert.Equal(0.8, (double)json["vignetteColor"]!["a"]!);
        foreach (var name in new[] { "centerOnStart", "freeze", "boxing", "onlyCurrentScreen", "motionScale", "magnifierDiameterPercent", "magnifierColor",
                                     "magnification", "vignetteDiameterPercent", "vignetteColor", "fadeDuration", "magnifierLive", "liveFrameRate", "lensShowsCursor" })
            Assert.True(json.ContainsKey(name), name);
    }

    [Fact]
    public void AnOlderFileWithMissingFieldsStillLoadsWithDefaults()
    {
        var g = ConfigJson.Deserialize<GateConfig>("""{"startDistance":20,"holdThreshold":0.5,"doublePressWindow":1}""")!;
        Assert.Equal(0.4, g.ToggleClickWindow);
        var e = ConfigJson.Deserialize<EffectSettings>("""{"selected":["magnifier"]}""")!;
        Assert.Equal(new[] { EffectKind.Magnifier }, e.Selected);
        Assert.Equal(30, e.LiveFrameRate);
    }

    [Fact]
    public void ScrollDirectionPreferencesFlipTheWayTheMacExplains()
    {
        // On the Mac this depends on its natural scrolling switch. On Windows a mouse is always traditional.
        Assert.True(ScrollDirectionPreference.Natural.NeedsFlip(systemIsNatural: false));
        Assert.False(ScrollDirectionPreference.Traditional.NeedsFlip(systemIsNatural: false));
        Assert.False(ScrollDirectionPreference.FollowSystem.NeedsFlip(systemIsNatural: false));
        Assert.False(ScrollDirectionPreference.Natural.NeedsFlip(systemIsNatural: true));
        Assert.True(ScrollDirectionPreference.Traditional.NeedsFlip(systemIsNatural: true));
    }

    [Fact]
    public void WheelPoliciesOnlyExistForMiceThatNeedOne()
    {
        var c = Parse("""{"bindings":[],"deviceSettings":{"a":{"scrollDirection":"natural"},"b":{"smoothScroll":{"enabled":true,"smoothness":0.2}},"c":{"dpi":800},"d":{"reverseVerticalScroll":true},"e":{"scrollDirection":"traditional","reverseVerticalScroll":true},"f":{"smoothScroll":{"enabled":false}}}}""");
        var p = WheelPolicies.Build(c);
        Assert.True(p["a"].FlipVertical && p["a"].FlipHorizontal && !p["a"].Smoothing);
        Assert.True(p["b"].Smoothing && !p["b"].FlipVertical);
        Assert.Equal(0.2, p["b"].Smooth!.Smoothness);
        Assert.False(p.ContainsKey("c"));
        Assert.True(p["d"].FlipVertical && !p["d"].FlipHorizontal);
        Assert.False(p.ContainsKey("e"));       // the direction choice wins over the old switch, and traditional needs no flip on Windows
        Assert.False(p.ContainsKey("f"));
    }

    [Fact]
    public void NaturalNeedsNoFlipWhereTheSystemIsAlreadyNatural()
    {
        var c = Parse("""{"bindings":[],"deviceSettings":{"a":{"scrollDirection":"natural"}}}""");
        Assert.Empty(WheelPolicies.Build(c, systemIsNatural: true));
    }

    [Fact]
    public void ActionKindsAreRunnableOnceTheFeatureRegistersThem()
    {
        PointerKinds.Register();
        PointerKinds.Register();    // twice is fine
        foreach (var kind in PointerKinds.All)
        {
            var plan = Perch.Core.Actions.ActionPlanner.Plan(new ActionSpec(kind));
            var fp = Assert.IsType<Perch.Core.Actions.FeaturePlan>(plan);
            Assert.Equal(kind, fp.Kind);
            Assert.Equal("pointer", fp.Feature);
            Assert.True(Perch.Core.Actions.ActionPlanner.IsRunnable(new ActionSpec(kind)));
        }
    }

    [Theory]
    [InlineData("hold", ActivationMode.Hold)]
    [InlineData("toggle", ActivationMode.Toggle)]
    [InlineData(null, ActivationMode.Hold)]
    [InlineData("something new", ActivationMode.Hold)]
    public void TheModeOfAnActionDefaultsToHold(string? text, ActivationMode expected) => Assert.Equal(expected, ActivationModes.Of(text));

    [Fact]
    public void HoldIsOnWhileDownAndToggleFlipsOnPress()
    {
        Assert.True(ActivationModes.Next(ActivationMode.Hold, down: true, isOn: false));
        Assert.False(ActivationModes.Next(ActivationMode.Hold, down: false, isOn: true));
        Assert.False(ActivationModes.Next(ActivationMode.Toggle, down: true, isOn: true));
        Assert.True(ActivationModes.Next(ActivationMode.Toggle, down: true, isOn: false));
        Assert.Null(ActivationModes.Next(ActivationMode.Toggle, down: false, isOn: true));
    }

    [Fact]
    public void AGestureActionRoundTripsThroughTheConfigWithItsNestedActions()
    {
        var json = """{"bindings":[{"trigger":{"kind":"hidBit","value":3},"action":{"kind":"gesture","gesture":{"threshold":120,"freezePointer":true,"showFeedback":false,"actions":{"up":{"kind":"system","systemAction":"missionControl"},"tap":{"kind":"mouseClick","button":3}}}}}]}""";
        var c = Parse(json);
        var again = Parse(ConfigStore.Encode(c));
        var g = GestureSpec.From(again.Bindings[0].Action);
        Assert.Equal(120, g.Threshold);
        Assert.False(g.ShowFeedback);
        Assert.Equal("missionControl", g.ActionFor(GestureDirection.Up)!.SystemAction);
        Assert.Equal(3, g.TapAction!.Button);
    }
}

public class WheelPolicyLookupTests
{
    private static AppConfig Parse(string json) => ConfigStore.Decode(json);

    [Fact]
    public void TheMxMasterSkipIsOnlyForTheFlipAndOnlyForThatKind()
    {
        var c = Parse("""{"bindings":[],"deviceSettings":{"mxMaster3S":{"scrollDirection":"natural","smoothScroll":{"enabled":true}},"proX2Superstrike":{"scrollDirection":"natural","smoothScroll":{"enabled":true}}}}""");
        var p = WheelPolicies.Build(c);
        Assert.False(p["mxMaster3S"].FlipVertical);          // it flips its own wheel
        Assert.True(p["mxMaster3S"].Smoothing);              // but smoothing is still honoured
        Assert.True(p["proX2Superstrike"].FlipVertical);     // the Superstrike is not caught by the skip
        Assert.True(p["proX2Superstrike"].Smoothing);
    }

    [Fact]
    public void ASuperstrikeSettingIsFoundByItsKind()
    {
        var p = WheelPolicies.Build(Parse("""{"bindings":[],"deviceSettings":{"proX2Superstrike":{"smoothScroll":{"enabled":true,"smoothness":0.7}}}}"""));
        var found = WheelPolicies.Find(p, "proX2Superstrike", out var via);
        Assert.NotNull(found);
        Assert.Null(via);
        Assert.Equal(0.7, found!.Smooth!.Smoothness);
    }

    [Fact]
    public void AnUnmatchedLogitechReceiverTakesTheOneLogitechPolicy()
    {
        var p = WheelPolicies.Build(Parse("""{"bindings":[],"deviceSettings":{"proX2Superstrike":{"smoothScroll":{"enabled":true}},"istPro":{"smoothScroll":{"enabled":true}}}}"""));
        var found = WheelPolicies.Find(p, "usb-046d-c54d", out var via);
        Assert.NotNull(found);
        Assert.Contains("c54d", via);
        Assert.Null(WheelPolicies.Find(p, "usb-258a-0033", out _));      // another vendor's mouse is never guessed
        Assert.Null(WheelPolicies.Find(p, null, out _));
    }

    [Fact]
    public void TwoLogitechPoliciesAreNotGuessedBetween()
    {
        var p = WheelPolicies.Build(Parse("""{"bindings":[],"deviceSettings":{"proX2Superstrike":{"smoothScroll":{"enabled":true}},"mxMaster3S":{"smoothScroll":{"enabled":true}}}}"""));
        Assert.Null(WheelPolicies.Find(p, "usb-046d-c54d", out _));
    }
}
