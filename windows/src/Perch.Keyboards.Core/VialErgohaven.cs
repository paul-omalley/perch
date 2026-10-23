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

/// <summary>A key position the firmware holds a native (RMK) action for, with the payload it reported (a postcard-encoded RMK key action, not interpreted).</summary>
public sealed record ErgohavenNativeAction(int Layer, int Row, int Col, byte[] Payload);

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

    /// <summary>The native action at one position: <c>08 E8 03 01 layer row col</c>.</summary>
    public static byte[] RequestKeyAction(int layer, int row, int col) => Via.Pad(Via.Command.CustomGet, Namespace, SubKeyActionGet, 1, (byte)layer, (byte)row, (byte)col);

    /// <summary>The next native action at or after a flat index: <c>08 E8 04 &lt;cursor u16&gt;</c>.</summary>
    public static byte[] RequestKeyActionScan(int cursor) => Via.Pad(Via.Command.CustomGet, Namespace, SubKeyActionScan, (byte)cursor, (byte)(cursor >> 8));

    /// <summary>One scan reply: status in byte 4 (0 ok, 1 end of scan), the flat index u16 in bytes 5 and 6, the payload length in byte 7 and the payload from byte 8.</summary>
    public static (bool End, int FlatIndex, byte[] Payload)? ParseScan(byte[]? reply)
    {
        if (!Is(reply, SubKeyActionScan) || reply!.Length < 8) return null;
        if (reply[4] == 1) return (true, 0, Array.Empty<byte>());
        if (reply[4] != 0) return null;
        var length = reply[7];
        if (length > reply.Length - 8) return null;
        return (false, reply[5] | reply[6] << 8, reply.AsSpan(8, length).ToArray());
    }

    /// <summary>A get reply: status in byte 4, the payload length in byte 5, the payload from byte 6. Null if the status is not ok.</summary>
    public static byte[]? ParseKeyAction(byte[]? reply)
    {
        if (!Is(reply, SubKeyActionGet) || reply!.Length < 6 || reply[4] != 0) return null;
        var length = reply[5];
        return length > reply.Length - 6 ? null : reply.AsSpan(6, length).ToArray();
    }

    public static (int Layer, int Row, int Col) Position(int flatIndex, int rows, int cols) =>
        (flatIndex / (rows * cols), flatIndex / cols % rows, flatIndex % cols);

    /// <summary>What a key cap and the inspector say for a native action: the payload is RMK's own encoding, so only its presence and size are named.</summary>
    public static string Describe(byte[] payload) => $"RMK native action ({payload.Length} byte{(payload.Length == 1 ? "" : "s")}: {Convert.ToHexString(payload)})";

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
