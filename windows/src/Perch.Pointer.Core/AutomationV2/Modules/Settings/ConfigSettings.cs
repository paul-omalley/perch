using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// Reads and writes the settings that live in config.json, on an AppConfig value (no engine, so it is tested). The key section.field is the path of the field in the
/// section's JSON; device.field is a field of deviceSettings[device]; a key whose scope is device with inheritsGlobal (gate, effects, pointerSpeed, scroll) reads and writes the
/// mouse's own copy in deviceOverrides[device] when a device is given. A write goes back through the typed class (its tolerant decoder), and the value is read again to check
/// it stuck. The Swift twin is ConfigSettings.swift.
/// </summary>
public static class ConfigSettings
{
    public static readonly string[] Sections = { "gate", "pointerSpeed", "scroll", "effects", "ring", "sharedWheel", "keystrokes", "keepAwake", "desktop", "mirror", "audio", "hyperKey", "teleprompter", "pointerTools", "windowTools", "zoomTools", "device" };

    /// <summary>The typed class of each section stored as one object in config.json.</summary>
    public static readonly IReadOnlyDictionary<string, Type> Types = new Dictionary<string, Type>
    {
        ["gate"] = typeof(GateConfig), ["pointerSpeed"] = typeof(PointerSpeedSettings), ["scroll"] = typeof(ScrollSettings), ["effects"] = typeof(EffectSettings),
        ["ring"] = typeof(RingSettings), ["sharedWheel"] = typeof(SharedWheelSettings), ["keystrokes"] = typeof(KeystrokeSettings), ["keepAwake"] = typeof(KeepAwakeSettings),
        ["desktop"] = typeof(DesktopSettings), ["mirror"] = typeof(MirrorSettings), ["audio"] = typeof(Audio.AudioSettings), ["hyperKey"] = typeof(HyperKey.HyperKeySettings), ["teleprompter"] = typeof(Teleprompter.TeleprompterSettings), ["pointerTools"] = typeof(PointerToolsSettings), ["windowTools"] = typeof(WindowToolsSettings),
        ["zoomTools"] = typeof(ZoomToolsSettings),
    };

    private static JsonObject? ExtraObject(AppConfig c, string name) =>
        c.Extra != null && c.Extra.TryGetValue(name, out var el) && el.ValueKind == JsonValueKind.Object ? JsonNode.Parse(el.GetRawText()) as JsonObject : null;

    private static void SetExtra(AppConfig c, string name, JsonNode? node)
    {
        c.Extra ??= new Dictionary<string, JsonElement>();
        if (node == null) c.Extra.Remove(name); else c.Extra[name] = JsonSerializer.SerializeToElement(node);
    }

    private static JsonObject FromTyped(Type t, JsonElement? el)
    {
        var obj = el is { } e ? e.Deserialize(t, ConfigJson.Options) : null;
        obj ??= Activator.CreateInstance(t)!;
        return (JsonSerializer.SerializeToNode(obj, t, ConfigJson.Options) as JsonObject) ?? new JsonObject();
    }

    private static JsonElement? ElementOf(JsonObject? o, string name) => o != null && o[name] != null ? JsonSerializer.SerializeToElement(o[name]) : null;

    private static JsonElement? Shared(AppConfig c, string section) => c.Extra != null && c.Extra.TryGetValue(section, out var el) ? el : null;

    /// <summary>The JSON of one section, and whether it is the device's own copy (always true when no device is asked for).</summary>
    public static (JsonObject Json, bool Own)? ReadSection(AppConfig c, string section, string? device)
    {
        if (section == "device")
        {
            if (device == null) return null;
            var own = ExtraObject(c, "deviceSettings")?[device] as JsonObject;
            return (own != null ? (JsonObject)own.DeepClone() : new JsonObject(), own != null);
        }
        if (!Types.TryGetValue(section, out var type)) return null;
        if (device != null && section is "gate" or "pointerSpeed" or "scroll" or "effects")
        {
            var ownEl = ElementOf(ExtraObject(c, "deviceOverrides")?[device] as JsonObject, section);
            if (ownEl != null) return (FromTyped(type, ownEl), true);
            return (FromTyped(type, Shared(c, section)), false);
        }
        return (FromTyped(type, Shared(c, section)), true);
    }

    private static void SetSection(AppConfig c, string section, string? device, JsonObject json)
    {
        if (section == "device")
        {
            if (device == null) throw new ApiFailure(Bad("A device is needed."));
            var all = ExtraObject(c, "deviceSettings") ?? new JsonObject();
            if (json.Count == 0) all.Remove(device); else all[device] = json.DeepClone();
            SetExtra(c, "deviceSettings", all.Count == 0 ? null : all);
            return;
        }
        var type = Types[section];
        var typed = json.Deserialize(type, ConfigJson.Options) ?? throw new ApiFailure(Bad($"{section} could not be stored."));
        if (typed is SharedWheelSettings sw)
        {
            if (sw.Momentum != null && sw.Momentum.Equals(new Momentum.MomentumSettings())) sw.Momentum = null;
            if (sw.MomentumOnTrackpad == false) sw.MomentumOnTrackpad = null;
        }
        var node = JsonSerializer.SerializeToNode(typed, type, ConfigJson.Options);
        if (device != null && section is "gate" or "pointerSpeed" or "scroll" or "effects")
        {
            var all = ExtraObject(c, "deviceOverrides") ?? new JsonObject();
            var o = all[device] as JsonObject ?? new JsonObject();
            o[section] = node;
            all[device] = o;
            SetExtra(c, "deviceOverrides", all);
        }
        else SetExtra(c, section, node);
    }

    private static Momentum.MomentumSettings InheritedMomentum(AppConfig c, string device) =>
        device == "trackpad" ? new Momentum.MomentumSettings() : (PointerConfig.SharedWheel(c).Momentum?.Clone() ?? new Momentum.MomentumSettings());

    private static readonly HashSet<string> MomentumTuningFields = new(StringComparer.Ordinal) { "preset", "glide", "firmness", "sensitivity" };

    private static Failure Bad(string message) => new(ErrorCode.Internal, message);

    /// <summary>The struct a missing nested object starts from: the defaults the descriptors state for it (smoothScroll, trackpad, momentum).</summary>
    private static JsonObject NestedDefault(string section, string name)
    {
        if (name == "momentum")
            return JsonSerializer.SerializeToNode(new Momentum.MomentumSettings(), ConfigJson.Options) as JsonObject ?? new JsonObject();
        var o = new JsonObject();
        var prefix = $"{section}.{name}.";
        foreach (var d in SettingsRegistry.Standard.Descriptors.Where(d => d.Key.StartsWith(prefix, StringComparison.Ordinal)))
            if (d.Default != null && d.Key.IndexOf('.', prefix.Length) < 0) o[d.Key[prefix.Length..]] = d.Default.DeepClone();
        return o;
    }

    public static string[] Path(SettingDescriptor d)
    {
        var p = d.Key.Split('.').Skip(1).ToList();
        var i = p.IndexOf("momentum");
        if (i >= 0 && p.Count == i + 3 && p[i + 1] is "cursor" or "scroll" && MomentumTuningFields.Contains(p[i + 2]))
            p.Insert(i + 2, "tuning");
        return p.ToArray();
    }

    public static SettingReading Read(SettingDescriptor d, AppConfig c, string? device)
    {
        var dev = d.TakesDevice ? device : null;
        if (ReadSection(c, d.Section, dev) is not { } sec) return new SettingReading(d.Default?.DeepClone(), false);
        var path = Path(d);
        JsonNode? cur = sec.Json;
        if (d.Section == "device" && dev != null && path.Length > 0 && path[0] == "momentum" && sec.Json["momentum"] == null)
            cur = new JsonObject { ["momentum"] = JsonSerializer.SerializeToNode(InheritedMomentum(c, dev), ConfigJson.Options) };
        foreach (var p in path) cur = cur is JsonObject o ? o[p] : null;
        var v = cur?.DeepClone() ?? d.Default?.DeepClone();
        if (d.Type == "color" && Colour.FromJson(v) is { } col) v = JsonValue.Create(col.Hex);
        return new SettingReading(v, sec.Own);
    }

    private static JsonObject Setting(JsonObject json, string section, ArraySegment<string> path, JsonNode? value)
    {
        var first = path[0];
        if (path.Count == 1) { if (value == null) json.Remove(first); else json[first] = value.DeepClone(); return json; }
        JsonObject child;
        if (json[first] is JsonObject existing) child = existing;
        else if (section == "teleprompter" && path.Count == 2 && Teleprompter.TeleprompterSettings.KeyNames.Contains(first, StringComparer.Ordinal))
            child = new JsonObject { ["modifiers"] = new JsonArray() };
        else child = NestedDefault(section, first);
        json[first] = Setting(child, section, path.Slice(1), value);
        return json;
    }

    /// <summary>Applies every change, in order, to the config (a copy the caller owns): the caller stores the result in one go. Returns what each was and became.</summary>
    public static List<SettingApplied> Apply(IEnumerable<(SettingDescriptor Descriptor, SettingRef Ref, JsonNode? Value)> changes, AppConfig config)
    {
        var outList = new List<SettingApplied>();
        foreach (var (d, r, value) in changes)
        {
            var dev = d.TakesDevice ? r.Device : null;
            var before = Read(d, config, dev);
            var target = value;
            if (target == null && !d.IsNullable) target = d.Default?.DeepClone();
            var resetToShared = value == null && d.InheritsGlobal && dev != null;
            if (resetToShared) target = Read(d, config, null).Value;
            var needsWrite = resetToShared ? before.IsOwn : (!Jx.Same(before.Value, target) || (dev != null && d.InheritsGlobal && !before.IsOwn));
            if (needsWrite)
            {
                var sec = ReadSection(config, d.Section, dev) ?? throw new ApiFailure(Bad($"There is no section {d.Section}."));
                var stored = target;
                if (d.Type == "color" && Jx.Str(target) is { } hex && Colour.FromHex(hex) is { } col) stored = col.ToJson();
                if (target == null) stored = null;
                var path = Path(d);
                var working = sec.Json;
                if (d.Section == "device" && dev != null && path.Length > 0 && path[0] == "momentum" && working["momentum"] == null)
                    working["momentum"] = JsonSerializer.SerializeToNode(InheritedMomentum(config, dev), ConfigJson.Options);
                var json = Setting(working, d.Section, new ArraySegment<string>(path), stored);
                if (d.Section == "device" && dev != null && json["momentum"] is JsonObject mObj)
                {
                    var decoded = mObj.Deserialize<Momentum.MomentumSettings>(ConfigJson.Options);
                    if (decoded != null && decoded.Equals(new Momentum.MomentumSettings()) && InheritedMomentum(config, dev).Equals(new Momentum.MomentumSettings()))
                        json.Remove("momentum");
                }
                try { SetSection(config, d.Section, dev, json); }
                catch (ApiFailure) { throw; }
                catch (Exception) { throw new ApiFailure(Bad($"{d.Key} could not be stored.")); }
                if (resetToShared) Collapse(config, d.Section, dev);
            }
            var after = Read(d, config, dev);
            // The decoder is tolerant and would drop what it cannot read: say so rather than report a value that did not stick.
            if (!Jx.Same(after.Value, target) && !(target == null && after.Value == null)) throw new ApiFailure(Bad($"{d.Key} could not be stored as {target?.ToJsonString() ?? "null"}."));
            outList.Add(new SettingApplied(r, before.Value, after.Value, !Jx.Same(before.Value, after.Value)));
        }
        return outList;
    }

    /// <summary>A mouse whose own copy equals the shared one has no use for it: drop it (and the whole record when nothing else is in it).</summary>
    private static void Collapse(AppConfig c, string section, string? device)
    {
        if (device == null || section is not ("gate" or "pointerSpeed" or "scroll" or "effects")) return;
        var all = ExtraObject(c, "deviceOverrides");
        if (all?[device] is not JsonObject o) return;
        var shared = FromTyped(Types[section], Shared(c, section));
        if (o[section] is JsonObject mine && Jx.Same(FromTyped(Types[section], JsonSerializer.SerializeToElement(mine)), shared)) o.Remove(section);
        if (o.Count == 0) all.Remove(device);
        SetExtra(c, "deviceOverrides", all.Count == 0 ? null : all);
    }
}
