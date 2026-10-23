using Perch.Keyboards.Core;
using Perch.Platform;

namespace Perch.Keyboards;

/// <summary>Where Perch looks for a keyboard's definition on Windows, and where it keeps the ones the person supplies.</summary>
internal static class KeyboardDefinitions
{
    /// <summary>The folder for definitions the person supplies (Load definition, or found online): <c>%APPDATA%\Perch\keyboard-definitions</c>.</summary>
    public static string UserFolder(string dataDir) => Path.Combine(dataDir, "keyboard-definitions");

    /// <summary>The folders a definition is looked for in, before what is built in: the user folder, a <c>KeyboardDefs</c> folder next to Perch.exe, and Documents\Perch\keyboard-definitions.</summary>
    public static IReadOnlyList<string> SearchFolders(string dataDir)
    {
        var folders = new List<string> { UserFolder(dataDir), Path.Combine(AppContext.BaseDirectory, "KeyboardDefs") };
        try
        {
            var docs = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            if (!string.IsNullOrEmpty(docs)) folders.Add(Path.Combine(docs, "Perch", "keyboard-definitions"));
        }
        catch (Exception e) { Log.Warn("Could not work out the Documents folder: " + e.Message); }
        return folders;
    }

    /// <summary>Downloads, last of all and only for a file named exactly <c>4f57-4110.json</c> (as saved from QwertyKeys' or VIA's site and renamed): a stale download never beats what is built in.</summary>
    private static string? DownloadsFolder()
    {
        try
        {
            var profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            return string.IsNullOrEmpty(profile) ? null : Path.Combine(profile, "Downloads");
        }
        catch (Exception) { return null; }
    }

    private static string OptionsFile(string dataDir, int vendorId, int productId) =>
        Path.Combine(dataDir, "keyboard-state", ViaDefinitionImport.FileKey(vendorId, productId) + ".layout-options");

    /// <summary>The layout option the keyboard reported last time (for example 1,0,1,0), so its picture is right while it is unplugged. Empty if never seen.</summary>
    public static List<int> RememberedOptions(string dataDir, int vendorId, int productId)
    {
        try
        {
            var path = OptionsFile(dataDir, vendorId, productId);
            if (!File.Exists(path)) return new List<int>();
            return File.ReadAllText(path).Split(',', StringSplitOptions.RemoveEmptyEntries).Select(t => int.TryParse(t, out var v) && v >= 0 && v < 64 ? v : 0).Take(16).ToList();
        }
        catch (Exception) { return new List<int>(); }
    }

    public static void RememberOptions(string dataDir, int vendorId, int productId, IReadOnlyList<int> options)
    {
        try
        {
            var path = OptionsFile(dataDir, vendorId, productId);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, string.Join(",", options));
        }
        catch (Exception e) { Log.Warn("Could not remember the keyboard's layout option: " + e.Message); }
    }

    private static string KeepFile(string dataDir, int vendorId, int productId) =>
        Path.Combine(dataDir, "keyboard-state", ViaDefinitionImport.FileKey(vendorId, productId) + ".keep-layout-on-mac");

    /// <summary>True when the user asked for one layout at both positions of the keyboard's Windows/macOS switch.</summary>
    public static bool KeepsLayoutOnMac(string dataDir, int vendorId, int productId)
    {
        try { return File.Exists(KeepFile(dataDir, vendorId, productId)); } catch (Exception) { return false; }
    }

    public static void SetKeepsLayoutOnMac(string dataDir, int vendorId, int productId, bool keep)
    {
        try
        {
            var path = KeepFile(dataDir, vendorId, productId);
            if (keep) { Directory.CreateDirectory(Path.GetDirectoryName(path)!); File.WriteAllText(path, "1"); }
            else if (File.Exists(path)) File.Delete(path);
        }
        catch (Exception e) { Log.Warn("Could not remember the same-layout choice: " + e.Message); }
    }

    /// <summary>A yes/no choice kept for one keyboard, as a small file in keyboard-state.</summary>
    public static bool FlagFile(string dataDir, int vendorId, int productId, string name)
    {
        try { return File.Exists(Path.Combine(dataDir, "keyboard-state", ViaDefinitionImport.FileKey(vendorId, productId) + "." + name)); } catch (Exception) { return false; }
    }

    public static void SetFlagFile(string dataDir, int vendorId, int productId, string name, bool on)
    {
        try
        {
            var path = Path.Combine(dataDir, "keyboard-state", ViaDefinitionImport.FileKey(vendorId, productId) + "." + name);
            if (on) { Directory.CreateDirectory(Path.GetDirectoryName(path)!); File.WriteAllText(path, "1"); }
            else if (File.Exists(path)) File.Delete(path);
        }
        catch (Exception e) { Log.Warn($"Could not remember the keyboard's {name} choice: " + e.Message); }
    }

    // ---- the last keys read from a keyboard, so it can still be looked at when it is on Bluetooth or unplugged

    public sealed record LastKeys(ViaKeymap Keymap, List<int> Options, DateTime Saved);

    private static string LastKeysFile(string dataDir, int vendorId, int productId) =>
        Path.Combine(dataDir, "keyboard-state", ViaDefinitionImport.FileKey(vendorId, productId) + ".last-keys");

    /// <summary>Keep the keys as they were last read (and the layout option), a small text file: a header line, then the keymap as base64.</summary>
    public static void SaveLastKeys(string dataDir, int vendorId, int productId, ViaKeymap map, IReadOnlyList<int> options)
    {
        try
        {
            var path = LastKeysFile(dataDir, vendorId, productId);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, $"{map.Layers} {map.Rows} {map.Cols} {string.Join(",", options)} {DateTime.UtcNow.Ticks}\n{Convert.ToBase64String(map.ToBytes())}\n");
        }
        catch (Exception e) { Log.Warn("Could not remember the keyboard's keys: " + e.Message); }
    }

    public static LastKeys? LoadLastKeys(string dataDir, int vendorId, int productId)
    {
        try
        {
            var path = LastKeysFile(dataDir, vendorId, productId);
            if (!File.Exists(path)) return null;
            var lines = File.ReadAllLines(path);
            var head = lines[0].Split(' ');
            var map = ViaKeymap.FromBytes(int.Parse(head[0]), int.Parse(head[1]), int.Parse(head[2]), Convert.FromBase64String(lines[1]));
            if (map == null) return null;
            var options = head[3].Split(',', StringSplitOptions.RemoveEmptyEntries).Select(int.Parse).ToList();
            return new LastKeys(map, options, new DateTime(long.Parse(head[4]), DateTimeKind.Utc));
        }
        catch (Exception) { return null; }
    }

    /// <summary>Every keyboard whose keys Perch has read before, as (vendor, product) ids.</summary>
    public static List<(int VendorId, int ProductId)> RememberedKeyboards(string dataDir)
    {
        var found = new List<(int, int)>();
        try
        {
            var dir = Path.Combine(dataDir, "keyboard-state");
            if (!Directory.Exists(dir)) return found;
            foreach (var file in Directory.GetFiles(dir, "*.last-keys"))
            {
                var name = Path.GetFileNameWithoutExtension(file);       // 3434-06d0
                if (name.Length == 9 && int.TryParse(name[..4], System.Globalization.NumberStyles.HexNumber, null, out var v)
                    && int.TryParse(name[5..], System.Globalization.NumberStyles.HexNumber, null, out var p)) found.Add((v, p));
            }
        }
        catch (Exception) { }
        return found;
    }

    public static LocatedDefinition? Find(string dataDir, int vendorId, int productId)
    {
        try
        {
            var found = DefinitionLocator.Find(vendorId, productId, SearchFolders(dataDir));
            if (found == null && DownloadsFolder() is { } downloads) found = DefinitionLocator.Find(vendorId, productId, new[] { downloads });
            return found;
        }
        catch (Exception e) { Log.Warn($"Looking for a definition for {ViaDefinitionImport.FileKey(vendorId, productId)} failed: {e.Message}"); return null; }
    }

    /// <summary>
    /// The definition for a keyboard that is not plugged in (its last-known keys): the one a Vial keyboard gave Perch last time if there is one, which always wins over a
    /// definition file the person supplied for the same vendor and product, else what <see cref="Find"/> finds.
    /// </summary>
    public static LocatedDefinition? FindForDisplay(string dataDir, int vendorId, int productId)
    {
        try
        {
            var folder = UserFolder(dataDir);
            if (Directory.Exists(folder))
            {
                var kept = Directory.GetFiles(folder, $"vial-{vendorId:x4}-{productId:x4}-*.json")
                    .Where(f => VialCache.IsCacheFile(Path.GetFileName(f))).OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
                if (kept != null)
                {
                    var json = File.ReadAllBytes(kept);
                    if (ViaDefinition.TryParse(json) is { } def) return new LocatedDefinition(def, VialProbeResult.FromCache, json);
                }
            }
        }
        catch (Exception e) { Log.Warn("Looking for a kept Vial definition failed: " + e.Message); }
        return Find(dataDir, vendorId, productId);
    }

    /// <summary>Keep a definition the person supplied. Throws <see cref="InvalidDataException"/> with a sentence if it is not usable.</summary>
    public static void Install(string dataDir, byte[] json, int vendorId, int productId, bool confirmedUnidentified = false)
    {
        var path = DefinitionLocator.Install(json, vendorId, productId, UserFolder(dataDir), confirmedUnidentified);
        Log.Info($"Keyboard definition for {ViaDefinitionImport.FileKey(vendorId, productId)} saved to {path}");
    }
}
