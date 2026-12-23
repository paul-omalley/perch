namespace Perch.Logitech.Core;

public readonly record struct HidppCall(ushort Feature, byte Function);

/// <summary>
/// Allow-list of every HID++ 2.0 feature lookup and call Perch may send to a Logitech device.
/// Blocks the 22 hidden engineering features on the MX Master 4 plus DFU (0x00D1).
/// </summary>
public static class HidppPolicy
{
    public static readonly IReadOnlySet<ushort> EngineeringFeatures = new HashSet<ushort>
    {
        0x1802, 0x1803, 0x1807, 0x1816, 0x1805, 0x1830, 0x1891, 0x18A1, 0x1E00, 0x1E02, 0x1E22,
        0x1E30, 0x1EB0, 0x1861, 0x9205, 0x9201, 0x9300, 0x9401, 0x9402, 0x9001, 0x18B1, 0x18C0,
    };

    public static readonly IReadOnlySet<ushort> ForbiddenFeatures =
        new HashSet<ushort>(EngineeringFeatures.Append((ushort)0x00D1));

    public static bool MayLookUp(ushort feature) => !ForbiddenFeatures.Contains(feature);

    /// <summary>Feature table type byte: bit 0x40 is hidden, bit 0x20 is engineering.</summary>
    public static bool IsHiddenOrEngineering(byte typeByte) => (typeByte & 0x60) != 0;

    private static IEnumerable<HidppCall> Calls(ushort feature, params byte[] functions) =>
        functions.Select(fn => new HidppCall(feature, fn));

    public static readonly IReadOnlySet<HidppCall> Getters = new HashSet<HidppCall>(
        Calls(0x0000, 0, 1)
        .Concat(Calls(0x0001, 0, 1))
        .Concat(Calls(0x0003, 0, 1))
        .Concat(Calls(0x0005, 0, 1, 2))
        .Concat(Calls(0x1B04, 0, 1, 2))
        .Concat(Calls(0x19B0, 0, 1, 3))
        .Concat(Calls(0x19C0, 0, 1, 2))
        .Concat(Calls(0x2110, 0))
        .Concat(Calls(0x2111, 0, 1))
        .Concat(Calls(0x2121, 0, 1))
        .Concat(Calls(0x2150, 0, 1))
        .Concat(Calls(0x2201, 0, 1, 2))
        .Concat(Calls(0x1000, 0))
        .Concat(Calls(0x1004, 0, 1))
        .Concat(Calls(0x1814, 0, 4))
        .Concat(Calls(0x1815, 0, 1, 3))
        .Concat(Calls(0x2202, 1, 2, 5))
        .Concat(Calls(0x8061, 1, 2))
        .Concat(Calls(0x1B0C, 0, 2))
        .Concat(Calls(0x8100, 0, 2, 4, 5, 0x0B)));

    public static readonly IReadOnlySet<HidppCall> Setters = new HashSet<HidppCall>(
        Calls(0x1B04, 3)
        .Concat(Calls(0x2150, 2))
        .Concat(Calls(0x2121, 2))
        .Concat(Calls(0x2201, 3))
        .Concat(Calls(0x19B0, 2, 4))
        .Concat(Calls(0x2111, 2))
        .Concat(Calls(0x19C0, 3))
        .Concat(Calls(0x2110, 1))
        .Concat(Calls(0x2202, 6))
        .Concat(Calls(0x8061, 3))
        .Concat(Calls(0x1B0C, 1))
        .Concat(Calls(0x8100, 1, 3, 6, 7, 8, 0x0C)));

    public static bool MayCall(HidppCall call) =>
        MayLookUp(call.Feature) && (Getters.Contains(call) || Setters.Contains(call));

    /// <summary>Opt-in Desk KVM host switch (ChangeHost 0x1814 fn1). Refused unless explicitly opted in by the user.</summary>
    public static readonly HidppCall OptInHostSwitch = new(0x1814, 1);

    public static bool MayCall(HidppCall call, bool allowHostSwitch) =>
        MayCall(call) || (allowHostSwitch && call == OptInHostSwitch && MayLookUp(call.Feature));

    /// <summary>Reserved software IDs used by probe (0x0A), dump (0x0B), and quit-time release (0x0E).</summary>
    public static readonly IReadOnlySet<byte> ReservedSoftwareIds = new HashSet<byte> { 0x0A, 0x0B, 0x0E };

    /// <summary>Cycles software IDs 1..15 skipping 0 and reserved IDs.</summary>
    public static byte NextSoftwareId(byte id)
    {
        var next = id;
        do
        {
            next = (byte)(next % 15 + 1);
        } while (ReservedSoftwareIds.Contains(next));
        return next;
    }
}
