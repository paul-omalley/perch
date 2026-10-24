namespace Perch.Keyboards.Core;

public enum VialDynamicKind { TapDance, Combo, KeyOverride, AltRepeat }

/// <summary>Tap dance entry (<c>vial_tap_dance_entry_t</c>): five little-endian u16s.</summary>
public sealed record VialTapDance(ushort OnTap, ushort OnHold, ushort OnDoubleTap, ushort OnTapHold, ushort TappingTerm)
{
    public bool IsEmpty => OnTap == 0 && OnHold == 0 && OnDoubleTap == 0 && OnTapHold == 0;
}

/// <summary>Combo entry (<c>vial_combo_entry_t</c>): four input keycodes and one output, little-endian u16s.</summary>
public sealed record VialCombo(ushort Input0, ushort Input1, ushort Input2, ushort Input3, ushort Output)
{
    public ushort[] Inputs => new[] { Input0, Input1, Input2, Input3 };
    public bool IsEmpty => Output == 0 && Inputs.All(i => i == 0);
}

/// <summary>Key override entry (<c>vial_key_override_entry_t</c>): trigger, replacement, layers (u16 bit mask), then trigger mods, negative mod mask, suppressed mods and options bytes.</summary>
public sealed record VialKeyOverride(ushort Trigger, ushort Replacement, ushort Layers, byte TriggerMods, byte NegativeMods, byte SuppressedMods, byte Options)
{
    public const byte OptionEnabled = 1 << 7;
    public bool Enabled => (Options & OptionEnabled) != 0;
    public bool IsEmpty => Trigger == 0 && Replacement == 0;
}

/// <summary>Alt repeat entry (<c>vial_alt_repeat_key_entry_t</c>): keycode, alt keycode (u16), allowed mods and options bytes.</summary>
public sealed record VialAltRepeat(ushort Keycode, ushort AltKeycode, byte AllowedMods, byte Options)
{
    public const byte OptionEnabled = 1 << 3;
    public bool Enabled => (Options & OptionEnabled) != 0;
    public bool IsEmpty => Keycode == 0 && AltKeycode == 0;
}

/// <summary>
/// Vial's dynamic entries (<c>FE 0D &lt;op&gt; &lt;index&gt;</c>): requests, replies and the four entry layouts. Confirmed against Vial's public sources: ops 01/02 tap dance get/set, 03/04
/// combo, 05/06 key override, 07/08 alt repeat; the index is byte 3; a get reply is a status byte (0 is ok) then the entry from byte 1; a set carries the entry from byte 4 and answers a status.
/// Only <see cref="RequestSet"/> changes a keyboard.
/// </summary>
public static class VialDynamic
{
    public static byte GetOp(VialDynamicKind kind) => kind switch { VialDynamicKind.TapDance => 0x01, VialDynamicKind.Combo => 0x03, VialDynamicKind.KeyOverride => 0x05, _ => (byte)0x07 };
    public static byte SetOp(VialDynamicKind kind) => (byte)(GetOp(kind) + 1);

    public static int EntrySize(VialDynamicKind kind) => kind == VialDynamicKind.AltRepeat ? 6 : 10;

    public static int Count(VialDynamicCounts counts, VialDynamicKind kind) => kind switch
    {
        VialDynamicKind.TapDance => counts.TapDance, VialDynamicKind.Combo => counts.Combos, VialDynamicKind.KeyOverride => counts.KeyOverrides, _ => counts.AltRepeat,
    };

    public static string Title(VialDynamicKind kind) => kind switch
    {
        VialDynamicKind.TapDance => "Tap dance", VialDynamicKind.Combo => "Combos", VialDynamicKind.KeyOverride => "Key overrides", _ => "Alt repeat",
    };

    public static byte[] RequestGet(VialDynamicKind kind, int index) => Via.Pad(Vial.Prefix, Vial.Sub.DynamicEntry, GetOp(kind), (byte)index);

    /// <summary>WRITE. Stores one entry.</summary>
    public static byte[] RequestSet(VialDynamicKind kind, int index, object entry)
    {
        var body = Encode(kind, entry);
        return Via.Pad(new byte[] { Vial.Prefix, Vial.Sub.DynamicEntry, SetOp(kind), (byte)index }.Concat(body).ToArray());
    }

    /// <summary>The entry bytes of a get reply, or null if the status is not ok or the reply is short.</summary>
    public static byte[]? Body(VialDynamicKind kind, byte[]? reply)
    {
        var size = EntrySize(kind);
        if (reply == null || reply.Length < 1 + size || reply[0] != 0) return null;
        return reply.AsSpan(1, size).ToArray();
    }

    /// <summary>Did the keyboard accept a set (status byte 0)?</summary>
    public static bool SetAccepted(byte[]? reply) => reply != null && reply.Length >= 1 && reply[0] == 0;

    public static object? Decode(VialDynamicKind kind, byte[]? reply)
    {
        if (Body(kind, reply) is not { } b) return null;
        ushort U(int at) => (ushort)(b[at] | b[at + 1] << 8);
        return kind switch
        {
            VialDynamicKind.TapDance => new VialTapDance(U(0), U(2), U(4), U(6), U(8)),
            VialDynamicKind.Combo => new VialCombo(U(0), U(2), U(4), U(6), U(8)),
            VialDynamicKind.KeyOverride => new VialKeyOverride(U(0), U(2), U(4), b[6], b[7], b[8], b[9]),
            _ => new VialAltRepeat(U(0), U(2), b[4], b[5]),
        };
    }

    public static byte[] Encode(VialDynamicKind kind, object entry)
    {
        var o = new List<byte>();
        void U(ushort v) { o.Add((byte)v); o.Add((byte)(v >> 8)); }
        switch (entry)
        {
            case VialTapDance t when kind == VialDynamicKind.TapDance: U(t.OnTap); U(t.OnHold); U(t.OnDoubleTap); U(t.OnTapHold); U(t.TappingTerm); break;
            case VialCombo c when kind == VialDynamicKind.Combo: U(c.Input0); U(c.Input1); U(c.Input2); U(c.Input3); U(c.Output); break;
            case VialKeyOverride k when kind == VialDynamicKind.KeyOverride: U(k.Trigger); U(k.Replacement); U(k.Layers); o.Add(k.TriggerMods); o.Add(k.NegativeMods); o.Add(k.SuppressedMods); o.Add(k.Options); break;
            case VialAltRepeat a when kind == VialDynamicKind.AltRepeat: U(a.Keycode); U(a.AltKeycode); o.Add(a.AllowedMods); o.Add(a.Options); break;
            default: throw new ArgumentException("That entry is not a " + Title(kind) + " entry.");
        }
        return o.ToArray();
    }

    public static bool IsEmpty(object entry) => entry switch
    {
        VialTapDance t => t.IsEmpty, VialCombo c => c.IsEmpty, VialKeyOverride k => k.IsEmpty, VialAltRepeat a => a.IsEmpty, _ => true,
    };

    /// <summary>An empty entry of this kind (what Clear writes).</summary>
    public static object Empty(VialDynamicKind kind) => kind switch
    {
        VialDynamicKind.TapDance => new VialTapDance(0, 0, 0, 0, 0),
        VialDynamicKind.Combo => new VialCombo(0, 0, 0, 0, 0),
        VialDynamicKind.KeyOverride => new VialKeyOverride(0, 0, 0xFFFF, 0, 0, 0, 0),
        _ => new VialAltRepeat(0, 0, 0, 0),
    };

    /// <summary>A one-line summary such as "A + S -> Esc" for the list of slots.</summary>
    public static string Summary(object entry, IReadOnlyList<string>? custom = null)
    {
        string K(ushort code) { var l = QmkKeycode.Label(code, custom); return l.Sub is { Length: > 0 } ? $"{l.Main} ({l.Sub})" : l.Main.Length == 0 ? "none" : l.Main; }
        switch (entry)
        {
            case VialCombo c:
                var inputs = c.Inputs.Where(i => i != 0).Select(K).ToList();
                return inputs.Count == 0 && c.Output == 0 ? "Empty" : $"{(inputs.Count == 0 ? "none" : string.Join(" + ", inputs))} -> {K(c.Output)}";
            case VialTapDance t:
                if (t.IsEmpty) return "Empty";
                var parts = new List<string>();
                if (t.OnTap != 0) parts.Add("tap " + K(t.OnTap));
                if (t.OnHold != 0) parts.Add("hold " + K(t.OnHold));
                if (t.OnDoubleTap != 0) parts.Add("double tap " + K(t.OnDoubleTap));
                if (t.OnTapHold != 0) parts.Add("tap then hold " + K(t.OnTapHold));
                return string.Join(", ", parts);
            case VialKeyOverride k:
                if (k.IsEmpty) return "Empty";
                return $"{(k.TriggerMods == 0 ? "" : QmkKeycode.ModsText(ModsFromBits(k.TriggerMods)) + " + ")}{K(k.Trigger)} -> {K(k.Replacement)}{(k.Enabled ? "" : " (off)")}";
            case VialAltRepeat a:
                return a.IsEmpty ? "Empty" : $"{K(a.Keycode)} then repeat -> {K(a.AltKeycode)}{(a.Enabled ? "" : " (off)")}";
            default: return "Empty";
        }
    }

    /// <summary>
    /// The same one-line summary when some of the entry's actions are RMK native ones: <paramref name="native"/> gives the words for a field (a combo's output is field 0; a tap dance's
    /// tap, hold, double tap and tap then hold are fields 0 to 3), or null when that field is an ordinary keycode.
    /// </summary>
    public static string Summary(object entry, IReadOnlyList<string>? custom, Func<int, string?> native)
    {
        string K(ushort code) { var l = QmkKeycode.Label(code, custom); return l.Sub is { Length: > 0 } ? $"{l.Main} ({l.Sub})" : l.Main.Length == 0 ? "none" : l.Main; }
        switch (entry)
        {
            case VialCombo c:
                var inputs = c.Inputs.Where(i => i != 0).Select(K).ToList();
                var output = native(0) ?? (c.Output == 0 ? null : K(c.Output));
                return inputs.Count == 0 && output == null ? "Empty" : $"{(inputs.Count == 0 ? "none" : string.Join(" + ", inputs))} -> {output ?? "none"}";
            case VialTapDance t:
                var parts = new List<string>();
                void Add(string name, ushort code, int field) { if (native(field) is { } n) parts.Add($"{name} {n}"); else if (code != 0) parts.Add($"{name} {K(code)}"); }
                Add("tap", t.OnTap, 0); Add("hold", t.OnHold, 1); Add("double tap", t.OnDoubleTap, 2); Add("tap then hold", t.OnTapHold, 3);
                return parts.Count == 0 ? "Empty" : string.Join(", ", parts);
            default: return Summary(entry, custom);
        }
    }

    /// <summary>Vial's modifier byte: bits 0 to 3 left Ctrl, Shift, Alt, Gui; bits 4 to 7 the right-hand ones. Shown as the left-hand names unless only right-hand bits are set.</summary>
    public static KeyMods ModsFromBits(byte bits)
    {
        var left = bits & 0x0F;
        var right = (bits >> 4) & 0x0F;
        return left != 0 ? (KeyMods)left : right != 0 ? (KeyMods)right | KeyMods.Right : KeyMods.None;
    }
}
