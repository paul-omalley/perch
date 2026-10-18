using Perch.Core.Config;

namespace Perch.Core.Elecom;

/// <summary>One of the filter driver's 12 button slots: a function number, an operation and 14 data words.</summary>
public sealed record SlotSetting(ushort No, byte Operation, ushort[] Data)
{
    public static SlotSetting Plain(ushort no, byte op = 0) => new(no, op, new ushort[14]);
}

/// <summary>A press or release the driver reported on its FF10 channel.</summary>
public readonly record struct ElecomButtonEvent(int Slot, bool Pressed, ushort FunctionNo, byte[] Tag);

/// <summary>
/// Byte layouts for ELECOM's filter driver, as Mouse Assistant 6.4.0 sends them (read from its decompiled code and
/// proven on the IST Pro in spike 3). Pure data, so it is tested on any machine.
/// </summary>
public static class ElecomDriverConfig
{
    // Sizes the driver expects.
    public const int HardwareConfigSize = 33;
    public const int SlotSize = 31;
    public const int FunctionConfigSize = 384;
    public const int SlotCount = 12;

    // Function numbers (Mouse Assistant's MappFunc).
    public const ushort MouseButton1 = 4097, MouseWheel = 4105, MouseTilt = 4112;
    public const ushort AppGesture = 16385, AppUndefined = 16384, DriverHwInputOff = 20481;
    public const byte OpWheelUp = 5, OpWheelDown = 6, OpTiltLeft = 8, OpTiltRight = 9;

    // Command numbers for operate_cmd.
    public const uint CmdResetFilter = 61442, CmdSetFilterHandle = 61443, CmdIsSetFilterHandle = 61444,
        CmdSetHardwareConfig = 61445, CmdSetFilterFunction = 61446, CmdStartFilter = 61447, CmdIsStarted = 61448,
        CmdStopFilter = 61449, CmdGetDeviceInfo = 61451, CmdCheckInterfaceLoaded = 61459;

    public const ushort ProductCode = 65281;                 // ElecomHidDriver01
    public const int VendorId = 0x056E;
    public static readonly Guid FilterInterface = new("D379B79F-4DD7-4C4A-B909-FC885D487438");

    /// <summary>Perch's own tag, so reports caused by another program configuring the driver are ignored.</summary>
    public static readonly byte[] PerchTag = { (byte)'P', (byte)'E', (byte)'R', (byte)'C', (byte)'H', 0x01 };

    /// <summary>The IST Pro report layout (G1000 dongle, report id 2: buttons, X, Y, wheel, tilt after the id byte).</summary>
    public static byte[] BuildHardwareConfig(ushort vendorId, ushort productId, ushort revision, bool reportMerge = false)
    {
        var b = new byte[HardwareConfigSize];
        BitConverter.GetBytes((uint)HardwareConfigSize).CopyTo(b, 0);
        BitConverter.GetBytes(vendorId).CopyTo(b, 4);
        BitConverter.GetBytes(productId).CopyTo(b, 6);
        BitConverter.GetBytes(revision).CopyTo(b, 8);
        b[10] = (byte)(reportMerge ? 1 : 0);
        // Report[0]: id, button pos/size, X pos/size, Y pos/size, wheel pos/size, tilt pos/size. Report[1] stays zero.
        byte[] r0 = { 2, 8, 8, 16, 16, 32, 16, 48, 8, 56, 8 };
        r0.CopyTo(b, 11);
        return b;
    }

    /// <summary>The 384-byte function config: size, 12 slots of 31 bytes, then wheel, tilt and pointer speeds (1000 is normal).</summary>
    public static byte[] BuildFunctionConfig(IReadOnlyList<SlotSetting> slots, ushort wheelSpeed = 1000, ushort tiltSpeed = 1000,
                                             ushort pointerX = 1000, ushort pointerY = 1000)
    {
        if (slots.Count != SlotCount) throw new ArgumentException($"Expected {SlotCount} slots, got {slots.Count}.");
        var b = new byte[FunctionConfigSize];
        BitConverter.GetBytes((uint)FunctionConfigSize).CopyTo(b, 0);
        for (var i = 0; i < SlotCount; i++)
        {
            var o = 4 + i * SlotSize;
            var s = slots[i];
            if (s.Data.Length != 14) throw new ArgumentException("Slot data must be 14 words.");
            BitConverter.GetBytes(s.No).CopyTo(b, o);
            b[o + 2] = s.Operation;
            for (var w = 0; w < 14; w++) BitConverter.GetBytes(s.Data[w]).CopyTo(b, o + 3 + w * 2);
        }
        var t = 4 + SlotCount * SlotSize;                    // 376
        BitConverter.GetBytes(wheelSpeed).CopyTo(b, t);
        BitConverter.GetBytes(tiltSpeed).CopyTo(b, t + 2);
        BitConverter.GetBytes(pointerX).CopyTo(b, t + 4);
        BitConverter.GetBytes(pointerY).CopyTo(b, t + 6);
        return b;
    }

    /// <summary>A slot that sends its presses to Perch: APP_GESTURE with a 9-byte id (slot, function id, 6-byte tag).</summary>
    public static SlotSetting AppSlot(int slot, byte[]? tag = null)
    {
        tag ??= PerchTag;
        if (tag.Length != 6) throw new ArgumentException("The tag is 6 bytes.");
        var id = new byte[9];
        id[0] = (byte)slot; id[1] = (byte)slot; id[2] = 0x01;
        Array.Copy(tag, 0, id, 3, 6);
        var data = new ushort[14];
        Buffer.BlockCopy(id, 0, data, 0, 9);
        return new SlotSetting(AppGesture, 0, data);
    }

    /// <summary>
    /// Which function each slot gets for a set of resolved bindings. Buttons 3 to 5 (middle, back, forward) report to Perch
    /// only if they have a runnable binding, otherwise they behave as normal. Buttons 6 to 8 always report to Perch (the
    /// only configuration proven on the hardware); an unbound one is simply ignored, so it does nothing. Left and right
    /// (slots 0 and 1) are never taken. Wheel and tilt keep their normal behaviour (Perch handles those through the hook).
    /// </summary>
    public static IReadOnlyList<SlotSetting> PlanSlots(ResolvedBindings resolved, Func<ActionSpec, bool> isRunnable, byte[]? tag = null)
    {
        var slots = new SlotSetting[SlotCount];
        for (var n = 0; n < 8; n++)
        {
            if (n >= 5) { slots[n] = AppSlot(n, tag); continue; }
            var b = resolved.ForButton(n);
            var bound = n >= 2 && b != null && isRunnable(b.Action);
            slots[n] = bound ? AppSlot(n, tag) : SlotSetting.Plain((ushort)(MouseButton1 + n));
        }
        slots[8] = SlotSetting.Plain(MouseWheel, OpWheelUp);
        slots[9] = SlotSetting.Plain(MouseWheel, OpWheelDown);
        slots[10] = SlotSetting.Plain(MouseTilt, OpTiltLeft);
        slots[11] = SlotSetting.Plain(MouseTilt, OpTiltRight);
        return slots;
    }

    /// <summary>The buttons (0-based) that have a runnable binding and are handled by Perch, for the status line and tests.</summary>
    public static IEnumerable<int> BoundButtons(ResolvedBindings resolved, Func<ActionSpec, bool> isRunnable) =>
        Enumerable.Range(2, 6).Where(n => resolved.ForButton(n) is { } b && isRunnable(b.Action));

    /// <summary>
    /// Decode a 20-byte FF10 input report: id 0x11, size, state (u16), then the 9-byte id (slot, function u16, tag).
    /// State 0x4000 is a release; anything else is a press. Returns null for anything that is not a button report.
    /// </summary>
    public static ElecomButtonEvent? ParseReport(ReadOnlySpan<byte> r, byte[]? expectedTag = null)
    {
        if (r.Length < 13 || r[0] != 0x11) return null;
        var state = (ushort)(r[2] | (r[3] << 8));
        if ((state & 0xFF00) != 0x4000) return null;
        var slot = r[4];
        var func = (ushort)(r[5] | (r[6] << 8));
        var tag = r.Slice(7, 6).ToArray();
        expectedTag ??= PerchTag;
        if (!tag.AsSpan().SequenceEqual(expectedTag)) return null;
        if (slot >= SlotCount) return null;
        return new ElecomButtonEvent(slot, state != AppUndefined, func, tag);
    }
}
