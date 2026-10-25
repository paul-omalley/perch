using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Keyboards.Core;

/// <summary>What a Keychron board holds beyond VIA, as a snapshot keeps it (the Mac's <c>KeychronSnapshot</c>, the same JSON).</summary>
public sealed class KeychronSnapshot
{
    [JsonPropertyName("debounceType")] public int? DebounceType { get; set; }
    [JsonPropertyName("debounceMilliseconds")] public int? DebounceMilliseconds { get; set; }
    /// <summary>Each pair: type, first key, second key.</summary>
    [JsonPropertyName("snapClicks")] public List<List<int>> SnapClicks { get; set; } = new();
    [JsonPropertyName("backlightSeconds")] public int? BacklightSeconds { get; set; }
    [JsonPropertyName("sleepSeconds")] public int? SleepSeconds { get; set; }

    public bool SameAs(KeychronSnapshot? o) =>
        o != null && DebounceType == o.DebounceType && DebounceMilliseconds == o.DebounceMilliseconds && BacklightSeconds == o.BacklightSeconds && SleepSeconds == o.SleepSeconds
        && SnapClicks.Count == o.SnapClicks.Count && SnapClicks.Zip(o.SnapClicks).All(p => p.First.SequenceEqual(p.Second));
}

/// <summary>
/// Everything Perch can read back from one keyboard, as History keeps it and as sync and backups carry it: keys, knobs, layout choices, lighting and settings values,
/// Keychron's extras and RMK native key actions. The same JSON the Mac writes for <c>KeyboardState</c> (History) and <c>KeyboardSyncState</c> (the <c>keyboard/&lt;id&gt;</c> item).
/// <b>Macros are never part of this.</b> They can hold passwords, so they only ever go into a backup sealed with a passphrase, and never to disk in the clear: the
/// Mac's History keeps the raw macro buffer, this PC's does not. <see cref="MacroCount"/> is the number of macros and nothing else.
/// </summary>
public sealed class KeyboardState
{
    /// <summary>The keyboard's name, set only for the sync item (<c>keyboard/&lt;id&gt;</c>), as the Mac does.</summary>
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("vendorID")] public int VendorID { get; set; }
    [JsonPropertyName("productID")] public int ProductID { get; set; }
    [JsonPropertyName("protocolVersion")] public int ProtocolVersion { get; set; }
    [JsonPropertyName("layers")] public int Layers { get; set; }
    [JsonPropertyName("rows")] public int Rows { get; set; }
    [JsonPropertyName("cols")] public int Cols { get; set; }
    [JsonPropertyName("codes")] public List<ushort> Codes { get; set; } = new();
    [JsonPropertyName("layoutOptions")] public List<int> LayoutOptions { get; set; } = new();
    /// <summary>The number of macros, in History only (the sync item has none).</summary>
    [JsonPropertyName("macroCount")] public int? MacroCount { get; set; }
    /// <summary>Knob by knob, layer by layer: anticlockwise then clockwise. Null for a keyboard with no knob.</summary>
    [JsonPropertyName("encoders")] public List<ushort>? Encoders { get; set; }
    /// <summary>The keyboard's own lighting and settings menus, by control name.</summary>
    [JsonPropertyName("menuValues")] public SortedDictionary<string, int> MenuValues { get; set; } = new(StringComparer.Ordinal);
    [JsonPropertyName("keychron")] public KeychronSnapshot? Keychron { get; set; }
    /// <summary>RMK native key actions by position, the firmware's own bytes in hex. Null where the keyboard has none to give; an empty list says "none were set".</summary>
    [JsonPropertyName("nativeActions")] public List<NativeActionEntry>? NativeActions { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    private static readonly JsonSerializerOptions Options = new()
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        PropertyNameCaseInsensitive = true,
        // The native action entries use the same names as the backup file's (layer, row, col, hex).
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
    };

    public int KeyCount => Layers * Rows * Cols;

    /// <summary>
    /// The setting a keyboard's own Windows/macOS switch changes (the QK Alice Duo's "swap Alt and GUI"). It says where a switch sits, not how the keyboard is set up, so two
    /// machines that find it at different positions do not count as holding different keyboards, and a restore never writes it.
    /// </summary>
    public const string SwitchSetting = "id_cp_magic_alt_gui";

    /// <summary>The state as JSON, never with macros.</summary>
    public JsonElement ToElement() => JsonSerializer.SerializeToElement(Copy(), Options);

    /// <summary>The <c>keyboard/&lt;id&gt;</c> item as the Mac reads it: the same fields plus the name, and no macro count.</summary>
    public JsonElement ToSyncElement(string name)
    {
        var copy = Copy();
        copy.Name = name; copy.MacroCount = null;
        return JsonSerializer.SerializeToElement(copy, Options);
    }

    private KeyboardState Copy() => new()
    {
        Name = Name, VendorID = VendorID, ProductID = ProductID, ProtocolVersion = ProtocolVersion, Layers = Layers, Rows = Rows, Cols = Cols,
        Codes = Codes, LayoutOptions = LayoutOptions, MacroCount = MacroCount, Encoders = Encoders, MenuValues = MenuValues, Keychron = Keychron,
        NativeActions = NativeActions,
    };

    /// <summary>Read a state back (from History, or a <c>keyboard/&lt;id&gt;</c> item). Null if it is not one, or is too big or inconsistent to be this keyboard's.</summary>
    public static KeyboardState? FromElement(JsonElement e)
    {
        try
        {
            if (e.ValueKind != JsonValueKind.Object) return null;
            var s = e.Deserialize<KeyboardState>(Options);
            if (s == null || s.Layers <= 0 || s.Rows <= 0 || s.Cols <= 0 || s.Layers > 64 || s.Rows > 64 || s.Cols > 128) return null;
            if (s.Codes.Count != s.KeyCount) return null;
            s.Extra = null;
            s.MenuValues ??= new SortedDictionary<string, int>(StringComparer.Ordinal);
            s.LayoutOptions ??= new List<int>();
            if (s.Encoders != null && s.Encoders.Count % Math.Max(1, s.Layers * 2) != 0) return null;
            return s;
        }
        catch (Exception ex) when (ex is JsonException or NotSupportedException or InvalidOperationException) { return null; }
    }

    /// <summary>A copy without some of the lighting and settings values (ones that are not to be restored, such as the setting the keyboard's own switch changes).</summary>
    public KeyboardState WithoutMenuValues(params string[] names)
    {
        var copy = Copy();
        copy.MenuValues = new SortedDictionary<string, int>(MenuValues.Where(p => !names.Contains(p.Key)).ToDictionary(p => p.Key, p => p.Value), StringComparer.Ordinal);
        return copy;
    }

    /// <summary>The same keys, knobs, layout choices, values, Keychron settings and native actions (the name and macro count do not count).</summary>
    public bool SameAs(KeyboardState? o) => SameAs(o, 0);

    /// <summary>
    /// The same, except that a lighting or settings value may differ by up to <paramref name="menuTolerance"/> steps. A keyboard rescales some values a little on the way in, so a state put
    /// back from another machine reads a step or two off what was sent; sync uses a small tolerance so that is never taken for a change and sent back.
    /// </summary>
    public bool SameAs(KeyboardState? o, int menuTolerance)
    {
        if (o == null) return false;
        if (VendorID != o.VendorID || ProductID != o.ProductID || ProtocolVersion != o.ProtocolVersion || Layers != o.Layers || Rows != o.Rows || Cols != o.Cols) return false;
        if (!Codes.SequenceEqual(o.Codes) || !LayoutOptions.SequenceEqual(o.LayoutOptions)) return false;
        if ((Encoders == null) != (o.Encoders == null) || (Encoders != null && !Encoders.SequenceEqual(o.Encoders!))) return false;
        var mine = MenuValues.Where(p => p.Key != SwitchSetting).ToList();
        var theirs = o.MenuValues.Where(p => p.Key != SwitchSetting).ToList();
        if (mine.Count != theirs.Count || mine.Any(p => !o.MenuValues.TryGetValue(p.Key, out var v) || Math.Abs(v - p.Value) > menuTolerance)) return false;
        if ((Keychron == null) != (o.Keychron == null) || (Keychron != null && !Keychron.SameAs(o.Keychron))) return false;
        return NativeKey(NativeActions) == NativeKey(o.NativeActions);
    }

    private static string NativeKey(List<NativeActionEntry>? list) =>
        list == null ? "-" : string.Join(";", list.OrderBy(n => n.Layer).ThenBy(n => n.Row).ThenBy(n => n.Col).Select(n => $"{n.Layer},{n.Row},{n.Col},{(n.Hex ?? "").ToLowerInvariant()}"));

    /// <summary>The keys, knobs, layout choices and native actions as a backup file holds them, for the verified restore path keys and knobs already use.</summary>
    public KeyboardBackup ToBackup(string name, DateTimeOffset date) => new()
    {
        Name = name, VendorID = VendorID, ProductID = ProductID, Date = date, Layers = Layers, Rows = Rows, Cols = Cols,
        Codes = Codes.ToList(), LayoutOptions = LayoutOptions.ToList(), Encoders = Encoders?.ToList(),
        NativeActions = NativeActions is { Count: > 0 } ? NativeActions.Select(n => new NativeActionEntry { Layer = n.Layer, Row = n.Row, Col = n.Col, Hex = n.Hex }).ToList() : null,
    };

    /// <summary>The knob turns in the order a backup keeps them, from a map of slots.</summary>
    public static List<ushort>? EncoderList(IReadOnlyDictionary<EncoderSlot, ushort> encoders, int encoderCount, int layers)
    {
        if (encoderCount <= 0) return null;
        var list = new List<ushort>();
        for (var i = 0; i < encoderCount; i++)
            for (var l = 0; l < layers; l++)
                foreach (var cw in new[] { false, true })
                    list.Add(encoders.TryGetValue(new EncoderSlot(l, i, cw), out var c) ? c : (ushort)0);
        return list;
    }

    /// <summary>Native actions as a list sorted by place, so two copies of the same keys compare equal. Null for a keyboard that cannot hold any.</summary>
    public static List<NativeActionEntry>? NativeList(IReadOnlyDictionary<(int Layer, int Row, int Col), byte[]>? actions, bool supported)
    {
        if (!supported || actions == null) return null;
        return RmkBackup.ToEntries(actions);
    }
}
