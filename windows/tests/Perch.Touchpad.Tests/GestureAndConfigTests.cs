using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;
using Perch.Touchpad.Core;
using Xunit;

namespace Perch.Touchpad.Tests;

public class GestureAndConfigTests
{
    private static ButtonBinding Bind(TouchpadGesture g, string system = "taskView") =>
        new(g.Trigger(), new ActionSpec(ActionKinds.System) { SystemAction = system });

    private static BindingScope Pad(string? app = null) => new(TouchpadGestures.DeviceKind, app);

    // ---- numbering and facts

    [Fact]
    public void TheNumbersInTheConfigFileNeverChange()
    {
        Assert.Equal(2, (int)TouchpadGesture.TwoFingerTap);
        Assert.Equal(5, (int)TouchpadGesture.FiveFingerTap);
        Assert.Equal(30, (int)TouchpadGesture.ThreeFingerSwipeUp);
        Assert.Equal(33, (int)TouchpadGesture.ThreeFingerSwipeRight);
        Assert.Equal(40, (int)TouchpadGesture.FourFingerSwipeUp);
        Assert.Equal(43, (int)TouchpadGesture.FourFingerSwipeRight);
        Assert.Equal(100, (int)TouchpadGesture.CornerTapBottomLeft);
        Assert.Equal(103, (int)TouchpadGesture.CornerTapTopRight);
        Assert.Equal(16, TouchpadGestures.All.Count);
        Assert.Equal(TouchpadGestures.All.Count, TouchpadGestures.All.Select(g => (int)g).Distinct().Count());
    }

    [Fact]
    public void TheDeviceAndTriggerStringsAreTheMacs()
    {
        Assert.Equal("trackpad", TouchpadGestures.DeviceKind);
        Assert.Equal("gesture", TouchpadGestures.TriggerKind);
    }

    [Fact]
    public void EachGestureKnowsItsFingersDirectionAndCorner()
    {
        Assert.Equal(3, TouchpadGesture.ThreeFingerSwipeLeft.FingerCount());
        Assert.Equal(4, TouchpadGesture.FourFingerSwipeUp.FingerCount());
        Assert.Equal(TouchpadSwipeDirection.Left, TouchpadGesture.ThreeFingerSwipeLeft.SwipeDirection());
        Assert.Equal(TouchpadSwipeDirection.Down, TouchpadGesture.FourFingerSwipeDown.SwipeDirection());
        Assert.Equal(5, TouchpadGesture.FiveFingerTap.FingerCount());
        Assert.Equal(TouchpadCorner.TopLeft, TouchpadGesture.CornerTapTopLeft.Corner());
        Assert.Equal(1, TouchpadGesture.CornerTapTopLeft.FingerCount());
        Assert.Null(TouchpadGesture.ThreeFingerTap.SwipeDirection());
        Assert.Null(TouchpadGesture.ThreeFingerTap.Corner());
        Assert.Null(TouchpadGestures.Swipe(5, TouchpadSwipeDirection.Up));
        Assert.Null(TouchpadGestures.Tap(1));
        Assert.Equal(TouchpadGesture.FourFingerSwipeRight, TouchpadGestures.Swipe(4, TouchpadSwipeDirection.Right));
        Assert.Equal(TouchpadGesture.CornerTapBottomRight, TouchpadGestures.CornerTap(TouchpadCorner.BottomRight));
    }

    [Fact]
    public void TitlesUseTheMacsWording()
    {
        Assert.Equal("Three-finger tap", TouchpadGesture.ThreeFingerTap.Title());
        Assert.Equal("Four-finger swipe up", TouchpadGesture.FourFingerSwipeUp.Title());
        Assert.Equal("Tap the bottom left corner", TouchpadGesture.CornerTapBottomLeft.Title());
        Assert.Equal("Tap the top right corner", TouchpadGesture.CornerTapTopRight.Title());
        Assert.Equal("Corner Taps", TouchpadGestureGroup.Corners.GroupTitle());
        Assert.All(TouchpadGestures.All, g => Assert.False(string.IsNullOrEmpty(g.Title())));
        Assert.Equal(TouchpadGestures.All.Count, TouchpadGestures.All.Select(g => g.Title()).Distinct().Count());
    }

    // ---- triggers

    [Fact]
    public void AGestureRoundTripsThroughItsConfigTrigger()
    {
        foreach (var g in TouchpadGestures.All)
        {
            Assert.True(TouchpadGestures.TryFromTrigger(g.Trigger(), out var back));
            Assert.Equal(g, back);
        }
        Assert.False(TouchpadGestures.TryFromTrigger(new Trigger(Trigger.HidBit, 3), out _));
        Assert.False(TouchpadGestures.TryFromTrigger(new Trigger("gesture", 77), out _));
        Assert.False(TouchpadGestures.TryFromTrigger(null, out _));
    }

    [Fact]
    public void AGestureTriggerIsWrittenAsKindGestureWithItsNumber()
    {
        var json = JsonNode.Parse(ConfigJson.Serialize(new Trigger("gesture", 32)))!.AsObject();
        Assert.Equal("gesture", (string?)json["kind"]);
        Assert.Equal(32, (int?)json["value"]);
        Assert.Equal(new Trigger("gesture", 32), ConfigJson.Deserialize<Trigger>(json.ToJsonString()));
    }

    [Fact]
    public void TheButtonsPageListsEveryGestureAsAControl()
    {
        var controls = TouchpadGestures.Controls().ToList();
        Assert.Equal(16, controls.Count);
        Assert.All(controls, c => Assert.Equal("gesture", c.Trigger.Kind));
        Assert.Contains(controls, c => c.Trigger.Value == 3 && c.Title == "Three-finger tap");
    }

    // ---- settings

    [Fact]
    public void SettingsLoadFromAFileThatHasOnlySomeOfThem()
    {
        var partial = ConfigJson.Deserialize<TouchpadSettings>("""{"tapTime":0.4,"future":1}""")!;
        Assert.Equal(0.4, partial.TapTime);
        Assert.Equal(new TouchpadSettings().SwipeDistance, partial.SwipeDistance);
        Assert.True(ConfigJson.Deserialize<TouchpadSettings>("{}")!.IsStandard);
        var d = new TouchpadSettings();
        Assert.Equal(0.25, d.TapTime); Assert.Equal(0.03, d.TapTravel); Assert.Equal(0.12, d.SwipeDistance); Assert.Equal(0.18, d.CornerSize);
        Assert.Equal(3.0, d.PalmSize); Assert.Equal(0.12, d.TapGroupWindow); Assert.Equal(0.25, d.Debounce); Assert.Equal(2.0, d.SwipeAxisRatio);
    }

    [Fact]
    public void SettingsUseTheMacsMemberNames()
    {
        var json = JsonNode.Parse(ConfigJson.Serialize(new TouchpadSettings()))!.AsObject();
        Assert.Equal(new[] { "cornerSize", "debounce", "palmSize", "swipeAxisRatio", "swipeDistance", "tapGroupWindow", "tapTime", "tapTravel" },
                     json.Select(p => p.Key).OrderBy(k => k, StringComparer.Ordinal).ToArray());
    }

    [Fact]
    public void SettingsAreKeptWithTheDeviceSettingsAndOnlyWhenChanged()
    {
        var c = new AppConfig();
        Assert.True(TouchpadConfig.Settings(c).IsStandard);
        TouchpadConfig.SetSettings(c, new TouchpadSettings());
        Assert.False(c.Extra?.ContainsKey("deviceSettings") ?? false);        // nothing to keep, nothing written

        var s = new TouchpadSettings { SwipeDistance = 0.2 };
        TouchpadConfig.SetSettings(c, s);
        Assert.Equal(0.2, TouchpadConfig.Settings(c).SwipeDistance);
        var back = ConfigStore.Decode(ConfigStore.Encode(c));
        Assert.Equal(0.2, TouchpadConfig.Settings(back).SwipeDistance);

        TouchpadConfig.SetSettings(c, new TouchpadSettings());
        Assert.False(c.Extra!.ContainsKey("deviceSettings") && ConfigJson.Serialize(c).Contains("swipeDistance"));      // back to defaults: nothing stored
    }

    [Fact]
    public void SettingsAreWrittenAtDeviceSettingsTrackpadTrackpad()
    {
        var c = new AppConfig();
        TouchpadConfig.SetSettings(c, new TouchpadSettings { TapTime = 0.4 });
        var root = JsonNode.Parse(ConfigStore.Encode(c))!.AsObject();
        Assert.Equal(0.4, (double?)root["deviceSettings"]!["trackpad"]!["trackpad"]!["tapTime"]);
        Assert.Equal(8, root["deviceSettings"]!["trackpad"]!["trackpad"]!.AsObject().Count);
    }

    [Fact]
    public void TheMacsOwnFileLoads()
    {
        const string json = """
            {"version":2,"bindings":[],"deviceSettings":{"trackpad":{"trackpad":{"tapTime":0.3,"tapTravel":0.03,"swipeDistance":0.15,"cornerSize":0.18,"palmSize":3,"tapGroupWindow":0.12,"debounce":0.25,"swipeAxisRatio":2}}}}
            """;
        var s = TouchpadConfig.Settings(ConfigStore.Decode(json));
        Assert.Equal(0.3, s.TapTime);
        Assert.Equal(0.15, s.SwipeDistance);
        Assert.Equal(3.0, s.PalmSize);
    }

    [Fact]
    public void ChangingSettingsLeavesEverythingElseInDeviceSettingsAlone()
    {
        const string json = """
            {"version":2,"bindings":[],"deviceSettings":{
               "istPro":{"dpi":800,"smoothScroll":{"enabled":true}},
               "trackpad":{"somethingElse":7,"trackpad":{"tapTime":0.4,"fromTheFuture":"keep me"}}}}
            """;
        var c = ConfigStore.Decode(json);
        var s = TouchpadConfig.Settings(c);
        s.SwipeDistance = 0.2;
        TouchpadConfig.SetSettings(c, s);
        var root = JsonNode.Parse(ConfigStore.Encode(c))!["deviceSettings"]!.AsObject();
        Assert.Equal(800, (int?)root["istPro"]!["dpi"]);
        Assert.True((bool?)root["istPro"]!["smoothScroll"]!["enabled"]);
        Assert.Equal(7, (int?)root["trackpad"]!["somethingElse"]);
        Assert.Equal("keep me", (string?)root["trackpad"]!["trackpad"]!["fromTheFuture"]);
        Assert.Equal(0.2, (double?)root["trackpad"]!["trackpad"]!["swipeDistance"]);
        Assert.Equal(0.4, (double?)root["trackpad"]!["trackpad"]!["tapTime"]);
    }

    [Fact]
    public void ResettingToDefaultsKeepsOtherTrackpadFieldsAndOtherDevices()
    {
        var c = ConfigStore.Decode("""{"version":2,"deviceSettings":{"istPro":{"dpi":800},"trackpad":{"somethingElse":7,"trackpad":{"tapTime":0.4}}}}""");
        TouchpadConfig.SetSettings(c, new TouchpadSettings());
        var root = JsonNode.Parse(ConfigStore.Encode(c))!["deviceSettings"]!.AsObject();
        Assert.Equal(800, (int?)root["istPro"]!["dpi"]);
        Assert.Equal(7, (int?)root["trackpad"]!["somethingElse"]);
        Assert.Null(root["trackpad"]!["trackpad"]);
    }

    [Fact]
    public void NonsenseSettingsAreBroughtBackInRange()
    {
        var c = ConfigStore.Decode("""{"version":2,"deviceSettings":{"trackpad":{"trackpad":{"tapTime":-5,"swipeDistance":99,"palmSize":0,"debounce":"soon"}}}}""");
        var s = TouchpadConfig.Settings(c);
        Assert.InRange(s.TapTime, 0.05, 1.5);
        Assert.InRange(s.SwipeDistance, 0.03, 0.8);
        Assert.True(s.PalmSize >= 0.3);
        Assert.True(TouchpadConfig.Settings(ConfigStore.Decode("""{"version":2,"deviceSettings":{"trackpad":"oops"}}""")).IsStandard);
    }

    // ---- bindings, scopes, passthrough

    [Fact]
    public void AGestureBindingIsFoundInTheTouchpadScopeAndInNoOtherDevices()
    {
        var c = new AppConfig();
        c.SetOwnBindings(new[] { Bind(TouchpadGesture.ThreeFingerTap, "missionControl") }, Pad());
        Assert.Equal("missionControl", c.Resolve("trackpad", null).For(TouchpadGesture.ThreeFingerTap.Trigger())?.Action.SystemAction);
        Assert.Null(c.Resolve("istPro", null).For(TouchpadGesture.ThreeFingerTap.Trigger()));
        Assert.Null(c.Resolve("trackpad", null).For(TouchpadGesture.FourFingerTap.Trigger()));
        Assert.Equal(new[] { TouchpadGesture.ThreeFingerTap }, TouchpadConfig.BoundGestures(c));
    }

    [Fact]
    public void AnAppsTouchpadProfileBeatsTheTouchpadsOwn()
    {
        var c = new AppConfig();
        var tap = TouchpadGesture.ThreeFingerTap.Trigger();
        c.SetOwnBindings(new[] { Bind(TouchpadGesture.ThreeFingerTap, "missionControl") }, Pad());
        c.SetOwnBindings(new[] { Bind(TouchpadGesture.ThreeFingerTap, "screenshotWindow") }, Pad("figma.exe"));
        Assert.Equal("screenshotWindow", c.Resolve("trackpad", "figma.exe").For(tap)?.Action.SystemAction);
        Assert.Equal("missionControl", c.Resolve("trackpad", "other.exe").For(tap)?.Action.SystemAction);
        Assert.Equal("missionControl", c.Resolve("trackpad", null).For(tap)?.Action.SystemAction);
    }

    [Fact]
    public void APassthroughInAnAppLeavesTheGestureAloneThere()
    {
        var c = new AppConfig();
        var tap = TouchpadGesture.ThreeFingerTap.Trigger();
        c.SetOwnBindings(new[] { Bind(TouchpadGesture.ThreeFingerTap, "missionControl") }, Pad());
        c.SetOwnBindings(new[] { new ButtonBinding(tap, new ActionSpec(ActionKinds.Passthrough)) }, Pad("figma.exe"));
        Assert.Null(c.Resolve("trackpad", "figma.exe").For(tap));
        Assert.NotNull(c.Resolve("trackpad", "other.exe").For(tap));
        Assert.Equal(new[] { TouchpadGesture.ThreeFingerTap }, TouchpadConfig.BoundGestures(c));
    }

    [Fact]
    public void NothingIsBoundUntilAGestureHasAnAction()
    {
        var c = new AppConfig();
        Assert.Empty(TouchpadConfig.BoundGestures(c));
        c.SetOwnBindings(new[] { new ButtonBinding(TouchpadGesture.FourFingerTap.Trigger(), new ActionSpec(ActionKinds.Passthrough)) }, Pad("x.exe"));
        Assert.Empty(TouchpadConfig.BoundGestures(c));
        c.SetOwnBindings(new[] { Bind(TouchpadGesture.CornerTapTopLeft) }, Pad());
        Assert.Equal(new[] { TouchpadGesture.CornerTapTopLeft }, TouchpadConfig.BoundGestures(c));
    }

    [Fact]
    public void BoundGesturesIgnoreOtherDevicesAndOtherTriggers()
    {
        var c = new AppConfig();
        c.SetOwnBindings(new[] { Bind(TouchpadGesture.ThreeFingerTap) }, new BindingScope("istPro"));
        c.SetOwnBindings(new[] { new ButtonBinding(Trigger.Button(3), new ActionSpec(ActionKinds.System) { SystemAction = "copy" }) }, Pad());
        Assert.Empty(TouchpadConfig.BoundGestures(c));
    }

    [Fact]
    public void ABindingForAnyDeviceCountsToo()
    {
        var c = new AppConfig();
        c.Bindings.Add(Bind(TouchpadGesture.FiveFingerTap));
        Assert.Equal(new[] { TouchpadGesture.FiveFingerTap }, TouchpadConfig.BoundGestures(c));
    }

    [Fact]
    public void ATouchpadBindingSurvivesASaveAndLoadAsKindGesture()
    {
        var c = new AppConfig();
        c.SetOwnBindings(new[] { Bind(TouchpadGesture.ThreeFingerSwipeLeft, "back") }, Pad());
        var text = ConfigStore.Encode(c);
        Assert.Contains("\"gesture\"", text);
        Assert.Contains("\"trackpad\"", text);
        Assert.Equal(text, ConfigStore.Encode(ConfigStore.Decode(text)));
    }

    [Fact]
    public void TheCopyHelperMakesAnIndependentConfig()
    {
        var c = new AppConfig();
        c.SetOwnBindings(new[] { Bind(TouchpadGesture.ThreeFingerTap) }, Pad());
        var copy = TouchpadConfig.Copy(c);
        TouchpadConfig.SetSettings(copy, new TouchpadSettings { TapTime = 0.5 });
        Assert.True(TouchpadConfig.Settings(c).IsStandard);
        Assert.Equal(0.5, TouchpadConfig.Settings(copy).TapTime);
    }
}
