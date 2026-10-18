using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Keyboards.Core;

/// <summary>
/// A copy of a keyboard's keys, knobs and layout, saved before the first change of a session so nothing is ever lost. The same JSON the Mac
/// app writes, except that macros are never included here: they can hold passwords, and Perch keeps them only on the keyboard and in the
/// window where they are edited. (A backup from the Mac that has macros is read, and its macros are ignored.)
/// </summary>
public sealed class KeyboardBackup
{
    public string Name { get; set; } = "";
    public int VendorID { get; set; }
    public int ProductID { get; set; }
    public DateTimeOffset Date { get; set; }
    public int Layers { get; set; }
    public int Rows { get; set; }
    public int Cols { get; set; }
    public List<ushort> Codes { get; set; } = new();
    public List<int> LayoutOptions { get; set; } = new();
    /// <summary>Knob by knob, layer by layer, anticlockwise then clockwise. Absent for a keyboard with no knob.</summary>
    public List<ushort>? Encoders { get; set; }

    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }

    private static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase, PropertyNameCaseInsensitive = true, WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Converters = { new UtcSecondsConverter() },
    };

    /// <summary>The date as the Mac writes it: <c>2026-10-17T11:22:33Z</c>.</summary>
    private sealed class UtcSecondsConverter : JsonConverter<DateTimeOffset>
    {
        public override DateTimeOffset Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
            DateTimeOffset.Parse(reader.GetString() ?? "", System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AssumeUniversal);

        public override void Write(Utf8JsonWriter writer, DateTimeOffset value, JsonSerializerOptions options) =>
            writer.WriteStringValue(value.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", System.Globalization.CultureInfo.InvariantCulture));
    }

    public static KeyboardBackup From(string name, int vendorId, int productId, ViaKeymap keymap, IReadOnlyList<int> layoutOptions,
                                      IReadOnlyDictionary<EncoderSlot, ushort> encoders, int encoderCount, DateTimeOffset date)
    {
        List<ushort>? knobs = null;
        if (encoderCount > 0)
        {
            knobs = new List<ushort>();
            for (var i = 0; i < encoderCount; i++)
                for (var l = 0; l < keymap.Layers; l++)
                    foreach (var cw in new[] { false, true })
                        knobs.Add(encoders.TryGetValue(new EncoderSlot(l, i, cw), out var c) ? c : (ushort)0);
        }
        return new KeyboardBackup
        {
            Name = name, VendorID = vendorId, ProductID = productId, Date = date, Layers = keymap.Layers, Rows = keymap.Rows, Cols = keymap.Cols,
            Codes = keymap.Codes.ToList(), LayoutOptions = layoutOptions.ToList(), Encoders = knobs,
        };
    }

    public string ToJson()
    {
        // Macros are deliberately not part of this file; a field read from a Mac backup is dropped rather than carried along.
        var copy = new KeyboardBackup
        {
            Name = Name, VendorID = VendorID, ProductID = ProductID, Date = Date, Layers = Layers, Rows = Rows, Cols = Cols, Codes = Codes,
            LayoutOptions = LayoutOptions, Encoders = Encoders,
        };
        return JsonSerializer.Serialize(copy, Options);
    }

    public static KeyboardBackup? FromJson(string json)
    {
        try
        {
            var b = JsonSerializer.Deserialize<KeyboardBackup>(json, Options);
            if (b == null || b.Layers <= 0 || b.Rows <= 0 || b.Cols <= 0 || b.Codes.Count != b.Layers * b.Rows * b.Cols) return null;
            b.Extra = null;
            return b;
        }
        catch (JsonException) { return null; }
    }

    public ViaKeymap ToKeymap() => new(Layers, Rows, Cols, Codes.ToArray());

    /// <summary>The knob turns the backup holds, keyed as the keyboard reports them, if it has the number the keyboard needs.</summary>
    public Dictionary<EncoderSlot, ushort>? KnobTurns(int encoderCount)
    {
        if (Encoders == null || Encoders.Count != encoderCount * Layers * 2) return null;
        var map = new Dictionary<EncoderSlot, ushort>();
        for (var i = 0; i < encoderCount; i++)
            for (var l = 0; l < Layers; l++)
                for (var d = 0; d < 2; d++)
                    map[new EncoderSlot(l, i, d == 1)] = Encoders[(i * Layers + l) * 2 + d];
        return map;
    }
}
