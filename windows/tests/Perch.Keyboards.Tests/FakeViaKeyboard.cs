using Perch.Keyboards.Core;

namespace Perch.Keyboards.Tests;

/// <summary>A simulated VIA keyboard (QMK firmware's side of the protocol), with ways to make it misbehave.</summary>
public sealed class FakeViaKeyboard : IViaTransport
{
    public int Protocol { get; set; } = 12;
    public int Layers { get; }
    public int Rows { get; }
    public int Cols { get; }
    public byte[] Keymap { get; }
    public int MacroCount { get; set; } = 16;
    public byte[] MacroBuffer { get; }
    public uint LayoutOptions { get; set; }
    public Dictionary<(int Layer, int Index, int Cw), ushort> Knobs { get; } = new();
    public Dictionary<string, byte[]> Custom { get; } = new();
    public List<byte> SavedChannels { get; } = new();

    /// <summary>Every packet sent, in order.</summary>
    public List<byte[]> Sent { get; } = new();
    /// <summary>Packets that changed something (set commands).</summary>
    public IEnumerable<byte[]> Writes => Sent.Where(p => p[0] is 0x03 or 0x05 or 0x07 or 0x09 or 0x0F or 0x13 or 0x15 or 0x10);

    public int DropNext { get; set; }
    public bool DropEverything { get; set; }
    /// <summary>Stop answering after this many macro-buffer write chunks.</summary>
    public int? GoSilentAfterMacroChunks { get; set; }
    /// <summary>Store something else than what a keycode write asks for.</summary>
    public bool CorruptKeycodeWrites { get; set; }
    /// <summary>Store the macro writes wrongly (flip a bit).</summary>
    public bool CorruptMacroWrites { get; set; }
    public bool SupportsGetKeycode { get; set; } = true;
    /// <summary>Commands this keyboard never answers.</summary>
    public HashSet<byte> Silent { get; } = new();
    /// <summary>Answer the next request with the previous reply (a late reply to something already given up on), then carry on normally.</summary>
    public bool StaleOnce { get; set; }
    /// <summary>Give a different macro memory on the second read of its first chunk (something else changed it, or the reply was not ours).</summary>
    public bool CorruptSecondMacroRead { get; set; }
    public int DiscardCalls { get; private set; }
    private byte[]? lastReply;
    private int macroFirstChunkReads;
    private int macroChunksWritten;

    void IViaTransport.DiscardPending() => DiscardCalls++;

    public FakeViaKeyboard(int layers = 4, int rows = 5, int cols = 16, int macroBytes = 1207)
    {
        Layers = layers; Rows = rows; Cols = cols;
        Keymap = new byte[layers * rows * cols * 2];
        MacroBuffer = new byte[macroBytes];
        // A recognisable keymap: key i of layer l holds 0x0004 + (l * 7 + i) % 26, so a wrong read shows.
        for (var i = 0; i < layers * rows * cols; i++)
        {
            var code = (ushort)(0x0004 + (i * 7) % 26);
            Keymap[i * 2] = (byte)(code >> 8); Keymap[i * 2 + 1] = (byte)code;
        }
    }

    public ushort KeyCode(int layer, int row, int col) { var i = ((layer * Rows + row) * Cols + col) * 2; return (ushort)(Keymap[i] << 8 | Keymap[i + 1]); }
    public void SetKeyCode(int layer, int row, int col, ushort code) { var i = ((layer * Rows + row) * Cols + col) * 2; Keymap[i] = (byte)(code >> 8); Keymap[i + 1] = (byte)code; }

    public void SetMacros(IReadOnlyList<IReadOnlyList<MacroAction>> macros)
    {
        var bytes = ViaMacros.Buffer(macros, MacroBuffer.Length)!;
        Array.Copy(bytes, MacroBuffer, bytes.Length);
    }

    public byte[]? Transact(byte[] packet, int timeoutMs)
    {
        Sent.Add((byte[])packet.Clone());
        if (DropEverything) return null;
        if (DropNext > 0) { DropNext--; return null; }
        if (Silent.Contains(packet[0])) return null;
        if (StaleOnce && lastReply != null) { StaleOnce = false; return (byte[])lastReply.Clone(); }
        var result = Respond(packet);
        lastReply = result == null ? null : (byte[])result.Clone();
        return result;
    }

    private byte[]? Respond(byte[] packet)
    {
        var r = (byte[])packet.Clone();
        switch (packet[0])
        {
            case 0x01: r[1] = (byte)(Protocol >> 8); r[2] = (byte)Protocol; break;
            case 0x02:
                if (packet[1] == 0x02) { r[2] = (byte)(LayoutOptions >> 24); r[3] = (byte)(LayoutOptions >> 16); r[4] = (byte)(LayoutOptions >> 8); r[5] = (byte)LayoutOptions; }
                else if (packet[1] == 0x04) { r[2] = 0; r[3] = 0; r[4] = 0x01; r[5] = 0x05; }
                else r[0] = 0xFF;
                break;
            case 0x03: if (packet[1] == 0x02) LayoutOptions = (uint)packet[2] << 24 | (uint)packet[3] << 16 | (uint)packet[4] << 8 | packet[5]; else r[0] = 0xFF; break;
            case 0x04:
                if (!SupportsGetKeycode) { r[0] = 0xFF; break; }
                { var c = KeyCode(packet[1], packet[2], packet[3]); r[4] = (byte)(c >> 8); r[5] = (byte)c; }
                break;
            case 0x05:
            {
                var code = (ushort)(packet[4] << 8 | packet[5]);
                if (CorruptKeycodeWrites) code ^= 0x0100;
                SetKeyCode(packet[1], packet[2], packet[3], code);
                break;
            }
            case 0x08:
            {
                var key = packet[1] + ":" + packet[2];
                if (packet[1] == 66 && packet[2] == 100) { r[3] = 3; for (var i = 0; i < 3; i++) { r[4 + i * 4 + 2] = 0x01; r[4 + i * 4 + 3] = (byte)(0x05 + i); } break; }
                var value = Custom.GetValueOrDefault(key) ?? new byte[] { 0 };
                for (var i = 0; i < value.Length; i++) r[3 + i] = value[i];
                break;
            }
            case 0x07: { var key = packet[1] + ":" + packet[2]; var size = Custom.TryGetValue(key, out var existing) ? existing.Length : 1; Custom[key] = packet.AsSpan(3, size).ToArray(); break; }
            case 0x09: SavedChannels.Add(packet[1]); break;
            case 0x0C: r[1] = (byte)MacroCount; break;
            case 0x0D: r[1] = (byte)(MacroBuffer.Length >> 8); r[2] = (byte)MacroBuffer.Length; break;
            case 0x0E:
            {
                var o = packet[1] << 8 | packet[2]; var n = packet[3];
                for (var i = 0; i < n && o + i < MacroBuffer.Length; i++) r[4 + i] = MacroBuffer[o + i];
                if (o == 0 && ++macroFirstChunkReads == 2 && CorruptSecondMacroRead) r[4] ^= 0x20;
                break;
            }
            case 0x0F:
            {
                if (GoSilentAfterMacroChunks is int limit && macroChunksWritten >= limit) return null;
                macroChunksWritten++;
                var o = packet[1] << 8 | packet[2]; var n = packet[3];
                for (var i = 0; i < n && o + i < MacroBuffer.Length; i++) MacroBuffer[o + i] = packet[4 + i];
                if (CorruptMacroWrites && n > 0 && o + n - 1 < MacroBuffer.Length) MacroBuffer[o + n - 1] ^= 0x40;
                break;
            }
            case 0x11: r[1] = (byte)Layers; break;
            case 0x12: { var o = packet[1] << 8 | packet[2]; var n = packet[3]; for (var i = 0; i < n && o + i < Keymap.Length; i++) r[4 + i] = Keymap[o + i]; break; }
            case 0x14:
            {
                Knobs.TryGetValue((packet[1], packet[2], packet[3]), out var c);
                r[4] = (byte)(c >> 8); r[5] = (byte)c;
                break;
            }
            case 0x15: Knobs[(packet[1], packet[2], packet[3])] = (ushort)(packet[4] << 8 | packet[5]); break;
            default: r[0] = 0xFF; break;
        }
        return r;
    }
}

/// <summary>A keyboard whose keymap reads differently each time it is read (another program changing it, or answers that are not ours).</summary>
public sealed class StaleKeymapKeyboard : IViaTransport
{
    private readonly FakeViaKeyboard inner;
    private int keymapReads;
    public StaleKeymapKeyboard(FakeViaKeyboard inner) { this.inner = inner; }

    public byte[]? Transact(byte[] packet, int timeoutMs)
    {
        var r = inner.Transact(packet, timeoutMs);
        if (r != null && packet[0] == 0x12 && packet[1] == 0 && packet[2] == 0) { keymapReads++; if (keymapReads == 2) r[4] ^= 0x01; }
        return r;
    }
}
