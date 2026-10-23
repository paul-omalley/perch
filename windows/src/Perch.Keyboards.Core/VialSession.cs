namespace Perch.Keyboards.Core;

/// <summary>Everything read from a Vial keyboard's own memory in one go. Nothing here was written.</summary>
public sealed record VialRead(VialIdentity Identity, byte[] CompressedDefinition, byte[] DefinitionJson, VialDefinition Definition);

/// <summary>
/// The Vial conversation with one keyboard, through the same <see cref="ViaSession"/> the VIA commands use. Reading (<see cref="Probe"/>,
/// <see cref="ReadDefinition"/>, <see cref="ReadLockStatus"/>, <see cref="ReadDynamicCounts"/>, <see cref="ReadSetting"/>) never changes anything.
/// <see cref="StartUnlock"/>, <see cref="PollUnlock"/> and <see cref="Lock"/> are the only commands here that do, and they are only called
/// because the person pressed Unlock or Lock. Calls block, so the caller makes them from a worker, one at a time.
/// </summary>
public sealed class VialSession
{
    private readonly ViaSession via;

    public VialSession(ViaSession session) { via = session; }

    /// <summary>Does the keyboard answer <c>FE 00</c> like a Vial keyboard? Null for a plain VIA keyboard or one that is silent.</summary>
    public VialIdentity? Probe() => Vial.ParseKeyboardId(via.Send(Vial.RequestKeyboardId(), 600, 1));

    /// <summary>
    /// Read the compressed definition (<c>FE 01</c>, then <c>FE 02</c> a block at a time), decode and parse it. Returns null with a sentence in
    /// <paramref name="problem"/> if any step fails, so the caller can fall back to what it did before.
    /// </summary>
    public VialRead? ReadDefinition(VialIdentity identity, out string? problem, Action<double>? progress = null)
    {
        problem = null;
        var size = Vial.ParseDefinitionSize(via.Send(Vial.RequestDefinitionSize(), 800, 1));
        if (size is not int total) { problem = "The keyboard did not say how big its definition is."; return null; }
        var count = Vial.BlockCount(total);
        var blocks = new List<byte[]>(count);
        for (var i = 0; i < count; i++)
        {
            var reply = via.Send(Vial.RequestDefinitionBlock((uint)i), 800, 1);
            if (reply == null || reply.Length < Vial.BlockSize) { problem = $"The keyboard stopped answering while its definition was being read (block {i + 1} of {count})."; return null; }
            blocks.Add(reply);
            progress?.Invoke((double)(i + 1) / count);
        }
        var xz = Vial.AssembleDefinition(total, blocks);
        if (xz == null) { problem = "The keyboard's definition came back incomplete."; return null; }
        try
        {
            var definition = VialDefinition.FromXz(xz, out var json);
            return new VialRead(identity, xz, json, definition);
        }
        catch (XzException e) { problem = "The keyboard's definition could not be unpacked: " + e.Message; return null; }
        catch (ViaDefinitionException e) { problem = "The keyboard's definition could not be used: " + e.Message; return null; }
    }

    public VialLockStatus? ReadLockStatus() => Vial.ParseLockStatus(via.Send(Vial.RequestUnlockStatus(), 500, 1));

    public VialDynamicCounts? ReadDynamicCounts() => Vial.ParseDynamicCounts(via.Send(Vial.RequestDynamicCounts(), 500, 1));

    public VialSettingValue? ReadSetting(ushort qsid, int width) => Vial.ParseSetting(via.Send(Vial.RequestSetting(qsid), 500, 1), width);

    /// <summary>
    /// Asked before every setting and entry write: a sentence if writing must be refused right now (the keyboard is locked), else null. The board supplies it; nothing is sent when it says no.
    /// </summary>
    public Func<string?>? Refusal { get; set; }

    private static int SettingWidth(VialSettingField f) => VialSettings.Width(f);

    /// <summary>A setting's stored value (status ok), or null.</summary>
    public long? ReadStored(VialSettingField field) =>
        ReadSetting((ushort)field.Qsid, SettingWidth(field)) is { Ok: true } v ? VialSettings.Mask(field, v.Value) : null;

    /// <summary>
    /// WRITE. Change one control: read the stored value first (so other bits of a shared setting are kept), write the new one with <c>FE 0B</c>, read it back and compare.
    /// Returns the control's value now. Nothing is sent while <see cref="Refusal"/> says no.
    /// </summary>
    public (bool Ok, string? Message, long Value) WriteSetting(VialSettingField field, long value)
    {
        if (Refusal?.Invoke() is { } refused) return (false, refused, 0);
        if (ReadStored(field) is not long current) return (false, "The keyboard did not say what that setting is now, so Perch did not change it.", 0);
        var wanted = VialSettings.StoredFor(field, current, value);
        if (wanted == current) return (true, null, VialSettings.ValueOf(field, current));
        var width = SettingWidth(field);
        if (via.Send(Vial.RequestSetSetting((ushort)field.Qsid, wanted, width), 600, 1) == null) return (false, "The keyboard did not accept that change.", VialSettings.ValueOf(field, current));
        if (ReadStored(field) is not long back) return (false, "The keyboard took the change but would not say what the setting is now.", VialSettings.ValueOf(field, current));
        return back == wanted ? (true, null, VialSettings.ValueOf(field, back))
            : (false, "The keyboard did not keep that change.", VialSettings.ValueOf(field, back));
    }

    /// <summary>Every setting id the keyboard supports (<c>FE 09</c>, paged by "greater than"; a read). Empty if it does not answer.</summary>
    public List<int> ReadSupportedSettings()
    {
        var all = new List<int>();
        var after = 0;
        for (var page = 0; page < 40; page++)
        {
            var ids = VialQmkSettings.ParseQuery(via.Send(VialQmkSettings.RequestQuery(after), 500, 1));
            if (ids == null || ids.Count == 0) break;
            var fresh = ids.Where(i => i > after).ToList();
            if (fresh.Count == 0) break;
            all.AddRange(fresh);
            after = fresh[^1];
        }
        return all;
    }

    /// <summary>One dynamic entry (a read), or null.</summary>
    public object? ReadEntry(VialDynamicKind kind, int index) => VialDynamic.Decode(kind, via.Send(VialDynamic.RequestGet(kind, index), 500, 1));

    /// <summary>WRITE. Store one entry and read it back to confirm. Nothing is sent while <see cref="Refusal"/> says no.</summary>
    public WriteResult WriteEntry(VialDynamicKind kind, int index, object entry)
    {
        if (Refusal?.Invoke() is { } refused) return WriteResult.Failure(refused);
        if (!VialDynamic.SetAccepted(via.Send(VialDynamic.RequestSet(kind, index, entry), 600, 1))) return WriteResult.Failure("The keyboard did not accept that change.");
        var back = ReadEntry(kind, index);
        if (back == null) return WriteResult.Failure("The keyboard took the change but would not say what the entry is now.");
        return back.Equals(entry) ? WriteResult.Success() : WriteResult.Failure("The keyboard did not keep that change exactly as it was given.");
    }

    public ErgohavenBattery? ReadBattery() => VialErgohaven.ParseBattery(via.Send(VialErgohaven.RequestBattery(), 500, 1));

    public ErgohavenCapabilities? ReadCapabilities() => VialErgohaven.ParseCapabilities(via.Send(VialErgohaven.RequestCapabilities(), 500, 1));

    /// <summary>The key positions the firmware holds a native action for (a read: the firmware lists them). At most <paramref name="limit"/>.</summary>
    public List<ErgohavenNativeAction> ReadNativeActions(int rows, int cols, int limit = 256)
    {
        var found = new List<ErgohavenNativeAction>();
        var cursor = 0;
        while (found.Count < limit)
        {
            var scan = VialErgohaven.ParseScan(via.Send(VialErgohaven.RequestKeyActionScan(cursor), 500, 1));
            if (scan is not { } s || s.End) break;
            var (layer, row, col) = VialErgohaven.Position(s.FlatIndex, rows, cols);
            found.Add(new ErgohavenNativeAction(layer, row, col, s.Payload));
            if (s.FlatIndex < cursor) break;       // a cursor that does not move on would loop for ever
            cursor = s.FlatIndex + 1;
        }
        return found;
    }

    /// <summary>WRITE: begin an unlock. The firmware answers with the same layout as the poll; true if it answered at all.</summary>
    public bool StartUnlock() => via.Send(Vial.RequestUnlockStart(), 600, 1) != null;

    /// <summary>One poll of an unlock under way. Null if the keyboard did not answer.</summary>
    public VialUnlockPoll? PollUnlock() => Vial.ParseUnlockPoll(via.Send(Vial.RequestUnlockPoll(), 400, 0));

    /// <summary>WRITE: lock the keyboard again. Confirmed by reading the lock state afterwards: true if it now says locked.</summary>
    public bool Lock()
    {
        if (via.Send(Vial.RequestLock(), 600, 1) == null) return false;
        return ReadLockStatus() is { Unlocked: false };
    }
}
