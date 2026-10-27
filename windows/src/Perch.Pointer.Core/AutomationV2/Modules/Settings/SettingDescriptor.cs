using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>Small helpers over JsonNode shared by the settings area (the Swift side has them on JSONValue).</summary>
public static class Jx
{
    public static bool IsNull(JsonNode? n) => n == null;
    public static string? Str(JsonNode? n) => n is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
    public static bool? Bool(JsonNode? n) => n is JsonValue v && v.TryGetValue<bool>(out var b) ? b : null;
    public static double? Num(JsonNode? n)
    {
        if (n is not JsonValue v) return null;
        if (v.TryGetValue<string>(out _) || v.TryGetValue<bool>(out _)) return null;
        if (v.TryGetValue<double>(out var d)) return d;
        if (v.TryGetValue<decimal>(out var m)) return (double)m;
        return null;
    }
    public static int? Int(JsonNode? n) => Num(n) is { } d && d == Math.Floor(d) && Math.Abs(d) < 9e15 ? (int)d : null;
    public static JsonNode? Clone(JsonNode? n) => n?.DeepClone();
    public static JsonNode Number(double d) => JsonValue.Create(d);
    public static JsonNode Text(string s) => JsonValue.Create(s);
    public static JsonNode Flag(bool b) => JsonValue.Create(b);
    public static JsonArray Strings(IEnumerable<string> list) => new(list.Select(s => (JsonNode?)JsonValue.Create(s)).ToArray());

    /// <summary>Equal as the API says them: numbers by value, everything else structurally.</summary>
    public static bool Same(JsonNode? a, JsonNode? b)
    {
        if (a == null || b == null) return a == null && b == null;
        if (Num(a) is { } x && Num(b) is { } y) return Math.Abs(x - y) < 1e-9;
        if (a is JsonArray aa && b is JsonArray ba) return aa.Count == ba.Count && aa.Zip(ba).All(p => Same(p.First, p.Second));
        if (a is JsonObject ao && b is JsonObject bo) return ao.Count == bo.Count && ao.All(kv => bo.TryGetPropertyValue(kv.Key, out var o) && Same(kv.Value, o));
        if (a is JsonValue && b is JsonValue) return a.ToJsonString() == b.ToJsonString();
        return false;
    }

    /// <summary>The text of a value in a sentence (the same words as the Mac).</summary>
    public static string Words(JsonNode? v)
    {
        if (v == null) return "unset";
        if (Str(v) is { } s) return s.Length == 0 ? "empty" : s;
        if (Bool(v) is { } b) return b ? "on" : "off";
        if (Num(v) is { } n) return Fmt(n);
        if (v is JsonArray a) return string.Join(", ", a.Select(Words));
        return v.ToJsonString();
    }

    public static string Fmt(double n) => n == Math.Floor(n) && Math.Abs(n) < 1e9 ? ((long)n).ToString(CultureInfo.InvariantCulture) : n.ToString("R", CultureInfo.InvariantCulture);
}

/// <summary>One setting of the registry (docs/schemas/setting-descriptor.schema.json, docs/cli-api-v2.md section 8). The source is docs/schemas/settings/*.json, embedded as <see cref="SettingsTableData"/>.</summary>
public sealed class SettingDescriptor
{
    public string Key { get; init; } = "";
    public List<string> Aliases { get; init; } = new();
    public string Section { get; init; } = "";
    public string Title { get; init; } = "";
    public string Summary { get; init; } = "";
    public string Type { get; init; } = "string";
    public List<(string Value, string? Label)> EnumValues { get; init; } = new();
    public double? Min { get; init; }
    public double? Max { get; init; }
    public double? Step { get; init; }
    public string? Unit { get; init; }
    public int? MaxLength { get; init; }
    public List<double>? Allowed { get; init; }
    public string? ItemType { get; init; }
    public int? MinItems { get; init; }
    public int? MaxItems { get; init; }
    public JsonNode? Default { get; init; }
    public string ScopeKind { get; init; } = "global";
    public bool InheritsGlobal { get; init; }
    public Tier Tier { get; init; } = Tier.Guarded;
    public bool Secret { get; init; }
    public bool ReadOnly { get; init; }
    public List<string> Platforms { get; init; } = new();
    public List<string> Effects { get; init; } = new();
    public string? Since { get; init; }
    public JsonObject Raw { get; init; } = new();

    public IEnumerable<string> EnumNames => EnumValues.Select(e => e.Value);
    public bool IsNullable => Default == null;
    public bool IsHardwareWrite => Effects.Contains("hardware-write");
    public bool TakesDevice => ScopeKind == "device";
    public bool NeedsDevice => ScopeKind == "device" && !InheritsGlobal && Section == "device";
    public bool Available(string platform) => Platforms.Contains(platform);
    public string Lower => Key.ToLowerInvariant();

    /// <summary>As the table (and GET /v2/settings) states it.</summary>
    public JsonObject ToJson() => (JsonObject)Raw.DeepClone();

    public static SettingDescriptor? From(JsonNode? j)
    {
        if (j is not JsonObject o) return null;
        string? S(string k) => Jx.Str(o[k]);
        if (S("key") is not { } key || S("section") is not { } section || S("type") is not { } type || o["scope"] is not JsonObject scope || S("tier") is not { } tier
            || Tiers.Parse(tier) is not { } t || o["platforms"] is not JsonArray plat) return null;
        var raw = (JsonObject)o.DeepClone();
        return new SettingDescriptor
        {
            Key = key, Section = section, Type = type, ScopeKind = Jx.Str(scope["kind"]) ?? "global", InheritsGlobal = Jx.Bool(scope["inheritsGlobal"]) ?? false,
            Tier = t, Platforms = plat.Select(Jx.Str).Where(x => x != null).Select(x => x!).ToList(),
            Aliases = (o["aliases"] as JsonArray)?.Select(Jx.Str).Where(x => x != null).Select(x => x!).ToList() ?? new(),
            Title = S("title") ?? key, Summary = S("description") ?? "",
            EnumValues = (o["enum"] as JsonArray)?.OfType<JsonObject>().Select(e => (Jx.Str(e["value"]) ?? "", Jx.Str(e["label"]))).ToList() ?? new(),
            Min = Jx.Num(o["min"]), Max = Jx.Num(o["max"]), Step = Jx.Num(o["step"]), Unit = S("unit"), MaxLength = Jx.Int(o["maxLength"]),
            Allowed = (o["allowed"] as JsonArray)?.Select(Jx.Num).Where(x => x != null).Select(x => x!.Value).ToList(),
            ItemType = S("itemType"), MinItems = Jx.Int(o["minItems"]), MaxItems = Jx.Int(o["maxItems"]),
            Default = o["default"]?.DeepClone(), Secret = Jx.Bool(o["secret"]) ?? false, ReadOnly = Jx.Bool(o["readOnly"]) ?? false,
            Effects = (o["effects"] as JsonArray)?.Select(Jx.Str).Where(x => x != null).Select(x => x!).ToList() ?? new(), Since = S("since"), Raw = raw,
        };
    }
}

/// <summary>The descriptors, looked up by key or by a legacy name.</summary>
public sealed class SettingsRegistry
{
    public IReadOnlyList<SettingDescriptor> Descriptors { get; }
    private readonly Dictionary<string, SettingDescriptor> byName = new(StringComparer.Ordinal);

    public SettingsRegistry(IEnumerable<SettingDescriptor> descriptors)
    {
        Descriptors = descriptors.OrderBy(d => d.Lower, StringComparer.Ordinal).ToList();
        foreach (var d in Descriptors) { byName[d.Lower] = d; foreach (var a in d.Aliases) byName[a.ToLowerInvariant()] = d; }
    }

    public static SettingsRegistry FromTable(string json) =>
        new((JsonNode.Parse(json) as JsonArray ?? new JsonArray()).Select(SettingDescriptor.From).Where(d => d != null).Select(d => d!));

    private static SettingsRegistry? standard;
    public static SettingsRegistry Standard => standard ??= FromTable(SettingsTableData.Json);

    public SettingDescriptor? Find(string name) => byName.TryGetValue(name.Trim().ToLowerInvariant(), out var d) ? d : null;

    public string? Suggestion(string name) =>
        Router.Closest(name.ToLowerInvariant(), Descriptors.Select(d => d.Lower)) is { } s ? Descriptors.First(d => d.Lower == s).Key : null;

    public IEnumerable<SettingDescriptor> InSection(string section) => Descriptors.Where(d => d.Section == section);
}
