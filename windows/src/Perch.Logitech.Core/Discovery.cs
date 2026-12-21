namespace Perch.Logitech.Core;

public enum DiscoverOutcome
{
    /// <summary>Nothing answered at that slot (empty, or a device that is asleep).</summary>
    NoAnswer,
    /// <summary>It answered but did not finish telling us who it is; look again later.</summary>
    Incomplete,
    /// <summary>The device is identified: name, type, controls.</summary>
    Ready,
}

/// <summary>Learning what a device is. Read only: nothing here changes the device.</summary>
public static class Discovery
{
    /// <summary>The ping: IRoot.GetProtocolVersion with a marker byte. Returns the protocol version text ("4.5"), or null if there was no answer.</summary>
    public static async Task<string?> Ping(HidppDevice dev, int tries, int timeoutMs = 1500, int pauseBetweenMs = 400)
    {
        for (var attempt = 0; attempt < tries; attempt++)
        {
            if (attempt > 0) await dev.Line.Delay(pauseBetweenMs).ConfigureAwait(false);
            var r = await dev.Request(0, 1, new byte[] { 0, 0, 0x5A }, timeoutMs).ConfigureAwait(false);
            if (r != null && r.Length > 5) return $"{r[4]}.{r[5]}";
        }
        return null;
    }

    /// <summary>
    /// Ping, read the name and type, and list the controls. A sleeping device (the Spotlight sleeps) may miss the first ping, so it
    /// is tried <paramref name="pingTries"/> times. On <see cref="DiscoverOutcome.Ready"/> the device state is filled in.
    /// </summary>
    public static async Task<DiscoverOutcome> Identify(HidppDevice dev, int pingTries, int pingTimeoutMs = 1500)
    {
        if (await Ping(dev, pingTries, pingTimeoutMs).ConfigureAwait(false) == null) return DiscoverOutcome.NoAnswer;

        var nameIdx = await dev.FeatureIndex(FeatureId.DeviceName).ConfigureAwait(false);
        if (nameIdx == null) return DiscoverOutcome.Incomplete;
        var countReply = await dev.Request(nameIdx.Value, 0).ConfigureAwait(false);
        if (countReply == null || countReply.Length < 5 || countReply[4] == 0) return DiscoverOutcome.Incomplete;
        int count = countReply[4];

        var name = new List<byte>();
        while (name.Count < count)
        {
            var r = await dev.Request(nameIdx.Value, 1, new[] { (byte)name.Count }).ConfigureAwait(false);
            if (r == null) break;
            var chunk = NameChunk(r);
            if (chunk.Count == 0) break;
            name.AddRange(chunk);
        }
        // A half-read name is not a device we know: try again on the next look.
        if (name.Count < count)
        {
            dev.Log($"slot answered but its name was incomplete ({name.Count} of {count} characters); will look again");
            return DiscoverOutcome.Incomplete;
        }
        dev.S.Name = System.Text.Encoding.UTF8.GetString(name.Take(count).ToArray());
        dev.S.DeviceType = (await dev.Request(nameIdx.Value, 2).ConfigureAwait(false))?[4];
        var fwInfo = await dev.Call(FeatureId.FirmwareVersion, 0).ConfigureAwait(false);
        if (fwInfo != null) dev.S.ModelId = HidppModelInfo.Parse(HidppReplies.Payload(fwInfo))?.PrimaryModelId;
        dev.S.Kind = Models.KindFor(dev.S.Name, dev.S.DeviceType, dev.S.ModelId);

        await dev.FeatureIndex(FeatureId.WirelessStatus).ConfigureAwait(false);       // so its "I have reconnected" notices are recognised
        dev.S.Controls.Clear();
        var rIdx = await dev.FeatureIndex(FeatureId.ReprogControls).ConfigureAwait(false);
        if (rIdx != null)
        {
            var n = (await dev.Request(rIdx.Value, 0).ConfigureAwait(false))?[4] ?? 0;
            for (var i = 0; i < n; i++)
            {
                var r = await dev.Request(rIdx.Value, 1, new[] { (byte)i }).ConfigureAwait(false);
                if (r == null || r.Length < 13) continue;
                var cid = r[4] << 8 | r[5];
                dev.S.Controls[cid] = new ControlInfo(cid, r[8], r[12]);
            }
        }
        dev.S.Ready = true;
        dev.S.Status.Name = dev.S.Name;
        dev.S.Status.Kind = dev.S.Kind;
        return DiscoverOutcome.Ready;
    }

    /// <summary>The characters of one DeviceName chunk: up to the first zero byte.</summary>
    public static List<byte> NameChunk(byte[] reply)
    {
        var chunk = new List<byte>();
        for (var i = 4; i < reply.Length; i++)
        {
            if (reply[i] == 0) break;
            chunk.Add(reply[i]);
        }
        return chunk;
    }

    /// <summary>The firmware shown to the person, from DeviceFirmwareVersion (0x0003). Read only; null if the device does not say.</summary>
    public static async Task<string?> ReadFirmware(HidppDevice dev)
    {
        var count = await dev.Call(FeatureId.FirmwareVersion, 0).ConfigureAwait(false);
        if (count == null || count.Length < 5) return null;
        for (var i = 0; i < Math.Min((int)count[4], 8); i++)
        {
            var r = await dev.Call(FeatureId.FirmwareVersion, 1, i).ConfigureAwait(false);
            var text = r == null ? null : FirmwareText(r);
            if (text != null) return text;
        }
        return null;
    }

    /// <summary>
    /// Turns one firmware entity into text such as "MPM 12.04.B0009". The entity type is the low nibble of the first byte (0 is the
    /// main application; bootloader and hardware entries are skipped), then a three-letter prefix, the version in two BCD bytes
    /// and the build number. Returns null for any entity that is not the main application or does not look right.
    /// </summary>
    public static string? FirmwareText(byte[] reply)
    {
        if (reply.Length < 12) return null;
        if ((reply[4] & 0x0F) != 0) return null;
        var prefix = new string(new[] { (char)reply[5], (char)reply[6], (char)reply[7] }).Trim();
        if (prefix.Length == 0 || prefix.Any(c => c < 0x20 || c > 0x7E)) return null;
        var build = reply[10] << 8 | reply[11];
        return $"{prefix} {reply[8]:X2}.{reply[9]:X2}.B{build:X4}";
    }
}
