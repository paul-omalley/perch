using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;

namespace Perch.Keyboards.Core;

public enum ViaLayoutProblem
{
    NotALayout, DifferentKeyboard, LayerCount, KeyCount, UnknownKeycodes, MacroCount, MacroUnreadable, MacroUnstorable, EncoderShape, OlderProtocol, Hazardous, NotRead, NativeUnreadable, NativeUnsupported,
}

/// <summary>Why a saved layout cannot be used. The messages are plain sentences and never include macro text.</summary>
public sealed class ViaLayoutException : Exception
{
    public ViaLayoutProblem Problem { get; }
    public int A { get; }
    public int B { get; }
    public IReadOnlyList<string> Names { get; }
    public string? KeyboardName { get; }

    public ViaLayoutException(ViaLayoutProblem problem, string message, int a = 0, int b = 0, IReadOnlyList<string>? names = null, string? keyboardName = null) : base(message)
    {
        Problem = problem; A = a; B = b; Names = names ?? Array.Empty<string>(); KeyboardName = keyboardName;
    }

    public static ViaLayoutException NotALayout() => new(ViaLayoutProblem.NotALayout, "That file is not a saved VIA layout.");
    public static ViaLayoutException DifferentKeyboard(string name) => new(ViaLayoutProblem.DifferentKeyboard, $"That layout was saved for a different keyboard ({name}).", keyboardName: name);
    public static ViaLayoutException LayerCount(int file, int keyboard) => new(ViaLayoutProblem.LayerCount, $"That layout has {file} layers and this keyboard has {keyboard}.", file, keyboard);
    public static ViaLayoutException KeyCount(int layer, int file, int keyboard) => new(ViaLayoutProblem.KeyCount, $"Layer {layer} of that layout has {file} keys and this keyboard's has {keyboard}.", layer, file);
    public static ViaLayoutException UnknownKeycodes(IReadOnlyList<string> names) =>
        new(ViaLayoutProblem.UnknownKeycodes, $"That layout uses keys Perch cannot read: {string.Join(", ", names.Take(5))}{(names.Count > 5 ? " and more" : "")}.", names: names);
    public static ViaLayoutException MacroCount(int file, int keyboard) => new(ViaLayoutProblem.MacroCount, $"That layout has {file} macros and this keyboard has {keyboard}.", file, keyboard);
    public static ViaLayoutException MacroUnreadable(int index) => new(ViaLayoutProblem.MacroUnreadable, $"Macro {index} in that layout could not be read.", index);
    public static ViaLayoutException MacroUnstorable(int index) => new(ViaLayoutProblem.MacroUnstorable, $"Macro {index} holds something this keyboard cannot store.", index);
    public static ViaLayoutException NotRead() => new(ViaLayoutProblem.NotRead, "The keyboard has not been read yet (or is restarting), so Perch cannot tell what a layout would change.");
    public static ViaLayoutException Hazardous(IReadOnlyList<ushort> codes) =>
        new(ViaLayoutProblem.Hazardous, "That would put a key on this keyboard that restarts it, puts it into update mode or erases its settings ("
            + string.Join(", ", codes.Select(c => "0x" + c.ToString("X4"))) + "), so Perch will not load it. If you really want such a key, put it on by hand from the key list on the Keys page.", names: codes.Select(c => "0x" + c.ToString("X4")).ToList());
    public static ViaLayoutException NativeUnreadable(int count) =>
        new(ViaLayoutProblem.NativeUnreadable, $"That backup holds {count} native key action{(count == 1 ? "" : "s")} that Perch cannot read (a position that is not on this keyboard, or bytes that are not an action), so it will not restore it.", count);
    public static ViaLayoutException NativeUnsupported(int count) =>
        new(ViaLayoutProblem.NativeUnsupported, $"That backup holds {count} native key action{(count == 1 ? "" : "s")} that this keyboard cannot take, so Perch will not restore it.", count);
    public static ViaLayoutException HazardousNative(IReadOnlyList<string> names) =>
        new(ViaLayoutProblem.Hazardous, "That backup would put a native action on a key that restarts this keyboard or erases its settings (" + string.Join(", ", names) + "), so Perch will not restore it. If you really want such a key, put it on by hand from the Native tab of the key list.", names: names);
    public static ViaLayoutException EncoderShape() => new(ViaLayoutProblem.EncoderShape, "The knob settings in that layout do not fit this keyboard.");
    public static ViaLayoutException OlderProtocol(int version) =>
        new(ViaLayoutProblem.OlderProtocol, $"This keyboard uses an older version of VIA's protocol ({version}). Perch's key names are for protocol 12 and later, so it will not save or load layouts for it.", version);
}

/// <summary>What a layout file asks the keyboard to hold.</summary>
public sealed class ResolvedLayout
{
    public required ViaKeymap Keymap { get; init; }
    public List<List<MacroAction>>? Macros { get; init; }
    /// <summary>For each knob, for each layer: (anticlockwise, clockwise).</summary>
    public (ushort Ccw, ushort Cw)[][]? Encoders { get; init; }
}

/// <summary>
/// VIA's saved-layout file (<c>&lt;name&gt;.layout.json</c>): the keys of every layer by name, the macros as text, and what each knob does. A file
/// written here loads in VIA's configurator, and one written there loads here. When it has macros the file holds anything typed in them, so
/// it is only ever written because the person asked for exactly that, and its contents are never printed.
/// </summary>
public sealed class ViaLayoutFile : IEquatable<ViaLayoutFile>
{
    public string Name { get; set; } = "";
    public long VendorProductId { get; set; }
    public List<List<string>> Layers { get; set; } = new();
    public List<string>? Macros { get; set; }
    /// <summary>For each knob, for each layer: what a turn anticlockwise and clockwise do.</summary>
    public List<List<List<string>>>? Encoders { get; set; }

    public ViaLayoutFile() { }

    /// <summary>Build the file for a keyboard's state. Throws <see cref="ViaLayoutException"/> if a macro cannot be written as text.</summary>
    public ViaLayoutFile(string name, int vendorId, int productId, ViaKeymap keymap, IReadOnlyList<IReadOnlyList<MacroAction>>? macros,
                         (ushort Ccw, ushort Cw)[][] encoders, int protocolVersion)
    {
        var per = keymap.Rows * keymap.Cols;
        var layers = Enumerable.Range(0, keymap.Layers)
            .Select(l => Enumerable.Range(0, per).Select(i => ViaKeycodeNames.Name(keymap.Codes[l * per + i], protocolVersion)).ToList()).ToList();
        List<string>? texts = null;
        if (macros != null)
        {
            texts = new List<string>();
            for (var i = 0; i < macros.Count; i++)
                texts.Add(ViaMacroText.Expression(macros[i], protocolVersion) ?? throw ViaLayoutException.MacroUnstorable(i));
        }
        var knobs = encoders.Select(knob => knob.Select(t => new List<string> { ViaKeycodeNames.Name(t.Ccw, protocolVersion), ViaKeycodeNames.Name(t.Cw, protocolVersion) }).ToList()).ToList();
        Name = name; VendorProductId = (long)vendorId << 16 | (long)productId; Layers = layers; Macros = texts; Encoders = knobs.Count == 0 ? null : knobs;
    }

    // ---- writing

    private static string Str(string s) => JsonSerializer.Serialize(s, StringOptions);

    private static readonly JsonSerializerOptions StringOptions = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    /// <summary>The file as text. Keys are set out one matrix row to a line so it can be read and compared.</summary>
    public string Text(int columns)
    {
        string Rows(IReadOnlyList<string> items, string indent)
        {
            var width = Math.Max(1, columns);
            var lines = new List<string>();
            for (var start = 0; start < items.Count; start += width)
                lines.Add(indent + string.Join(", ", items.Skip(start).Take(width).Select(Str)));
            return string.Join(",\n", lines);
        }
        var parts = new List<string> { "  \"name\": " + Str(Name), "  \"vendorProductId\": " + VendorProductId };
        if (Macros != null) parts.Add("  \"macros\": [\n" + string.Join(",\n", Macros.Select(m => "    " + Str(m))) + "\n  ]");
        parts.Add("  \"layers\": [\n" + string.Join(",\n", Layers.Select(l => "    [\n" + Rows(l, "      ") + "\n    ]")) + "\n  ]");
        if (Encoders is { Count: > 0 })
        {
            var knobs = Encoders.Select(knob => "    [\n" + string.Join(",\n", knob.Select(t => "      [" + string.Join(", ", t.Select(Str)) + "]")) + "\n    ]");
            parts.Add("  \"encoders\": [\n" + string.Join(",\n", knobs) + "\n  ]");
        }
        return "{\n" + string.Join(",\n", parts) + "\n}\n";
    }

    // ---- reading

    public static ViaLayoutFile Read(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json, new JsonDocumentOptions { AllowTrailingCommas = true, CommentHandling = JsonCommentHandling.Skip });
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) throw ViaLayoutException.NotALayout();
            var file = new ViaLayoutFile();
            if (!root.TryGetProperty("name", out var name) || name.ValueKind != JsonValueKind.String) throw ViaLayoutException.NotALayout();
            file.Name = name.GetString() ?? "";
            if (!root.TryGetProperty("vendorProductId", out var vp) || vp.ValueKind != JsonValueKind.Number || !vp.TryGetInt64(out var id)) throw ViaLayoutException.NotALayout();
            file.VendorProductId = id;
            if (!root.TryGetProperty("layers", out var layers) || layers.ValueKind != JsonValueKind.Array) throw ViaLayoutException.NotALayout();
            file.Layers = layers.EnumerateArray().Select(l => StringList(l) ?? throw ViaLayoutException.NotALayout()).ToList();
            if (root.TryGetProperty("macros", out var macros) && macros.ValueKind == JsonValueKind.Array) file.Macros = StringList(macros) ?? throw ViaLayoutException.NotALayout();
            if (root.TryGetProperty("encoders", out var enc) && enc.ValueKind == JsonValueKind.Array)
                file.Encoders = enc.EnumerateArray().Select(knob => knob.ValueKind == JsonValueKind.Array
                    ? knob.EnumerateArray().Select(t => StringList(t) ?? throw ViaLayoutException.NotALayout()).ToList()
                    : throw ViaLayoutException.NotALayout()).ToList();
            if (file.Name.Length == 0 || file.Layers.Count == 0 || file.VendorProductId == 0) throw ViaLayoutException.NotALayout();
            return file;
        }
        catch (JsonException) { throw ViaLayoutException.NotALayout(); }
    }

    private static List<string>? StringList(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Array) return null;
        var list = new List<string>();
        foreach (var item in e.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.String) return null;
            list.Add(item.GetString() ?? "");
        }
        return list;
    }

    public static ViaLayoutFile Read(byte[] data) => Read(Encoding.UTF8.GetString(data));

    /// <summary>Check the file against the keyboard and turn its names into codes. Nothing is changed on the keyboard here.</summary>
    public ResolvedLayout Resolve(int vendorId, int productId, ViaKeymap current, int macroCount, int encoderCount, bool includeMacros)
    {
        if (VendorProductId != ((long)vendorId << 16 | (long)productId)) throw ViaLayoutException.DifferentKeyboard(Name);
        if (Layers.Count != current.Layers) throw ViaLayoutException.LayerCount(Layers.Count, current.Layers);
        var per = current.Rows * current.Cols;
        var codes = new List<ushort>();
        var unknown = new List<string>();
        ushort Code(string name)
        {
            if (name.Length == 0) return 0;
            if (ViaKeycodeNames.Code(name) is ushort c) return c;
            if (!unknown.Contains(name)) unknown.Add(name);
            return 0;
        }
        for (var l = 0; l < Layers.Count; l++)
        {
            if (Layers[l].Count != per) throw ViaLayoutException.KeyCount(l, Layers[l].Count, per);
            codes.AddRange(Layers[l].Select(Code));
        }
        List<List<MacroAction>>? macroList = null;
        if (includeMacros && Macros != null)
        {
            if (Macros.Count != macroCount) throw ViaLayoutException.MacroCount(Macros.Count, macroCount);
            macroList = new List<List<MacroAction>>();
            for (var i = 0; i < Macros.Count; i++) macroList.Add(ViaMacroText.Actions(Macros[i]) ?? throw ViaLayoutException.MacroUnreadable(i));
        }
        (ushort, ushort)[][]? knobs = null;
        if (Encoders != null && encoderCount > 0)
        {
            if (Encoders.Count != encoderCount || !Encoders.All(k => k.Count == current.Layers && k.All(t => t.Count == 2))) throw ViaLayoutException.EncoderShape();
            knobs = Encoders.Select(k => k.Select(t => (Code(t[0]), Code(t[1]))).ToArray()).ToArray();
        }
        if (unknown.Count > 0) throw ViaLayoutException.UnknownKeycodes(unknown);
        return new ResolvedLayout
        {
            Keymap = new ViaKeymap(current.Layers, current.Rows, current.Cols, codes.ToArray()),
            Macros = macroList,
            Encoders = knobs?.Select(k => k.Select(t => (t.Item1, t.Item2)).ToArray()).ToArray(),
        };
    }

    public bool Equals(ViaLayoutFile? o) =>
        o != null && Name == o.Name && VendorProductId == o.VendorProductId
        && Layers.Count == o.Layers.Count && Layers.Zip(o.Layers).All(p => p.First.SequenceEqual(p.Second))
        && (Macros == null ? o.Macros == null : o.Macros != null && Macros.SequenceEqual(o.Macros))
        && (Encoders == null ? o.Encoders == null : o.Encoders != null && Encoders.Count == o.Encoders.Count
            && Encoders.Zip(o.Encoders).All(k => k.First.Count == k.Second.Count && k.First.Zip(k.Second).All(t => t.First.SequenceEqual(t.Second))));
    public override bool Equals(object? obj) => Equals(obj as ViaLayoutFile);
    public override int GetHashCode() => HashCode.Combine(Name, VendorProductId, Layers.Count);

    /// <summary>Never the macro text.</summary>
    public override string ToString() => $"layout {Name}: {Layers.Count} layers" + (Macros != null ? $", {Macros.Count} macros" : "");
}
