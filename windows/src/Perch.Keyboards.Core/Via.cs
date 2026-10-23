namespace Perch.Keyboards.Core;

/// <summary>
/// VIA's raw-HID protocol (QMK firmware, usage page 0xFF60, usage 0x61): every request and reply is one 32-byte packet whose
/// first byte is the command. A port of the Mac app's VIAProtocol.swift, worked out against a QK Alice Duo (protocol version 12).
/// Packets here are the 32 bytes of the protocol; the Windows report id (0) is added and removed by <see cref="ViaFraming"/>.
/// </summary>
public static class Via
{
    public const int UsagePage = 0xFF60;
    public const int Usage = 0x61;
    public const int PacketSize = 32;
    /// <summary>A buffer read or write carries at most this many data bytes (32 less command, offset and size).</summary>
    public const int MaxChunk = 28;

    public static class Command
    {
        public const byte ProtocolVersion = 0x01;
        public const byte GetKeyboardValue = 0x02;
        public const byte SetKeyboardValue = 0x03;
        public const byte GetKeycode = 0x04;
        public const byte SetKeycode = 0x05;
        public const byte CustomSet = 0x07;
        public const byte CustomGet = 0x08;
        public const byte CustomSave = 0x09;
        public const byte MacroCount = 0x0C;
        public const byte MacroBufferSize = 0x0D;
        public const byte MacroGetBuffer = 0x0E;
        public const byte MacroSetBuffer = 0x0F;
        public const byte LayerCount = 0x11;
        public const byte GetBuffer = 0x12;
        public const byte SetBuffer = 0x13;
        public const byte GetEncoder = 0x14;
        public const byte SetEncoder = 0x15;
        /// <summary>What the firmware answers when it does not know the command it was sent.</summary>
        public const byte Unhandled = 0xFF;
    }

    public static class KeyboardValue
    {
        public const byte Uptime = 0x01;
        public const byte LayoutOptions = 0x02;
        public const byte FirmwareVersion = 0x04;
    }

    public static byte[] Pad(params byte[] bytes)
    {
        if (bytes.Length > PacketSize) throw new ArgumentException("A VIA packet is at most 32 bytes.");
        var packet = new byte[PacketSize];
        Array.Copy(bytes, packet, bytes.Length);
        return packet;
    }

    private static byte[] Pad(IEnumerable<byte> bytes) => Pad(bytes.ToArray());

    // ---- requests

    public static byte[] RequestProtocolVersion() => Pad(Command.ProtocolVersion);
    public static byte[] RequestLayerCount() => Pad(Command.LayerCount);
    public static byte[] RequestLayoutOptions() => Pad(Command.GetKeyboardValue, KeyboardValue.LayoutOptions);
    public static byte[] RequestMacroCount() => Pad(Command.MacroCount);
    public static byte[] RequestMacroBufferSize() => Pad(Command.MacroBufferSize);

    /// <summary>Read <paramref name="size"/> bytes (at most 28) of the keymap buffer at <paramref name="offset"/>.</summary>
    public static byte[] RequestKeymapBuffer(int offset, int size) => Pad(Command.GetBuffer, (byte)(offset >> 8), (byte)(offset & 0xFF), (byte)size);

    public static byte[] RequestMacroBuffer(int offset, int size) => Pad(Command.MacroGetBuffer, (byte)(offset >> 8), (byte)(offset & 0xFF), (byte)size);

    public static byte[] WriteMacroBuffer(int offset, byte[] data) =>
        Pad(new byte[] { Command.MacroSetBuffer, (byte)(offset >> 8), (byte)(offset & 0xFF), (byte)data.Length }.Concat(data));

    /// <summary>Read one key's code.</summary>
    public static byte[] RequestKeycode(int layer, int row, int col) => Pad(Command.GetKeycode, (byte)layer, (byte)row, (byte)col);

    /// <summary>Set one key's code.</summary>
    public static byte[] SetKeycode(int layer, int row, int col, ushort code) =>
        Pad(Command.SetKeycode, (byte)layer, (byte)row, (byte)col, (byte)(code >> 8), (byte)(code & 0xFF));

    /// <summary>What one turn of a knob does on a layer. The reply repeats the request, then the 16-bit keycode.</summary>
    public static byte[] RequestEncoder(int layer, int index, bool clockwise) => Pad(Command.GetEncoder, (byte)layer, (byte)index, (byte)(clockwise ? 1 : 0));

    public static byte[] SetEncoder(int layer, int index, bool clockwise, ushort code) =>
        Pad(Command.SetEncoder, (byte)layer, (byte)index, (byte)(clockwise ? 1 : 0), (byte)(code >> 8), (byte)(code & 0xFF));

    public static byte[] SetLayoutOptions(uint value) =>
        Pad(Command.SetKeyboardValue, KeyboardValue.LayoutOptions, (byte)(value >> 24), (byte)((value >> 16) & 0xFF), (byte)((value >> 8) & 0xFF), (byte)(value & 0xFF));

    public static byte[] RequestCustomValue(byte channel, byte id, byte value) => Pad(Command.CustomGet, channel, id, value);

    /// <summary>Read a menu control: command, channel and the control's value ids. The reply repeats them, then the value.</summary>
    public static byte[] RequestMenuValue(ViaMenuAddress address) => Pad(new byte[] { Command.CustomGet, address.Channel }.Concat(address.Ids));

    /// <summary>Write a menu control's value.</summary>
    public static byte[] SetMenuValue(ViaMenuAddress address, byte[] data) =>
        Pad(new byte[] { Command.CustomSet, address.Channel }.Concat(address.Ids).Concat(data));

    public static byte[] SaveCustomChannel(byte channel) => Pad(Command.CustomSave, channel);

    // ---- replies

    /// <summary>
    /// How many leading bytes of a request the firmware repeats unchanged in its reply (the command byte, then whatever says which thing the reply is about:
    /// the key's layer, row and column, the buffer offset and size, the knob and direction, the channel and value id). A reply is only taken as the answer to a
    /// request if these match, so a late reply to an earlier request, or traffic from another program sharing the channel, is never mistaken for it.
    /// </summary>
    public static int EchoLength(byte command) => command switch
    {
        Command.GetKeyboardValue or Command.SetKeyboardValue => 2,
        Command.GetKeycode => 4,
        Command.SetKeycode => 6,
        Command.CustomGet or Command.CustomSet => 3,
        Command.CustomSave => 2,
        Command.MacroGetBuffer or Command.MacroSetBuffer or Command.GetBuffer or Command.SetBuffer => 4,
        Command.GetEncoder => 4,
        Command.SetEncoder => 6,
        0xA7 => 2,          // Keychron's "misc" command: the sub-command follows
        _ => 1,
    };

    /// <summary>
    /// A reply to this request: the command byte (or the firmware saying it does not know the command) and the bytes that say what it is about, repeated as sent.
    /// </summary>
    public static bool IsReply(byte[] reply, byte[] request)
    {
        if (reply.Length < 1 || request.Length < 1) return false;
        // Vial's replies (FE ...) are raw data that do not repeat the command, so there is nothing to match; the transport has thrown away anything stale.
        if (request[0] == Vial.Prefix) return true;
        if (reply[0] != request[0] && reply[0] != Command.Unhandled) return false;
        var echoed = EchoLength(request[0]);
        if (reply.Length < echoed || request.Length < echoed) return false;
        for (var i = 1; i < echoed; i++) if (reply[i] != request[i]) return false;
        return true;
    }

    /// <summary>The firmware did not understand the command.</summary>
    public static bool IsUnhandled(byte[] reply) => reply.Length >= 1 && reply[0] == Command.Unhandled;

    public static int? ProtocolVersion(byte[] reply) =>
        reply.Length >= 3 && reply[0] == Command.ProtocolVersion ? reply[1] << 8 | reply[2] : null;

    public static int? LayerCount(byte[] reply) => reply.Length >= 2 && reply[0] == Command.LayerCount ? reply[1] : null;

    public static int? MacroCount(byte[] reply) => reply.Length >= 2 && reply[0] == Command.MacroCount ? reply[1] : null;

    public static int? MacroBufferSize(byte[] reply) =>
        reply.Length >= 3 && reply[0] == Command.MacroBufferSize ? reply[1] << 8 | reply[2] : null;

    /// <summary>The data of a buffer read reply (after command, offset and size). Null unless the reply repeats the offset and size that were asked for.</summary>
    public static byte[]? BufferData(byte[] reply, int offset, int size)
    {
        if (size < 0 || size > MaxChunk || reply.Length < 4 + size) return null;
        if (reply[1] != (byte)(offset >> 8) || reply[2] != (byte)(offset & 0xFF) || reply[3] != size) return null;
        return reply.AsSpan(4, size).ToArray();
    }

    /// <summary>The layout options value (four big-endian bytes after command and id).</summary>
    public static uint? LayoutOptions(byte[] reply)
    {
        if (reply.Length < 6 || reply[0] != Command.GetKeyboardValue || reply[1] != KeyboardValue.LayoutOptions) return null;
        return (uint)reply[2] << 24 | (uint)reply[3] << 16 | (uint)reply[4] << 8 | reply[5];
    }

    /// <summary>One key's code from a read reply that repeats layer, row and column first.</summary>
    public static ushort? Keycode(byte[] reply, int layer, int row, int col)
    {
        if (reply.Length < 6 || reply[0] != Command.GetKeycode || reply[1] != layer || reply[2] != row || reply[3] != col) return null;
        return (ushort)(reply[4] << 8 | reply[5]);
    }

    /// <summary>A knob turn's code from a read reply. Null unless the reply repeats the layer, knob and direction that were asked for.</summary>
    public static ushort? EncoderCode(byte[] reply, int layer, int index, bool clockwise)
    {
        if (reply.Length < 6 || reply[0] != Command.GetEncoder || reply[1] != layer || reply[2] != index || reply[3] != (clockwise ? 1 : 0)) return null;
        return (ushort)(reply[4] << 8 | reply[5]);
    }

    /// <summary>The value bytes of a menu read: what follows the command, channel and ids the reply echoes.</summary>
    public static byte[]? MenuValueBytes(byte[] reply, ViaMenuAddress address, int size)
    {
        var header = 2 + address.Ids.Length;
        if (size <= 0 || reply.Length < header + size || reply[0] != Command.CustomGet || reply[1] != address.Channel) return null;
        for (var i = 0; i < address.Ids.Length; i++) if (reply[2 + i] != address.Ids[i]) return null;
        return reply.AsSpan(header, size).ToArray();
    }

    /// <summary>A write was acknowledged: the firmware repeats a set command's bytes back (checked up to <paramref name="echoed"/> bytes).</summary>
    public static bool Echoes(byte[] reply, byte[] request, int echoed)
    {
        if (reply.Length < echoed || request.Length < echoed) return false;
        for (var i = 0; i < echoed; i++) if (reply[i] != request[i]) return false;
        return true;
    }

    /// <summary>Chunks (offset, size) covering <paramref name="total"/> bytes, at most 28 each.</summary>
    public static List<(int Offset, int Size)> Chunks(int total, int size = MaxChunk)
    {
        var list = new List<(int, int)>();
        for (var o = 0; o < total; o += size) list.Add((o, Math.Min(size, total - o)));
        return list;
    }
}

/// <summary>Turns VIA's 32-byte packets into Windows HID reports and back.</summary>
public static class ViaFraming
{
    /// <summary>
    /// The output report for a packet: Windows wants the report id first (0 for a device that does not number its reports) and the
    /// whole report length the device declared (33 for VIA's 32-byte channel). Null if the packet cannot fit.
    /// </summary>
    public static byte[]? ToOutputReport(byte[] packet, int outputLength)
    {
        if (packet.Length != Via.PacketSize) return null;
        var length = outputLength > 0 ? outputLength : Via.PacketSize + 1;
        if (length < Via.PacketSize + 1) return null;      // the channel has no room for the report id, which is not how VIA's channel is declared
        var report = new byte[length];
        Array.Copy(packet, 0, report, 1, packet.Length);   // report[0] is the report id: 0
        return report;
    }

    /// <summary>The 32-byte packet inside an input report (the leading report id byte is dropped). Null if the report is too short.</summary>
    public static byte[]? FromInputReport(byte[] report)
    {
        if (report.Length == Via.PacketSize + 1 && report[0] == 0) return report.AsSpan(1, Via.PacketSize).ToArray();
        if (report.Length == Via.PacketSize) return (byte[])report.Clone();
        if (report.Length > Via.PacketSize + 1 && report[0] == 0) return report.AsSpan(1, Via.PacketSize).ToArray();
        return null;
    }
}

/// <summary>A keymap as stored on the keyboard: layers x rows x cols 16-bit keycodes, big-endian, row-major per layer.</summary>
public sealed class ViaKeymap : IEquatable<ViaKeymap>
{
    public int Layers { get; }
    public int Rows { get; }
    public int Cols { get; }
    public ushort[] Codes { get; }

    public ViaKeymap(int layers, int rows, int cols, ushort[]? codes = null)
    {
        Layers = layers; Rows = rows; Cols = cols;
        var count = layers * rows * cols;
        if (codes != null && codes.Length != count) throw new ArgumentException("The number of codes does not match the layers, rows and columns.");
        Codes = codes != null ? (ushort[])codes.Clone() : new ushort[count];
    }

    public int ByteCount => Layers * Rows * Cols * 2;

    /// <summary>A keymap from the bytes the keyboard sent. Null if there are too few.</summary>
    public static ViaKeymap? FromBytes(int layers, int rows, int cols, byte[] bytes)
    {
        var count = layers * rows * cols;
        if (bytes.Length < count * 2) return null;
        var codes = new ushort[count];
        for (var i = 0; i < count; i++) codes[i] = (ushort)(bytes[i * 2] << 8 | bytes[i * 2 + 1]);
        return new ViaKeymap(layers, rows, cols, codes);
    }

    public byte[] ToBytes()
    {
        var bytes = new byte[Codes.Length * 2];
        for (var i = 0; i < Codes.Length; i++) { bytes[i * 2] = (byte)(Codes[i] >> 8); bytes[i * 2 + 1] = (byte)(Codes[i] & 0xFF); }
        return bytes;
    }

    private int? Index(int layer, int row, int col) =>
        layer >= 0 && layer < Layers && row >= 0 && row < Rows && col >= 0 && col < Cols ? (layer * Rows + row) * Cols + col : null;

    public bool Contains(int layer, int row, int col) => Index(layer, row, col) != null;

    public ushort? Code(int layer, int row, int col) => Index(layer, row, col) is int i ? Codes[i] : null;

    public void Set(ushort code, int layer, int row, int col)
    {
        if (Index(layer, row, col) is int i) Codes[i] = code;
    }

    public ViaKeymap Clone() => new(Layers, Rows, Cols, Codes);

    /// <summary>The positions whose codes differ from <paramref name="other"/>, for writing only what changed.</summary>
    public List<(int Layer, int Row, int Col, ushort Code)> Differences(ViaKeymap other)
    {
        var list = new List<(int, int, int, ushort)>();
        if (other.Layers != Layers || other.Rows != Rows || other.Cols != Cols) return list;
        for (var l = 0; l < Layers; l++)
            for (var r = 0; r < Rows; r++)
                for (var c = 0; c < Cols; c++)
                {
                    var i = (l * Rows + r) * Cols + c;
                    if (Codes[i] != other.Codes[i]) list.Add((l, r, c, Codes[i]));
                }
        return list;
    }

    public bool Equals(ViaKeymap? other) =>
        other != null && Layers == other.Layers && Rows == other.Rows && Cols == other.Cols && Codes.AsSpan().SequenceEqual(other.Codes);

    public override bool Equals(object? obj) => Equals(obj as ViaKeymap);
    public override int GetHashCode() => HashCode.Combine(Layers, Rows, Cols, Codes.Length);
    public override string ToString() => $"keymap {Layers} layers of {Rows}x{Cols}";
}
