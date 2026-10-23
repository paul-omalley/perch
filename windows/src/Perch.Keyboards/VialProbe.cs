using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Hid;

namespace Perch.Keyboards;

/// <summary>A keyboard that answered as Vial, with the definition it holds (read from it just now, or from the copy kept for this firmware).</summary>
internal sealed record VialProbeResult(VialIdentity Identity, VialDefinition Definition, byte[] Json, string Source, VialDynamicCounts? Counts = null, ErgohavenCapabilities? Capabilities = null, IReadOnlyList<int>? SupportedSettings = null)
{
    public const string FromKeyboard = "read from the keyboard";
    public const string FromCache = "kept from the last time it was read";
}

/// <summary>
/// Asks a raw-HID keyboard whether it is a Vial keyboard (<c>FE 00</c>) and, if so, fetches its own definition, so no definition file is needed. Reads only: nothing
/// here writes to a keyboard. Runs on a worker thread and never throws: any failure is "not Vial" and the caller carries on exactly as it did before Vial support.
/// </summary>
internal static class VialProbe
{
    /// <summary>The Vial definition kept for this keyboard (keyed by vendor, product and keyboard id), if there is one and it still parses.</summary>
    public static VialProbeResult? Cached(string dataDir, int vendorId, int productId, VialIdentity identity)
    {
        try
        {
            var path = Path.Combine(KeyboardDefinitions.UserFolder(dataDir), VialCache.FileName(vendorId, productId, identity.KeyboardId));
            if (!File.Exists(path)) return null;
            var json = File.ReadAllBytes(path);
            return new VialProbeResult(identity, VialDefinition.Parse(json), json, VialProbeResult.FromCache);
        }
        catch (Exception e) { Log.Warn("Vial: the kept definition could not be used, so it will be read again: " + e.Message); return null; }
    }

    /// <summary>Keep the decoded definition (and forget any kept under another keyboard id for the same vendor and product).</summary>
    public static void Save(string dataDir, int vendorId, int productId, VialIdentity identity, byte[] json)
    {
        try
        {
            var folder = KeyboardDefinitions.UserFolder(dataDir);
            Directory.CreateDirectory(folder);
            var path = Path.Combine(folder, VialCache.FileName(vendorId, productId, identity.KeyboardId));
            if (!(File.Exists(path) && File.ReadAllBytes(path).AsSpan().SequenceEqual(json)))
            {
                var temp = path + ".tmp";
                File.WriteAllBytes(temp, json);
                File.Move(temp, path, overwrite: true);
            }
            var prefix = $"vial-{vendorId:x4}-{productId:x4}-";
            foreach (var other in Directory.GetFiles(folder, prefix + "*.json"))
                if (!string.Equals(other, path, StringComparison.OrdinalIgnoreCase) && VialCache.IsCacheFile(Path.GetFileName(other))) File.Delete(other);
        }
        catch (Exception e) { Log.Warn("Vial: could not keep the keyboard's definition: " + e.Message); }
    }

    /// <summary>
    /// Probe <paramref name="info"/>. Null if it is not a Vial keyboard or anything went wrong (the reason is logged). <paramref name="progress"/> is told how much of the
    /// definition has been read, 0 to 1, once the keyboard has said it is Vial.
    /// </summary>
    public static VialProbeResult? Run(HidInfo info, string dataDir, Action<double>? progress = null, Action<VialIdentity>? identified = null)
    {
        HidDevice? device = null;
        HidViaTransport? transport = null;
        try
        {
            device = HidDevice.Open(info, out var error);
            if (device == null) { Log.Info($"Vial: could not open {info.Id} to ask (Windows error {error}); treating it as a VIA keyboard"); return null; }
            transport = new HidViaTransport(device);
            var vial = new VialSession(new ViaSession(transport));
            var identity = vial.Probe();
            if (identity == null) return null;
            Log.Info($"Vial: {info.Id} is a Vial keyboard, protocol {identity.Protocol}, id {identity.KeyboardIdHex}");
            identified?.Invoke(identity);
            // Read the definition from the keyboard every time it connects (about 37 blocks, well under a second): the keyboard id does not change with a firmware update,
            // so a kept copy could be out of date. The kept copy is only the fallback if reading fails, and is refreshed whenever the read works.
            var read = vial.ReadDefinition(identity, out var problem, progress);
            if (read == null)
            {
                Log.Warn($"Vial: {info.Id}: {problem}");
                if (Cached(dataDir, info.Vid, info.Pid, identity) is { } cached) { progress?.Invoke(1); return cached with { Counts = vial.ReadDynamicCounts(), SupportedSettings = vial.ReadSupportedSettings() }; }
                return null;
            }
            Save(dataDir, info.Vid, info.Pid, identity, read.DefinitionJson);
            // How many dynamic entries there are decides which pages the keyboard gets; the Ergohaven capabilities are only asked of an Ergohaven keyboard. Reads only.
            var counts = vial.ReadDynamicCounts();
            var caps = read.Definition.Extras.IsErgohaven ? vial.ReadCapabilities() : null;
            Log.Info($"Vial: {info.Id}: dynamic entries {(counts == null ? "not reported" : $"{counts.TapDance}/{counts.Combos}/{counts.KeyOverrides}/{counts.AltRepeat}")}, Ergohaven capabilities {(caps == null ? "none" : "0x" + ((ushort)caps.Value).ToString("X4"))}");
            return new VialProbeResult(identity, read.Definition, read.DefinitionJson, VialProbeResult.FromKeyboard, counts, caps, vial.ReadSupportedSettings());
        }
        catch (Exception e)
        {
            Log.Warn($"Vial: asking {info.Id} failed: {e.Message}");
            return null;
        }
        finally
        {
            try { transport?.Dispose(); device?.Dispose(); } catch (Exception e) { Log.Warn("Vial: closing the keyboard's channel failed: " + e.Message); }
        }
    }
}
