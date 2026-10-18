using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Devices.Core;

/// <summary>
/// The IST Pro's resolution stages in the shared config: <c>deviceSettings["istPro"].cpiStages</c>, as the Mac stores them. Only that
/// one key is touched; every other key of the device (scroll direction, smooth scrolling, ...) and every other device is kept as it is.
/// </summary>
public static class CpiSettings
{
    public const string Section = "deviceSettings";
    public const string Key = "cpiStages";

    /// <summary>Has the person chosen stages for this device? (Perch writes nothing to a mouse they have not.)</summary>
    public static bool HasStages(AppConfig config, string kind) => Read(config, kind) != null;

    /// <summary>The saved stages, or the defaults, always three valid values.</summary>
    public static int[] GetStages(AppConfig config, string kind) => ElecomIstPro.NormaliseStages(Read(config, kind));

    /// <summary>Save the stages into <paramref name="config"/> (which should be a copy the caller will hand back to the host).</summary>
    public static void SetStages(AppConfig config, string kind, IReadOnlyList<int> stages)
    {
        var fixedStages = ElecomIstPro.NormaliseStages(stages);
        JsonObject root;
        try { root = config.Extra != null && config.Extra.TryGetValue(Section, out var el) && el.ValueKind == JsonValueKind.Object ? (JsonObject)JsonNode.Parse(el.GetRawText())! : new JsonObject(); }
        catch (JsonException) { root = new JsonObject(); }
        if (root[kind] is not JsonObject entry) { entry = new JsonObject(); root[kind] = entry; }
        var array = new JsonArray();
        foreach (var s in fixedStages) array.Add(s);
        entry[Key] = array;
        config.Extra ??= new Dictionary<string, JsonElement>();
        using var doc = JsonDocument.Parse(root.ToJsonString());
        config.Extra[Section] = doc.RootElement.Clone();
    }

    private static int[]? Read(AppConfig config, string kind)
    {
        if (config.Extra == null || !config.Extra.TryGetValue(Section, out var section) || section.ValueKind != JsonValueKind.Object) return null;
        if (!section.TryGetProperty(kind, out var entry) || entry.ValueKind != JsonValueKind.Object) return null;
        if (!entry.TryGetProperty(Key, out var array) || array.ValueKind != JsonValueKind.Array) return null;
        var list = new List<int>();
        foreach (var item in array.EnumerateArray())
        {
            if (item.ValueKind == JsonValueKind.Number && item.TryGetInt32(out var v)) list.Add(v);
            else return null;
        }
        return list.Count == 0 ? null : list.ToArray();
    }
}
