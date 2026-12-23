using Perch.Core.Config;
using Perch.Logitech.Core;
using Xunit;

namespace Perch.Logitech.Tests;

public class HidppMessageTests
{
    [Fact]
    public void ALongRequestHasTheDocumentedLayout()
    {
        var r = Hidpp.BuildLong(0x02, 0x05, 3, 0x0A, 0x11, 0x22);
        Assert.Equal(20, r.Length);
        Assert.Equal(0x11, r[0]);
        Assert.Equal(0x02, r[1]);
        Assert.Equal(0x05, r[2]);
        Assert.Equal(0x3A, r[3]);                    // function 3, software id 0xA
        Assert.Equal(0x11, r[4]);
        Assert.Equal(0x22, r[5]);
        Assert.All(r.Skip(6), b => Assert.Equal(0, b));
    }

    [Fact]
    public void ParametersBeyondSixteenAreDropped()
    {
        var r = Hidpp.BuildLong(1, 0, 0, 1, Enumerable.Repeat((byte)7, 40).ToArray());
        Assert.Equal(20, r.Length);
        Assert.Equal(7, r[19]);
    }

    [Fact]
    public void ThePingIsIRootFunctionOneWithTheMarkerByte()
    {
        var r = Hidpp.BuildLong(0x04, 0, 1, 0x0A, 0, 0, 0x5A);
        Assert.Equal("11 04 00 1A 00 00 5A", Hidpp.Hex(r.Take(7)));
    }

    private static byte[] Report(byte id, params int[] bytes) => new[] { id }.Concat(bytes.Select(b => (byte)b)).Concat(new byte[20]).Take(id == 0x10 ? 7 : 20).ToArray();

    [Fact]
    public void AnAnswerWithASoftwareIdIsAReply()
    {
        var p = Hidpp.Parse(Report(0x11, 0x02, 0x07, 0x2A, 0x01), fromReceiver: true);
        Assert.Equal(ReportKind.Reply, p.Kind);
        Assert.Equal(2, p.Index);
        Assert.Equal(7, p.Feature);
        Assert.Equal(2, p.Function);
        Assert.Equal(0xA, p.SoftwareId);
    }

    [Fact]
    public void ASoftwareIdOfZeroIsANotificationFromTheDevice()
    {
        var p = Hidpp.Parse(Report(0x11, 0x02, 0x09, 0x00, 0x00, 0x53), fromReceiver: true);
        Assert.Equal(ReportKind.Notification, p.Kind);
        Assert.Equal(0, p.Function);
    }

    [Fact]
    public void AnErrorAnswerNamesTheRequestItFailed()
    {
        // [0x11, index, 0xFF, feature, function|sw, code]
        var p = Hidpp.Parse(Report(0x11, 0x02, 0xFF, 0x09, 0x3B, 0x05), fromReceiver: true);
        Assert.Equal(ReportKind.Error, p.Kind);
        Assert.Equal(9, p.Feature);
        Assert.Equal(0xB, p.SoftwareId);
        Assert.Equal(5, p.ErrorCode);
    }

    [Fact]
    public void AReceiversShortErrorForAnEmptySlotIsRecognisedToo()
    {
        var p = Hidpp.Parse(Report(0x10, 0x03, 0x8F, 0x00, 0x1A, 0x09, 0x00), fromReceiver: true);
        Assert.Equal(ReportKind.Error, p.Kind);
        Assert.Equal(3, p.Index);
        Assert.Equal(0, p.Feature);
        Assert.Equal(0xA, p.SoftwareId);
    }

    [Fact]
    public void AReceiverTellsUsWhenADeviceConnectsAndWhenTheLinkDrops()
    {
        var up = Hidpp.Parse(Report(0x10, 0x04, 0x41, 0x04, 0x00), fromReceiver: true);
        Assert.Equal(ReportKind.ConnectionNotice, up.Kind);
        Assert.Equal(4, up.Index);
        Assert.False(up.LinkLost);
        var down = Hidpp.Parse(Report(0x10, 0x04, 0x41, 0x40, 0x40), fromReceiver: true);
        Assert.True(down.LinkLost);
        // a Bluetooth device has no such notice
        Assert.NotEqual(ReportKind.ConnectionNotice, Hidpp.Parse(Report(0x10, 0x04, 0x41, 0x04, 0x00), fromReceiver: false).Kind);
    }

    [Fact]
    public void ShortAndUnknownReportsAreIgnored()
    {
        Assert.Equal(ReportKind.Unknown, Hidpp.Parse(new byte[] { 0x11, 0x01 }, true).Kind);
        Assert.Equal(ReportKind.Unknown, Hidpp.Parse(Report(0x20, 1, 2, 3, 4, 5), true).Kind);
    }
}

public class ResponseRouterTests
{
    private static byte[] Reply(byte index, byte feature, byte sw) { var r = new byte[20]; r[0] = 0x11; r[1] = index; r[2] = feature; r[3] = sw; r[4] = 0x42; return r; }

    [Fact]
    public async Task ARepliesGoesToTheRequestThatAskedForIt()
    {
        var router = new ResponseRouter();
        var t = router.Expect(2, 5, 3, 2000);
        Assert.True(router.TryComplete(Reply(2, 5, 3)));
        var r = await t;
        Assert.NotNull(r);
        Assert.Equal(0x42, r![4]);
    }

    [Fact]
    public async Task TwoDevicesOnOneReceiverAreAnsweredSeparately()
    {
        var router = new ResponseRouter();
        var a = router.Expect(2, 5, 3, 2000);
        var b = router.Expect(4, 5, 3, 2000);
        router.TryComplete(Reply(4, 5, 3));
        Assert.False(a.IsCompleted);
        Assert.NotNull(await b);
        router.TryComplete(Reply(2, 5, 3));
        Assert.NotNull(await a);
    }

    [Fact]
    public async Task AnErrorAnswerEndsTheWaitAtOnceWithNothing()
    {
        var router = new ResponseRouter();
        var t = router.Expect(3, 0, 0xA, 5000);
        var err = new byte[20]; err[0] = 0x11; err[1] = 3; err[2] = 0xFF; err[3] = 0; err[4] = 0x1A; err[5] = 0x08;
        Assert.True(router.TryComplete(err));
        Assert.Null(await t);
        Assert.Equal(8, router.LastErrorCode);
    }

    [Fact]
    public async Task NoAnswerGivesNothingAfterTheTimeoutAndLeavesNothingBehind()
    {
        var router = new ResponseRouter();
        var r = await router.Expect(1, 1, 1, 30);
        Assert.Null(r);
        Assert.Equal(0, router.PendingCount);
    }

    [Fact]
    public void ANotificationIsNotConsumed()
    {
        var router = new ResponseRouter();
        _ = router.Expect(2, 9, 5, 2000);
        var n = new byte[20]; n[0] = 0x11; n[1] = 2; n[2] = 9; n[3] = 0x00;
        Assert.False(router.TryComplete(n));
    }

    [Fact]
    public async Task ACancelledRequestStopsWaiting()
    {
        var router = new ResponseRouter();
        var t = router.Expect(1, 2, 3, 5000);
        router.Cancel(1, 2, 3);
        Assert.Null(await t);
    }
}

public class ChannelTests
{
    [Fact]
    public void TheBoltReceiversVendorInterfacesAreTheOnesThatCarryHidpp()
    {
        // From the spike on Paul's PC: FF00/0001 is 7 bytes (report id 0x10), FF00/0002 is 20 bytes (report id 0x11).
        Assert.Equal(ChannelKind.Short, Channels.Classify(0x046D, 0xFF00, 1, 7, 7));
        Assert.Equal(ChannelKind.Long, Channels.Classify(0x046D, 0xFF00, 2, 20, 20));
        Assert.Equal(ChannelKind.Long, Channels.Classify(0x046D, 0xFF43, 0x0202, 20, 20));
    }

    [Fact]
    public void MouseAndKeyboardInterfacesAreNeverOpened()
    {
        Assert.Equal(ChannelKind.None, Channels.Classify(0x046D, 1, 2, 8, 0));
        Assert.Equal(ChannelKind.None, Channels.Classify(0x046D, 1, 6, 8, 1));
    }

    [Fact]
    public void OtherVendorsAndTheDjChannelAreIgnored()
    {
        Assert.Equal(ChannelKind.None, Channels.Classify(0x1234, 0xFF00, 2, 20, 20));
        Assert.Equal(ChannelKind.None, Channels.Classify(0x046D, 0xFF00, 4, 15, 32));
    }

    [Fact]
    public void TheShortAndLongChannelsOfOneReceiverShareAKey()
    {
        var shortPath = @"\\?\HID#VID_046D&PID_C548&MI_02&Col01#8&2d1a3c4f&0&0000#{4d1e55b2-f16f-11cf-88cb-001111000030}";
        var longPath = @"\\?\HID#VID_046D&PID_C548&MI_02&Col02#8&2d1a3c4f&0&0001#{4d1e55b2-f16f-11cf-88cb-001111000030}";
        var otherReceiver = @"\\?\HID#VID_046D&PID_C548&MI_02&Col02#8&99999999&0&0001#{4d1e55b2-f16f-11cf-88cb-001111000030}";
        Assert.Equal(Channels.GroupKey(shortPath), Channels.GroupKey(longPath));
        Assert.NotEqual(Channels.GroupKey(longPath), Channels.GroupKey(otherReceiver));
    }

    [Fact]
    public void AnOddlyShapedPathIsItsOwnKey() => Assert.Equal("weird", Channels.GroupKey("WEIRD"));
}

public class ModelTests
{
    [Fact]
    public void DevicesAreRecognisedByTheNameTheyReport()
    {
        Assert.Equal(DeviceKinds.MxMaster3S, Models.BuiltInKindForName("MX Master 3S"));
        Assert.Equal(DeviceKinds.Spotlight2, Models.BuiltInKindForName("Spotlight 2"));
        Assert.Equal("spotlight1", Models.BuiltInKindForName("Logitech Spotlight"));
        Assert.Equal(DeviceKinds.ProX2Superstrike, Models.BuiltInKindForName("PRO X2 SUPERSTRIKE"));
        Assert.Null(Models.BuiltInKindForName("Some Keyboard"));
    }

    [Fact]
    public void OtherMiceGetALogiKindFromTheirName()
    {
        Assert.Equal("logi-mx-master-4", Models.CustomKind("MX Master 4"));
        Assert.Equal("logi-g502-x-plus", Models.CustomKind("G502 X  PLUS!"));
        Assert.Equal(DeviceKinds.MxMaster4, Models.KindFor("MX Master 4", 3));
        Assert.Equal(DeviceKinds.MxMaster4, Models.KindFor("Unknown", 3, 0xB042));
        Assert.Equal("logi-g502-x-plus", Models.KindFor("G502 X PLUS", 3));
        Assert.Null(Models.KindFor("MX Keys", 0));           // a keyboard is never touched
        Assert.Null(Models.KindFor("", 3));
    }

    [Fact]
    public void ConnectionNamesFollowTheReceiver()
    {
        Assert.Equal("Bolt receiver", Models.ConnectionName(true, 0xC548));
        Assert.Equal("Lightspeed receiver", Models.ConnectionName(true, 0xC54D));
        Assert.Equal("Unifying receiver", Models.ConnectionName(true, 0xC52B));
        Assert.Equal("Bluetooth", Models.ConnectionName(false, 0xB034));
    }

    [Fact]
    public void OnlyTheSuperstrikeUsesStandardButtons()
    {
        Assert.True(Models.UsesStandardButtons(DeviceKinds.ProX2Superstrike));
        Assert.False(Models.UsesStandardButtons(DeviceKinds.MxMaster3S));
        Assert.False(Models.HasScrollWheel(DeviceKinds.Spotlight2));
        Assert.True(Models.HasScrollWheel(DeviceKinds.MxMaster3S));
    }

    [Fact]
    public void ABuiltInModelKeepsItsTitleAndAnotherTakesItsName()
    {
        Assert.Equal("Spotlight 2", Models.TitleFor(DeviceKinds.Spotlight2, "Spotlight 2"));
        Assert.Equal("MX Master 4", Models.TitleFor("logi-mx-master-4", "MX Master 4"));
    }
}

public class ControlTableTests
{
    [Fact]
    public void TheMxMasterOffersTheMacsSevenControls()
    {
        var c = LogitechControls.For(DeviceKinds.MxMaster3S);
        Assert.Equal(7, c.Count);
        Assert.Contains(c, x => x.Value == LogitechControls.GestureButton && x.Name.StartsWith("Gesture"));
        Assert.Contains(c, x => x.Value == LogitechControls.ThumbLeft);
        Assert.All(c, x => Assert.Equal(Trigger.Control, x.Trigger.Kind));
    }

    [Fact]
    public void TheSpotlightTwoHasItsTenControlsAndOneUnplaced()
    {
        var c = LogitechControls.For(DeviceKinds.Spotlight2);
        Assert.Equal(10, c.Count);
        Assert.Single(c, x => !x.Placed);
        Assert.Equal(3, LogitechControls.For("spotlight1").Count);
    }

    [Fact]
    public void TheSuperstrikesButtonsAreStandardButtonsNotControls()
    {
        var c = LogitechControls.For(DeviceKinds.ProX2Superstrike);
        Assert.Equal(5, c.Count);
        Assert.All(c, x => Assert.Equal(Trigger.HidBit, x.Trigger.Kind));
    }

    [Fact]
    public void StandardControlsKeepTheirNormalJobAsTheirDefault()
    {
        Assert.Equal("mouseBack", LogitechControls.DefaultActionId(LogitechControls.Back));
        Assert.Equal("mouseForward", LogitechControls.DefaultActionId(LogitechControls.Forward));
        Assert.Equal("middleClick", LogitechControls.DefaultActionId(LogitechControls.MiddleClick));
        Assert.Equal("none", LogitechControls.DefaultActionId(LogitechControls.HoldNext));
        Assert.Equal("scrollLeft", LogitechControls.DefaultActionId(LogitechControls.ThumbLeft));
        Assert.Equal("scrollRight", LogitechControls.DefaultActionId(LogitechControls.ThumbRight));
    }

    [Fact]
    public void NamesFallBackToTheGeneralOnesAndThenTheNumber()
    {
        Assert.Equal("Back", LogitechControls.NameOf(0x53, DeviceKinds.MxMaster3S));
        Assert.Equal("DPI change", LogitechControls.NameOf(0xD7, "logi-something"));
        Assert.Equal("Control 0x1234", LogitechControls.NameOf(0x1234));
    }
}

public class ConflictTests
{
    [Fact]
    public void OptionsPlusAndGHubAreSpottedByProcessName()
    {
        Assert.Equal(new Conflicts.State(true, false), Conflicts.Detect(new[] { "explorer", "logioptionsplus_agent.exe" }));
        Assert.Equal(new Conflicts.State(false, true), Conflicts.Detect(new[] { "LGHUB_AGENT" }));
        Assert.Equal(new Conflicts.State(false, true), Conflicts.Detect(new[] { "lghub_system_tray.exe" }));
        Assert.Equal(new Conflicts.State(false, false), Conflicts.Detect(new[] { "chrome", "notepad" }));
    }

    [Fact]
    public void TheWarningMatchesTheKindOfDevice()
    {
        var both = new Conflicts.State(true, true);
        Assert.Single(Conflicts.Warnings(DeviceKinds.MxMaster3S, both), w => w.Contains("Options+"));
        Assert.Single(Conflicts.Warnings(DeviceKinds.ProX2Superstrike, both), w => w.Contains("G HUB"));
        Assert.Empty(Conflicts.Warnings(DeviceKinds.MxMaster3S, new Conflicts.State(false, true)));
        Assert.Equal(2, Conflicts.Warnings(null, both).Count());
    }
}

public class ButtonAliasTests
{
    [Fact]
    public void AReceiverWithOnePointingDeviceOwnsItsStandardButtons()
    {
        // The Lightspeed receiver holds the Superstrike; the Bolt receiver holds an MX Master and a Spotlight 2 (a presenter, no pointer).
        var map = ButtonAliases.For(new[] { (DeviceKinds.ProX2Superstrike, 0xC54D), (DeviceKinds.MxMaster3S, 0xC548), (DeviceKinds.Spotlight2, 0xC548) });
        Assert.Equal(DeviceKinds.ProX2Superstrike, map[0xC54D]);
        Assert.Equal(DeviceKinds.MxMaster3S, map[0xC548]);
    }

    [Fact]
    public void AReceiverWithTwoMiceCannotTellTheirButtonsApart()
    {
        var map = ButtonAliases.For(new[] { (DeviceKinds.MxMaster3S, 0xC548), ("logi-mx-master-4", 0xC548) });
        Assert.Empty(map);
    }
}

public class RegistrationTests
{
    [Fact]
    public void TheHapticKindIsOwnedByThisFeature()
    {
        LogitechRegistration.RegisterKinds();
        var plan = Perch.Core.Actions.ActionPlanner.Plan(new ActionSpec(ActionKinds.Haptic) { Waveform = 9 });
        var fp = Assert.IsType<Perch.Core.Actions.FeaturePlan>(plan);
        Assert.Equal("logitech", fp.Feature);
        Assert.Equal("haptic", fp.Kind);
        Assert.True(Perch.Core.Actions.ActionPlanner.IsRunnable(new ActionSpec(ActionKinds.Haptic)));
        Assert.Equal(9, LogitechRegistration.WaveformFor(new ActionSpec(ActionKinds.Haptic) { Waveform = 9 }));
        Assert.Equal(17, LogitechRegistration.WaveformFor(new ActionSpec(ActionKinds.Haptic)));
    }
}

public class SmallThingsTests
{
    [Fact]
    public void SixteenBitValuesAreHighByteFirstAndSignedWhenAsked()
    {
        var r = new byte[20]; r[4] = 0xFF; r[5] = 0xFE; r[6] = 0x01; r[7] = 0x02;
        Assert.Equal(0xFFFE, Hidpp.Be16(r, 4));
        Assert.Equal(-2, Hidpp.Signed16(r, 4));
        Assert.Equal(0x0102, Hidpp.Be16(r, 6));
        Assert.Equal(0, Hidpp.Be16(r, 19));            // off the end is zero, never an exception
    }

    [Fact]
    public void TheHomePageLineSaysHowItIsConnectedAndTheBattery()
    {
        var st = new LogitechStatus { Connection = "Bolt receiver", BatteryPercent = 82 };
        Assert.Equal("Bolt receiver · 82% battery", SettingsText.Subtitle(st));
        st.Charging = true; st.Firmware = "MPM 12.04.B0009";
        Assert.Equal("Bolt receiver · 82% charging · firmware MPM 12.04.B0009", SettingsText.Subtitle(st));
        Assert.Equal("", SettingsText.Subtitle(new LogitechStatus()));
    }

    [Fact]
    public void AStatusCopyDoesNotShareItsLists()
    {
        var a = new LogitechStatus { AnalogButtons = { new AnalogButton(1, 2, 3) }, DpiChoices = new[] { 800, 1600 } };
        var b = a.Clone();
        b.AnalogButtons.Add(new AnalogButton(4, 5, 6));
        Assert.Single(a.AnalogButtons);
        Assert.Equal(2, b.AnalogButtons.Count);
        Assert.Equal(a.DpiChoices, b.DpiChoices);
    }

    [Fact]
    public void ADeviceWeHaveNoLayoutForListsNoControlsUntilItIsConnected()
    {
        Assert.Empty(LogitechControls.For("logi-g502-x-plus"));
        Assert.Equal(8, LogitechControls.For(DeviceKinds.MxMaster4).Count);
    }

    [Fact]
    public void MxMaster4PolicyAndRepliesAreStrict()
    {
        Assert.False(HidppPolicy.MayLookUp(0x00D1));
        Assert.False(HidppPolicy.MayLookUp(0x1802));
        Assert.True(HidppPolicy.MayCall(new HidppCall(0x19B0, 2)));
        Assert.False(HidppPolicy.MayCall(new HidppCall(0x19B0, 5)));
        Assert.False(HidppPolicy.MayCall(new HidppCall(0x1814, 1)));
        Assert.DoesNotContain(HidppPolicy.NextSoftwareId(0x09), HidppPolicy.ReservedSoftwareIds);
        Assert.Equal(0x0C, HidppPolicy.NextSoftwareId(0x09));
        Assert.Equal(0x0F, HidppPolicy.NextSoftwareId(0x0D));

        var cfg = HidppHapticConfig.Parse(new byte[] { 0x03, 45 })!.Value;
        Assert.True(cfg.Enabled);
        Assert.True(cfg.PowerSave);
        Assert.Equal(45, cfg.Level);
        Assert.Equal(new byte[] { 0x03, 45 }, HidppHapticConfig.WriteParams(true, true, 45));

        var tw = HidppThumbWheelStatus.Parse(new byte[] { 1, 0x06 })!.Value;
        Assert.True(tw.Diverted);
        Assert.False(tw.Inverted);
        Assert.True(tw.Touch);
        Assert.True(tw.Proximity);

        Assert.NotNull(HapticPattern.Named(27));
        Assert.Equal(new byte[] { 0x00, 0xD7, 0x03, 0x00, 0xD7 }, Diverts.ReportingParameters(0xD7, true, false).Select(x => (byte)x).ToArray());
        Assert.False(Diverts.MayTakeOver(new Perch.Logitech.Core.ControlInfo(0xD7, 0xA0, 0)));
    }

    [Fact]
    public void ThumbStepsAreNotRealControlIds()
    {
        Assert.True(LogitechControls.IsThumbStep(LogitechControls.ThumbLeft));
        Assert.False(LogitechControls.IsThumbStep(LogitechControls.Back));
        Assert.True(LogitechControls.ThumbLeft > 0xFFFF - 0x1000);        // outside anything a device reports
    }

    [Fact]
    public void ControlParametersFollowTheReportingFlags()
    {
        Assert.Equal(new[] { 0x00, 0x53, 0x03, 0x00, 0x53 }, Diverts.ReportingParameters(0x53, divert: true, raw: false));
        Assert.Equal(new[] { 0x00, 0x53, 0x02, 0x00, 0x53 }, Diverts.ReportingParameters(0x53, divert: false, raw: false));
        Assert.Equal(new[] { 0x00, 0xC3, 0x33, 0x00, 0xC3 }, Diverts.ReportingParameters(0xC3, divert: true, raw: true));
        Assert.Equal(new[] { 0x00, 0xC3, 0x22, 0x00, 0xC3 }, Diverts.ReportingParameters(0xC3, divert: false, raw: true));
    }

    [Fact]
    public async Task OptInHostSwitchPolicyAndGuardsAreStrict()
    {
        Assert.False(HidppPolicy.MayCall(HidppPolicy.OptInHostSwitch));
        Assert.False(HidppPolicy.MayCall(HidppPolicy.OptInHostSwitch, allowHostSwitch: false));
        Assert.True(HidppPolicy.MayCall(HidppPolicy.OptInHostSwitch, allowHostSwitch: true));
        Assert.False(HidppPolicy.MayCall(new HidppCall(0x1815, 4), allowHostSwitch: true));
        Assert.False(HidppPolicy.MayCall(new HidppCall(0x00D1, 0), allowHostSwitch: true));
        Assert.False(HidppPolicy.MayCall(new HidppCall(0x19B0, 5), allowHostSwitch: true));

        var sent = new List<(byte FeatureIndex, byte Function, byte[] Params)>();
        var line = new RecordingLine(sent);
        var dev = new HidppDevice(line);
        dev.S.Name = "MX Master 4";
        dev.S.Features[0x1814] = 0x09;
        dev.S.Status.EasySwitch = new EasySwitchStatus(3, 0, new[]
        {
            new EasySwitchHost(0, true, 5, "Work PC"),
            new EasySwitchHost(1, true, 4, "MacBook Pro"),
            new EasySwitchHost(2, false, 0, null),
        });

        var refusedOff = await dev.CallHostSwitch(1, allowHostSwitch: false);
        Assert.False(refusedOff.Ok);
        Assert.Empty(sent);

        var refusedUnpaired = await dev.CallHostSwitch(2, allowHostSwitch: true);
        Assert.False(refusedUnpaired.Ok);
        Assert.Empty(sent);

        var alreadyHere = await dev.CallHostSwitch(0, allowHostSwitch: true);
        Assert.True(alreadyHere.Ok);
        Assert.Empty(sent);

        var switched = await dev.CallHostSwitch(1, allowHostSwitch: true);
        Assert.True(switched.Ok);
        Assert.Single(sent);
        Assert.Equal((byte)0x09, sent[0].FeatureIndex);
        Assert.Equal((byte)1, sent[0].Function);
        Assert.Equal(new byte[] { 1 }, sent[0].Params);
    }

    private sealed class RecordingLine : IHidppLine
    {
        private readonly List<(byte FeatureIndex, byte Function, byte[] Params)> sent;
        public RecordingLine(List<(byte FeatureIndex, byte Function, byte[] Params)> sent) { this.sent = sent; }
        public Task<byte[]?> Send(byte featureIndex, byte function, byte[] parameters, int timeoutMs)
        {
            sent.Add((featureIndex, function, parameters));
            return Task.FromResult<byte[]?>(null); // Simulate immediate disconnect after host switch.
        }
        public Task Delay(int milliseconds) => Task.CompletedTask;
        public void Log(string text) { }
    }
}
