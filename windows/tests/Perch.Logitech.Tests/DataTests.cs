using System.Text.Json;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Core.Input;
using Perch.Logitech.Core;
using Xunit;

namespace Perch.Logitech.Tests;

public class DpiListTests
{
    [Fact]
    public void TheMxMastersRealReplyIsOneRangeInFifties()
    {
        // Read from an MX Master 3S: 200, then every 50 up to 8000, then the end marker.
        var list = DpiList.Values(new byte[] { 0x00, 0xC8, 0xE0, 0x32, 0x1F, 0x40, 0x00, 0x00 });
        Assert.Equal(200, list.First());
        Assert.Equal(8000, list.Last());
        Assert.Equal((8000 - 200) / 50 + 1, list.Count);
        Assert.Contains(1000, list);
        Assert.DoesNotContain(1010, list);
    }

    [Fact]
    public void PlainValuesAndSeveralRangesJoinUp()
    {
        // 400, 800, then 1000 to 2000 in hundreds, then 2500, then 3000 to 3200 in tens.
        var list = DpiList.Values(new ushort[] { 400, 800, 0xE064, 2000, 2500, 0xE00A, 2500, 0 });
        Assert.Equal(new[] { 400, 800, 900 }, list.Take(3));           // a range runs on from the value before it
        Assert.Contains(2000, list);
        Assert.Contains(2500, list);
    }

    [Fact]
    public void ABrokenRangeStopsInsteadOfGuessing()
    {
        Assert.Empty(DpiList.Values(new ushort[] { 0xE032, 8000 }));              // a step with nothing before it
        Assert.Equal(new[] { 200 }, DpiList.Values(new ushort[] { 200, 0xE000, 400 }));   // a zero step
    }

    [Fact]
    public void NearestPicksTheClosestSupportedValue()
    {
        var list = new[] { 800, 1200, 1600, 3200 };
        Assert.Equal(1600, DpiList.Nearest(1500, list));
        Assert.Equal(800, DpiList.Nearest(100, list));
        Assert.Equal(3200, DpiList.Nearest(9000, list));
        Assert.Null(DpiList.Nearest(5, Array.Empty<int>()));
    }

    [Fact]
    public void TheStepAndTheDescriptionComeFromTheList()
    {
        var list = DpiList.Values(new ushort[] { 100, 0xE032, 1000, 0xE064, 4000, 0 });
        Assert.Equal(50, DpiList.SmallestStep(list));
        Assert.Equal("100 to 1000 by 50, 1000 to 4000 by 100", DpiList.DescribeSteps(list));
        Assert.Equal(50, DpiList.SmallestStep(Array.Empty<int>()));
    }
}

public class HapticPatternTests
{
    [Fact]
    public void TheCatalogueCoversEveryNumberOnce()
    {
        Assert.Equal(Enumerable.Range(0, 19).Append(27), HapticPattern.All.Select(p => p.Id));
        Assert.Equal(HapticPattern.All.Count, HapticPattern.All.Select(p => p.LogiName).Distinct().Count());
        Assert.Equal(HapticPattern.All.Count, HapticPattern.All.Select(p => p.Title).Distinct().Count());
    }

    [Fact]
    public void BurstsStayInsideTheTimeLine()
    {
        foreach (var p in HapticPattern.All)
        {
            Assert.NotEmpty(p.Bursts);
            foreach (var b in p.Bursts)
            {
                Assert.True(b.Start >= 0 && b.Start + b.Length <= 1.0001, $"{p.Title} runs off the end");
                Assert.True(b.Strength > 0 && b.Strength <= 1);
            }
        }
    }

    [Fact]
    public void EveryCategoryHasPatternsAndKnownNamesMatchLogitech()
    {
        foreach (var c in Enum.GetValues<HapticCategory>()) Assert.NotEmpty(HapticPattern.In(c));
        Assert.Equal("belly_breathing", HapticPattern.Named(17)!.LogiName);
        Assert.Equal("timer", HapticPattern.Named(18)!.LogiName);
        Assert.Null(HapticPattern.Named(99));
        Assert.Equal("Pattern 99", HapticPattern.Label(99));
        Assert.Equal("Deep breath (17)", HapticPattern.Label(17));
    }

    [Fact]
    public void TheSchematicIsQuietBetweenBurstsAndStrongInsideThem()
    {
        var click = HapticPattern.Named(0)!;
        Assert.Equal(0, click.AmplitudeAt(0.5));
        Assert.True(click.AmplitudeAt(0.11) > 0);
        var buzz = HapticPattern.Named(8)!;
        Assert.True(buzz.AmplitudeAt(0.5) > 0.7);
        Assert.InRange(HapticPattern.All.Max(p => p.AmplitudeAt(0.3)), 0, 1.0);
    }
}

public class OnboardProfileTests
{
    private static byte[] Sector1 => SimMouse.Hex(SimMouse.RealSector1);

    [Fact]
    public void TheCrcMatchesWhatTheMouseStored()
    {
        var sector = Sector1;
        Assert.Equal(255, sector.Length);
        Assert.Equal(0x2A38, Crc16.Ccitt(sector.Take(253)));
    }

    [Fact]
    public void ParsesTheRealSector()
    {
        // Sector 1 of a PRO X2 SUPERSTRIKE, read from the mouse on 2026-10-16: the profile it runs on its own.
        var p = OnboardProfileV8.TryParse(Sector1)!;
        Assert.NotNull(p);
        Assert.Equal(3, p.ReportRateIndex);
        Assert.Equal(new[] { 800, 1200, 1600, 2400, 3200 }, p.Steps.Select(s => s.X));
        Assert.Equal(new[] { 800, 1200, 1600, 2400, 3200 }, p.Steps.Select(s => s.Y));
        Assert.Equal(new[] { OnboardButtonAction.Mouse(1), OnboardButtonAction.Mouse(2), OnboardButtonAction.Mouse(4), OnboardButtonAction.Mouse(8), OnboardButtonAction.Mouse(16) }, p.Buttons);
    }

    [Fact]
    public void WritingBackUnchangedGivesTheSameBytes()
    {
        var original = Sector1;
        Assert.Equal(original, OnboardProfileV8.TryParse(original)!.Serialised());
    }

    [Fact]
    public void ChangesTouchOnlyTheirOwnBytesAndFixTheCrc()
    {
        var original = Sector1;
        var p = OnboardProfileV8.TryParse(original)!;
        var buttons = p.Buttons.ToArray();
        buttons[3] = OnboardButtonAction.Key(0x01, 0x52);            // G4 -> Control+Up
        p.Buttons = buttons;
        var steps = p.Steps.ToArray();
        steps[0] = steps[0] with { X = 1000, Y = 1000 };
        p.Steps = steps;
        var output = p.Serialised();
        Assert.NotNull(OnboardProfileV8.TryParse(output));           // CRC valid again
        var changed = Enumerable.Range(0, 253).Where(i => output[i] != original[i]).ToList();
        // Only the first DPI step (offsets 4 to 7) and G4 (0x3C to 0x3F) differ.
        Assert.All(changed, i => Assert.True((i >= 4 && i <= 7) || (i >= 0x3C && i <= 0x3F), $"byte {i} changed"));
        Assert.Equal(OnboardButtonAction.Key(0x01, 0x52), OnboardProfileV8.TryParse(output)!.Buttons[3]);
    }

    [Fact]
    public void RejectsSectorsWithABadChecksumOrLength()
    {
        var sector = Sector1;
        sector[0x30] ^= 0xFF;
        Assert.Null(OnboardProfileV8.TryParse(sector));
        Assert.Null(OnboardProfileV8.TryParse(Sector1.Take(254).ToArray()));
    }

    [Fact]
    public void ButtonActionsRoundTripTheirBytes()
    {
        var actions = new[]
        {
            OnboardButtonAction.None, OnboardButtonAction.Mouse(8), OnboardButtonAction.Key(0x09, 0x04), OnboardButtonAction.Consumer(0x00CD),
            OnboardButtonAction.Function(5, 0), OnboardButtonAction.Raw(new byte[] { 0x12, 0x34, 0x56, 0x78 }),
        };
        foreach (var a in actions) Assert.Equal(a, OnboardButtonAction.FromBytes(a.ToBytes()));
    }
}

public class OnboardExportTests
{
    private static PlannedBindings Planned(params (int Button, ActionSpec Action)[] list)
    {
        var c = new AppConfig();
        c.SetOwnBindings(list.Select(l => new ButtonBinding(Trigger.Button(l.Button), l.Action)), new BindingScope(DeviceKinds.ProX2Superstrike));
        return new PlannedBindings(c.Resolve(DeviceKinds.ProX2Superstrike, null));
    }

    [Fact]
    public void ShortcutsBecomeKeysWithModifiers()
    {
        var plan = OnboardExport.PlanFrom(Planned((3, new ActionSpec(ActionKinds.Shortcut) { Target = "ctrl+shift+4" })));
        Assert.Equal(OnboardButtonAction.Key(0x03, 0x21), plan.Actions[3]);
    }

    [Fact]
    public void UsageNumbersAreTheUsbOnes()
    {
        Assert.Equal((byte?)0x04, OnboardExport.HidUsage('A'));
        Assert.Equal((byte?)0x1D, OnboardExport.HidUsage('Z'));
        Assert.Equal((byte?)0x1E, OnboardExport.HidUsage('1'));
        Assert.Equal((byte?)0x27, OnboardExport.HidUsage('0'));
        Assert.Equal((byte?)0x52, OnboardExport.HidUsage(0x26));          // Up arrow
        Assert.Equal((byte?)0x3A, OnboardExport.HidUsage(0x70));          // F1
        Assert.Equal((byte?)0x68, OnboardExport.HidUsage(0x7C));          // F13
        Assert.Null(OnboardExport.HidUsage(0xFF));
    }

    [Fact]
    public void TaskViewIsTheWindowsKeyAndTab()
    {
        var plan = OnboardExport.PlanFrom(Planned((3, new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" })));
        Assert.Equal(OnboardButtonAction.Key(0x08, 0x2B), plan.Actions[3]);
    }

    [Fact]
    public void MediaKeysAndClicksMap()
    {
        var plan = OnboardExport.PlanFrom(Planned(
            (0, new ActionSpec(ActionKinds.Media) { MediaKey = "playPause" }),
            (1, new ActionSpec(ActionKinds.MouseClick) { Button = 4 }),
            (2, new ActionSpec(ActionKinds.MouseClick) { Button = 0, ClickCount = 2 })));
        Assert.Equal(OnboardButtonAction.Consumer(0x00CD), plan.Actions[0]);
        Assert.Equal(OnboardButtonAction.Mouse(16), plan.Actions[1]);
        Assert.Equal(3, plan.Skipped.Single().Button);       // a double click needs software: the third button is skipped (listed 1 based)
    }

    [Fact]
    public void ThingsNeedingPerchAreSkippedAndTheButtonKeepsItsNormalJob()
    {
        var plan = OnboardExport.PlanFrom(Planned(
            (3, new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" }),
            (4, new ActionSpec(ActionKinds.Launch) { Target = "notepad.exe" })));
        Assert.Equal(OnboardButtonAction.Key(0x08, 0x2B), plan.Actions[3]);
        Assert.Equal(OnboardButtonAction.Mouse(16), plan.Actions[4]);
        Assert.Equal(new[] { 5 }, plan.Skipped.Select(s => s.Button));
        Assert.Equal(OnboardButtonAction.Mouse(1), plan.Actions[0]);
    }

    [Fact]
    public void NothingSwallowsTheButton()
    {
        var plan = OnboardExport.PlanFrom(Planned((2, new ActionSpec(ActionKinds.None))));
        Assert.Equal(OnboardButtonAction.None, plan.Actions[2]);
    }

    [Fact]
    public void TwoOrdinaryKeysAtOnceIsNotAShortcutTheMouseCanSend()
    {
        Assert.Null(OnboardExport.ActionFor(new ChordPlan(new ushort[] { 0x41, 0x42 })));
        Assert.Null(OnboardExport.ActionFor(new ChordPlan(new ushort[] { 0x5B })));              // a lone modifier
    }

    [Fact]
    public void DescribesWhatWillBeSaved()
    {
        Assert.Equal("Back", OnboardExport.Describe(OnboardButtonAction.Mouse(8)));
        Assert.Equal("Ctrl + Up Arrow", OnboardExport.Describe(OnboardButtonAction.Key(0x01, 0x52)));
        Assert.Equal("Shift + Windows + 4", OnboardExport.Describe(OnboardButtonAction.Key(0x0A, 0x21)));
        Assert.Equal("Media: play / pause", OnboardExport.Describe(OnboardButtonAction.Consumer(0x00CD)));
    }
}

public class DeviceSettingsTests
{
    private const string Mac = """
    {"version":2,"bindings":[],"deviceSettings":{
        "mxMaster3S":{"dpi":2000,"wheelMode":"ratchet","smartShift":true,"smartShiftThreshold":20,"invertScroll":true,"invertThumbWheel":false,"hapticsEnabled":true,"hapticLevel":40,
                      "smoothScroll":{"enabled":true,"strength":0.5},"reverseVerticalScroll":true},
        "istPro":{"cpiStages":[500,1100,1500]},
        "proX2Superstrike":{"reportRate":6,"triggerActuation":[3,4],"runOnMouse":false}
    }}
    """;

    private static AppConfig Config() => ConfigStore.Decode(Mac);

    [Fact]
    public void TheMacsJsonReadsAsItIs()
    {
        var s = DeviceSettingsStore.For(Config(), DeviceKinds.MxMaster3S)!;
        Assert.Equal(2000, s.Dpi);
        Assert.Equal(WheelStyle.Ratchet, s.WheelModeValue);
        Assert.True(s.SmartShift);
        Assert.Equal(20, s.SmartShiftThreshold);
        Assert.True(s.InvertScroll);
        Assert.False(s.InvertThumbWheel);
        Assert.Equal(40, s.HapticLevel);
        var g = DeviceSettingsStore.For(Config(), DeviceKinds.ProX2Superstrike)!;
        Assert.Equal(6, g.ReportRate);
        Assert.Equal(new[] { 3, 4 }, g.TriggerActuation);
        Assert.False(g.RunOnMouse);
        Assert.Null(DeviceSettingsStore.For(Config(), DeviceKinds.Spotlight2));
    }

    [Fact]
    public void FieldsThisFeatureDoesNotModelSurviveASave()
    {
        var c = Config();
        var s = DeviceSettingsStore.For(c, DeviceKinds.MxMaster3S)!;
        s.Dpi = 3000;
        var saved = DeviceSettingsStore.With(c, DeviceKinds.MxMaster3S, s);
        var json = ConfigStore.Encode(saved);
        using var doc = JsonDocument.Parse(json);
        var mx = doc.RootElement.GetProperty("deviceSettings").GetProperty("mxMaster3S");
        Assert.Equal(3000, mx.GetProperty("dpi").GetInt32());
        Assert.True(mx.GetProperty("smoothScroll").GetProperty("enabled").GetBoolean());
        Assert.True(mx.GetProperty("reverseVerticalScroll").GetBoolean());
    }

    [Fact]
    public void AnotherDevicesEntryIsLeftExactlyAsItWas()
    {
        var c = Config();
        var s = DeviceSettingsStore.For(c, DeviceKinds.MxMaster3S)!;
        s.Dpi = 3000;
        var saved = DeviceSettingsStore.With(c, DeviceKinds.MxMaster3S, s);
        using var before = JsonDocument.Parse(ConfigStore.Encode(c));
        using var after = JsonDocument.Parse(ConfigStore.Encode(saved));
        foreach (var kind in new[] { "istPro", "proX2Superstrike" })
            Assert.Equal(before.RootElement.GetProperty("deviceSettings").GetProperty(kind).GetRawText(),
                         after.RootElement.GetProperty("deviceSettings").GetProperty(kind).GetRawText());
        Assert.Equal(2000, DeviceSettingsStore.For(c, DeviceKinds.MxMaster3S)!.Dpi);        // the original was not touched
    }

    [Fact]
    public void SettingsLeftAloneStayOutOfTheFile()
    {
        var c = new AppConfig();
        var s = new DeviceSettingsDto { Dpi = 1600 };
        c = DeviceSettingsStore.With(c, DeviceKinds.MxMaster3S, s);
        Assert.Equal(1600, DeviceSettingsStore.For(c, DeviceKinds.MxMaster3S)!.Dpi);
        c = DeviceSettingsStore.With(c, DeviceKinds.MxMaster3S, new DeviceSettingsDto());
        Assert.Empty(DeviceSettingsStore.ReadRaw(c));
    }

    [Fact]
    public void ClearingTheHardwareSettingsKeepsTheSoftwareOnes()
    {
        var s = DeviceSettingsStore.For(Config(), DeviceKinds.MxMaster3S)!;
        Assert.False(s.IsEmptyHardware);
        s.ClearHardware();
        Assert.True(s.IsEmptyHardware);
        Assert.False(s.IsEmpty);                                    // smooth scrolling is still stored
    }

    [Fact]
    public void AMissingOrUnreadableSectionIsSimplyEmpty()
    {
        Assert.Empty(DeviceSettingsStore.ReadRaw(new AppConfig()));
        var odd = ConfigStore.Decode("""{"version":2,"bindings":[],"deviceSettings":{"mxMaster3S":"not an object"}}""");
        Assert.Null(DeviceSettingsStore.For(odd, DeviceKinds.MxMaster3S));
    }

    [Fact]
    public void OnlyTheGroupsThatChangedAreReported()
    {
        var a = new DeviceSettingsDto { Dpi = 1000, HapticLevel = 50, WheelMode = "ratchet" };
        var b = new DeviceSettingsDto { Dpi = 1000, HapticLevel = 60, WheelMode = "ratchet" };
        Assert.Equal(SettingGroups.Haptics, DeviceSettingsStore.Changed(a, b));
        Assert.Equal(SettingGroups.None, DeviceSettingsStore.Changed(a, a.Clone()));
        var c = new DeviceSettingsDto { Dpi = 1200, HapticLevel = 50, WheelMode = "freeSpin" };
        Assert.Equal(SettingGroups.Resolution | SettingGroups.Wheel, DeviceSettingsStore.Changed(a, c));
    }

    [Fact]
    public void ClearingASettingSendsNothing()
    {
        var a = new DeviceSettingsDto { Dpi = 1000, HapticLevel = 50 };
        var cleared = new DeviceSettingsDto();
        Assert.Equal(SettingGroups.None, DeviceSettingsStore.Changed(a, cleared));
        Assert.Equal(SettingGroups.None, DeviceSettingsStore.Changed(a, null));
    }

    [Fact]
    public void SoftwareOnlySettingsNeverTouchTheHardware()
    {
        var before = Config();
        var s = DeviceSettingsStore.For(before, DeviceKinds.MxMaster3S)!;
        s.Extra!["smoothScroll"] = JsonSerializer.SerializeToElement(new { enabled = false });
        s.Extra["reverseVerticalScroll"] = JsonSerializer.SerializeToElement(false);
        var after = DeviceSettingsStore.With(before, DeviceKinds.MxMaster3S, s);
        Assert.Empty(DeviceSettingsStore.Diff(DeviceSettingsStore.ReadRaw(before), DeviceSettingsStore.ReadRaw(after)));
    }

    [Fact]
    public void ADiffNamesOnlyTheDeviceThatChanged()
    {
        var before = Config();
        var s = DeviceSettingsStore.For(before, DeviceKinds.ProX2Superstrike)!;
        s.ReportRate = 4;
        var after = DeviceSettingsStore.With(before, DeviceKinds.ProX2Superstrike, s);
        var diff = DeviceSettingsStore.Diff(DeviceSettingsStore.ReadRaw(before), DeviceSettingsStore.ReadRaw(after));
        Assert.Equal(new[] { DeviceKinds.ProX2Superstrike }, diff.Keys);
        Assert.Equal(SettingGroups.ReportRate, diff[DeviceKinds.ProX2Superstrike]);
    }

    [Fact]
    public void AStoredWholeFileIsTheGroupsOnArrival()
    {
        var g = DeviceSettingsStore.Stored(DeviceSettingsStore.For(Config(), DeviceKinds.ProX2Superstrike));
        Assert.True(g.HasFlag(SettingGroups.ReportRate) && g.HasFlag(SettingGroups.Triggers) && g.HasFlag(SettingGroups.Mode));
        Assert.False(g.HasFlag(SettingGroups.Haptics));
        Assert.Equal(SettingGroups.None, DeviceSettingsStore.Stored(null));
    }

    [Fact]
    public void ScrollDirectionIsWorkedOutAgainstTheSystem()
    {
        Assert.False(ScrollDirectionPreference.NeedsFlip("followSystem", true));
        Assert.True(ScrollDirectionPreference.NeedsFlip("natural", false));
        Assert.False(ScrollDirectionPreference.NeedsFlip("natural", true));
        Assert.True(ScrollDirectionPreference.NeedsFlip("traditional", true));
        Assert.False(ScrollDirectionPreference.NeedsFlip("traditional", false));
    }

    [Fact]
    public void ReportRatesAreNamedInHertz()
    {
        Assert.Equal("1000 Hz", SettingsText.Hertz(3));
        Assert.Equal("8000 Hz", SettingsText.Hertz(6));
        Assert.Equal("rate 9", SettingsText.Hertz(9));
    }
}
