namespace Perch.Keyboards.Core;

/// <summary>Sends one 32-byte VIA packet and returns the 32-byte packet that answers it, or null if nothing answered in time. Never throws for a silent keyboard.</summary>
public interface IViaTransport
{
    byte[]? Transact(byte[] packet, int timeoutMs);

    /// <summary>Forget any reports that arrived while nothing was waiting for them (a late reply to a request that timed out).</summary>
    void DiscardPending() { }
}

/// <summary>The keyboard could not be read, or answered with something that makes writing to it unsafe. The message is a plain sentence for the person.</summary>
public sealed class ViaProtocolException : Exception
{
    public ViaProtocolException(string message) : base(message) { }
}

public readonly record struct EncoderSlot(int Layer, int Index, bool Clockwise);

/// <summary>Everything read from one keyboard. Macro bytes live here only to be shown to the person editing them and to be written back to the keyboard.</summary>
public sealed class ViaDeviceState
{
    public int ProtocolVersion { get; init; }
    public int LayerCount { get; init; }
    public uint LayoutOptionsValue { get; init; }
    public required ViaKeymap Keymap { get; init; }
    public int MacroCount { get; init; }
    public int MacroBufferSize { get; init; }
    /// <summary>The macro memory as read twice with the same result (null if it could not be read reliably, in which case macros are never written).</summary>
    public byte[]? MacroBytes { get; set; }
    /// <summary>Why the macros were not read reliably, in a sentence.</summary>
    public string? MacroProblem { get; set; }
    /// <summary>Why the macros may be shown but not saved (a Vial keyboard of an old protocol), or null. Set by whoever knows the keyboard is Vial.</summary>
    public string? MacroEditBlock { get; set; }
    public Dictionary<EncoderSlot, ushort> Encoders { get; init; } = new();
    /// <summary>
    /// Why nothing may be written to this keyboard, if so: the definition did not match what the keyboard says about its keys, or an answer needed to be
    /// sure was missing. Reading still works; every write is refused with this sentence.
    /// </summary>
    public string? WriteBlockedReason { get; set; }
    private volatile string? lockedReason;
    /// <summary>
    /// Set while this is a Vial keyboard that is locked (and kept up to date by whoever reads its lock state). Writes are refused with this sentence, but nothing is
    /// wrong with the keyboard or its definition, so the pages show an Unlock prompt rather than the "cannot be changed" notice. Never set for a plain VIA keyboard.
    /// </summary>
    public string? LockedReason { get => lockedReason; set => lockedReason = value; }
    /// <summary>Why a write must be refused right now, for either reason: the keyboard was not confirmed (<see cref="WriteBlockedReason"/>) or it is locked (<see cref="LockedReason"/>).</summary>
    public string? WriteRefusal => WriteBlockedReason ?? LockedReason;

    public override string ToString() => $"VIA protocol {ProtocolVersion}, {LayerCount} layers, {MacroCount} macros";
}

/// <summary>The outcome of one write: did the keyboard take it, and was it read back to be sure. A write that cannot be read back is a failure.</summary>
public sealed record WriteResult(bool Ok, bool Verified, string? Message)
{
    public static WriteResult Success() => new(true, true, null);
    public static WriteResult Failure(string message) => new(false, false, message);
}

public sealed record MacroWriteResult(bool Ok, string? Message, bool RolledBack, byte[]? BufferNow);

/// <summary>
/// Talks VIA to one keyboard through an <see cref="IViaTransport"/>: reads everything, writes one thing at a time, checks lengths and echoes,
/// retries a silent request once and reads back what it wrote. All the sequencing a keyboard needs lives here, where it can be tested against a
/// simulated keyboard. Calls block, so the caller makes them from a worker, one at a time. Nothing in here logs; macro bytes never leave it except
/// to the keyboard and to the caller's own memory.
/// </summary>
public sealed class ViaSession
{
    private readonly IViaTransport transport;

    public int DefaultTimeoutMs { get; set; } = 700;

    public ViaSession(IViaTransport transport) { this.transport = transport; }

    // ---- transactions

    /// <summary>
    /// Send a request and return the reply that answers it: the command and what it is about must be repeated as sent, so a late reply to an earlier request
    /// or traffic from another program is never taken for it. A silent keyboard is asked once more, after anything stale has been thrown away. Null if it never answered.
    /// </summary>
    public byte[]? Send(byte[] request, int timeoutMs = 0, int retries = 1)
    {
        if (request.Length != Via.PacketSize) return null;
        var timeout = timeoutMs > 0 ? timeoutMs : DefaultTimeoutMs;
        for (var attempt = 0; attempt <= retries; attempt++)
        {
            byte[]? reply;
            try
            {
                if (attempt > 0) transport.DiscardPending();
                reply = transport.Transact(request, timeout);
            }
            catch (Exception) { reply = null; }
            if (reply == null || reply.Length < Via.PacketSize) continue;
            if (!Via.IsReply(reply, request)) continue;
            return reply;
        }
        return null;
    }

    /// <summary>A reply that is a real answer to the request: present, and not the firmware saying it does not know the command.</summary>
    private byte[]? Answer(byte[] request, int timeoutMs = 0, int retries = 1)
    {
        var reply = Send(request, timeoutMs, retries);
        return reply == null || Via.IsUnhandled(reply) ? null : reply;
    }

    /// <summary>Read <paramref name="total"/> bytes of a buffer in chunks. Null if any chunk did not come back as the chunk that was asked for.</summary>
    public byte[]? ReadBuffer(int total, Func<int, int, byte[]> request, Action<double>? progress = null)
    {
        if (total < 0 || total > 0xFFFF) return null;
        var output = new byte[total];
        var done = 0;
        foreach (var (offset, size) in Via.Chunks(total))
        {
            var reply = Answer(request(offset, size));
            var data = reply == null ? null : Via.BufferData(reply, offset, size);
            if (data == null) return null;
            Array.Copy(data, 0, output, offset, size);
            done += size;
            progress?.Invoke(total == 0 ? 1 : (double)done / total);
        }
        return output;
    }

    /// <summary>Write bytes into a buffer in chunks, starting at <paramref name="start"/>. False if any chunk was not acknowledged.</summary>
    public bool WriteBuffer(byte[] bytes, int start, Func<int, byte[], byte[]> request)
    {
        if (start < 0 || start + bytes.Length > 0xFFFF) return false;
        foreach (var (offset, size) in Via.Chunks(bytes.Length))
        {
            if (Answer(request(start + offset, bytes.AsSpan(offset, size).ToArray())) == null) return false;
        }
        return true;
    }

    /// <summary>Read a buffer twice and use it only if both reads agree: a reply that was somebody else's would not agree with itself a second time.</summary>
    private byte[]? ReadBufferTwice(int total, Func<int, int, byte[]> request, Action<double>? progress = null)
    {
        var first = ReadBuffer(total, request, p => progress?.Invoke(p / 2));
        if (first == null) return null;
        var second = ReadBuffer(total, request, p => progress?.Invoke(0.5 + p / 2));
        return second != null && second.AsSpan().SequenceEqual(first) ? first : null;
    }

    // ---- reading everything

    /// <summary>
    /// Read the keymap, layout options, knobs and macros. Nothing is written. Throws <see cref="ViaProtocolException"/> with a sentence for
    /// the person if the keyboard does not answer or says something that cannot be right. Where the keyboard's answers leave something unconfirmed (it did not
    /// report its layout option, or its keys do not look like the definition says), the state is returned with <see cref="ViaDeviceState.WriteBlockedReason"/>
    /// set, so it can be shown but not changed.
    /// </summary>
    public ViaDeviceState ReadState(int rows, int cols, int encoderCount, Action<double>? progress = null)
    {
        if (rows <= 0 || cols <= 0 || rows > ViaDefinition.MaxMatrixRows || cols > ViaDefinition.MaxMatrixCols)
            throw new ViaProtocolException("This keyboard's definition has a matrix size Perch cannot use.");
        var version = Send(Via.RequestProtocolVersion()) is { } v && !Via.IsUnhandled(v) ? Via.ProtocolVersion(v) : null;
        if (version == null)
            throw new ViaProtocolException("The keyboard did not answer. Is it plugged in by cable (not Bluetooth or the 2.4 GHz receiver)?");

        if (Answer(Via.RequestLayerCount()) is not { } lr || Via.LayerCount(lr) is not int layers)
            throw new ViaProtocolException("The keyboard did not say how many layers it has, so Perch will not guess. Unplug it, plug it back in and try again.");
        if (layers < 1 || layers > 32) throw new ViaProtocolException($"The keyboard says it has {layers} layers, which cannot be right, so Perch will not touch its keys.");

        string? blocked = null;
        uint optionValue = 0;
        if (Answer(Via.RequestLayoutOptions()) is { } lo && Via.LayoutOptions(lo) is uint ov) optionValue = ov;
        else blocked = "The keyboard did not report its layout option, so Perch will not change anything on it.";

        var total = layers * rows * cols * 2;
        var keymapBytes = ReadBufferTwice(total, Via.RequestKeymapBuffer, p => progress?.Invoke(p * 0.6));
        var keymap = keymapBytes == null ? null : ViaKeymap.FromBytes(layers, rows, cols, keymapBytes);
        if (keymap == null) throw new ViaProtocolException("The keymap could not be read from the keyboard twice with the same result. Close any other keyboard tool and try again.");

        blocked ??= CheckDefinitionMatches(keymap);

        var macros = Answer(Via.RequestMacroCount()) is { } mc && Via.MacroCount(mc) is int mcount ? mcount : 0;
        var macroSize = Answer(Via.RequestMacroBufferSize()) is { } ms && Via.MacroBufferSize(ms) is int msize ? msize : 0;

        var knobs = new Dictionary<EncoderSlot, ushort>();
        for (var index = 0; index < encoderCount; index++)
            for (var layer = 0; layer < layers; layer++)
                foreach (var clockwise in new[] { false, true })
                    if (Answer(Via.RequestEncoder(layer, index, clockwise), 400, 1) is { } er && Via.EncoderCode(er, layer, index, clockwise) is ushort code)
                        knobs[new EncoderSlot(layer, index, clockwise)] = code;
        progress?.Invoke(0.7);

        byte[]? macroData = Array.Empty<byte>();
        string? macroProblem = null;
        if (macroSize > 0)
        {
            macroData = ReadBufferTwice(macroSize, Via.RequestMacroBuffer, p => progress?.Invoke(0.7 + p * 0.3));
            if (macroData == null) macroProblem = "The keyboard's macros could not be read twice with the same result, so Perch will not offer to change them.";
        }
        progress?.Invoke(1);

        return new ViaDeviceState
        {
            ProtocolVersion = version.Value, LayerCount = layers, LayoutOptionsValue = optionValue, Keymap = keymap,
            MacroCount = macros, MacroBufferSize = macroSize, MacroBytes = macroData, MacroProblem = macroProblem, Encoders = knobs, WriteBlockedReason = blocked,
        };
    }

    /// <summary>
    /// Ask the keyboard for a handful of keys by position and compare with what the keymap buffer says is there. If the definition's matrix is not the
    /// keyboard's, the positions do not line up and some of these differ. Returns why writes must be refused, or null.
    /// </summary>
    private string? CheckDefinitionMatches(ViaKeymap map)
    {
        var l = map.Layers - 1; var r = map.Rows - 1; var c = map.Cols - 1;
        var spots = new List<(int, int, int)> { (0, 0, Math.Min(1, c)), (0, r, c), (0, r / 2, c / 2), (0, 0, c), (0, r, 0), (l, 0, 0), (l, r, c), (l, r / 2, c / 2) };
        var checkedSpots = 0;
        foreach (var (layer, row, col) in spots.Distinct())
        {
            var reply = Answer(Via.RequestKeycode(layer, row, col), 500, 1);
            if (reply == null || Via.Keycode(reply, layer, row, col) is not ushort asked)
                return "The keyboard would not say what its keys are by position, so Perch cannot check that this definition fits it and will not change anything on it.";
            if (asked != map.Code(layer, row, col))
                return "This keyboard's keys do not line up with the definition Perch has for it (the key matrix differs), so Perch will not change anything on it.";
            checkedSpots++;
        }
        return checkedSpots == 0 ? "Perch could not check the keyboard against its definition, so it will not change anything on it." : null;
    }

    // ---- the switch matrix (a read, for the key tester)

    /// <summary>
    /// Read which switches are down now (VIA get keyboard value 0x03). One request covers as many rows as fit; with the newer layout further requests carry a row offset.
    /// Rows the reply cannot reach come back as zero. Null if the keyboard did not answer. Writes nothing.
    /// </summary>
    public uint[]? ReadMatrix(int rows, int cols, MatrixReplyLayout layout)
    {
        var all = new uint[rows];
        var next = 0;
        while (next < rows)
        {
            var reply = Send(ViaMatrix.Request(layout == MatrixReplyLayout.From3 ? next : 0), 150, 0);
            var got = ViaMatrix.ParseRows(reply, 0, rows - next, cols, layout);
            if (got == null) return next == 0 ? null : all;
            Array.Copy(got, 0, all, next, got.Length);
            next += got.Length;
            if (layout == MatrixReplyLayout.From2) break;
        }
        return all;
    }

    // ---- keys

    /// <summary>
    /// Set one key. The position is checked against the keyboard first, the write must be acknowledged, and the key is read back; a keyboard that reads back
    /// something else, or does not read back at all, is a failure and not a success.
    /// </summary>
    public WriteResult SetKey(ViaDeviceState state, int layer, int row, int col, ushort code)
    {
        if (state.WriteRefusal is { } refusal) return WriteResult.Failure(refusal);
        if (!state.Keymap.Contains(layer, row, col)) return WriteResult.Failure("That key is not on this keyboard.");
        var request = Via.SetKeycode(layer, row, col, code);
        if (Answer(request) == null) return WriteResult.Failure("The keyboard did not accept that change.");
        var back = Answer(Via.RequestKeycode(layer, row, col), 500, 1);
        if (back == null || Via.Keycode(back, layer, row, col) is not ushort read)
            return WriteResult.Failure("The keyboard took the change but would not say what the key is now, so Perch cannot tell that it worked.");
        return read == code ? WriteResult.Success() : WriteResult.Failure($"The keyboard took the change but reads the key back as 0x{read:X4}, not 0x{code:X4}.");
    }

    public WriteResult SetEncoder(ViaDeviceState state, int encoderCount, int layer, int index, bool clockwise, ushort code)
    {
        if (state.WriteRefusal is { } refusal) return WriteResult.Failure(refusal);
        if (layer < 0 || layer >= state.LayerCount || index < 0 || index >= encoderCount) return WriteResult.Failure("That knob is not on this keyboard.");
        if (Answer(Via.SetEncoder(layer, index, clockwise, code)) == null) return WriteResult.Failure("The keyboard did not accept that change.");
        var back = Answer(Via.RequestEncoder(layer, index, clockwise), 500, 1);
        if (back == null || Via.EncoderCode(back, layer, index, clockwise) is not ushort read)
            return WriteResult.Failure("The keyboard took the change but would not say what the knob does now, so Perch cannot tell that it worked.");
        return read == code ? WriteResult.Success() : WriteResult.Failure($"The keyboard took the change but reads the knob back as 0x{read:X4}, not 0x{code:X4}.");
    }

    public WriteResult SetLayoutOptions(ViaDeviceState state, ViaDefinition definition, IReadOnlyList<int> choices)
    {
        if (state.WriteRefusal is { } refusal) return WriteResult.Failure(refusal);
        var value = definition.PackOptions(choices);
        if (Answer(Via.SetLayoutOptions(value)) == null) return WriteResult.Failure("The keyboard did not accept that layout.");
        var back = Answer(Via.RequestLayoutOptions());
        if (back == null || Via.LayoutOptions(back) is not uint read) return WriteResult.Failure("The keyboard took that layout but would not say what it holds now.");
        return read == value ? WriteResult.Success() : WriteResult.Failure("The keyboard did not keep that layout.");
    }

    // ---- macros

    /// <summary>
    /// Write the macros to the keyboard, then read them back to be sure. Only if the macro memory was read reliably first (so there is something to put
    /// back). Only the span from the first changed byte to the last is written. A macro that was not changed keeps exactly the bytes it had, so one Perch only
    /// partly understands is never rewritten. If what comes back is not what was written, the old bytes are written back.
    /// </summary>
    public MacroWriteResult WriteMacros(ViaDeviceState state, IReadOnlyList<IReadOnlyList<MacroAction>> macros)
    {
        if (state.WriteRefusal is { } refusal) return new MacroWriteResult(false, refusal, false, null);
        if (state.MacroEditBlock is { } block) return new MacroWriteResult(false, block, false, null);
        if (state.MacroBufferSize <= 0 || state.MacroBytes == null || state.MacroBytes.Length != state.MacroBufferSize)
            return new MacroWriteResult(false, state.MacroProblem ?? "This keyboard's macros have not been read, so Perch will not write them.", false, null);
        if (macros.Count != state.MacroCount)
            return new MacroWriteResult(false, "The number of macros does not match the keyboard's.", false, null);
        var old = state.MacroBytes;
        var plan = ViaMacros.Plan(old, state.MacroCount, state.MacroBufferSize, macros);
        if (plan.Bytes == null) return new MacroWriteResult(false, plan.Problem, false, null);
        if (plan.NothingToWrite) return new MacroWriteResult(true, null, false, old);
        var bytes = plan.Bytes;
        var start = plan.Start;
        var end = plan.End;

        var slice = bytes.AsSpan(start, end - start).ToArray();
        if (!WriteBuffer(slice, start, Via.WriteMacroBuffer))
        {
            // Part of it may have gone in: put the old bytes back, then say so.
            var restored = WriteBuffer(old.AsSpan(start, end - start).ToArray(), start, Via.WriteMacroBuffer);
            var after = ReadBuffer(state.MacroBufferSize, Via.RequestMacroBuffer);
            var same = restored && after != null && after.AsSpan().SequenceEqual(old);
            return new MacroWriteResult(false,
                same ? "The keyboard stopped answering while the macros were being written. Its old macros were put back."
                     : "The keyboard stopped answering while the macros were being written. Check them before relying on them.",
                same, after);
        }
        var back = ReadBuffer(state.MacroBufferSize, Via.RequestMacroBuffer);
        if (back != null && back.AsSpan().SequenceEqual(bytes)) return new MacroWriteResult(true, null, false, back);

        // It did not read back the same: try to put the old macros back.
        var put = WriteBuffer(old.AsSpan(start, end - start).ToArray(), start, Via.WriteMacroBuffer);
        var check = ReadBuffer(state.MacroBufferSize, Via.RequestMacroBuffer);
        var ok = put && check != null && check.AsSpan().SequenceEqual(old);
        return new MacroWriteResult(false,
            ok ? "The macros did not read back the same, so the keyboard's old macros were put back." : "The macros were written but did not read back the same. Check them before relying on them.",
            ok, check ?? back);
    }

    // ---- menu values (lighting and settings)

    public int? ReadMenuValue(ViaMenu control)
    {
        // The firmware actions (restart, erase, update mode) are never read: their address is enough to know them, whatever the definition calls them.
        if (control.Address == null || control.ValueSize == 0 || ViaMenuModel.ActionOf(control) != null) return null;
        var reply = Answer(Via.RequestMenuValue(control.Address), 400, 0);
        var bytes = reply == null ? null : Via.MenuValueBytes(reply, control.Address, control.ValueSize);
        return bytes == null ? null : control.Decode(bytes);
    }

    /// <summary>Write one setting and report what the keyboard says it holds now (it rescales some values a little, so this is not compared for equality).</summary>
    public (bool Ok, int? Now) WriteMenuValue(ViaMenu control, int value)
    {
        if (control.Address == null || control.ValueSize == 0 || ViaMenuModel.ActionOf(control) != null) return (false, null);
        if (Answer(Via.SetMenuValue(control.Address, control.Encode(value)), 400, 1) == null) return (false, null);
        return (true, ReadMenuValue(control));
    }

    public bool SaveChannel(byte channel) => Answer(Via.SaveCustomChannel(channel), 500, 1) != null;

    /// <summary>
    /// Run a firmware action the definition offers as a control (restart, erase settings): write 1 to it. Sent once and never repeated, because the
    /// keyboard may restart before it answers and a second "erase" must not follow the first. Only for a control recognised as a firmware action.
    /// </summary>
    public bool RunFirmwareAction(ViaMenu control)
    {
        if (control.Address == null || ViaMenuModel.ActionOf(control) == null) return false;
        return Answer(Via.SetMenuValue(control.Address, new byte[] { 1 }), 400, 0) != null;
    }

    // ---- Keychron and firmware (read only unless the person changes a Keychron setting)

    public sealed record KeychronState(string? Firmware, Keychron.Features Features, Keychron.MiscFeatures Misc, Keychron.Debounce? Debounce,
                                       IReadOnlyList<Keychron.SnapClick> SnapClicks, Keychron.LowPower? LowPower, string? Chip, Keychron.Bootloader Bootloader = Keychron.Bootloader.Unknown)
    {
        public bool HasSettings => Debounce != null || SnapClicks.Count > 0 || LowPower != null;
    }

    /// <summary>The base layer a Keychron board is using now (0 at the Mac position of its switch, 2 at the Windows position). Read only.</summary>
    public int? ReadDefaultLayer() => Answer(KeychronOs.RequestDefaultLayer(), 400, 0) is { } r ? KeychronOs.ParseDefaultLayer(r) : null;

    /// <summary>Ask a Keychron board which extras it has, and read each one it has. Only ever asked of a board whose vendor is Keychron's.</summary>
    public KeychronState? ReadKeychron()
    {
        var features = Answer(Keychron.RequestFeatures(), 500, 0) is { } f ? Keychron.ParseFeatures(f) : null;
        if (features == null) return null;
        var firmware = Answer(Keychron.RequestFirmwareVersion(), 500, 0) is { } fw ? Keychron.ParseFirmwareVersion(fw) : null;
        var misc = Keychron.MiscFeatures.None;
        Keychron.Debounce? debounce = null;
        var snap = new List<Keychron.SnapClick>();
        Keychron.LowPower? power = null;
        string? chip = null;
        var bootloader = Keychron.Bootloader.Unknown;
        if (Answer(Keychron.RequestMiscVersion(), 500, 0) is { } mv && Keychron.ParseMiscFeatures(mv) is { } m)
        {
            misc = m.Features;
            if (misc.HasFlag(Keychron.MiscFeatures.Debounce) && features.Value.HasFlag(Keychron.Features.DynamicDebounce))
                debounce = Answer(Keychron.RequestDebounce(), 500, 0) is { } d ? Keychron.ParseDebounce(d) : null;
            if (misc.HasFlag(Keychron.MiscFeatures.SnapClick) && features.Value.HasFlag(Keychron.Features.SnapClick)
                && Answer(Keychron.RequestSnapClickCount(), 500, 0) is { } sc && Keychron.ParseSnapClickCount(sc) is int count && count > 0)
            {
                var n = Math.Min(count, 9);
                if (Answer(Keychron.RequestSnapClick(0, n), 500, 0) is { } sr && Keychron.ParseSnapClicks(sr, n) is { } list) snap = list;
            }
            if (misc.HasFlag(Keychron.MiscFeatures.WirelessLowPower))
                power = Answer(Keychron.RequestLowPower(), 500, 0) is { } lp ? Keychron.ParseLowPower(lp) : null;
            if (misc.HasFlag(Keychron.MiscFeatures.DfuInfo))
            {
                if (Answer(Keychron.RequestDfuInfo(), 500, 0) is { } di && Keychron.ParseDfuInfo(di) is { } info) { chip = info.Chip; bootloader = info.Bootloader; }
            }
        }
        return new KeychronState(firmware, features.Value, misc, debounce, snap, power, chip, bootloader);
    }

    /// <summary>Send one Keychron setting. True only if the keyboard accepted it (a status of zero).</summary>
    public bool SendKeychron(byte[] packet, byte sub, byte[]? follow = null)
    {
        var reply = Answer(packet, 600, 1);
        var accepted = reply != null && Keychron.Accepted(reply, sub);
        if (accepted && follow != null) Answer(follow, 600, 1);
        return accepted;
    }

    public sealed record FirmwareReport(string? Standard, IReadOnlyList<string>? Chips);

    /// <summary>What the keyboard says about its own firmware. Read only.</summary>
    public FirmwareReport ReadFirmware(bool askAliceChips)
    {
        var standard = Answer(QmkFirmwareVersions.StandardPacket, 500, 0) is { } s ? QmkFirmwareVersions.Standard(s) : null;
        List<string>? chips = null;
        if (askAliceChips && Answer(QmkFirmwareVersions.AlicePacket, 500, 0) is { } a) chips = QmkFirmwareVersions.Alice(a);
        return new FirmwareReport(standard, chips);
    }
}
