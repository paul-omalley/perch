using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Core.Elecom;
using Xunit;

namespace Perch.Core.Tests;

public class ElecomTests
{
    [Fact]
    public void HardwareConfigIs33BytesWithTheIstProLayout()
    {
        var b = ElecomDriverConfig.BuildHardwareConfig(0x056E, 0x01A9, 5);
        Assert.Equal(33, b.Length);
        Assert.Equal(33u, BitConverter.ToUInt32(b, 0));
        Assert.Equal(0x056E, BitConverter.ToUInt16(b, 4));
        Assert.Equal(0x01A9, BitConverter.ToUInt16(b, 6));
        Assert.Equal(5, BitConverter.ToUInt16(b, 8));
        Assert.Equal(0, b[10]);
        Assert.Equal(new byte[] { 2, 8, 8, 16, 16, 32, 16, 48, 8, 56, 8 }, b[11..22]);
        Assert.All(b[22..], x => Assert.Equal(0, x));
    }

    [Fact]
    public void FunctionConfigIs384BytesWithSlotsAndSpeeds()
    {
        var slots = Enumerable.Range(0, 12).Select(i => SlotSetting.Plain((ushort)(4097 + i), (byte)i)).ToArray();
        slots[6] = ElecomDriverConfig.AppSlot(6);
        var b = ElecomDriverConfig.BuildFunctionConfig(slots);
        Assert.Equal(384, b.Length);
        Assert.Equal(384u, BitConverter.ToUInt32(b, 0));
        Assert.Equal(4097 + 2, BitConverter.ToUInt16(b, 4 + 2 * 31));
        Assert.Equal(2, b[4 + 2 * 31 + 2]);
        // slot 6 carries APP_GESTURE and the 9-byte id: slot, function id (slot + 0x100), tag
        var o = 4 + 6 * 31;
        Assert.Equal(16385, BitConverter.ToUInt16(b, o));
        Assert.Equal(new byte[] { 6, 6, 1, (byte)'P', (byte)'E', (byte)'R', (byte)'C', (byte)'H', 1 }, b[(o + 3)..(o + 12)]);
        Assert.Equal(1000, BitConverter.ToUInt16(b, 376));
        Assert.Equal(1000, BitConverter.ToUInt16(b, 378));
        Assert.Equal(1000, BitConverter.ToUInt16(b, 380));
        Assert.Equal(1000, BitConverter.ToUInt16(b, 382));
    }

    [Fact]
    public void FunctionConfigRejectsTheWrongSlotCount() =>
        Assert.Throws<ArgumentException>(() => ElecomDriverConfig.BuildFunctionConfig(new[] { SlotSetting.Plain(1) }));

    private static byte[] Hex(string spaced) => Convert.FromHexString(spaced.Replace(" ", ""));

    [Fact]
    public void ReportsCapturedInSpike3Decode()
    {
        // Captured on Paul's PC with Perch's tag: button 6 pressed, then button 8 released.
        var press6 = Hex("11 12 01 40 05 05 01 50 45 52 43 48 01 00 00 00 00 00 00 00");
        Assert.Equal(20, press6.Length);
        var down = ElecomDriverConfig.ParseReport(press6);
        Assert.NotNull(down);
        Assert.Equal(5, down!.Value.Slot);
        Assert.True(down.Value.Pressed);
        Assert.Equal(0x0105, down.Value.FunctionNo);

        var rel8 = Hex("11 12 00 40 07 07 01 50 45 52 43 48 01 00 00 00 00 00 00 00");
        var up = ElecomDriverConfig.ParseReport(rel8);
        Assert.NotNull(up);
        Assert.Equal(7, up!.Value.Slot);
        Assert.False(up.Value.Pressed);
    }

    [Fact]
    public void ReportsFromMouseAssistantOrJunkAreIgnored()
    {
        // The Fn3 report Mouse Assistant's own profile produced (a different tag).
        var ma = Hex("11 12 05 40 07 0A 02 05 88 78 8A AC 76 00 00 00 00 00 00 00");
        Assert.Null(ElecomDriverConfig.ParseReport(ma));
        Assert.Null(ElecomDriverConfig.ParseReport(new byte[] { 0x12, 0, 0, 0 }));
        Assert.Null(ElecomDriverConfig.ParseReport(Array.Empty<byte>()));
    }

    [Fact]
    public void SlotPlanFollowsTheBindings()
    {
        var c = new AppConfig();
        c.SetOwnBindings(new[]
        {
            new ButtonBinding(Trigger.Button(4), new ActionSpec(ActionKinds.System) { SystemAction = "screenshotWindow" }),   // runnable
            new ButtonBinding(Trigger.Button(5), new ActionSpec(ActionKinds.Effects)),                                         // not runnable
            new ButtonBinding(Trigger.Button(6), new ActionSpec(ActionKinds.System) { SystemAction = "missionControl" }),      // runnable
            new ButtonBinding(Trigger.Button(0), new ActionSpec(ActionKinds.None)),                                            // left: never taken
        }, new BindingScope(DeviceKinds.IstPro, null));
        var resolved = c.Resolve(DeviceKinds.IstPro, null);
        var slots = ElecomDriverConfig.PlanSlots(resolved, ActionPlanner.IsRunnable);
        Assert.Equal(12, slots.Count);
        Assert.Equal(new[] { 4, 6 }, ElecomDriverConfig.BoundButtons(resolved, ActionPlanner.IsRunnable).ToArray());
        Assert.Equal(ElecomDriverConfig.MouseButton1 + 0, slots[0].No);   // left stays a plain left click
        Assert.Equal(ElecomDriverConfig.MouseButton1 + 1, slots[1].No);
        Assert.Equal(ElecomDriverConfig.MouseButton1 + 2, slots[2].No);   // middle unbound: normal
        Assert.Equal(ElecomDriverConfig.MouseButton1 + 3, slots[3].No);   // back unbound: normal
        Assert.Equal(ElecomDriverConfig.AppGesture, slots[4].No);        // forward is bound: reports to Perch
        // Buttons 6 to 8 always report to Perch (the proven configuration); unbound ones are ignored by the engine.
        Assert.All(new[] { 5, 6, 7 }, i => Assert.Equal(ElecomDriverConfig.AppGesture, slots[i].No));
        Assert.Equal(ElecomDriverConfig.MouseWheel, slots[8].No);
        Assert.Equal(ElecomDriverConfig.MouseTilt, slots[11].No);
        Assert.Equal(ElecomDriverConfig.OpTiltRight, slots[11].Operation);
    }

    [Fact]
    public void PaulsMacConfigPlansTheExpectedButtons()
    {
        var c = ConfigStore.Decode(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "fixtures", "mac-config.json")));
        var resolved = c.Resolve(DeviceKinds.IstPro, null);
        var slots = ElecomDriverConfig.PlanSlots(resolved, ActionPlanner.IsRunnable);
        // Mac profile: bit 3 scroll mode (not on Windows), bit 4 screenshotWindow, 5 effects, 6 missionControl, 7 gesture.
        Assert.Equal(new[] { 4, 6 }, ElecomDriverConfig.BoundButtons(resolved, ActionPlanner.IsRunnable).ToArray());
        Assert.Equal(ElecomDriverConfig.MouseButton1 + 3, slots[3].No);   // scroll mode unavailable: Back keeps working
        Assert.Equal(ElecomDriverConfig.AppGesture, slots[4].No);
    }
}
