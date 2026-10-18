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

    /// <summary>Keep a definition the person supplied. Throws <see cref="InvalidDataException"/> with a sentence if it is not usable.</summary>
    public static void Install(string dataDir, byte[] json, int vendorId, int productId, bool confirmedUnidentified = false)
    {
        var path = DefinitionLocator.Install(json, vendorId, productId, UserFolder(dataDir), confirmedUnidentified);
        Log.Info($"Keyboard definition for {ViaDefinitionImport.FileKey(vendorId, productId)} saved to {path}");
    }
}
