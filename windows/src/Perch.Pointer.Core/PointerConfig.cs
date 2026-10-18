using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

/// <summary>
/// Reads and writes the pointer feature's parts of the shared config file, in the Mac's shapes: the top-level sections
/// <c>effects</c>, <c>gate</c>, <c>pointerSpeed</c> and <c>scroll</c> (shared by every mouse), <c>deviceOverrides[kind]</c> (a mouse's
/// own copy of those), and the <c>scrollDirection</c>, <c>smoothScroll</c> and <c>reverse*Scroll</c> fields of <c>deviceSettings[kind]</c>.
/// Every write goes to a copy of the config (see the feature guide) and touches only the field it owns.
/// </summary>
public static class PointerConfig
{
    public const string EffectsSection = "effects", GateSection = "gate", PointerSpeedSection = "pointerSpeed", ScrollSection = "scroll",
        DeviceSettingsSection = "deviceSettings", DeviceOverridesSection = "deviceOverrides";

    internal static T Roundtrip<T>(T value) where T : class =>
        ConfigJson.Deserialize<T>(ConfigJson.Serialize(value)) ?? throw new InvalidDataException("Could not copy " + typeof(T).Name);

    /// <summary>A copy of the config that can be edited without touching the live one.</summary>
    public static AppConfig Copy(AppConfig config) => ConfigStore.Decode(ConfigStore.Encode(config));

    // ---- the settings in force for a mouse: its own, else the shared ones

    private static Dictionary<string, DeviceOverrides> Overrides(AppConfig c) =>
        c.GetSection<Dictionary<string, DeviceOverrides>>(DeviceOverridesSection) ?? new Dictionary<string, DeviceOverrides>();

    private static DeviceOverrides? OverridesFor(AppConfig c, string? device) =>
        device != null && Overrides(c).TryGetValue(device, out var o) ? o : null;

    public static EffectSettings SharedEffects(AppConfig c) => c.GetSection<EffectSettings>(EffectsSection) ?? new EffectSettings();
    public static PointerSpeedSettings SharedPointerSpeed(AppConfig c) => c.GetSection<PointerSpeedSettings>(PointerSpeedSection) ?? new PointerSpeedSettings();
    public static ScrollSettings SharedScroll(AppConfig c) => c.GetSection<ScrollSettings>(ScrollSection) ?? new ScrollSettings();
    public static GateConfig SharedGate(AppConfig c) => c.GetSection<GateConfig>(GateSection) ?? new GateConfig();

    public static EffectSettings Effects(AppConfig c, string? device) => OverridesFor(c, device)?.Effects ?? SharedEffects(c);
    public static PointerSpeedSettings PointerSpeed(AppConfig c, string? device) => OverridesFor(c, device)?.PointerSpeed ?? SharedPointerSpeed(c);
    public static ScrollSettings Scroll(AppConfig c, string? device) => OverridesFor(c, device)?.Scroll ?? SharedScroll(c);
    public static GateConfig Gate(AppConfig c, string? device) => OverridesFor(c, device)?.Gate ?? SharedGate(c);

    public static bool HasOwnSettings(AppConfig c, string device) => !(OverridesFor(c, device)?.IsEmpty ?? true);

    private static void Edit(AppConfig c, string device, Action<DeviceOverrides> change)
    {
        var all = Overrides(c);
        if (!all.TryGetValue(device, out var o)) { o = new DeviceOverrides(); all[device] = o; }
        change(o);
        if (o.IsEmpty) all.Remove(device);
        c.SetSection(DeviceOverridesSection, all);
    }

    /// <summary>Change the effect settings for one mouse. The first change gives it its own copy of what it was using.</summary>
    public static void UpdateEffects(AppConfig c, string device, Action<EffectSettings> change)
    {
        var shared = SharedEffects(c);
        Edit(c, device, o => { var v = o.Effects ?? shared.Clone(); change(v); o.Effects = v; });
    }

    public static void UpdatePointerSpeed(AppConfig c, string device, Action<PointerSpeedSettings> change)
    {
        var shared = SharedPointerSpeed(c);
        Edit(c, device, o => { var v = o.PointerSpeed ?? shared.Clone(); change(v); o.PointerSpeed = v; });
    }

    public static void UpdateScroll(AppConfig c, string device, Action<ScrollSettings> change)
    {
        var shared = SharedScroll(c);
        Edit(c, device, o => { var v = o.Scroll ?? shared.Clone(); change(v); o.Scroll = v; });
    }

    public static void UpdateGate(AppConfig c, string device, Action<GateConfig> change)
    {
        var shared = SharedGate(c);
        Edit(c, device, o => { var v = o.Gate ?? shared.Clone(); change(v); o.Gate = v; });
    }

    /// <summary>Back to the shared settings for one mouse.</summary>
    public static void ClearOwnSettings(AppConfig c, string device)
    {
        var all = Overrides(c);
        if (all.Remove(device)) c.SetSection(DeviceOverridesSection, all);
    }

    // ---- fields of deviceSettings[kind] this feature owns (the rest belong to other features and are never touched)

    private static JsonObject DeviceSettingsObject(AppConfig c)
    {
        if (c.Extra == null || !c.Extra.TryGetValue(DeviceSettingsSection, out var el) || el.ValueKind != JsonValueKind.Object) return new JsonObject();
        return JsonNode.Parse(el.GetRawText()) as JsonObject ?? new JsonObject();
    }

    private static JsonObject? DeviceObject(AppConfig c, string kind) => DeviceSettingsObject(c)[kind] as JsonObject;

    /// <summary>Every device kind that has an entry in <c>deviceSettings</c>.</summary>
    public static IReadOnlyList<string> DeviceSettingsKinds(AppConfig c) => DeviceSettingsObject(c).Select(p => p.Key).ToList();

    private static T? Read<T>(JsonObject? o, string name) where T : class
    {
        if (o == null || !o.TryGetPropertyValue(name, out var n) || n == null) return null;
        try { return n.Deserialize<T>(ConfigJson.Options); } catch (JsonException) { return null; }
    }

    private static bool? ReadBool(JsonObject? o, string name)
    {
        if (o == null || !o.TryGetPropertyValue(name, out var n) || n is not JsonValue v) return null;
        return v.TryGetValue<bool>(out var b) ? b : null;
    }

    private static void EditDevice(AppConfig c, string kind, Action<JsonObject> change)
    {
        var all = DeviceSettingsObject(c);
        var dev = all[kind] as JsonObject ?? new JsonObject();
        change(dev);
        if (dev.Count == 0) all.Remove(kind); else all[kind] = dev;
        c.SetSection(DeviceSettingsSection, all);
    }

    public static ScrollDirectionPreference ScrollDirection(AppConfig c, string kind)
    {
        var text = DeviceObject(c, kind)?["scrollDirection"] is JsonValue v && v.TryGetValue<string>(out var str) ? str : null;
        return text switch
        {
            "natural" => ScrollDirectionPreference.Natural,
            "traditional" => ScrollDirectionPreference.Traditional,
            _ => ScrollDirectionPreference.FollowSystem,
        };
    }

    public static bool ReverseVertical(AppConfig c, string kind) => ReadBool(DeviceObject(c, kind), "reverseVerticalScroll") == true;
    public static bool ReverseHorizontal(AppConfig c, string kind) => ReadBool(DeviceObject(c, kind), "reverseHorizontalScroll") == true;

    public static SmoothScrollSettings? SmoothScroll(AppConfig c, string kind) => Read<SmoothScrollSettings>(DeviceObject(c, kind), "smoothScroll");

    /// <summary>
    /// Choose which way a mouse's wheel goes. "Follow system" removes the choice. Like the Mac, this replaces an older "reverse"
    /// switch (so the two never disagree).
    /// </summary>
    public static void SetScrollDirection(AppConfig c, string kind, ScrollDirectionPreference pref)
    {
        EditDevice(c, kind, dev =>
        {
            if (pref == ScrollDirectionPreference.FollowSystem) dev.Remove("scrollDirection");
            else dev["scrollDirection"] = pref == ScrollDirectionPreference.Natural ? "natural" : "traditional";
            dev.Remove("reverseVerticalScroll");
            dev.Remove("reverseHorizontalScroll");
        });
    }

    /// <summary>Set a mouse's smooth scrolling. All defaults and off means nothing to keep, so the entry is removed.</summary>
    public static void SetSmoothScroll(AppConfig c, string kind, SmoothScrollSettings? settings)
    {
        EditDevice(c, kind, dev =>
        {
            if (settings == null || settings.Equals(new SmoothScrollSettings())) dev.Remove("smoothScroll");
            else dev["smoothScroll"] = JsonSerializer.SerializeToNode(settings, ConfigJson.Options);
        });
    }
}
