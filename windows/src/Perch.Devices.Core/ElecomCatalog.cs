using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Devices.Core;

/// <summary>
/// The mice ELECOM's own Mouse Assistant supports, read from its data (Mac repo: scripts/extract-elecom-catalog.py): USB product id, model
/// name, buttons, wheel and tilt, a picture, and where each control sits in it. It lets Perch name and draw an ELECOM mouse it was not
/// built around. A port of the Mac's ElecomCatalog.swift, plus the model picker's list.
/// </summary>
public sealed class ElecomCatalog
{
    public const int VendorId = 0x056E;

    public sealed class Pin
    {
        public string Name { get; set; } = "";
        public double X { get; set; }
        public double Y { get; set; }
    }

    public sealed class Entry
    {
        public int Vid { get; set; }
        public int Pid { get; set; }
        public string Name { get; set; } = "";
        /// <summary>"wired", "wireless", "bluetooth" or "unknown".</summary>
        public string Connect { get; set; } = "unknown";
        public int Buttons { get; set; }
        public bool Wheel { get; set; }
        public bool Tilt { get; set; }
        public string? Image { get; set; }
        /// <summary>The part of the picture to show, as fractions: x, y, width, height.</summary>
        public double[]? Crop { get; set; }
        public List<Pin> Pins { get; set; } = new();

        /// <summary>The file name of the picture (without a folder), as it is stored with the app.</summary>
        [JsonIgnore] public string? ImageFile => Image == null ? null : $"elecom-{Image}.png";

        [JsonIgnore] public string ConnectLabel => Connect switch
        {
            "wired" => "Wired",
            "wireless" => "Wireless dongle",
            "bluetooth" => "Bluetooth",
            _ => "Connection not listed",
        };
    }

    private static readonly JsonSerializerOptions Options = new() { PropertyNameCaseInsensitive = true, AllowTrailingCommas = true };

    private readonly Dictionary<int, Entry> byPid = new();
    public IReadOnlyList<Entry> Entries { get; }

    public ElecomCatalog(IEnumerable<Entry> entries)
    {
        Entries = entries.ToList();
        foreach (var e in Entries) byPid.TryAdd(e.Pid, e);           // the first wins when two rows share a product id
    }

    public static ElecomCatalog Empty { get; } = new(Array.Empty<Entry>());

    /// <summary>Parse catalog.json. A damaged or missing file gives an empty catalogue (those mice are then treated like any other).</summary>
    public static ElecomCatalog Parse(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return Empty;
        try { return new ElecomCatalog(JsonSerializer.Deserialize<List<Entry>>(json, Options) ?? new List<Entry>()); }
        catch (JsonException) { return Empty; }
    }

    public Entry? ForPid(int pid) => byPid.GetValueOrDefault(pid);

    /// <summary>The models to offer in the picker for an ELECOM mouse Perch does not recognise: one row per model name, in name order.</summary>
    public IReadOnlyList<Entry> Models() =>
        Entries.GroupBy(e => e.Name, StringComparer.OrdinalIgnoreCase).Select(g => g.First()).OrderBy(e => e.Name, StringComparer.OrdinalIgnoreCase).ToList();

    /// <summary>The picture's crop as pixels inside an image of the given size, never empty or outside it.</summary>
    public static (int X, int Y, int Width, int Height) CropPixels(double[]? crop, int imageWidth, int imageHeight)
    {
        if (imageWidth <= 0 || imageHeight <= 0) return (0, 0, Math.Max(imageWidth, 0), Math.Max(imageHeight, 0));
        var c = crop is { Length: 4 } ? crop : new[] { 0.0, 0.0, 1.0, 1.0 };
        var x = Math.Clamp((int)Math.Round(c[0] * imageWidth), 0, imageWidth - 1);
        var y = Math.Clamp((int)Math.Round(c[1] * imageHeight), 0, imageHeight - 1);
        var w = Math.Clamp((int)Math.Round(c[2] * imageWidth), 1, imageWidth - x);
        var h = Math.Clamp((int)Math.Round(c[3] * imageHeight), 1, imageHeight - y);
        return (x, y, w, h);
    }
}
