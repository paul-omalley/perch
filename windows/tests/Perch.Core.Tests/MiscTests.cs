using Perch.Core.Actions;
using Perch.Core.Input;
using Xunit;

namespace Perch.Core.Tests;

public class PressTrackerTests
{
    [Fact]
    public void QuickReleaseIsShort()
    {
        var t = new PressTracker(0.45);
        t.Down(10);
        Assert.Equal(PressTracker.Result.None, t.Tick(10.2));
        Assert.Equal(PressTracker.Result.Short, t.Up(10.3));
    }

    [Fact]
    public void LongPressFiresOnceWithoutWaitingForRelease()
    {
        var t = new PressTracker(0.45);
        t.Down(0);
        Assert.Equal(PressTracker.Result.Long, t.Tick(0.5));
        Assert.Equal(PressTracker.Result.None, t.Tick(0.9));
        Assert.Equal(PressTracker.Result.None, t.Up(1.2));
    }

    [Fact]
    public void ReleaseAfterTheThresholdWithNoTickStillCountsAsLong()
    {
        var t = new PressTracker(0.45);
        t.Down(0);
        Assert.Equal(PressTracker.Result.Long, t.Up(0.6));
    }

    [Fact]
    public void ReleaseWithoutPressDoesNothing() =>
        Assert.Equal(PressTracker.Result.None, new PressTracker(0.45).Up(1));
}

public class VirtualKeyTests
{
    [Fact]
    public void ChordsParseModifiersFirst()
    {
        Assert.Equal(new ushort[] { VirtualKeys.LControl, VirtualKeys.LShift, (ushort)'T' }, VirtualKeys.ParseChord("t+ctrl+shift"));
        Assert.Equal(new ushort[] { VirtualKeys.LWin, 0x2C }, VirtualKeys.ParseChord("win+printscreen"));
        Assert.Equal(new ushort[] { 0x7B }, VirtualKeys.ParseChord("F12"));
        Assert.Equal(new ushort[] { VirtualKeys.LControl, 0xBB }, VirtualKeys.ParseChord("ctrl++"));
        Assert.Equal(new ushort[] { VirtualKeys.LControl, 0xBD }, VirtualKeys.ParseChord("ctrl+-"));
    }

    [Theory]
    [InlineData("")]
    [InlineData("ctrl+nonsense")]
    [InlineData(null)]
    public void BadChordsReturnNull(string? text) => Assert.Null(VirtualKeys.ParseChord(text));

    [Fact]
    public void ExtendedKeysAreFlagged()
    {
        Assert.True(VirtualKeys.IsExtended(0x27));        // right arrow
        Assert.True(VirtualKeys.IsExtended(VirtualKeys.LWin));
        Assert.False(VirtualKeys.IsExtended((ushort)'A'));
    }
}

public class KeyTriggerTests
{
    [Fact]
    public void MacFunctionKeysMapToWindowsFunctionKeys()
    {
        Assert.Equal((ushort?)0x7C, Perch.Core.Input.KeyTriggers.WindowsVkFor(105));   // F13
        Assert.Equal((ushort?)0x83, Perch.Core.Input.KeyTriggers.WindowsVkFor(90));    // F20
        Assert.Equal((int?)105, Perch.Core.Input.KeyTriggers.MacCodeFor(0x7C));
        Assert.Null(Perch.Core.Input.KeyTriggers.MacCodeFor(0x41));
        Assert.True(Perch.Core.Input.KeyTriggers.IsWatchedVk(0x7F));
        Assert.False(Perch.Core.Input.KeyTriggers.IsWatchedVk(0x70));
    }
}

public class PlannedBindingsTests
{
    [Fact]
    public void BoundMeansRunnable()
    {
        var c = new Perch.Core.Config.AppConfig();
        c.Bindings.Add(new(Perch.Core.Config.Trigger.Button(3), Perch.Core.Catalog.ActionCatalog.SpecFor("copy")!));
        c.Bindings.Add(new(Perch.Core.Config.Trigger.Button(4), new Perch.Core.Config.ActionSpec(Perch.Core.Config.ActionKinds.Effects)));
        var p = new Perch.Core.Input.PlannedBindings(c.Resolve(null, null));
        Assert.True(p.IsBound(Perch.Core.Config.Trigger.Button(3)));
        Assert.False(p.IsBound(Perch.Core.Config.Trigger.Button(4)));   // not available on Windows: leave the control alone
        Assert.False(p.IsBound(Perch.Core.Config.Trigger.Button(5)));
        Assert.IsType<Perch.Core.Actions.UnavailablePlan>(p.Get(Perch.Core.Config.Trigger.Button(4))!.Plan);
    }
}

public class ControlCatalogTests
{
    [Fact]
    public void EveryTriggerInTheMacFileHasAReadableName()
    {
        var c = Perch.Core.Config.ConfigStore.Decode(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "fixtures", "mac-config.json")));
        foreach (var b in c.Bindings.Concat(c.Profiles.SelectMany(p => p.Bindings)))
            Assert.False(string.IsNullOrWhiteSpace(Perch.Core.Config.ControlCatalog.Title(b.Trigger)), b.Trigger.ToString());
    }

    [Fact]
    public void IstProOffersButtonsSixToEightAndOtherMiceDoNotNeedThem()
    {
        var ist = Perch.Core.Config.ControlCatalog.For(Perch.Core.Config.DeviceKinds.IstPro);
        Assert.Contains(ist, c => c.Trigger == Perch.Core.Config.Trigger.Button(7));
        var mx = Perch.Core.Config.ControlCatalog.For(Perch.Core.Config.DeviceKinds.MxMaster3S);
        Assert.DoesNotContain(mx, c => c.Trigger == Perch.Core.Config.Trigger.Button(7));
        Assert.Equal("Key F13", Perch.Core.Config.ControlCatalog.Title(new Perch.Core.Config.Trigger(Perch.Core.Config.Trigger.Key, 105)));
    }
}

public class WheelAccumulatorTests
{
    [Fact]
    public void ClassicWheelGivesOneNotchPerStep()
    {
        var r = 0;
        Assert.Equal(1, Perch.Core.Input.WheelAccumulator.TakeNotches(ref r, 120));
        Assert.Equal(-1, Perch.Core.Input.WheelAccumulator.TakeNotches(ref r, -120));
        Assert.Equal(2, Perch.Core.Input.WheelAccumulator.TakeNotches(ref r, 240));
    }

    [Fact]
    public void HighResolutionStepsAddUpToWholeNotches()
    {
        var r = 0;
        var total = 0;
        for (var i = 0; i < 16; i++) total += Perch.Core.Input.WheelAccumulator.TakeNotches(ref r, 15);   // 240 units
        Assert.Equal(2, total);
        Assert.Equal(0, r);
        Assert.Equal(0, Perch.Core.Input.WheelAccumulator.TakeNotches(ref r, 100));
        Assert.Equal(1, Perch.Core.Input.WheelAccumulator.TakeNotches(ref r, 30));    // 130 -> one notch, 10 left
        Assert.Equal(10, r);
    }

    [Fact]
    public void ChangingDirectionRestartsTheCount()
    {
        var r = 0;
        Perch.Core.Input.WheelAccumulator.TakeNotches(ref r, 100);
        Assert.Equal(0, Perch.Core.Input.WheelAccumulator.TakeNotches(ref r, -50));
        Assert.Equal(-50, r);
    }
}
