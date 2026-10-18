namespace Perch.Logitech.Core;

/// <summary>Where a copy of a mouse's profile is saved before anything is written to it.</summary>
public interface IBackupSink
{
    /// <summary>Save the text under the file name and return where it went. Throws if it cannot be saved, in which case nothing is written to the mouse.</summary>
    string Save(string fileName, string text);
}

/// <summary>What happened when a profile was written to a mouse, for the settings page and the log.</summary>
public sealed record OnboardOutcome(bool Succeeded, IReadOnlyList<string> Lines);

/// <summary>
/// The onboard memory of a gaming mouse (HID++ feature 0x8100): reading and writing its profile sectors, loading the stored profile,
/// and the careful "change what the mouse runs on its own" routine: check, back up, write, read back, put it back if it differs.
/// </summary>
public static class OnboardMemory
{
    private const ushort Feature = FeatureId.OnboardProfiles;

    /// <summary>Which sector holds the enabled profile and which resolution step it starts on. Null if it cannot be read safely.</summary>
    public static async Task<(int Sector, int DefaultStep)?> ProfileInfo(HidppDevice dev)
    {
        var directory = await ReadSector(dev, 0).ConfigureAwait(false);
        if (directory == null || !DirectoryChecksumOk(directory)) return null;
        foreach (var sector in EnabledSectors(directory))
        {
            var bytes = await ReadSector(dev, sector).ConfigureAwait(false);
            var profile = bytes == null ? null : OnboardProfileV8.TryParse(bytes);
            if (profile == null) return null;
            return (sector, profile.DefaultStep);
        }
        return null;
    }

    /// <summary>The directory sector's own checksum (the last two bytes of the sector).</summary>
    public static bool DirectoryChecksumOk(byte[] directory) =>
        directory.Length == OnboardProfileV8.SectorSize
        && (directory[253] << 8 | directory[254]) == Crc16.Ccitt(directory.Take(directory.Length - 2));

    /// <summary>The directory lists entries of four bytes: sector (2), enabled (1), spare (1); FFFF ends the list. The enabled sectors, in order.</summary>
    public static List<int> EnabledSectors(byte[] directory)
    {
        var list = new List<int>();
        var i = 0;
        while (i + 3 < directory.Length && !(directory[i] == 0xFF && directory[i + 1] == 0xFF))
        {
            if (directory[i + 2] != 0) list.Add(directory[i] << 8 | directory[i + 1]);
            i += 4;
        }
        return list;
    }

    /// <summary>One 255-byte sector of the mouse's onboard memory, or null if any part of it could not be read.</summary>
    public static async Task<byte[]?> ReadSector(HidppDevice dev, int sector)
    {
        var bytes = new List<byte>();
        for (var offset = 0; offset < 240; offset += 16)
        {
            var r = await dev.CallWithRetry(Feature, 5, new[] { sector >> 8, sector & 0xFF, offset >> 8, offset & 0xFF }).ConfigureAwait(false);
            if (r == null || r.Length < 20) return null;
            bytes.AddRange(r.Skip(4).Take(16));
        }
        // The last chunk starts at 239 so that it ends on the final byte.
        var last = await dev.CallWithRetry(Feature, 5, new[] { sector >> 8, sector & 0xFF, 0, 239 }).ConfigureAwait(false);
        if (last == null || last.Length < 20) return null;
        bytes.AddRange(last.Skip(4).Take(16).Skip(1));
        return bytes.Count == OnboardProfileV8.SectorSize ? bytes.ToArray() : null;
    }

    /// <summary>
    /// A sector Perch may write: a profile sector in flash. Sector 0 is the directory and 0x100 and up are read-only (ROM) sectors;
    /// neither is ever written.
    /// </summary>
    public static bool IsWritableSector(int sector) => sector is >= 1 and < 0x100;

    /// <summary>
    /// Write one sector, sixteen bytes at a time, then say it is finished. Every request is sent once and never retried: the write
    /// pointer moves on each chunk, so repeating a chunk whose answer was lost (but which had landed) would shift everything after
    /// it. To make each chunk safe on its own, the address is set explicitly (sector, offset, length) before every chunk. The first
    /// request that goes unanswered ends the write, and the caller rolls back.
    /// </summary>
    public static async Task<bool> WriteSector(HidppDevice dev, int sector, byte[] bytes)
    {
        if (!IsWritableSector(sector)) { dev.Log($"onboard: refusing to write sector {sector}"); return false; }
        var length = bytes.Length;
        for (var offset = 0; offset < length; offset += 16)
        {
            var address = new[] { sector >> 8, sector & 0xFF, offset >> 8, offset & 0xFF, length >> 8, length & 0xFF };
            if (await dev.CallTimed(Feature, 6, 1500, address).ConfigureAwait(false) == null) return false;
            var chunk = bytes.Skip(offset).Take(16).Select(b => (int)b).ToArray();
            if (await dev.CallTimed(Feature, 7, 1500, chunk).ConfigureAwait(false) == null) return false;
        }
        return await dev.CallTimed(Feature, 8, 1500, Array.Empty<int>()).ConfigureAwait(false) != null;
    }

    /// <summary>
    /// Writing a profile to a mouse does not make it use it: a mouse keeps running the resolution step it had selected. So select the
    /// stored profile, then its default step, so what was saved takes effect now.
    /// </summary>
    public static async Task ActivateProfile(HidppDevice dev)
    {
        var info = await ProfileInfo(dev).ConfigureAwait(false);
        if (info != null) dev.S.OnboardProfile = info;
        if (dev.S.OnboardProfile is not { } p) return;
        await dev.CallWithRetry(Feature, 3, new[] { p.Sector >> 8, p.Sector & 0xFF }).ConfigureAwait(false);
        await dev.CallWithRetry(Feature, 0xC, new[] { p.DefaultStep }).ConfigureAwait(false);
        if (await dev.Call(FeatureId.ExtendedDpi, 5, 0).ConfigureAwait(false) is { Length: >= 14 } r)
        {
            dev.S.Status.Dpi = r[5] << 8 | r[6];
            dev.Log($"loaded its stored profile (sector {p.Sector}), resolution step {p.DefaultStep}, now {dev.S.Status.Dpi} DPI");
        }
    }

    /// <summary>The text of a backup: one line per sector, "SSSS" then the bytes in hex.</summary>
    public static string BackupText(byte[] directory, IEnumerable<(int Sector, byte[] Bytes)> sectors) =>
        string.Join("\n", new[] { (0, directory) }.Concat(sectors.Select(s => (s.Sector, s.Bytes)))
            .Select(s => $"{s.Item1:X4} " + string.Concat(s.Item2.Select(b => b.ToString("X2"))))) + "\n";

    /// <summary>
    /// Change the profile a gaming mouse runs on its own. Everything that could go wrong is checked first: the mouse must answer, the
    /// profile sector must be one we understand (its checksum must match), a copy of it is saved before anything is written, and
    /// afterwards the sector is read back and compared. If the read-back differs, the original is written back. <paramref name="modify"/>
    /// changes the profile in place; leaving it alone is a harmless "write what is there".
    /// </summary>
    public static async Task<OnboardOutcome> Update(HidppDevice dev, string kind, string title, IBackupSink backup, DateTimeOffset now,
                                                    Action<OnboardProfileV8> modify, bool dryRun = false, bool force = false)
    {
        var lines = new List<string>();
        OnboardOutcome Fail(string text)
        {
            lines.Add(text);
            dev.Log("onboard: " + text);
            return new OnboardOutcome(false, lines);
        }

        if (!dev.S.Ready || await dev.FeatureIndex(Feature).ConfigureAwait(false) == null) return Fail($"{title} is not connected or did not answer. Move the mouse to wake it and try again.");
        var directory = await ReadSector(dev, 0).ConfigureAwait(false);
        if (directory == null) return Fail("Could not read the mouse's profile list.");
        if (!DirectoryChecksumOk(directory)) return Fail("The mouse's profile list failed its checksum, so nothing was written.");
        var enabled = EnabledSectors(directory);
        if (enabled.Count == 0) return Fail("The mouse has no enabled profile.");
        // Only the profile the mouse runs (the first enabled one, which is what ProfileInfo points at) is ever changed.
        var target = enabled[0];
        if (!IsWritableSector(target)) return Fail($"Profile sector {target} is not one Perch will write, so nothing was written.");

        var originals = new List<(int Sector, byte[] Bytes, OnboardProfileV8 Profile)>();
        {
            var bytes = await ReadSector(dev, target).ConfigureAwait(false);
            if (bytes == null) return Fail($"Could not read profile sector {target}.");
            var profile = OnboardProfileV8.TryParse(bytes);
            if (profile == null) return Fail($"Profile sector {target} is not in a format Perch understands (its checksum does not match), so nothing was written.");
            originals.Add((target, bytes, profile));
        }

        // A copy of everything about to be changed, before anything is.
        var stamp = now.ToString("yyyy-MM-ddTHH-mm-ss");
        var fileName = $"{kind}-before-write-{stamp}.txt";
        try
        {
            var where = backup.Save(fileName, BackupText(directory, originals.Select(o => (o.Sector, o.Bytes))));
            lines.Add($"Saved a copy of the mouse's current profile to {where}.");
        }
        catch (Exception e)
        {
            return Fail($"Could not save a backup copy first ({e.Message}), so nothing was written.");
        }

        var wrote = 0;
        foreach (var original in originals)
        {
            var edited = OnboardProfileV8.TryParse(original.Bytes)!;
            modify(edited);
            var updated = edited.Serialised();
            if (updated.AsSpan().SequenceEqual(original.Bytes) && !force) { lines.Add($"Profile sector {original.Sector} already matches."); continue; }
            if (dryRun)
            {
                lines.Add($"Would write profile sector {original.Sector} ({updated.Zip(original.Bytes).Count(p => p.First != p.Second)} bytes differ).");
                continue;
            }

            var ok = await WriteSector(dev, original.Sector, updated).ConfigureAwait(false);
            if (ok)
            {
                var back = await ReadSector(dev, original.Sector).ConfigureAwait(false);
                ok = back != null && back.AsSpan().SequenceEqual(updated);
            }
            if (ok)
            {
                wrote++;
                lines.Add($"Wrote profile sector {original.Sector} and read it back: it matches.");
            }
            else
            {
                await WriteSector(dev, original.Sector, original.Bytes).ConfigureAwait(false);
                var restored = await ReadSector(dev, original.Sector).ConfigureAwait(false);
                var putBack = restored != null && restored.AsSpan().SequenceEqual(original.Bytes);
                return Fail($"Writing sector {original.Sector} did not verify. "
                            + (putBack ? "The original profile was put back." : $"The original could not be confirmed back: restore from {fileName}."));
            }
        }
        if (wrote > 0 || force)
        {
            // Make the mouse pick it up now, if it is running its own profile.
            if (await dev.Call(Feature, 2).ConfigureAwait(false) is { Length: >= 5 } mode && mode[4] == 1)
            {
                await ActivateProfile(dev).ConfigureAwait(false);
                lines.Add("The mouse loaded the new profile (it is running its own profile).");
            }
            else
            {
                dev.S.OnboardProfile = await ProfileInfo(dev).ConfigureAwait(false);
                lines.Add("Saved. The mouse will use it when it next runs its own profile (turn on \"Run from the mouse's own memory\").");
            }
        }
        dev.Log($"onboard: {title}: {string.Join(" ", lines)}");
        return new OnboardOutcome(true, lines);
    }
}
