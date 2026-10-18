using System.Text.Json;

namespace Perch.Keyboards.Core;

public enum ViaDefinitionProblem { NotJson, NoLayout, TooLarge }

public sealed class ViaDefinitionException : Exception
{
    public ViaDefinitionProblem Problem { get; }
    public ViaDefinitionException(ViaDefinitionProblem problem, string? detail = null)
        : base(detail ?? (problem == ViaDefinitionProblem.NotJson ? "That file is not a VIA keyboard definition (it is not JSON)." : "That file has no key layout, so it is not a VIA keyboard definition."))
    { Problem = problem; }
}

/// <summary>One key: its matrix position and where it is drawn, in key units. Rotation is about (Rx, Ry).</summary>
public sealed class ViaKey : IEquatable<ViaKey>
{
    public int Row { get; init; }
    public int Col { get; init; }
    public double X { get; init; }
    public double Y { get; init; }
    public double W { get; init; } = 1;
    public double H { get; init; } = 1;
    public double R { get; init; }
    public double Rx { get; init; }
    public double Ry { get; init; }
    /// <summary>A decal is drawn but is not a key.</summary>
    public bool Decal { get; init; }
    /// <summary>For a knob's push: which rotary encoder this key belongs to. Its turns are stored apart from the matrix.</summary>
    public int? Ei { get; init; }

    /// <summary>The four corners in key units, rotated about (Rx, Ry).</summary>
    public (double X, double Y)[] Corners()
    {
        var pts = new[] { (X, Y), (X + W, Y), (X + W, Y + H), (X, Y + H) };
        if (R == 0) return pts;
        var a = R * Math.PI / 180;
        var c = Math.Cos(a);
        var s = Math.Sin(a);
        return pts.Select(p =>
        {
            var dx = p.Item1 - Rx;
            var dy = p.Item2 - Ry;
            return (Rx + dx * c - dy * s, Ry + dx * s + dy * c);
        }).ToArray();
    }

    public (double X, double Y) Center()
    {
        var c = Corners();
        return (c.Sum(p => p.X) / 4, c.Sum(p => p.Y) / 4);
    }

    public bool Equals(ViaKey? o) =>
        o != null && Row == o.Row && Col == o.Col && X == o.X && Y == o.Y && W == o.W && H == o.H && R == o.R && Rx == o.Rx && Ry == o.Ry && Decal == o.Decal && Ei == o.Ei;
    public override bool Equals(object? obj) => Equals(obj as ViaKey);
    public override int GetHashCode() => HashCode.Combine(Row, Col, X, Y, W, H);
    public override string ToString() => $"key {Row},{Col} at {X:0.##},{Y:0.##}";
}

/// <summary>A layout option's label: a plain name (a switch) or [name, choice, choice...] (a choice list).</summary>
public sealed class ViaOptionLabel
{
    public string Name { get; }
    public IReadOnlyList<string> Choices { get; }
    public ViaOptionLabel(string name, IReadOnlyList<string> choices) { Name = name; Choices = choices; }
}

public sealed class ViaCustomKeycode
{
    public string Name { get; init; } = "";
    public string? Title { get; init; }
    public string? ShortName { get; init; }
}

/// <summary>
/// A keyboard's VIA definition (the JSON its configurator loads): matrix size, where each key sits, which keys the layout options
/// add or swap, custom keycodes, and the lighting menus. Reads both forms: a plain key list (QwertyKeys' configurator serves
/// those) and VIA's public repository form, a keyboard-layout-editor keymap with the USB ids as hex strings.
/// </summary>
public sealed class ViaDefinition
{
    /// <summary>Limits a definition must stay inside. A keyboard's own file is far smaller; anything bigger is broken or hostile and is refused.</summary>
    public const int MaxMatrixRows = 32, MaxMatrixCols = 64, MaxKeys = 512, MaxEncoders = 8, MaxCustomKeycodes = 64, MaxOptionGroups = 16, MaxMenuControls = 400;

    public string Name { get; private set; } = "";
    public long? VendorProductId { get; private set; }
    public int MatrixRows { get; private set; }
    public int MatrixCols { get; private set; }
    public IReadOnlyList<ViaCustomKeycode> CustomKeycodes { get; private set; } = Array.Empty<ViaCustomKeycode>();
    public IReadOnlyList<ViaOptionLabel> Labels { get; private set; } = Array.Empty<ViaOptionLabel>();
    public IReadOnlyList<ViaKey> Keys { get; private set; } = Array.Empty<ViaKey>();
    /// <summary>For each option group (by index), the keys each choice adds.</summary>
    public IReadOnlyDictionary<int, IReadOnlyDictionary<int, IReadOnlyList<ViaKey>>> OptionKeys { get; private set; } =
        new Dictionary<int, IReadOnlyDictionary<int, IReadOnlyList<ViaKey>>>();
    /// <summary>The keyboard's own menus (lighting, settings), as far as this version can read them.</summary>
    public IReadOnlyList<ViaMenu> Menus { get; private set; } = Array.Empty<ViaMenu>();

    public int? VendorId => VendorProductId is long v ? (int)((v >> 16) & 0xFFFF) : null;
    public int? ProductId => VendorProductId is long v ? (int)(v & 0xFFFF) : null;

    // ---- reading

    /// <summary>A definition from either form. Throws <see cref="ViaDefinitionException"/> for something that is not one.</summary>
    public static ViaDefinition Parse(byte[] json) => Parse(System.Text.Encoding.UTF8.GetString(json));

    public static ViaDefinition Parse(string json)
    {
        JsonDocument doc;
        try { doc = JsonDocument.Parse(json, new JsonDocumentOptions { AllowTrailingCommas = true, CommentHandling = JsonCommentHandling.Skip }); }
        catch (JsonException) { throw new ViaDefinitionException(ViaDefinitionProblem.NotJson); }
        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) throw new ViaDefinitionException(ViaDefinitionProblem.NotJson);
            if (!root.TryGetProperty("layouts", out var layouts) || layouts.ValueKind != JsonValueKind.Object) throw new ViaDefinitionException(ViaDefinitionProblem.NoLayout);

            var def = new ViaDefinition { Name = Str(root, "name") ?? "" };
            def.VendorProductId = ViaDefinitionImport.UsbIds(root) is var ids && ids != null ? ((long)ids.Value.VendorId << 16 | (long)ids.Value.ProductId) : null;
            if (root.TryGetProperty("matrix", out var matrix) && matrix.ValueKind == JsonValueKind.Object)
            {
                def.MatrixRows = Int(matrix, "rows") ?? 0;
                def.MatrixCols = Int(matrix, "cols") ?? 0;
            }
            def.CustomKeycodes = ReadCustomKeycodes(root);

            var labels = new List<ViaOptionLabel>();
            if (layouts.TryGetProperty("labels", out var lab) && lab.ValueKind == JsonValueKind.Array)
                foreach (var item in lab.EnumerateArray()) labels.Add(ReadLabel(item));
            def.Labels = labels;

            if (layouts.TryGetProperty("keys", out var keys) && keys.ValueKind == JsonValueKind.Array)
            {
                def.Keys = keys.EnumerateArray().Select(ReadKey).Where(k => k != null).Select(k => k!).ToList();
                var option = new Dictionary<int, IReadOnlyDictionary<int, IReadOnlyList<ViaKey>>>();
                if (layouts.TryGetProperty("optionKeys", out var ok) && ok.ValueKind == JsonValueKind.Object)
                    foreach (var group in ok.EnumerateObject())
                    {
                        if (!int.TryParse(group.Name, out var g) || group.Value.ValueKind != JsonValueKind.Object) continue;
                        var choices = new Dictionary<int, IReadOnlyList<ViaKey>>();
                        foreach (var choice in group.Value.EnumerateObject())
                        {
                            if (!int.TryParse(choice.Name, out var c) || choice.Value.ValueKind != JsonValueKind.Array) continue;
                            choices[c] = choice.Value.EnumerateArray().Select(ReadKey).Where(k => k != null).Select(k => k!).ToList();
                        }
                        option[g] = choices;
                    }
                def.OptionKeys = option;
            }
            else if (layouts.TryGetProperty("keymap", out var keymap) && keymap.ValueKind == JsonValueKind.Array)
            {
                var parsed = ViaDefinitionImport.ParseKeymap(keymap);
                def.Keys = parsed.Keys;
                def.OptionKeys = parsed.OptionKeys.ToDictionary(g => g.Key, g => (IReadOnlyDictionary<int, IReadOnlyList<ViaKey>>)g.Value.ToDictionary(c => c.Key, c => (IReadOnlyList<ViaKey>)c.Value));
            }
            else throw new ViaDefinitionException(ViaDefinitionProblem.NoLayout);

            def.Menus = ReadMenus(root);
            def.CheckLimits();
            return def;
        }
    }

    private void CheckLimits()
    {
        static ViaDefinitionException Big(string what) => new(ViaDefinitionProblem.TooLarge, "That definition is far bigger than any keyboard's (" + what + "), so Perch will not use it.");
        if (MatrixRows > MaxMatrixRows || MatrixCols > MaxMatrixCols) throw Big($"a {MatrixRows} by {MatrixCols} key matrix");
        var keyCount = Keys.Count + OptionKeys.Values.Sum(g => g.Values.Sum(k => k.Count));
        if (keyCount > MaxKeys) throw Big($"{keyCount} keys");
        if (EncoderCount > MaxEncoders) throw Big($"{EncoderCount} knobs");
        if (CustomKeycodes.Count > MaxCustomKeycodes) throw Big($"{CustomKeycodes.Count} custom keys");
        if (Labels.Count > MaxOptionGroups || OptionKeys.Count > MaxOptionGroups) throw Big("too many layout options");
        if (OptionChoiceCounts.Sum(BitWidth) > 32) throw Big("too many layout options");
        var controls = Menus.Sum(m => m.Controls.Count());
        if (controls > MaxMenuControls) throw Big($"{controls} menu controls");
    }

    public static ViaDefinition? TryParse(byte[] json)
    {
        try { return Parse(json); } catch (ViaDefinitionException) { return null; }
    }

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static int? Int(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) ? (int)d : null;

    private static double? Num(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) ? d : null;

    private static ViaKey? ReadKey(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Object) return null;
        if (Int(e, "row") is not int row || Int(e, "col") is not int col || Num(e, "x") is not double x || Num(e, "y") is not double y) return null;
        return new ViaKey
        {
            Row = row, Col = col, X = x, Y = y,
            W = Num(e, "w") ?? 1, H = Num(e, "h") ?? 1, R = Num(e, "r") ?? 0, Rx = Num(e, "rx") ?? 0, Ry = Num(e, "ry") ?? 0,
            Decal = e.TryGetProperty("d", out var d) && d.ValueKind == JsonValueKind.True,
            Ei = Int(e, "ei"),
        };
    }

    private static ViaOptionLabel ReadLabel(JsonElement e)
    {
        if (e.ValueKind == JsonValueKind.String) return new ViaOptionLabel(e.GetString() ?? "", Array.Empty<string>());
        if (e.ValueKind == JsonValueKind.Array)
        {
            var parts = e.EnumerateArray().Select(p => p.ValueKind == JsonValueKind.String ? p.GetString() ?? "" : "").ToList();
            return new ViaOptionLabel(parts.FirstOrDefault() ?? "", parts.Skip(1).ToList());
        }
        return new ViaOptionLabel("", Array.Empty<string>());
    }

    private static List<ViaCustomKeycode> ReadCustomKeycodes(JsonElement root)
    {
        var list = new List<ViaCustomKeycode>();
        if (!root.TryGetProperty("customKeycodes", out var c) || c.ValueKind != JsonValueKind.Array) return list;
        foreach (var item in c.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.Object || Str(item, "name") is not string name) continue;
            list.Add(new ViaCustomKeycode { Name = name, Title = Str(item, "title"), ShortName = Str(item, "shortName") });
        }
        return list;
    }

    private static List<ViaMenu> ReadMenus(JsonElement root)
    {
        var list = new List<ViaMenu>();
        if (!root.TryGetProperty("menus", out var m) || m.ValueKind != JsonValueKind.Array) return list;
        foreach (var item in m.EnumerateArray())
        {
            var menu = ViaMenu.Read(item);
            if (menu != null) list.Add(menu);
        }
        return list;
    }

    // ---- layout options

    /// <summary>How many choices each option group has (2 for a switch).</summary>
    public IReadOnlyList<int> OptionChoiceCounts =>
        Labels.Select((label, i) =>
        {
            if (label.Choices.Count > 0) return label.Choices.Count;
            return Math.Max(2, OptionKeys.TryGetValue(i, out var group) ? group.Count : 2);
        }).ToList();

    /// <summary>Unpack the keyboard's layout-options value: the first group sits in the highest bits.</summary>
    public List<int> SelectedOptions(uint value)
    {
        var widths = OptionChoiceCounts.Select(BitWidth).ToList();
        var shift = widths.Sum();
        var result = new List<int>();
        foreach (var w in widths)
        {
            shift -= w;
            result.Add((int)((value >> shift) & ((1u << w) - 1)));
        }
        return result;
    }

    public uint PackOptions(IReadOnlyList<int> choices)
    {
        uint v = 0;
        var counts = OptionChoiceCounts;
        for (var i = 0; i < counts.Count; i++)
        {
            var w = BitWidth(counts[i]);
            var choice = i < choices.Count ? Math.Clamp(choices[i], 0, Math.Max(0, counts[i] - 1)) : 0;
            v = v << w | (uint)choice;
        }
        return v;
    }

    internal static int BitWidth(int choices) => choices <= 2 ? 1 : (int)Math.Ceiling(Math.Log2(choices));

    // ---- keys

    /// <summary>How many rotary encoders (knobs) the keyboard has.</summary>
    public int EncoderCount
    {
        get
        {
            var all = Keys.Concat(OptionKeys.Values.SelectMany(g => g.Values.SelectMany(k => k)));
            var max = all.Where(k => k.Ei != null).Select(k => k.Ei!.Value).DefaultIfEmpty(-1).Max();
            return max + 1;
        }
    }

    /// <summary>The keys to draw for the chosen layout options: the base keys, plus each group's chosen keys.</summary>
    public List<ViaKey> VisibleKeys(IReadOnlyList<int> options)
    {
        var keys = Keys.Where(k => !k.Decal).ToList();
        foreach (var group in OptionKeys.Keys.OrderBy(k => k))
        {
            var choice = group < options.Count ? options[group] : 0;
            if (OptionKeys[group].TryGetValue(choice, out var extra)) keys.AddRange(extra);
        }
        return keys;
    }

    /// <summary>The box around all the keys (key units): left, top, width, height.</summary>
    public static (double X, double Y, double W, double H) Bounds(IEnumerable<ViaKey> keys)
    {
        var pts = keys.SelectMany(k => k.Corners()).ToList();
        if (pts.Count == 0) return (0, 0, 0, 0);
        var minX = pts.Min(p => p.X); var maxX = pts.Max(p => p.X);
        var minY = pts.Min(p => p.Y); var maxY = pts.Max(p => p.Y);
        return (minX, minY, maxX - minX, maxY - minY);
    }
}
