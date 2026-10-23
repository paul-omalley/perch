using System.Globalization;
using System.Text.Json;

namespace Perch.Keyboards.Core;

public sealed record VialFirmware(string? Name, string? Version);

/// <summary>The Ergohaven "entropy" block: what the firmware says it can show or do beyond Vial itself. Kept for the extras stage.</summary>
public sealed record VialEntropy(bool BatteryHalves, IReadOnlyList<string> LiveFeatures, string? FirmwareUpdateAsset);

public enum VialSettingType { Boolean, Select, Integer, Unknown }

/// <summary>
/// One control of a keyboard's own settings page, as the definition describes it. The value is a QMK setting (<see cref="Qsid"/>): a switch is one
/// <see cref="Bit"/> of it, a choice is an index into <see cref="Variants"/>, a number runs from <see cref="Min"/> to <see cref="Max"/> in <see cref="Width"/> bytes.
/// </summary>
public sealed record VialSettingField(VialSettingType Type, string Title, int Qsid, int? Bit, int? LayoutOption, IReadOnlyList<string> Variants, long? Min, long? Max, int? Width);

public sealed record VialSettingGroup(string Name, IReadOnlyList<VialSettingField> Fields);

/// <summary>The parts of a Vial definition that VIA's definition has no place for: kept as they are for the settings and extras stages.</summary>
public sealed record VialExtras(
    string? Manufacturer,
    VialFirmware Firmware,
    string? FirmwareVersion,
    string? Lighting,
    VialEntropy Entropy,
    IReadOnlyList<VialSettingGroup> Settings)
{
    public static VialExtras Empty { get; } = new(null, new VialFirmware(null, null), null, null, new VialEntropy(false, Array.Empty<string>(), null), Array.Empty<VialSettingGroup>());

    /// <summary>Does this definition come from an Ergohaven (Entropy) keyboard, so the Ergohaven extras (<c>08 E8 ..</c>) may be asked for? Other keyboards are never sent them.</summary>
    public bool IsErgohaven => Entropy.BatteryHalves || Entropy.FirmwareUpdateAsset != null || Entropy.LiveFeatures.Count > 0
        || string.Equals(Manufacturer, "Ergohaven", StringComparison.OrdinalIgnoreCase);

    /// <summary>"RMK 0.2.0": the firmware's name and version for display, or null if the definition does not say.</summary>
    public string? FirmwareText
    {
        get
        {
            var name = Firmware.Name;
            var version = Firmware.Version ?? FirmwareVersion;
            if (string.IsNullOrWhiteSpace(name) && string.IsNullOrWhiteSpace(version)) return null;
            return string.Join(" ", new[] { name, version }.Where(s => !string.IsNullOrWhiteSpace(s)));
        }
    }
}

/// <summary>
/// A Vial keyboard's definition: a VIA definition (name, matrix, key layout, layout options, custom keycodes, which Perch builds the board from exactly
/// as for any VIA keyboard) plus the Vial and Ergohaven extras. Vial stores the JSON xz-compressed in the keyboard's own memory.
/// </summary>
public sealed record VialDefinition(ViaDefinition Via, VialExtras Extras)
{
    /// <summary>From the decoded JSON. Throws <see cref="ViaDefinitionException"/> if it is not a usable definition.</summary>
    public static VialDefinition Parse(byte[] json)
    {
        var via = ViaDefinition.Parse(json);
        return new VialDefinition(via, ReadExtras(json));
    }

    /// <summary>From what the keyboard stored (xz). Throws <see cref="XzException"/> or <see cref="ViaDefinitionException"/>.</summary>
    public static VialDefinition FromXz(byte[] xz, out byte[] json)
    {
        json = Xz.Decode(xz);
        return Parse(json);
    }

    private static VialExtras ReadExtras(byte[] json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json, new JsonDocumentOptions { AllowTrailingCommas = true, CommentHandling = JsonCommentHandling.Skip });
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return VialExtras.Empty;
            var firmware = root.TryGetProperty("firmware", out var f) && f.ValueKind == JsonValueKind.Object
                ? new VialFirmware(Str(f, "name"), Str(f, "version")) : new VialFirmware(null, null);
            return new VialExtras(Str(root, "manufacturer"), firmware, Str(root, "firmwareVersion"), Str(root, "lighting"), ReadEntropy(root), ReadSettings(root));
        }
        catch (JsonException) { return VialExtras.Empty; }
    }

    private static VialEntropy ReadEntropy(JsonElement root)
    {
        if (!root.TryGetProperty("entropy", out var e) || e.ValueKind != JsonValueKind.Object) return new VialEntropy(false, Array.Empty<string>(), null);
        var features = new List<string>();
        if (e.TryGetProperty("liveFeatures", out var lf) && lf.ValueKind == JsonValueKind.Array)
            foreach (var item in lf.EnumerateArray()) if (item.ValueKind == JsonValueKind.String && item.GetString() is { } s) features.Add(s);
        string? asset = null;
        if (e.TryGetProperty("firmwareUpdate", out var fu) && fu.ValueKind == JsonValueKind.Object) asset = Str(fu, "asset");
        var battery = e.TryGetProperty("batteryHalves", out var b) && b.ValueKind == JsonValueKind.True;
        return new VialEntropy(battery, features, asset);
    }

    private static List<VialSettingGroup> ReadSettings(JsonElement root)
    {
        var groups = new List<VialSettingGroup>();
        if (!root.TryGetProperty("settings", out var s) || s.ValueKind != JsonValueKind.Array) return groups;
        foreach (var g in s.EnumerateArray())
        {
            if (g.ValueKind != JsonValueKind.Object || !g.TryGetProperty("fields", out var fields) || fields.ValueKind != JsonValueKind.Array) continue;
            var list = new List<VialSettingField>();
            foreach (var f in fields.EnumerateArray())
            {
                if (f.ValueKind != JsonValueKind.Object || Int(f, "qsid") is not int qsid || qsid < 0 || qsid > 0xFFFF) continue;
                var type = Str(f, "type") switch
                {
                    "boolean" => VialSettingType.Boolean,
                    "select" => VialSettingType.Select,
                    "integer" => VialSettingType.Integer,
                    _ => VialSettingType.Unknown,
                };
                var variants = new List<string>();
                if (f.TryGetProperty("variants", out var v) && v.ValueKind == JsonValueKind.Array)
                    foreach (var item in v.EnumerateArray()) variants.Add(item.ValueKind == JsonValueKind.String ? item.GetString() ?? "" : item.ToString());
                list.Add(new VialSettingField(type, Str(f, "title") ?? "", qsid, Int(f, "bit"), Int(f, "layoutOption"), variants, Long(f, "min"), Long(f, "max"), Int(f, "width")));
            }
            groups.Add(new VialSettingGroup(Str(g, "name") ?? "", list));
        }
        return groups;
    }

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static int? Int(JsonElement e, string name) => Long(e, name) is long l && l >= int.MinValue && l <= int.MaxValue ? (int)l : null;

    private static long? Long(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetInt64(out var l) ? l : null;
}

/// <summary>
/// Where a Vial keyboard's definition is cached: next to the VIA definitions, keyed by vendor, product and the keyboard id the firmware reports, so a
/// firmware change (a new id) reads the definition again. The file name is <c>vial-vvvv-pppp-iiiiiiiiiiiiiiii.json</c>; the cache holds the decoded JSON.
/// </summary>
public static class VialCache
{
    public static string FileName(int vendorId, int productId, ulong keyboardId) =>
        string.Create(CultureInfo.InvariantCulture, $"vial-{vendorId:x4}-{productId:x4}-{keyboardId:x16}.json");

    /// <summary>Is this one of the files <see cref="FileName"/> makes?</summary>
    public static bool IsCacheFile(string name) =>
        name.StartsWith("vial-", StringComparison.Ordinal) && name.EndsWith(".json", StringComparison.Ordinal) && name.Length == "vial-0000-0000-0000000000000000.json".Length;
}
