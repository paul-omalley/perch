namespace Perch.Keyboards.Core;

public enum RmkMorseMode { PermissiveHold, HoldOnOtherPress, Normal }

/// <summary>
/// RMK's morse profile: how a tap-hold or morse key decides between tap and hold. On the wire it is one 32-bit number (a varint) with the fields packed in:
/// bits 31-30 the decision mode (01 permissive hold, 10 hold on other press, 11 normal, 00 the keyboard's default), bits 29-17 the gap timeout in ms, bits 16-15
/// "unilateral tap" (10 off, 11 on, else default), bits 14-13 flow tap (10 off, 11 on, else default), bits 12-0 the hold timeout in ms (0 is the default). A profile
/// of 0 uses the keyboard's own defaults for everything. (Layout from the public rmk-types crate, <c>morse.rs</c>.)
/// </summary>
public readonly record struct RmkProfile(uint Bits)
{
    public const int MaxMs = 0x1FFF;

    public RmkMorseMode? Mode => (Bits & 0xC000_0000) switch { 0xC000_0000 => RmkMorseMode.Normal, 0x8000_0000 => RmkMorseMode.HoldOnOtherPress, 0x4000_0000 => RmkMorseMode.PermissiveHold, _ => null };
    public int? HoldMs => (int)(Bits & 0x1FFF) is var t and > 0 ? t : null;
    public int? GapMs => (int)((Bits >> 17) & 0x1FFF) is var t and > 0 ? t : null;
    public bool? UnilateralTap => ((Bits >> 15) & 3) switch { 3 => true, 2 => false, _ => null };
    public bool? FlowTap => ((Bits >> 13) & 3) switch { 3 => true, 2 => false, _ => null };
    public bool IsDefault => Bits == 0;

    public static RmkProfile Make(RmkMorseMode? mode, int? holdMs, int? gapMs, bool? unilateralTap = null, bool? flowTap = null)
    {
        uint v = 0;
        if (holdMs is int h) v |= (uint)Math.Clamp(h, 0, MaxMs);
        if (gapMs is int g) v |= (uint)Math.Clamp(g, 0, MaxMs) << 17;
        if (unilateralTap is bool u) v |= u ? 0x18000u : 0x10000u;
        if (flowTap is bool f) v |= f ? 0x6000u : 0x4000u;
        if (mode is { } m) v |= m switch { RmkMorseMode.Normal => 0xC000_0000u, RmkMorseMode.HoldOnOtherPress => 0x8000_0000u, _ => 0x4000_0000u };
        return new RmkProfile(v);
    }

    public static string ModeText(RmkMorseMode? mode) => mode switch
    {
        RmkMorseMode.PermissiveHold => "Permissive hold", RmkMorseMode.HoldOnOtherPress => "Hold on other key press", RmkMorseMode.Normal => "Normal (decide on the timeout)", _ => "Keyboard default",
    };

    /// <summary>"default timing", or what the profile sets: "hold 250 ms, gap 150 ms, permissive hold".</summary>
    public string Summary()
    {
        if (IsDefault) return "default timing";
        var parts = new List<string>();
        if (HoldMs is int h) parts.Add($"hold {h} ms");
        if (GapMs is int g) parts.Add($"gap {g} ms");
        if (Mode is { } m) parts.Add(m switch { RmkMorseMode.PermissiveHold => "permissive hold", RmkMorseMode.HoldOnOtherPress => "hold on other key press", _ => "normal mode" });
        if (UnilateralTap is bool u) parts.Add(u ? "same-hand keys tap" : "same-hand keys may hold");
        if (FlowTap is bool f) parts.Add(f ? "flow tap on" : "flow tap off");
        return parts.Count == 0 ? $"custom timing 0x{Bits:X}" : string.Join(", ", parts);
    }
}
