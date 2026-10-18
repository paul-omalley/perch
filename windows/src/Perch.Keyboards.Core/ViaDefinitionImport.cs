using System.Globalization;
using System.Text.Json;

namespace Perch.Keyboards.Core;

/// <summary>
/// VIA's public keyboard repository stores each board as a keyboard-layout-editor "keymap" (rows of keys, each labelled with its
/// matrix position), with the USB ids as hex strings. Perch draws from a plain list of keys, so this turns the repository's form
/// into that list. A port of the Mac app's VIADefinitionImport.swift.
/// </summary>
public static class ViaDefinitionImport
{
    /// <summary>The USB vendor and product a definition is for, from <c>vendorProductId</c> or the repository's <c>vendorId</c> and <c>productId</c>.</summary>
    public static (int VendorId, int ProductId)? UsbIds(JsonElement root)
    {
        if (root.ValueKind != JsonValueKind.Object) return null;
        if (root.TryGetProperty("vendorProductId", out var both) && both.ValueKind == JsonValueKind.Number && both.TryGetInt64(out var v))
            return ((int)((v >> 16) & 0xFFFF), (int)(v & 0xFFFF));
        var vendor = Hex(root, "vendorId");
        var product = Hex(root, "productId");
        return vendor != null && product != null ? (vendor.Value, product.Value) : null;
    }

    public static (int VendorId, int ProductId)? UsbIds(byte[] json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json, new JsonDocumentOptions { AllowTrailingCommas = true, CommentHandling = JsonCommentHandling.Skip });
            return UsbIds(doc.RootElement);
        }
        catch (JsonException) { return null; }
    }

    private static int? Hex(JsonElement e, string name)
    {
        if (!e.TryGetProperty(name, out var v)) return null;
        if (v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var n)) return n;
        if (v.ValueKind != JsonValueKind.String) return null;
        var s = (v.GetString() ?? "").Trim();
        if (s.StartsWith("0x", StringComparison.OrdinalIgnoreCase)) s = s.Substring(2);
        return s.Length > 0 && s.All(Uri.IsHexDigit) && int.TryParse(s, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var h) ? h : null;
    }

    // ---- keyboard-layout-editor keymap

    /// <summary>
    /// Walks the keymap the way keyboard-layout-editor does: a cursor that moves along each row, properties that apply to the next
    /// key, and rotation about a chosen point.
    /// </summary>
    internal static (List<ViaKey> Keys, Dictionary<int, Dictionary<int, List<ViaKey>>> OptionKeys) ParseKeymap(JsonElement rows)
    {
        var keys = new List<ViaKey>();
        var optionKeys = new Dictionary<int, Dictionary<int, List<ViaKey>>>();
        double x = 0, y = 0, r = 0, rx = 0, ry = 0;
        foreach (var row in rows.EnumerateArray())
        {
            if (row.ValueKind != JsonValueKind.Array) continue;
            double w = 1, h = 1;
            var decal = false;
            foreach (var item in row.EnumerateArray())
            {
                if (item.ValueKind == JsonValueKind.Object)
                {
                    double? Number(string key) => item.TryGetProperty(key, out var n) && n.ValueKind == JsonValueKind.Number && n.TryGetDouble(out var d) ? d : null;
                    if (Number("r") is double vr) r = vr;
                    if (Number("rx") is double vrx) { rx = vrx; x = vrx; y = ry; }
                    if (Number("ry") is double vry) { ry = vry; y = vry; x = rx; }
                    if (Number("x") is double vx) x += vx;
                    if (Number("y") is double vy) y += vy;
                    if (Number("w") is double vw) w = vw;
                    if (Number("h") is double vh) h = vh;
                    if (item.TryGetProperty("d", out var dv) && (dv.ValueKind == JsonValueKind.True || dv.ValueKind == JsonValueKind.False)) decal = dv.ValueKind == JsonValueKind.True;
                    continue;
                }
                if (item.ValueKind != JsonValueKind.String) continue;
                var text = item.GetString() ?? "";
                var keyX = x; var keyW = w; var keyH = h; var keyDecal = decal;
                // The cursor moves on whether or not this label is a key.
                x += w; w = 1; h = 1; decal = false;

                var labels = text.Split('\n');
                var position = ParseInts(labels[0]);
                if (position.Count != 2) continue;
                int? ei = null;
                // A knob is listed as one key whose position is its push and whose "e<n>" label names the encoder; the turns are stored apart from the matrix.
                if (labels.Length > 9 && labels[9].StartsWith('e')) ei = int.TryParse(labels[9].AsSpan(1), NumberStyles.None, CultureInfo.InvariantCulture, out var n) ? n : 0;
                var key = new ViaKey { Row = position[0], Col = position[1], X = keyX, Y = y, W = keyW, H = keyH, R = r, Rx = rx, Ry = ry, Decal = keyDecal, Ei = ei };
                // The layout option is "group,choice" in the fourth legend (VIA's own files, such as the Keyball's, put it there) or, as the Mac reads it, the ninth.
                foreach (var index in new[] { 3, 8 })
                {
                    if (labels.Length <= index) continue;
                    var choice = ParseInts(labels[index]);
                    if (choice.Count != 2) continue;
                    if (!optionKeys.TryGetValue(choice[0], out var group)) optionKeys[choice[0]] = group = new Dictionary<int, List<ViaKey>>();
                    if (!group.TryGetValue(choice[1], out var list)) group[choice[1]] = list = new List<ViaKey>();
                    list.Add(key);
                    goto next;
                }
                keys.Add(key);
                next:;
            }
            y += 1; x = rx;
        }
        return (keys, optionKeys);
    }

    /// <summary>"3,4" as [3, 4]; anything that is not a number is skipped, as the Mac does.</summary>
    private static List<int> ParseInts(string text) =>
        text.Split(',').Select(p => p.Trim()).Where(p => p.Length > 0 && int.TryParse(p, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out _))
            .Select(p => int.Parse(p, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture)).ToList();

    // ---- names

    private static readonly Dictionary<string, string> KnownNames = new()
    {
        ["4f57-4110"] = "QK Alice Duo",
        ["3434-08d0"] = "Keychron Q13 Max",
        ["3434-0800"] = "Keychron Q0 Max",
        ["5957-0100"] = "Keyball61",
    };

    /// <summary>Keyboards with a pointing device built in, by file key: the device kind the pointing device has (the Keyball61's trackball is a USB mouse with the keyboard's ids).</summary>
    private static readonly Dictionary<string, string> BuiltInPointers = new() { ["5957-0100"] = "usb-5957-0100" };

    /// <summary>The kind of the pointing device built into this keyboard, or null if it has none.</summary>
    public static string? PointerKindFor(int vendorId, int productId) =>
        BuiltInPointers.TryGetValue($"{vendorId:x4}-{productId:x4}", out var kind) ? kind : null;

    /// <summary>The name to show for a keyboard: a few boards have a proper name, and a shouty one (QK ALICE) is tidied.</summary>
    public static string DisplayName(int vendorId, int productId, string definitionName)
    {
        if (KnownNames.TryGetValue($"{vendorId:x4}-{productId:x4}", out var known)) return known;
        var trimmed = definitionName.Trim();
        if (vendorId == 0x3434)
        {
            // Keychron's definitions name the variant ("Keychron Q13 Max ANSI Knob"); the board is the part before it.
            var variant = new HashSet<string> { "ansi", "iso", "jis", "knob", "encoder", "rgb", "white", "backlight" };
            var words = trimmed.Split(' ', StringSplitOptions.RemoveEmptyEntries).ToList();
            while (words.Count > 1 && variant.Contains(words[^1].ToLowerInvariant())) words.RemoveAt(words.Count - 1);
            trimmed = string.Join(" ", words);
        }
        if (trimmed.Length == 0 || trimmed != trimmed.ToUpperInvariant() || !trimmed.Any(char.IsLetter)) return trimmed;
        return string.Join(" ", trimmed.Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(word =>
            word.Any(char.IsDigit) || word.Length <= 2 ? word : word.Substring(0, 1) + word.Substring(1).ToLowerInvariant()));
    }

    /// <summary>Does a name look as if nobody chose it (all capitals, as a keyboard reports itself)?</summary>
    public static bool LooksUnchosen(string name) => name.Length > 0 && name == name.ToUpperInvariant() && name.Any(char.IsLetter);

    /// <summary>The kind string a keyboard has in the config: <c>kbd-4f57-4110</c>, as on the Mac.</summary>
    public static string Kind(int vendorId, int productId) => $"kbd-{vendorId:x4}-{productId:x4}";

    /// <summary>A definition's file key: <c>4f57-4110</c>.</summary>
    public static string FileKey(int vendorId, int productId) => $"{vendorId:x4}-{productId:x4}";

    /// <summary>The ids in a kind string (<c>kbd-4f57-4110</c>), or null if it is not a keyboard kind.</summary>
    public static (int VendorId, int ProductId)? IdsOfKind(string? kind)
    {
        if (kind == null || !kind.StartsWith("kbd-", StringComparison.Ordinal)) return null;
        var parts = kind.Split('-');
        if (parts.Length != 3 || parts[1].Length != 4 || parts[2].Length != 4) return null;
        return int.TryParse(parts[1], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var v) && int.TryParse(parts[2], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var p) ? (v, p) : null;
    }
}

/// <summary>
/// Finding a board's definition in VIA's public repository (github.com/the-via/keyboards): the file names say which board they are
/// for, not which USB ids, so the likely ones are fetched and checked. The fetching is the Windows part; the ranking is here.
/// </summary>
public static class ViaRepository
{
    /// <summary>The repository's definition files that probably belong to a board with this name, best first.</summary>
    public static List<string> Candidates(IEnumerable<string> paths, IEnumerable<string> names, int limit = 40)
    {
        var words = new HashSet<string>(names.SelectMany(Tokens));
        if (words.Count == 0) return new List<string>();
        var scored = new List<(string Path, int Score)>();
        foreach (var path in paths)
        {
            if (!path.StartsWith("v3/", StringComparison.Ordinal) || !path.EndsWith(".json", StringComparison.Ordinal)) continue;
            // A path word that is a name word scores fully; one folded into a longer name word ("q1" in "q1v2") scores half.
            var score = new HashSet<string>(Tokens(path)).Sum(t =>
            {
                if (words.Contains(t)) return 2;
                return words.Any(w => w.Length > t.Length && w.Contains(t, StringComparison.Ordinal)) ? 1 : 0;
            });
            if (score > 0) scored.Add((path, score));
        }
        return scored.OrderByDescending(s => s.Score).ThenBy(s => s.Path.Length).Take(limit).Select(s => s.Path).ToList();
    }

    /// <summary>The folders of a firmware repository (<c>q13_max</c>, <c>k8_pro</c>) that probably belong to a board with this name, best first.</summary>
    public static List<string> RankDirectories(IEnumerable<string> directories, IEnumerable<string> names, int limit = 12)
    {
        var words = new HashSet<string>(names.SelectMany(Tokens));
        if (words.Count == 0) return new List<string>();
        var scored = new List<(string Dir, int Score)>();
        foreach (var dir in directories)
        {
            var parts = Tokens(dir).ToList();
            if (parts.Count == 0) continue;
            var score = new HashSet<string>(parts).Sum(t =>
            {
                if (words.Contains(t)) return 2;
                return words.Any(w => w.Length > t.Length && w.Contains(t, StringComparison.Ordinal)) ? 1 : 0;
            });
            // A folder named for fewer words than the board's name (q13 for "Q13 Max") is a worse fit than one that names them all.
            var missing = parts.Count(p => !words.Contains(p));
            if (score > 0) scored.Add((dir, score * 10 - missing));
        }
        return scored.OrderByDescending(s => s.Score).ThenBy(s => s.Dir, StringComparer.Ordinal).Take(limit).Select(s => s.Dir).ToList();
    }

    /// <summary>The words of a board's title, for matching against a file name.</summary>
    public static List<string> TokensForTitle(string title) => Tokens(title).ToList();

    private static readonly HashSet<string> Skip = new() { "v3", "json", "the", "keyboard", "keyboards", "usb", "hid", "via", "qmk", "rgb", "ansi", "iso" };

    /// <summary>Lower-case words of a name or path, skipping filler.</summary>
    internal static IEnumerable<string> Tokens(string text)
    {
        var words = new List<string>();
        var current = new System.Text.StringBuilder();
        foreach (var ch in text.ToLowerInvariant())
        {
            if (char.IsLetterOrDigit(ch)) current.Append(ch);
            else if (current.Length > 0) { words.Add(current.ToString()); current.Clear(); }
        }
        if (current.Length > 0) words.Add(current.ToString());
        return words.Where(w => w.Length >= 2 && !Skip.Contains(w));
    }
}
