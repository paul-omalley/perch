namespace Perch.Keyboards.Core;

[Flags]
public enum ErgohavenCapabilities : ushort
{
    None = 0,
    KeyActions = 0x0001,
    UniversalSymbols = 0x0002,
    RussianLetters = 0x0004,
    ComboOutput = 0x0008,
    Morse = 0x0010,
    ComboLayers = 0x0020,
    VialMacroExtension = 0x0040,
    RepeatKey = 0x0080,
}

/// <summary>The battery of each half. A half that is not present (or not reporting) has a null level.</summary>
public sealed record ErgohavenBattery(int Version, int Flags, int? LeftPercent, int? RightPercent);

/// <summary>A key position the firmware holds a native (RMK) action for, with the payload it reported (a postcard-encoded RMK key action; <see cref="RmkCodec"/> reads it).</summary>
public sealed record ErgohavenNativeAction(int Layer, int Row, int Col, byte[] Payload);

/// <summary>A dynamic native action: a combo's output (Field 0) or one action of a morse entry (Field 0 tap, 1 hold, 2 double tap, 3 tap then hold), with the bytes the firmware reported.</summary>
public sealed record ErgohavenDynamicAction(bool IsCombo, int Index, int Field, byte[] Payload);

/// <summary>
/// The Ergohaven (RMK) extras that ride on VIA's custom-get command <c>08 E8 &lt;sub&gt;</c>. All reads. Capability bits and the native key action framing are
/// confirmed against the published Entropy protocol notes (wire bytes only). The battery reply layout (version, flags, then a percent per half present) is
/// worked out from one real reply, <c>08 E8 01 01 03 55 2F</c> (85 and 47 percent), and is not confirmed by a source.
/// </summary>
public static class VialErgohaven
{
    public const byte Namespace = 0xE8;
    public const byte SubBattery = 0x01, SubCapabilities = 0x02, SubKeyActionGet = 0x03, SubKeyActionScan = 0x04;

    public static byte[] RequestBattery() => Via.Pad(Via.Command.CustomGet, Namespace, SubBattery);
    public static byte[] RequestCapabilities() => Via.Pad(Via.Command.CustomGet, Namespace, SubCapabilities);

    private static bool Is(byte[]? r, byte sub) => r != null && r.Length >= 4 && r[0] == Via.Command.CustomGet && r[1] == Namespace && r[2] == sub;

    /// <summary>A native reply: the firmware answers a set with either command byte (07 echoed, or 08), so both are taken.</summary>
    private static bool IsNative(byte[]? r, byte sub) => r != null && r.Length >= 4 && r[0] is Via.Command.CustomGet or Via.Command.CustomSet && r[1] == Namespace && r[2] == sub;

    /// <summary>Battery: byte 3 is the version (1), byte 4 a flag bit per half (bit 0 left, bit 1 right), then a percent for each half that is present, left first.</summary>
    public static ErgohavenBattery? ParseBattery(byte[]? reply)
    {
        if (!Is(reply, SubBattery) || reply!.Length < 5 || reply[3] != 1) return null;
        var flags = reply[4];
        var at = 5;
        int? Level(int bit)
        {
            if ((flags & bit) == 0) return null;
            if (at >= reply.Length) return null;
            var v = reply[at++];
            return v <= 100 ? v : null;
        }
        var left = Level(1);
        var right = Level(2);
        return new ErgohavenBattery(reply[3], flags, left, right);
    }

    /// <summary>Capabilities: byte 3 is the version (1), bytes 4 and 5 a little-endian flags word.</summary>
    public static ErgohavenCapabilities? ParseCapabilities(byte[]? reply)
    {
        if (!Is(reply, SubCapabilities) || reply!.Length < 6 || reply[3] != 1) return null;
        return (ErgohavenCapabilities)(reply[4] | reply[5] << 8);
    }

    // ---- native key actions: the frames (confirmed against Entropy's published protocol, wire facts only)

    public const byte SubDynamicGet = 0x05, SubDynamicScan = 0x06, SubComboLayer = 0x07;
    /// <summary>The protocol version every native frame carries in its byte 3.</summary>
    public const byte NativeVersion = 1;
    /// <summary>A set carries its payload from byte 8 of a 32-byte frame, so a native action fits only if its encoding is at most 24 bytes.</summary>
    public const int MaxPayload = 24;
    /// <summary>Which dynamic native action a frame is about: a combo's output (field 0), or one of a morse entry's four actions (field 0 tap, 1 hold, 2 double tap, 3 tap then hold).</summary>
    public const byte KindComboOutput = 0, KindMorse = 1;
    public const int MorseTap = 0, MorseHold = 1, MorseDoubleTap = 2, MorseTapHold = 3;

    /// <summary>The status byte of a native reply (byte 4).</summary>
    public enum NativeStatus : byte { Ok = 0, End = 1, UnsupportedVersion = 2, InvalidPosition = 3, InvalidPayload = 4 }

    public static string StatusText(int status) => status switch
    {
        0 => "ok",
        1 => "nothing more",
        2 => "the firmware does not speak this version of the native key action protocol",
        3 => "the firmware does not know that key position",
        4 => "the firmware did not accept that action",
        _ => $"the firmware answered with status {status}",
    };

    /// <summary>The native action at one position: <c>08 E8 03 01 layer row col</c>.</summary>
    public static byte[] RequestKeyAction(int layer, int row, int col) => Via.Pad(Via.Command.CustomGet, Namespace, SubKeyActionGet, NativeVersion, (byte)layer, (byte)row, (byte)col);

    /// <summary>
    /// The next native action at or after a flat index: <c>08 E8 04 01 &lt;cursor u16 LE&gt;</c>. The version byte sits in byte 3 and the cursor in bytes 4 and 5, as
    /// Entropy sends it (an earlier Perch put the cursor in byte 3, which a firmware that wants the version there cannot read).
    /// </summary>
    public static byte[] RequestKeyActionScan(int cursor) => Via.Pad(Via.Command.CustomGet, Namespace, SubKeyActionScan, NativeVersion, (byte)cursor, (byte)(cursor >> 8));

    /// <summary>WRITE. Set the native action at one position: <c>07 E8 03 01 layer row col len payload</c>, the payload being the postcard bytes from byte 8.</summary>
    public static byte[] RequestSetKeyAction(int layer, int row, int col, byte[] payload)
    {
        if (payload.Length == 0 || payload.Length > MaxPayload) throw new ArgumentException($"A native action must be 1 to {MaxPayload} bytes.");
        return Via.Pad(new byte[] { Via.Command.CustomSet, Namespace, SubKeyActionGet, NativeVersion, (byte)layer, (byte)row, (byte)col, (byte)payload.Length }.Concat(payload).ToArray());
    }

    /// <summary>The status of a set (or any native reply): byte 4, or null if the reply is not a native reply of that sub-command and version.</summary>
    public static NativeStatus? ParseStatus(byte[]? reply, byte sub)
    {
        if (!IsNative(reply, sub) || reply!.Length < 5 || reply[3] != NativeVersion) return null;
        return (NativeStatus)reply[4];
    }

    /// <summary>
    /// One scan reply: status in byte 4 (0 ok, 1 end of scan), the flat index u16 in bytes 5 and 6, the payload length in byte 7 and the payload from byte 8. A reply
    /// whose index is below the <paramref name="cursor"/> that was asked for is not the answer to that question (a late reply to an earlier one): null.
    /// </summary>
    public static (bool End, int FlatIndex, byte[] Payload)? ParseScan(byte[]? reply, int cursor = -1, byte sub = SubKeyActionScan)
    {
        if (!Is(reply, sub) || reply!.Length < 8 || reply[3] != NativeVersion) return null;
        if (reply[4] == (byte)NativeStatus.End) return (true, 0, Array.Empty<byte>());
        if (reply[4] != 0) return null;
        var length = reply[7];
        if (length == 0 || length > reply.Length - 8) return null;
        var index = reply[5] | reply[6] << 8;
        if (cursor >= 0 && index < cursor) return null;
        return (false, index, reply.AsSpan(8, length).ToArray());
    }

    /// <summary>A get reply: status in byte 4, the payload length in byte 5, the payload from byte 6. Null if the status is not ok.</summary>
    public static byte[]? ParseKeyAction(byte[]? reply) => ParseGet(reply, SubKeyActionGet);

    /// <summary>A get reply of a key action or a dynamic action: status byte 4 (0 ok), length byte 5, payload from byte 6.</summary>
    public static byte[]? ParseGet(byte[]? reply, byte sub)
    {
        if (!Is(reply, sub) || reply!.Length < 6 || reply[3] != NativeVersion || reply[4] != 0) return null;
        var length = reply[5];
        return length == 0 || length > reply.Length - 6 ? null : reply.AsSpan(6, length).ToArray();
    }

    /// <summary>The status of a get reply (byte 4), for saying why it was refused; null if it is not a reply of that sub-command.</summary>
    public static NativeStatus? GetStatus(byte[]? reply, byte sub) => ParseStatus(reply, sub);

    // ---- dynamic native actions: combo outputs and morse (tap dance) actions

    /// <summary>One dynamic native action: <c>08 E8 05 01 kind index field</c> (kind 0 combo output with field 0; kind 1 morse entry with field 0 to 3).</summary>
    public static byte[] RequestDynamicAction(int kind, int index, int field) => Via.Pad(Via.Command.CustomGet, Namespace, SubDynamicGet, NativeVersion, (byte)kind, (byte)index, (byte)field);

    /// <summary>WRITE. Set one dynamic native action: <c>07 E8 05 01 kind index field len payload</c>.</summary>
    public static byte[] RequestSetDynamicAction(int kind, int index, int field, byte[] payload)
    {
        if (payload.Length == 0 || payload.Length > MaxPayload) throw new ArgumentException($"A native action must be 1 to {MaxPayload} bytes.");
        return Via.Pad(new byte[] { Via.Command.CustomSet, Namespace, SubDynamicGet, NativeVersion, (byte)kind, (byte)index, (byte)field, (byte)payload.Length }.Concat(payload).ToArray());
    }

    /// <summary>The next dynamic native action at or after a flat index: <c>08 E8 06 01 &lt;cursor u16 LE&gt;</c>. Flat indexes below the combo count are combo outputs; after that, four to a morse entry.</summary>
    public static byte[] RequestDynamicScan(int cursor) => Via.Pad(Via.Command.CustomGet, Namespace, SubDynamicScan, NativeVersion, (byte)cursor, (byte)(cursor >> 8));

    /// <summary>Where a dynamic flat index points: a combo's output, or one field of a morse entry.</summary>
    public static (bool IsCombo, int Index, int Field) DynamicPosition(int flatIndex, int comboCount) =>
        flatIndex < comboCount ? (true, flatIndex, 0) : (false, (flatIndex - comboCount) / 4, (flatIndex - comboCount) % 4);

    public static int DynamicFlatIndex(bool isCombo, int index, int field, int comboCount) => isCombo ? index : comboCount + index * 4 + field;

    // ---- combo layers

    /// <summary>The layer a combo is limited to: <c>08 E8 07 01 index</c>.</summary>
    public static byte[] RequestComboLayer(int index) => Via.Pad(Via.Command.CustomGet, Namespace, SubComboLayer, NativeVersion, (byte)index);

    /// <summary>WRITE. <c>07 E8 07 01 index marker layer</c>: marker 1 limits the combo to the layer, 0 lets it work on every layer.</summary>
    public static byte[] RequestSetComboLayer(int index, int? layer) => Via.Pad(Via.Command.CustomSet, Namespace, SubComboLayer, NativeVersion, (byte)index, (byte)(layer.HasValue ? 1 : 0), (byte)(layer ?? 0));

    /// <summary>A combo layer reply: status byte 4, marker byte 5 (0 none, 1 limited), layer byte 6, and the combo index repeated in byte 7. Ok is false for any other status, marker or a different index.</summary>
    public static (bool Ok, int? Layer) ParseComboLayer(byte[]? reply, int index)
    {
        if (!IsNative(reply, SubComboLayer) || reply!.Length < 8 || reply[3] != NativeVersion || reply[4] != 0 || reply[7] != index) return (false, null);
        return reply[5] switch { 0 => (true, null), 1 => (true, reply[6]), _ => (false, null) };
    }

    public static int FlatIndex(int layer, int row, int col, int rows, int cols) => layer * rows * cols + row * cols + col;

    public static (int Layer, int Row, int Col) Position(int flatIndex, int rows, int cols) =>
        (flatIndex / (rows * cols), flatIndex / cols % rows, flatIndex % cols);

    /// <summary>What the inspector says for a native action: its name if Perch can read the bytes, else its size and bytes.</summary>
    public static string Describe(byte[] payload) => RmkLabels.NameFor(payload);

    public static string CapabilityText(ErgohavenCapabilities c)
    {
        var names = new List<string>();
        if (c.HasFlag(ErgohavenCapabilities.KeyActions)) names.Add("native key actions");
        if (c.HasFlag(ErgohavenCapabilities.UniversalSymbols)) names.Add("Universal Symbols");
        if (c.HasFlag(ErgohavenCapabilities.RussianLetters)) names.Add("Russian letters");
        if (c.HasFlag(ErgohavenCapabilities.ComboOutput)) names.Add("combo output");
        if (c.HasFlag(ErgohavenCapabilities.Morse)) names.Add("morse");
        if (c.HasFlag(ErgohavenCapabilities.ComboLayers)) names.Add("combo layers");
        if (c.HasFlag(ErgohavenCapabilities.VialMacroExtension)) names.Add("Vial macro extension");
        if (c.HasFlag(ErgohavenCapabilities.RepeatKey)) names.Add("repeat key");
        return names.Count == 0 ? "none" : string.Join(", ", names);
    }
}
