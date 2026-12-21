using Perch.Core.Config;
using Perch.Logitech.Core;
using Xunit;

namespace Perch.Logitech.Tests;

/// <summary>A line that lets a test answer some requests itself and passes the rest to a simulated device.</summary>
internal sealed class DelegateLine : IHidppLine
{
    private readonly SimMouse inner;
    private readonly Func<byte, byte, byte[], byte[]?>? hook;
    public DelegateLine(SimMouse inner, Func<byte, byte, byte[], byte[]?>? hook = null) { this.inner = inner; this.hook = hook; }
    public Task<byte[]?> Send(byte featureIndex, byte function, byte[] parameters, int timeoutMs)
    {
        var over = hook?.Invoke(featureIndex, function, parameters);
        if (over != null) { var r = new byte[20]; r[0] = 0x11; Array.Copy(over, 0, r, 4, over.Length); return Task.FromResult<byte[]?>(r); }
        return inner.Send(featureIndex, function, parameters, timeoutMs);
    }
    public Task Delay(int milliseconds) => Task.CompletedTask;
    public void Log(string text) => inner.Log(text);
}

public class DiscoveryTests
{
    [Fact]
    public async Task AnMxMasterIsIdentifiedByNameWithItsControls()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        Assert.Equal("MX Master 3S", dev.S.Name);
        Assert.Equal(DeviceKinds.MxMaster3S, dev.S.Kind);
        Assert.Equal(3, dev.S.DeviceType);
        Assert.Equal(7, dev.S.Controls.Count);
        Assert.True(dev.S.Controls[0x53].Divertable);
        Assert.False(dev.S.Controls[0x50].Divertable);
        Assert.True(dev.S.Controls[0xC3].RawMovement);
        Assert.True(dev.S.Ready);
    }

    [Fact]
    public async Task FindingADeviceAndReadingItNeverWritesAnything()
    {
        foreach (var sim in new[] { SimMouse.Mx3S(), SimMouse.Spotlight2(), SimMouse.Superstrike() })
        {
            await sim.Found();
            Assert.Empty(sim.Writes);
        }
    }

    [Fact]
    public async Task ASleepingSpotlightAnswersOnALaterTry()
    {
        var sim = SimMouse.Spotlight2();
        sim.PingsToIgnore = 2;
        var dev = new HidppDevice(sim);
        Assert.Equal(DiscoverOutcome.Ready, await Discovery.Identify(dev, 3));
        Assert.Equal(DeviceKinds.Spotlight2, dev.S.Kind);

        var sim2 = SimMouse.Spotlight2();
        sim2.PingsToIgnore = 2;
        Assert.Equal(DiscoverOutcome.NoAnswer, await Discovery.Identify(new HidppDevice(sim2), 1));
    }

    [Fact]
    public async Task ASlotThatNeverAnswersIsNotADevice()
    {
        var sim = SimMouse.Mx3S();
        sim.Silent = true;
        var dev = new HidppDevice(sim);
        Assert.Equal(DiscoverOutcome.NoAnswer, await Discovery.Identify(dev, 3));
        Assert.False(dev.S.Ready);
    }

    [Fact]
    public async Task AHalfReadNameIsNotAcceptedAndNothingIsRemembered()
    {
        var sim = SimMouse.Superstrike();
        var nameIdx = sim.Index[FeatureId.DeviceName];
        // The device answers the count but then gives an empty piece of the name.
        var line = new DelegateLine(sim, (idx, fn, p) => idx == nameIdx && fn == 1 ? new byte[16] : null);
        var dev = new HidppDevice(line);
        Assert.Equal(DiscoverOutcome.Incomplete, await Discovery.Identify(dev, 1));
        Assert.False(dev.S.Ready);
        Assert.Null(dev.S.Kind);
    }

    [Fact]
    public async Task AKeyboardOnTheReceiverIsFoundButGivenNoKind()
    {
        var sim = SimMouse.Mx3S();
        sim.Name = "MX Keys"; sim.DeviceType = 0;
        var dev = await sim.Found();
        Assert.True(dev.S.Ready);
        Assert.Null(dev.S.Kind);
    }

    [Fact]
    public async Task AnotherMouseGetsAKindFromItsName()
    {
        var sim = SimMouse.Mx3S();
        sim.Name = "MX Anywhere 3S"; sim.DeviceType = 3;
        var dev = await sim.Found();
        Assert.Equal("logi-mx-anywhere-3s", dev.S.Kind);
    }

    [Fact]
    public void FirmwareTextCoversTheMainApplicationOnly()
    {
        var main = new byte[20]; main[4] = 0; main[5] = (byte)'M'; main[6] = (byte)'P'; main[7] = (byte)'M'; main[8] = 0x12; main[9] = 0x04; main[10] = 0; main[11] = 9;
        Assert.Equal("MPM 12.04.B0009", Discovery.FirmwareText(main));
        var boot = (byte[])main.Clone(); boot[4] = 1;
        Assert.Null(Discovery.FirmwareText(boot));
        var junk = (byte[])main.Clone(); junk[5] = 0x01;
        Assert.Null(Discovery.FirmwareText(junk));
        Assert.Null(Discovery.FirmwareText(new byte[6]));
    }
}

public class StatusTests
{
    [Fact]
    public async Task AnMxMastersStatusIsReadFromTheDevice()
    {
        var dev = await SimMouse.Mx3S().Found();
        var st = dev.S.Status;
        Assert.Equal(82, st.BatteryPercent);
        Assert.False(st.Charging);
        Assert.True(st.HasDpi);
        Assert.Equal(1000, st.Dpi);
        Assert.Equal(157, st.DpiChoices.Count);                // 200 to 8000 by 50
        Assert.Equal(200, st.DpiMin);
        Assert.Equal(8000, st.DpiMax);
        Assert.Equal(50, st.DpiStep);
        Assert.True(st.HasSmartShift);
        Assert.Equal(WheelStyle.Ratchet, st.WheelMode);
        Assert.Equal(10, st.SmartShiftThreshold);
        Assert.True(st.HasHiResWheel);
        Assert.False(st.InvertScroll);
        Assert.True(st.HasThumbWheel);
        Assert.False(st.HasHaptics);
        Assert.Equal("MPM 12.04.B0009", st.Firmware);
        Assert.False(st.Asleep);
    }

    [Fact]
    public async Task ChargingIsReadFromTheBatteryReply()
    {
        var sim = SimMouse.Mx3S();
        sim.Charging = 1;
        var dev = await sim.Found();
        Assert.True(dev.S.Status.Charging);
        Assert.Contains("charging", SettingsText.Subtitle(dev.S.Status));
    }

    [Fact]
    public async Task ASpotlightTwoHasHaptics()
    {
        var dev = await SimMouse.Spotlight2().Found();
        Assert.True(dev.S.Status.HasHaptics);
        Assert.True(dev.S.Status.HapticsEnabled);
        Assert.Equal(60, dev.S.Status.HapticLevel);
        Assert.False(dev.S.Status.HasDpi);
    }

    [Fact]
    public async Task ASuperstrikeShowsItsGamingFeatures()
    {
        var dev = await SimMouse.Superstrike().Found();
        var st = dev.S.Status;
        Assert.True(st.HasDpi && st.UsesExtendedDpi);
        Assert.Equal(800, st.Dpi);
        Assert.Equal(2, st.Lod);
        Assert.Equal(100, st.DpiMin);
        Assert.Equal(32000, st.DpiMax);
        Assert.Equal((32000 - 100) / 50 + 1, st.DpiChoices.Count);
        Assert.True(st.HasReportRate);
        Assert.Equal(new[] { 0, 1, 2, 3, 4, 5, 6 }, st.ReportRateChoices);
        Assert.Equal(3, st.ReportRateIndex);
        Assert.True(st.HasAnalogButtons);
        Assert.Equal(2, st.AnalogButtons.Count);
        Assert.Equal(new AnalogRange(10, 5, 5), st.AnalogMax);
        Assert.Equal(new AnalogButton(6, 3, 2), st.AnalogButtons[0]);
        Assert.True(st.HasOnboardProfiles);
        Assert.Equal(8, st.OnboardFormat);
        Assert.True(st.RunsOnboard);
        Assert.Equal((1, 3), dev.S.OnboardProfile);
    }

    [Fact]
    public async Task ADeviceThatGoesQuietKeepsItsLastValuesAndIsMarkedAsleep()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        sim.Silent = true;
        var before = sim.Requests;
        await StatusReader.Read(dev);
        Assert.True(dev.S.Status.Asleep);
        Assert.Equal(82, dev.S.Status.BatteryPercent);
        Assert.True(sim.Requests - before <= 3, "it should stop asking after a couple of silences");
    }

    [Fact]
    public async Task FeaturesTheDeviceLacksAreOnlyAskedAboutOnce()
    {
        var sim = SimMouse.Spotlight2();
        var dev = await sim.Found();
        var before = sim.Requests;
        await StatusReader.Read(dev);
        // Battery and haptics are the only features it has: two requests, not one per feature in the table.
        Assert.True(sim.Requests - before <= 3, $"{sim.Requests - before} requests");
    }
}

public class DivertTests
{
    private static async Task<(SimMouse, HidppDevice)> Mx()
    {
        var sim = SimMouse.Mx3S();
        return (sim, await sim.Found());
    }

    private static Func<int, bool> Bound(params int[] cids) => cid => cids.Contains(cid);

    [Fact]
    public async Task OnlyBoundControlsThatCanBeDivertedAreWanted()
    {
        var (_, dev) = await Mx();
        var w = Diverts.Wanted(dev.S, Bound(0x53, 0xC3, 0x50));        // 0x50 is the left button: cannot be diverted
        Assert.Equal(new[] { 0x53, 0xC3 }, w.Controls.Keys.OrderBy(k => k));
        Assert.All(w.Controls.Values, raw => Assert.False(raw));
        Assert.False(w.Thumb);
    }

    [Fact]
    public async Task TheThumbWheelIsWantedWhileEitherStepIsBound()
    {
        var (_, dev) = await Mx();
        Assert.True(Diverts.Wanted(dev.S, Bound(LogitechControls.ThumbLeft)).Thumb);
        Assert.True(Diverts.Wanted(dev.S, Bound(LogitechControls.ThumbRight)).Thumb);
        Assert.False(Diverts.Wanted(dev.S, Bound()).Thumb);
    }

    [Fact]
    public async Task NothingBoundMeansNothingIsTouched()
    {
        var (sim, dev) = await Mx();
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound()), null, otherSoftwareRunning: false);
        Assert.Empty(sim.Writes);
        Assert.DoesNotContain(sim.Diverted, d => d.Value);
    }

    [Fact]
    public async Task ABoundControlIsTakenOverAndConfirmed()
    {
        var (sim, dev) = await Mx();
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound(0x53)), null, false);
        Assert.True(sim.Diverted[0x53]);
        Assert.Single(sim.Writes);
        Assert.Contains(sim.Logs, l => l.Contains("0x0053") && l.Contains("confirmed"));
        Assert.Equal(new[] { 0x53 }, dev.S.Applied.Keys);
    }

    [Fact]
    public async Task ApplyingTheSameThingTwiceWritesOnce()
    {
        var (sim, dev) = await Mx();
        var w = Diverts.Wanted(dev.S, Bound(0x53, 0x56));
        await Diverts.Apply(dev, w, null, false);
        var writes = sim.Writes.Count;
        await Diverts.Apply(dev, w, null, false);
        Assert.Equal(writes, sim.Writes.Count);
    }

    [Fact]
    public async Task ABindingThatGoesAwayHandsTheControlBack()
    {
        var (sim, dev) = await Mx();
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound(0x53, 0x56)), null, false);
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound(0x56)), null, false);
        Assert.False(sim.Diverted[0x53]);
        Assert.True(sim.Diverted[0x56]);
        Assert.Equal(new[] { 0x56 }, dev.S.Applied.Keys);
    }

    [Fact]
    public async Task AControlLeftTakenOverByAnotherProgramIsClearedOnlyWhenThatProgramIsNotRunning()
    {
        var (sim, dev) = await Mx();
        sim.Diverted[0xC4] = true;                                     // left diverted by Options+ earlier
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound(0x53)), null, otherSoftwareRunning: true);
        Assert.True(sim.Diverted[0xC4]);
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound(0x53)), null, otherSoftwareRunning: false);
        Assert.False(sim.Diverted[0xC4]);
        Assert.Contains(sim.Logs, l => l.Contains("taken over by another program"));
    }

    [Fact]
    public async Task TheThumbWheelIsTakenOverWithItsDirectionKept()
    {
        var (sim, dev) = await Mx();
        sim.ThumbInvert = 1;
        await StatusReader.Read(dev);
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound(LogitechControls.ThumbRight)), null, false);
        Assert.Equal(1, sim.ThumbReporting);
        Assert.Equal(1, sim.ThumbInvert);
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound()), null, false);
        Assert.Equal(0, sim.ThumbReporting);
        Assert.Equal(1, sim.ThumbInvert);
    }

    [Fact]
    public async Task ReleasingGivesEverythingBack()
    {
        var (sim, dev) = await Mx();
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound(0x53, 0x56, 0xC3, LogitechControls.ThumbLeft)), null, false);
        Assert.Equal(1, sim.ThumbReporting);
        await Diverts.ReleaseAll(dev, restoreHostMode: false, () => false);
        Assert.All(new[] { 0x53, 0x56, 0xC3 }, cid => Assert.False(sim.Diverted[cid]));
        Assert.Equal(0, sim.ThumbReporting);
        Assert.Empty(dev.S.Applied);
        Assert.False(dev.S.ThumbDiverted);
    }

    [Fact]
    public async Task ReleasingStopsWhenTheTimeIsUpEvenForADeviceThatNeverAnswers()
    {
        var (sim, dev) = await Mx();
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, Bound(0x53, 0x56)), null, false);
        sim.Silent = true;
        var asked = 0;
        await Diverts.ReleaseAll(dev, false, () => ++asked > 3);
        Assert.True(sim.Requests < 60);
    }
}

public class NotificationTests
{
    private static byte[] Held(params int[] cids)
    {
        var r = new byte[20]; r[0] = 0x11; r[1] = 2;
        for (var i = 0; i < cids.Length; i++) { r[4 + i * 2] = (byte)(cids[i] >> 8); r[5 + i * 2] = (byte)(cids[i] & 0xFF); }
        return r;
    }

    [Fact]
    public void TheHeldControlsAreListedUntilTheFirstZero()
    {
        Assert.Equal(new[] { 0x53, 0xC3 }, Notifications.HeldControls(Held(0x53, 0xC3)).OrderBy(x => x));
        Assert.Empty(Notifications.HeldControls(Held()));
        Assert.Equal(4, Notifications.HeldControls(Held(1, 2, 3, 4, 5, 6)).Count);       // up to four at a time
    }

    [Fact]
    public void PressesComeBeforeReleasesAndAreInOrder()
    {
        var changes = Notifications.Changes(new HashSet<int> { 0x53, 0x56 }, new HashSet<int> { 0xC3, 0x56, 0x52 });
        Assert.Equal(new[] { (0x52, true), (0xC3, true), (0x53, false) }, changes);
    }

    [Fact]
    public void NothingChangedMeansNoEvents() =>
        Assert.Empty(Notifications.Changes(new HashSet<int> { 1 }, new HashSet<int> { 1 }));

    [Fact]
    public void TheThumbWheelMakesAStepEveryFourteenCounts()
    {
        var s = new DeviceState();
        Assert.Empty(Notifications.ThumbSteps(s, 5));
        Assert.Empty(Notifications.ThumbSteps(s, 8));
        Assert.Equal(new[] { LogitechControls.ThumbRight }, Notifications.ThumbSteps(s, 3));      // 16 in all: one step and 2 over
        Assert.Equal(2, s.ThumbAccumulator);
        Assert.Equal(new[] { LogitechControls.ThumbRight, LogitechControls.ThumbRight }, Notifications.ThumbSteps(s, 26));
    }

    [Fact]
    public void TurningTheOtherWayStartsTheCountAgain()
    {
        var s = new DeviceState();
        Notifications.ThumbSteps(s, 10);
        Assert.Empty(Notifications.ThumbSteps(s, -5));
        Assert.Equal(-5, s.ThumbAccumulator);
        Assert.Equal(new[] { LogitechControls.ThumbLeft }, Notifications.ThumbSteps(s, -10));
        Assert.Empty(Notifications.ThumbSteps(s, 0));
    }
}

public class SettingsApplierTests
{
    private static async Task<(SimMouse, HidppDevice)> Mx()
    {
        var sim = SimMouse.Mx3S();
        return (sim, await sim.Found());
    }

    [Fact]
    public async Task ChangingTheResolutionWritesTheResolutionAndNothingElse()
    {
        var (sim, dev) = await Mx();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { Dpi = 1620, HapticLevel = 10, WheelMode = "freeSpin" }, SettingGroups.Resolution, onArrival: false);
        Assert.Equal(1600, sim.Dpi);                               // the nearest value the mouse supports
        Assert.Single(sim.Writes);
        Assert.Equal(FeatureId.AdjustableDpi, sim.Writes[0].Feature);
        Assert.Equal(1600, dev.S.Status.Dpi);
        Assert.Equal(2, sim.SmartMode);                            // the wheel was not touched
    }

    [Fact]
    public async Task OnArrivalAValueTheDeviceAlreadyHasIsNotRewritten()
    {
        var (sim, dev) = await Mx();
        var s = new DeviceSettingsDto { Dpi = 1000, SmartShift = true, SmartShiftThreshold = 10, WheelMode = "ratchet", InvertScroll = false, InvertThumbWheel = false };
        await SettingsApplier.Apply(dev, s, SettingGroups.All, onArrival: true);
        Assert.Empty(sim.Writes);
    }

    [Fact]
    public async Task OnArrivalOnlyWhatDiffersIsWritten()
    {
        var (sim, dev) = await Mx();
        var s = new DeviceSettingsDto { Dpi = 3200, WheelMode = "ratchet", SmartShift = true, SmartShiftThreshold = 10 };
        await SettingsApplier.Apply(dev, s, DeviceSettingsStore.Stored(s), onArrival: true);
        Assert.Single(sim.Writes);
        Assert.Equal(3200, sim.Dpi);
    }

    [Fact]
    public async Task SmartShiftOffMeansARatchetThatNeverSwitches()
    {
        var (sim, dev) = await Mx();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { WheelMode = "ratchet", SmartShift = false }, SettingGroups.Wheel, false);
        Assert.Equal(2, sim.SmartMode);
        Assert.Equal(255, sim.SmartThreshold);
    }

    [Fact]
    public async Task SmartShiftOnUsesTheChosenSensitivityUpToFifty()
    {
        var (sim, dev) = await Mx();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { WheelMode = "ratchet", SmartShift = true, SmartShiftThreshold = 80 }, SettingGroups.Wheel, false);
        Assert.Equal(50, sim.SmartThreshold);
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { WheelMode = "ratchet", SmartShift = true, SmartShiftThreshold = 20 }, SettingGroups.Wheel, false);
        Assert.Equal(20, sim.SmartThreshold);
    }

    [Fact]
    public async Task FreeSpinKeepsTheThreshold()
    {
        var (sim, dev) = await Mx();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { WheelMode = "freeSpin" }, SettingGroups.Wheel, false);
        Assert.Equal(1, sim.SmartMode);
        Assert.Equal(10, sim.SmartThreshold);
        Assert.Equal(WheelStyle.FreeSpin, dev.S.Status.WheelMode);
    }

    [Fact]
    public async Task ReversingTheWheelChangesOnlyBitTwo()
    {
        var (sim, dev) = await Mx();
        sim.HiRes = 0b0000_0011;
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { InvertScroll = true }, SettingGroups.ScrollDirection, false);
        Assert.Equal(0b0000_0111, sim.HiRes);
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { InvertScroll = false }, SettingGroups.ScrollDirection, false);
        Assert.Equal(0b0000_0011, sim.HiRes);
    }

    [Fact]
    public async Task AChosenDirectionOverridesTheSwitchAndWindowsIsTraditional()
    {
        var (sim, dev) = await Mx();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { InvertScroll = false, ScrollDirection = "natural" }, SettingGroups.ScrollDirection, false);
        Assert.Equal(0b100, sim.HiRes & 0b100);
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { InvertScroll = true, ScrollDirection = "traditional" }, SettingGroups.ScrollDirection, false);
        Assert.Equal(0, sim.HiRes & 0b100);
    }

    [Fact]
    public async Task ThumbWheelDirectionKeepsItsReportingState()
    {
        var (sim, dev) = await Mx();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { InvertThumbWheel = true }, SettingGroups.ThumbWheel, false);
        Assert.Equal(1, sim.ThumbInvert);
        Assert.Equal(0, sim.ThumbReporting);
    }

    [Fact]
    public async Task HapticsAreWrittenWithTheLevelKeptInRange()
    {
        var sim = SimMouse.Spotlight2();
        var dev = await sim.Found();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { HapticsEnabled = false, HapticLevel = 250 }, SettingGroups.Haptics, false);
        Assert.Equal(0, sim.HapticEnabled);
        Assert.Equal(100, sim.HapticLevel);
        Assert.False(dev.S.Status.HapticsEnabled);
        // one chosen value, the other left as the device has it
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { HapticLevel = 30 }, SettingGroups.Haptics, false);
        Assert.Equal(0, sim.HapticEnabled);
        Assert.Equal(30, sim.HapticLevel);
    }

    [Fact]
    public async Task ASettingForAFeatureTheDeviceLacksWritesNothing()
    {
        var (sim, dev) = await Mx();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { HapticLevel = 30, ReportRate = 4, TriggerActuation = new List<int> { 2, 2 } }, SettingGroups.All, false);
        Assert.Empty(sim.Writes);
    }

    // ---- gaming mice

    [Fact]
    public async Task APCSettingOnAMouseRunningItsOwnProfileFirstSwitchesItToHostMode()
    {
        var sim = SimMouse.Superstrike();
        var dev = await sim.Found();
        var s = new DeviceSettingsDto { RunOnMouse = false, ReportRate = 6 };
        await SettingsApplier.Apply(dev, s, SettingGroups.Mode | SettingGroups.ReportRate, false);
        Assert.Equal(2, sim.Mode);
        Assert.Equal(6, sim.RateIndex);
        Assert.True(dev.S.HostModeByPerch);
        // the mode was written before the rate
        var order = sim.Writes.Select(w => w.Feature).ToList();
        Assert.True(order.IndexOf(FeatureId.OnboardProfiles) < order.IndexOf(FeatureId.ReportRate));
    }

    [Fact]
    public async Task HostSettingsAreLeftAloneWhileTheMouseRunsItsOwnProfile()
    {
        var sim = SimMouse.Superstrike();
        var dev = await sim.Found();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { ReportRate = 6, Dpi = 1600 }, SettingGroups.All, false);
        Assert.Empty(sim.Writes);
        Assert.Equal(3, sim.RateIndex);
    }

    [Fact]
    public async Task AMouseAlreadyRunningItsOwnProfileIsLeftAloneOnArrival()
    {
        var sim = SimMouse.Superstrike();
        var dev = await sim.Found();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { RunOnMouse = true, ReportRate = 6 }, SettingGroups.All, onArrival: true);
        Assert.Empty(sim.Writes);
    }

    [Fact]
    public async Task ChoosingTheMouseOwnProfileLoadsItNow()
    {
        var sim = SimMouse.Superstrike();
        sim.Mode = 2;
        var dev = await sim.Found();
        sim.Writes.Clear();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { RunOnMouse = true }, SettingGroups.Mode, false);
        Assert.Equal(1, sim.Mode);
        Assert.Equal(1, sim.CurrentSector);
        Assert.Equal(3, sim.DpiStep);
        Assert.False(dev.S.HostModeByPerch);
    }

    [Fact]
    public async Task TheExtendedResolutionKeepsTheLiftOffDistanceUnlessChosen()
    {
        var sim = SimMouse.Superstrike();
        sim.Mode = 2;
        var dev = await sim.Found();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { RunOnMouse = false, Dpi = 1610 }, SettingGroups.Resolution, false);
        Assert.Equal(1600, sim.ExtDpi);
        Assert.Equal(2, sim.Lod);
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { RunOnMouse = false, Dpi = 1600, LiftOffDistance = 0 }, SettingGroups.Resolution, false);
        Assert.Equal(0, sim.Lod);
    }

    [Fact]
    public async Task ReportRatesTheMouseDoesNotOfferAreNotSent()
    {
        var sim = SimMouse.Superstrike();
        sim.Mode = 2;
        var dev = await sim.Found();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { RunOnMouse = false, ReportRate = 9 }, SettingGroups.ReportRate, false);
        Assert.Empty(sim.Writes);
    }

    [Fact]
    public async Task TheTriggersKeepTheFirmwaresOwnBitAndStayInRange()
    {
        var sim = SimMouse.Superstrike();
        sim.Mode = 2;
        var dev = await sim.Found();
        var s = new DeviceSettingsDto { RunOnMouse = false, TriggerActuation = new List<int> { 99, 2 }, TriggerRapid = new List<int> { 1, 9 }, TriggerHaptics = new List<int> { 0, 4 } };
        await SettingsApplier.Apply(dev, s, SettingGroups.Triggers, false);
        Assert.Equal(new[] { 10, 2 }, sim.Actuation);              // clamped to the mouse's range
        Assert.Equal(new[] { 1, 5 }, sim.Rapid);
        Assert.Equal(new[] { 0, 4 }, sim.TriggerHaptics);
        Assert.Equal(new AnalogButton(10, 1, 0), dev.S.Status.AnalogButtons[0]);
    }

    [Fact]
    public async Task OnlyTheButtonWithAChosenValueIsWritten()
    {
        var sim = SimMouse.Superstrike();
        sim.Mode = 2;
        var dev = await sim.Found();
        sim.Writes.Clear();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { RunOnMouse = false, TriggerActuation = new List<int> { 4 } }, SettingGroups.Triggers, false);
        Assert.Single(sim.Writes);
        Assert.Equal(4, sim.Actuation[0]);
        Assert.Equal(6, sim.Actuation[1]);
    }

    [Fact]
    public async Task QuittingPutsAMouseThatPerchTookOutOfItsOwnProfileBack()
    {
        var sim = SimMouse.Superstrike();
        var dev = await sim.Found();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { RunOnMouse = false }, SettingGroups.Mode, false);
        Assert.Equal(2, sim.Mode);
        await Diverts.ReleaseAll(dev, restoreHostMode: true, () => false);
        Assert.Equal(1, sim.Mode);
        Assert.Equal(3, sim.DpiStep);
        Assert.False(dev.S.HostModeByPerch);
    }

    [Fact]
    public async Task AMouseLeftInHostModeByACrashedRunIsPutBackOnExit()
    {
        var sim = SimMouse.Superstrike();
        sim.Mode = 2;                                              // a run that did not exit cleanly left it there
        var dev = await sim.Found();
        await SettingsApplier.Apply(dev, new DeviceSettingsDto { RunOnMouse = false }, SettingGroups.Mode, false);
        Assert.True(dev.S.HostModeByPerch);                        // the Mac's rule
        Assert.Empty(sim.Writes);                                  // and nothing was written to get there
        await Diverts.ReleaseAll(dev, restoreHostMode: true, () => false);
        Assert.Equal(1, sim.Mode);
    }

    [Fact]
    public async Task ChangingOneTriggerDoesNotRewriteTheOther()
    {
        var sim = SimMouse.Superstrike();
        sim.Mode = 2;
        var dev = await sim.Found();
        var s = new DeviceSettingsDto { RunOnMouse = false, TriggerActuation = new List<int> { 4, 6 } };     // right is already 6
        await SettingsApplier.Apply(dev, s, SettingGroups.Triggers, onArrival: false);
        Assert.Single(sim.Writes);
        Assert.Equal(4, sim.Actuation[0]);
    }
}

public class HandBackTests
{
    /// <summary>A line that forwards to the simulated mouse but loses the answer to the first control takeover, after it has landed.</summary>
    private sealed class LosesTheAnswer : IHidppLine
    {
        private readonly SimMouse inner; private bool lost;
        public LosesTheAnswer(SimMouse inner) { this.inner = inner; }
        public async Task<byte[]?> Send(byte featureIndex, byte function, byte[] parameters, int timeoutMs)
        {
            var r = await inner.Send(featureIndex, function, parameters, timeoutMs);
            if (!lost && function == 3 && featureIndex == inner.Index[FeatureId.ReprogControls] && (parameters[2] & 1) != 0) { lost = true; return null; }
            return r;
        }
        public Task Delay(int milliseconds) => Task.CompletedTask;
        public void Log(string text) => inner.Log(text);
    }

    [Fact]
    public async Task ATakeoverWhoseAnswerWasLostIsStillHandedBack()
    {
        var sim = SimMouse.Mx3S();
        var dev = new HidppDevice(new LosesTheAnswer(sim));
        await Discovery.Identify(dev, 1);
        await StatusReader.Read(dev);
        var outcome = await Diverts.Apply(dev, Diverts.Wanted(dev.S, c => c == 0x53), null, false);
        Assert.True(outcome.Failed);
        Assert.True(sim.Diverted[0x53]);                           // it landed, though nobody was told
        Assert.Empty(dev.S.Applied);
        Assert.True(dev.S.Attempted.ContainsKey(0x53));
        await Diverts.ReleaseAll(dev, false, () => false);
        Assert.False(sim.Diverted[0x53]);
        Assert.Empty(dev.S.Attempted);
    }

    [Fact]
    public async Task ApplyingNothingAfterALostAnswerAlsoHandsItBack()
    {
        var sim = SimMouse.Mx3S();
        var dev = new HidppDevice(new LosesTheAnswer(sim));
        await Discovery.Identify(dev, 1);
        await StatusReader.Read(dev);
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, c => c == 0x53), null, false);
        var outcome = await Diverts.Apply(dev, Diverts.Wanted(dev.S, _ => false), null, false);
        Assert.Equal(new[] { 0x53 }, outcome.HandedBack);
        Assert.False(sim.Diverted[0x53]);
    }

    [Fact]
    public async Task TheControlsHandedBackAreReported()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, c => c is 0x53 or 0x56), null, false);
        var outcome = await Diverts.Apply(dev, Diverts.Wanted(dev.S, c => c == 0x56), null, false);
        Assert.Equal(new[] { 0x53 }, outcome.HandedBack);
        Assert.False(outcome.Failed);
        Assert.Empty((await Diverts.Apply(dev, Diverts.Wanted(dev.S, c => c == 0x56), null, false)).HandedBack);
    }

    [Fact]
    public async Task ADeviceThatDoesNotAnswerIsReportedAsFailed()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        sim.Silent = true;
        Assert.True((await Diverts.Apply(dev, Diverts.Wanted(dev.S, c => c == 0x53), null, false)).Failed);
    }

    [Fact]
    public async Task ACopyOfTheStateDoesNotShareItsCollections()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, c => c == 0x53), null, false);
        var copy = dev.S.Copy();
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, _ => false), null, false);
        Assert.Equal(new[] { 0x53 }, copy.Applied.Keys);
        Assert.Empty(dev.S.Applied);
        Assert.Equal(dev.S.Controls.Count, copy.Controls.Count);
    }
}

public class HapticPlayTests
{
    [Fact]
    public async Task APatternIsPlayedByNumber()
    {
        var sim = SimMouse.Spotlight2();
        var dev = await sim.Found();
        Assert.True(await Haptics.Play(dev, 9));
        Assert.Equal(new[] { 9 }, sim.Played);
    }

    [Fact]
    public async Task ANumberTheDeviceIsNotKnownToHaveIsNotSent()
    {
        var sim = SimMouse.Spotlight2();
        var dev = await sim.Found();
        Assert.False(await Haptics.Play(dev, 19));
        Assert.False(await Haptics.Play(dev, -1));
        Assert.Empty(sim.Played);
    }

    [Fact]
    public async Task AllKnownPatternsPlay()
    {
        var sim = SimMouse.Spotlight2();
        var dev = await sim.Found();
        foreach (var p in HapticPattern.All) Assert.True(await Haptics.Play(dev, p.Id));
        Assert.Equal(Enumerable.Range(0, 19).Append(27), sim.Played);
    }

    [Fact]
    public async Task MxMaster4DiscoveryStatusAndSettingsPreserveFlags()
    {
        var sim = SimMouse.MxMaster4();
        var dev = await sim.Found();
        Assert.Equal(DeviceKinds.MxMaster4, dev.S.Kind);
        Assert.Equal(0xB042, dev.S.ModelId);
        await StatusReader.Read(dev);
        Assert.True(dev.S.Status.HasSmartShiftEnhanced);
        Assert.Equal(75, dev.S.Status.SmartShiftTorque);
        Assert.True(dev.S.Status.HapticPowerSave);
        Assert.Equal("Channel 1 of 3 (Bolt)", dev.S.Status.EasySwitch?.Summary);
        Assert.Equal("PC", dev.S.Status.EasySwitch?.Hosts[0].Name);

        var settings = new DeviceSettingsDto { HapticLevel = 45, ScrollForce = 80, PanelPress = "hard" };
        await SettingsApplier.Apply(dev, settings, SettingGroups.Haptics | SettingGroups.Wheel | SettingGroups.PanelPress, onArrival: false);
        Assert.Equal(0x03, sim.HapticEnabled);
        Assert.Equal(45, sim.HapticLevel);
        Assert.Equal(80, sim.SmartTorque);
        Assert.Equal(120, sim.PanelForce);
        Assert.True(await Haptics.Play(dev, 27));
        Assert.False(Diverts.Wanted(dev.S, _ => true).Controls.ContainsKey(0xD7));
    }
}

public class DeviceReportTests
{
    [Fact]
    public async Task TheReportListsTheFeaturesAndControlsAndChangesNothing()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        await Diverts.Apply(dev, Diverts.Wanted(dev.S, c => c == 0x53), null, false);
        var writes = sim.Writes.Count;
        var text = await DeviceReport.Describe(dev);
        Assert.Contains("HID++ 4.5", text);
        Assert.Contains("name: MX Master 3S", text);
        Assert.Contains("type: mouse", text);
        Assert.Contains("0x1B04  ReprogControlsV4", text);
        Assert.Contains("0x2110  SmartShift", text);
        Assert.Contains("CID 0x0053", text);
        Assert.Contains("Back [reprogrammable] [divertable]  taken over by Perch", text);
        Assert.Contains("CID 0x00C3", text);
        Assert.DoesNotContain("another program", text);
        Assert.Equal(writes, sim.Writes.Count);
    }

    [Fact]
    public async Task AControlTakenOverBySomeoneElseIsFlagged()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        sim.Diverted[0x56] = true;
        var text = await DeviceReport.Describe(dev);
        Assert.Contains("TAKEN OVER by another program", text);
    }

    [Fact]
    public async Task ADeviceThatDoesNotAnswerIsSaidSo()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        sim.Silent = true;
        Assert.Contains("did not answer", await DeviceReport.Describe(dev));
    }
}

public class WheelReadingTests
{
    [Fact]
    public async Task TheWheelLineIsReadOnlyAndSaysWhatTheDeviceReports()
    {
        var sim = SimMouse.Mx3S();
        sim.HiRes = 0b010;                                     // hi-res on, not diverted, not inverted
        var dev = await sim.Found();
        Assert.True(dev.S.Status.HiResWheelOn);
        Assert.False(dev.S.Status.WheelDiverted);
        Assert.Equal("hi-res on, ratchet", SettingsText.WheelLine(dev.S.Status));
        Assert.Empty(sim.Writes);
        sim.SmartMode = 1; sim.HiRes = 0b001;
        await StatusReader.Read(dev);
        Assert.Equal("hi-res off, events go to a program, not Windows, free spin", SettingsText.WheelLine(dev.S.Status));
        Assert.Empty(sim.Writes);
    }

    [Fact]
    public async Task ADeviceWithNoWheelFeaturesSaysSo()
    {
        var dev = await SimMouse.Superstrike().Found();
        Assert.Equal("No wheel settings reported (a standard notched wheel)", SettingsText.WheelLine(dev.S.Status));
    }

    [Fact]
    public async Task TheDumpShowsTheWheelFeaturesWithoutChangingThem()
    {
        var sim = SimMouse.Mx3S();
        var dev = await sim.Found();
        var text = await DeviceReport.Describe(dev);
        Assert.Contains("wheel (0x2121): capabilities 08 07", text);
        Assert.Contains("ratchet (0x2110): mode 2 (ratchet)", text);
        Assert.Empty(sim.Writes);
    }
}
