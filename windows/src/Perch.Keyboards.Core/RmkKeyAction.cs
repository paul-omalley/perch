namespace Perch.Keyboards.Core;

// RMK native key actions (the firmware's own key action type, which a 16-bit QMK keycode cannot say). The wire form is postcard: an enum is its position in the
// declaration as a varint, a number is a varint (a u8 is one plain byte), a struct is its fields in order. The types and the order come from the public
// rmk-types crate (MIT OR Apache-2.0), Ergohaven's fork at the revision Entropy pins, and every byte here is checked against vectors the crate itself printed
// (docs/fixtures/rmk/keyaction-golden.tsv, made with tools/rmkvec).

/// <summary>Which table a key of <c>Action::Key</c> comes from.</summary>
public enum RmkKeyKind : byte { Hid = 0, Consumer = 1, SystemControl = 2 }

/// <summary>A key as <c>KeyCode</c> has it: a HID usage (the same numbers as QMK's basic keycodes), a consumer usage, or a system control code.</summary>
public readonly record struct RmkKey(RmkKeyKind Kind, ushort Value)
{
    public static RmkKey Hid(byte value) => new(RmkKeyKind.Hid, value);
}

/// <summary>The modifier bits RMK uses: bit 0 to 3 left Ctrl, Shift, Alt, Gui; bit 4 to 7 the right-hand ones (the same as Vial's).</summary>
public static class RmkMods
{
    public const byte LCtrl = 0x01, LShift = 0x02, LAlt = 0x04, LGui = 0x08, RCtrl = 0x10, RShift = 0x20, RAlt = 0x40, RGui = 0x80;
}

/// <summary>The variants of RMK's <c>Action</c>, in declaration order (the number is the wire index).</summary>
public enum RmkActionKind : byte
{
    No = 0, Key = 1, Modifier = 2, KeyWithModifier = 3, LayerOn = 4, LayerOnWithModifier = 5, LayerOff = 6, LayerToggle = 7, DefaultLayer = 8,
    LayerToggleOnly = 9, TriLayerLower = 10, TriLayerUpper = 11, TriggerMacro = 12, OneShotLayer = 13, OneShotModifier = 14, OneShotKey = 15,
    Light = 16, KeyboardControl = 17, Special = 18, User = 19, PersistentDefaultLayer = 20,
}

/// <summary>
/// One RMK <c>Action</c>. Which fields mean something depends on <see cref="Kind"/>: <see cref="Key"/> for Key; <see cref="Number"/> for the layer actions, macros and
/// user actions; <see cref="Mods"/> (bit 0 to 3 left Ctrl, Shift, Alt, Gui, bit 4 to 7 the right-hand ones) for the modifier actions; <see cref="Hid"/> for the
/// two that carry a plain HID key; <see cref="Index"/> for Light, KeyboardControl and Special (the wire index of the variant).
/// </summary>
public sealed record RmkAction(RmkActionKind Kind)
{
    public RmkKey Key { get; init; }
    public byte Number { get; init; }
    public byte Mods { get; init; }
    public byte Hid { get; init; }
    public int Index { get; init; }

    public static readonly RmkAction None = new(RmkActionKind.No);
    public static RmkAction Press(RmkKey key) => new(RmkActionKind.Key) { Key = key };
    public static RmkAction PressHid(byte hid) => Press(RmkKey.Hid(hid));
    public static RmkAction Modifier(byte mods) => new(RmkActionKind.Modifier) { Mods = mods };
    public static RmkAction KeyWithMods(byte hid, byte mods) => new(RmkActionKind.KeyWithModifier) { Hid = hid, Mods = mods };
    public static RmkAction Layer(RmkActionKind kind, int layer) => new(kind) { Number = (byte)layer };
    public static RmkAction LayerWithMods(int layer, byte mods) => new(RmkActionKind.LayerOnWithModifier) { Number = (byte)layer, Mods = mods };
    public static RmkAction Macro(int index) => new(RmkActionKind.TriggerMacro) { Number = (byte)index };
    public static RmkAction User(int id) => new(RmkActionKind.User) { Number = (byte)id };
    public static RmkAction OneShotMods(byte mods) => new(RmkActionKind.OneShotModifier) { Mods = mods };
    public static RmkAction OneShotHid(byte hid) => new(RmkActionKind.OneShotKey) { Hid = hid };
    public static RmkAction Special(int index) => new(RmkActionKind.Special) { Index = index };
    public static RmkAction Light(int index) => new(RmkActionKind.Light) { Index = index };
    public static RmkAction Control(int index) => new(RmkActionKind.KeyboardControl) { Index = index };

    public const int SpecialGraveEscape = 0, SpecialRepeat = 1;
}

/// <summary>The variants of RMK's <c>KeyAction</c>, in declaration order.</summary>
public enum RmkKeyActionKind : byte
{
    No = 0, Transparent = 1, Single = 2, Tap = 3, TapHold = 4, Morse = 5,
    /// <summary>Not a firmware variant: bytes Perch has no name for, typed in hex by the person and sent exactly as they are (the Mac's <c>RMK.KeyAction.raw</c>).</summary>
    Raw = 250,
}

/// <summary>
/// RMK's <c>KeyAction</c>, what sits at one position of the keymap. <see cref="Action"/> is the pressed action (Single and Tap) or the tap action (TapHold);
/// <see cref="Hold"/> is the hold action of a TapHold; <see cref="Profile"/> is the packed 32-bit morse timing profile of a TapHold (0 means the defaults);
/// <see cref="MorseIndex"/> is the morse slot a Morse key points at (the same slot a Vial <c>TD(n)</c> key does).
/// </summary>
public sealed record RmkKeyAction(RmkKeyActionKind Kind)
{
    public RmkAction? Action { get; init; }
    public RmkAction? Hold { get; init; }
    public uint Profile { get; init; }
    public byte MorseIndex { get; init; }
    /// <summary>The firmware's own bytes, for <see cref="RmkKeyActionKind.Raw"/> only.</summary>
    public byte[]? RawBytes { get; init; }

    public static readonly RmkKeyAction None = new(RmkKeyActionKind.No);
    public static readonly RmkKeyAction Transparent = new(RmkKeyActionKind.Transparent);
    public static RmkKeyAction Single(RmkAction action) => new(RmkKeyActionKind.Single) { Action = action };
    public static RmkKeyAction Tap(RmkAction action) => new(RmkKeyActionKind.Tap) { Action = action };
    public static RmkKeyAction TapHold(RmkAction tap, RmkAction hold, uint profile = 0) => new(RmkKeyActionKind.TapHold) { Action = tap, Hold = hold, Profile = profile };
    public static RmkKeyAction Morse(int index) => new(RmkKeyActionKind.Morse) { MorseIndex = (byte)index };
    /// <summary>Bytes sent as they are. If they are exactly an action Perch knows, use <see cref="RmkCodec.Decode"/> first and get that action instead.</summary>
    public static RmkKeyAction FromBytes(byte[] bytes) => new(RmkKeyActionKind.Raw) { RawBytes = (byte[])bytes.Clone() };

    /// <summary>A Universal Symbols, Russian letter or Universal control action (a <c>Single(User(n))</c> in Entropy's table), or null.</summary>
    public RmkUniversal? Universal => Kind == RmkKeyActionKind.Single && Action is { Kind: RmkActionKind.User } u ? RmkUniversalSymbols.Find(u.Number) : null;
}

/// <summary>Reading and writing the postcard bytes of a <see cref="RmkKeyAction"/>. Anything it does not know exactly (a variant it has no name for, extra bytes, a number written in a longer form than needed) is not decoded, so the caller keeps the original bytes and nothing is lost or rewritten wrongly.</summary>
public static class RmkCodec
{
    private static readonly Dictionary<byte, int> HidIndex = Index(RmkTables.Hid.Select(h => (int)h.Value).ToArray());
    private static readonly Dictionary<ushort, int> ConsumerIndex = RmkTables.Consumer.Select((c, i) => (c.Value, i)).ToDictionary(t => t.Value, t => t.i);
    private static readonly Dictionary<byte, int> SystemIndex = RmkTables.System.Select((c, i) => (c.Value, i)).ToDictionary(t => t.Value, t => t.i);

    private static Dictionary<byte, int> Index(int[] values) => values.Select((v, i) => (v, i)).ToDictionary(t => (byte)t.v, t => t.i);

    public static bool IsHid(int value) => value is >= 0 and <= 255 && HidIndex.ContainsKey((byte)value);
    public static bool IsConsumer(int value) => value is >= 0 and <= 0xFFFF && ConsumerIndex.ContainsKey((ushort)value);
    public static bool IsSystem(int value) => value is >= 0 and <= 255 && SystemIndex.ContainsKey((byte)value);

    // ---- decoding

    private sealed class Reader
    {
        private readonly byte[] data;
        public int At;
        public Reader(byte[] d) { data = d; }
        public bool End => At >= data.Length;

        public byte Byte() => At < data.Length ? data[At++] : throw new FormatException("short");

        public uint Varint()
        {
            uint value = 0;
            for (var shift = 0; shift < 35; shift += 7)
            {
                var b = Byte();
                if (shift == 28 && b > 0x0F) throw new FormatException("too big");
                value |= (uint)(b & 0x7F) << shift;
                if ((b & 0x80) == 0) return value;
            }
            throw new FormatException("long");
        }
    }

    /// <summary>The key action in <paramref name="payload"/>, or null if the bytes are not exactly something Perch knows (see the class note).</summary>
    public static RmkKeyAction? Decode(byte[] payload)
    {
        try
        {
            var r = new Reader(payload);
            var action = ReadKeyAction(r);
            if (!r.End) return null;
            return Encode(action).AsSpan().SequenceEqual(payload) ? action : null;
        }
        catch (FormatException) { return null; }
    }

    private static RmkKeyAction ReadKeyAction(Reader r)
    {
        var kind = r.Varint();
        switch (kind)
        {
            case 0: return RmkKeyAction.None;
            case 1: return RmkKeyAction.Transparent;
            case 2: return RmkKeyAction.Single(ReadAction(r));
            case 3: return RmkKeyAction.Tap(ReadAction(r));
            case 4:
            {
                var tap = ReadAction(r);
                var hold = ReadAction(r);
                return RmkKeyAction.TapHold(tap, hold, r.Varint());
            }
            case 5: return RmkKeyAction.Morse(r.Byte());
            default: throw new FormatException("key action");
        }
    }

    private static RmkAction ReadAction(Reader r)
    {
        var kind = r.Varint();
        if (kind > (uint)RmkActionKind.PersistentDefaultLayer) throw new FormatException("action");
        var k = (RmkActionKind)kind;
        switch (k)
        {
            case RmkActionKind.No: return RmkAction.None;
            case RmkActionKind.Key: return RmkAction.Press(ReadKey(r));
            case RmkActionKind.Modifier: return RmkAction.Modifier(r.Byte());
            case RmkActionKind.KeyWithModifier: { var h = ReadHid(r); return RmkAction.KeyWithMods(h, r.Byte()); }
            case RmkActionKind.LayerOnWithModifier: { var l = r.Byte(); return RmkAction.LayerWithMods(l, r.Byte()); }
            case RmkActionKind.LayerOn: case RmkActionKind.LayerOff: case RmkActionKind.LayerToggle: case RmkActionKind.DefaultLayer:
            case RmkActionKind.LayerToggleOnly: case RmkActionKind.OneShotLayer: case RmkActionKind.PersistentDefaultLayer:
            case RmkActionKind.TriggerMacro: case RmkActionKind.User:
                return new RmkAction(k) { Number = r.Byte() };
            case RmkActionKind.TriLayerLower: case RmkActionKind.TriLayerUpper: return new RmkAction(k);
            case RmkActionKind.OneShotModifier: return RmkAction.OneShotMods(r.Byte());
            case RmkActionKind.OneShotKey: return RmkAction.OneShotHid(ReadHid(r));
            case RmkActionKind.Light: return RmkAction.Light(Bounded(r.Varint(), RmkTables.Light.Length));
            case RmkActionKind.KeyboardControl: return RmkAction.Control(Bounded(r.Varint(), RmkTables.KeyboardControl.Length));
            default: return RmkAction.Special(Bounded(r.Varint(), 2));
        }
    }

    private static int Bounded(uint index, int count) => index < count ? (int)index : throw new FormatException("variant");

    private static byte ReadHid(Reader r)
    {
        var index = r.Varint();
        return index < RmkTables.Hid.Length ? RmkTables.Hid[index].Value : throw new FormatException("hid");
    }

    private static RmkKey ReadKey(Reader r)
    {
        switch (r.Varint())
        {
            case 0: return RmkKey.Hid(ReadHid(r));
            case 1:
            {
                var index = r.Varint();
                return index < RmkTables.Consumer.Length ? new RmkKey(RmkKeyKind.Consumer, RmkTables.Consumer[index].Value) : throw new FormatException("consumer");
            }
            case 2:
            {
                var index = r.Varint();
                return index < RmkTables.System.Length ? new RmkKey(RmkKeyKind.SystemControl, RmkTables.System[index].Value) : throw new FormatException("system");
            }
            default: throw new FormatException("key");
        }
    }

    // ---- encoding

    /// <summary>The postcard bytes of <paramref name="action"/>. Throws <see cref="ArgumentException"/> for a key that has no wire number.</summary>
    public static byte[] Encode(RmkKeyAction action)
    {
        if (action.Kind == RmkKeyActionKind.Raw) return (byte[])(action.RawBytes ?? Array.Empty<byte>()).Clone();
        var o = new List<byte>();
        WriteKeyAction(o, action);
        return o.ToArray();
    }

    private static void Varint(List<byte> o, uint value)
    {
        while (value >= 0x80) { o.Add((byte)(value | 0x80)); value >>= 7; }
        o.Add((byte)value);
    }

    private static void WriteKeyAction(List<byte> o, RmkKeyAction a)
    {
        Varint(o, (uint)a.Kind);
        switch (a.Kind)
        {
            case RmkKeyActionKind.Single: case RmkKeyActionKind.Tap: WriteAction(o, a.Action ?? RmkAction.None); break;
            case RmkKeyActionKind.TapHold: WriteAction(o, a.Action ?? RmkAction.None); WriteAction(o, a.Hold ?? RmkAction.None); Varint(o, a.Profile); break;
            case RmkKeyActionKind.Morse: o.Add(a.MorseIndex); break;
        }
    }

    private static void WriteAction(List<byte> o, RmkAction a)
    {
        Varint(o, (uint)a.Kind);
        switch (a.Kind)
        {
            case RmkActionKind.Key: WriteKey(o, a.Key); break;
            case RmkActionKind.Modifier: case RmkActionKind.OneShotModifier: o.Add(a.Mods); break;
            case RmkActionKind.KeyWithModifier: WriteHid(o, a.Hid); o.Add(a.Mods); break;
            case RmkActionKind.LayerOnWithModifier: o.Add(a.Number); o.Add(a.Mods); break;
            case RmkActionKind.OneShotKey: WriteHid(o, a.Hid); break;
            case RmkActionKind.Light: case RmkActionKind.KeyboardControl: case RmkActionKind.Special: Varint(o, (uint)a.Index); break;
            case RmkActionKind.No: case RmkActionKind.TriLayerLower: case RmkActionKind.TriLayerUpper: break;
            default: o.Add(a.Number); break;   // the layer actions, macro and user
        }
    }

    private static void WriteHid(List<byte> o, byte value)
    {
        if (!HidIndex.TryGetValue(value, out var index)) throw new ArgumentException($"HID usage 0x{value:X2} has no RMK key.");
        Varint(o, (uint)index);
    }

    private static void WriteKey(List<byte> o, RmkKey key)
    {
        Varint(o, (uint)key.Kind);
        switch (key.Kind)
        {
            case RmkKeyKind.Hid: WriteHid(o, (byte)key.Value); break;
            case RmkKeyKind.Consumer:
                if (!ConsumerIndex.TryGetValue(key.Value, out var c)) throw new ArgumentException($"Consumer usage 0x{key.Value:X} has no RMK key.");
                Varint(o, (uint)c);
                break;
            default:
                if (key.Value > 255 || !SystemIndex.TryGetValue((byte)key.Value, out var s)) throw new ArgumentException($"System control 0x{key.Value:X} has no RMK key.");
                Varint(o, (uint)s);
                break;
        }
    }
}
