using System.Reflection;

namespace Perch.Keyboards.Core;

/// <summary>A definition that was found, and where it came from (never a path in a log line for a person's private folder: just the kind of place).</summary>
public sealed record LocatedDefinition(ViaDefinition Definition, string Source, byte[] Json);

/// <summary>
/// Finds the definition of a VIA keyboard: the JSON its configurator loads. Looked for in the folders the person can drop their own into
/// (first, so a corrected file wins), then in what Perch ships with. A file that is not for this keyboard's USB ids is ignored.
/// </summary>
public static class DefinitionLocator
{
    public static string FileKey(int vendorId, int productId) => ViaDefinitionImport.FileKey(vendorId, productId);

    /// <summary>The file names a definition may have: <c>4f57-4110.json</c>, or the Mac's <c>via-def-4f57-4110.json</c>.</summary>
    public static IEnumerable<string> FileNames(int vendorId, int productId)
    {
        var key = FileKey(vendorId, productId);
        yield return key + ".json";
        yield return "via-def-" + key + ".json";
    }

    private static readonly Assembly Bundle = typeof(DefinitionLocator).Assembly;

    /// <summary>The ids of the definitions Perch ships with.</summary>
    public static IReadOnlyList<string> BundledKeys() =>
        Bundle.GetManifestResourceNames().Where(n => n.StartsWith("KeyboardDefs/", StringComparison.Ordinal) && n.EndsWith(".json", StringComparison.Ordinal))
            .Select(n => n.Substring("KeyboardDefs/".Length, n.Length - "KeyboardDefs/".Length - ".json".Length)).OrderBy(n => n).ToList();

    public static byte[]? Bundled(int vendorId, int productId)
    {
        using var stream = Bundle.GetManifestResourceStream($"KeyboardDefs/{FileKey(vendorId, productId)}.json");
        if (stream == null) return null;
        using var ms = new MemoryStream();
        stream.CopyTo(ms);
        return ms.ToArray();
    }

    /// <summary>Is this definition for this keyboard? Only if it says so: a definition with no USB ids is never taken on trust (see <see cref="IsUnidentified"/>).</summary>
    public static bool IsFor(ViaDefinition definition, int vendorId, int productId) =>
        definition.VendorProductId != null && definition.VendorId == vendorId && definition.ProductId == productId;

    /// <summary>A definition that does not say which keyboard it is for. Perch uses one only if the person confirms it is the right file.</summary>
    public static bool IsUnidentified(byte[] json) => ViaDefinition.TryParse(json) is { VendorProductId: null };

    public static LocatedDefinition? Find(int vendorId, int productId, IEnumerable<string> folders)
    {
        foreach (var folder in folders)
        {
            foreach (var name in FileNames(vendorId, productId))
            {
                try
                {
                    var path = Path.Combine(folder, name);
                    if (!File.Exists(path)) continue;
                    var json = File.ReadAllBytes(path);
                    var def = ViaDefinition.TryParse(json);
                    if (def != null && IsFor(def, vendorId, productId)) return new LocatedDefinition(def, "your definitions folder", json);
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
        var bundled = Bundled(vendorId, productId);
        if (bundled != null && ViaDefinition.TryParse(bundled) is { } b) return new LocatedDefinition(b, "built in", bundled);
        return null;
    }

    /// <summary>
    /// Why a file cannot be kept as the definition for a keyboard, or null if it can. A file with no USB ids is refused unless
    /// <paramref name="confirmedUnidentified"/> says the person has confirmed it is the right one for this keyboard.
    /// </summary>
    public static string? Problem(byte[] json, int? vendorId, int? productId, bool confirmedUnidentified = false)
    {
        ViaDefinition def;
        try { def = ViaDefinition.Parse(json); }
        catch (ViaDefinitionException e) { return e.Message; }
        if (def.Keys.Count == 0 || def.MatrixRows <= 0 || def.MatrixCols <= 0) return "That definition has no keys or no matrix size, so Perch cannot draw or read the keyboard from it.";
        if (def.VendorProductId == null) return confirmedUnidentified ? null : "That definition does not say which keyboard it is for (it has no USB ids), so Perch cannot check it is the right one.";
        if (vendorId != null && productId != null && !IsFor(def, vendorId.Value, productId.Value))
            return "That definition is for a different keyboard (its USB ids do not match).";
        return null;
    }

    /// <summary>The same file with the keyboard's USB ids written into it, so that it is recognised as this keyboard's from then on.</summary>
    public static byte[] StampIds(byte[] json, int vendorId, int productId)
    {
        var root = System.Text.Json.Nodes.JsonNode.Parse(json, documentOptions: new System.Text.Json.JsonDocumentOptions { AllowTrailingCommas = true, CommentHandling = System.Text.Json.JsonCommentHandling.Skip }) as System.Text.Json.Nodes.JsonObject
            ?? throw new InvalidDataException("That file is not a VIA definition.");
        root["vendorProductId"] = ((long)vendorId << 16) | (long)productId;
        return System.Text.Encoding.UTF8.GetBytes(root.ToJsonString());
    }

    /// <summary>
    /// Keep a definition the person supplied, as <c>&lt;vendor&gt;-&lt;product&gt;.json</c> in their folder. Returns the path. Throws if it is not usable.
    /// A definition without USB ids is kept only when <paramref name="confirmedUnidentified"/> is set, and then has the ids written into it.
    /// </summary>
    public static string Install(byte[] json, int vendorId, int productId, string folder, bool confirmedUnidentified = false)
    {
        var problem = Problem(json, vendorId, productId, confirmedUnidentified);
        if (problem != null) throw new InvalidDataException(problem);
        if (IsUnidentified(json)) json = StampIds(json, vendorId, productId);
        Directory.CreateDirectory(folder);
        var path = Path.Combine(folder, FileKey(vendorId, productId) + ".json");
        var temp = path + ".tmp";
        File.WriteAllBytes(temp, json);
        File.Move(temp, path, overwrite: true);
        return path;
    }
}
