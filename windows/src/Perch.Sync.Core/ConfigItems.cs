using System.Text.Json;
using Perch.Core.Config;

namespace Perch.Sync.Core;

/// <summary>
/// Perch's settings broken into named items: the unit that sync merges and a backup lists (the same names as the Mac, so the two
/// can share them). One item is a device's settings, one app profile, and so on, so two machines that changed different things merge
/// without asking.
///
/// What is left out, and why: whether the app starts at login, the permissions it holds and window positions (each machine's own);
/// measurements (key-use counts, battery history); history snapshots (they would grow without limit); and the sync password.
///
/// Items this PC does not model (the Mac's <c>registry/*</c> device names and <c>keyboard/*</c> keyboard states) are "foreign":
/// they are carried through untouched (see <see cref="ForeignItems"/>) so syncing from here never deletes them for the Mac.
/// </summary>
public static class ConfigItems
{
    public static readonly string[] GlobalSections = { "gate", "effects", "pointerSpeed", "scroll", "ring", "sharedWheel", "keystrokes", "keepAwake", "desktop", "mirror" };
    public const string GlobalBindings = "global/bindings";

    public static string ProfileKey(string? device, string? app) => $"profile/{(string.IsNullOrEmpty(device) ? "any" : device)}/{(string.IsNullOrEmpty(app) ? "any" : app)}";

    /// <summary>Whether this PC reads and writes the item itself (everything else is carried through untouched).</summary>
    public static bool IsNative(string key)
    {
        var parts = key.Split('/', 3);
        return parts[0] switch
        {
            "global" => parts.Length == 2 && (parts[1] == "bindings" || GlobalSections.Contains(parts[1])),
            "device" => parts.Length == 3 && parts[2] is "settings" or "overrides",
            "profile" => parts.Length == 3,
            _ => false,
        };
    }

    public static bool IsForeign(string key) => !IsNative(key);

    /// <summary>Everything in the config that can travel, as items. Never includes foreign items; add those from <see cref="ForeignItems"/>.</summary>
    public static Dictionary<string, JsonElement> Items(AppConfig config)
    {
        var items = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        foreach (var name in GlobalSections)
            if (config.Extra != null && config.Extra.TryGetValue(name, out var v) && v.ValueKind != JsonValueKind.Null) items["global/" + name] = v.Clone();
        items[GlobalBindings] = JsonSerializer.SerializeToElement(config.Bindings, ConfigJson.Options);
        AddPerDevice(items, config, "deviceSettings", "settings");
        AddPerDevice(items, config, "deviceOverrides", "overrides");
        foreach (var p in config.Profiles)
            items[ProfileKey(p.Device, p.App)] = JsonSerializer.SerializeToElement(p, ConfigJson.Options);
        return items;
    }

    private static void AddPerDevice(Dictionary<string, JsonElement> items, AppConfig config, string section, string suffix)
    {
        if (config.Extra == null || !config.Extra.TryGetValue(section, out var all) || all.ValueKind != JsonValueKind.Object) return;
        foreach (var p in all.EnumerateObject())
        {
            if (IsEmptyObject(p.Value)) continue;                       // "nothing chosen": the Mac does not send those
            items[$"device/{p.Name}/{suffix}"] = p.Value.Clone();
        }
    }

    private static bool IsEmptyObject(JsonElement e) =>
        e.ValueKind == JsonValueKind.Null || (e.ValueKind == JsonValueKind.Object && !e.EnumerateObject().Any());

    /// <summary>
    /// Replace the synced parts of <paramref name="config"/> with <paramref name="items"/> (edit a copy, then hand it to the host).
    /// A global item that is missing is left as it is; a device or profile item that is missing has been removed by the other side,
    /// so it is removed here too.
    /// </summary>
    public static void Apply(IReadOnlyDictionary<string, JsonElement> items, AppConfig config)
    {
        config.Extra ??= new Dictionary<string, JsonElement>();
        foreach (var name in GlobalSections)
            if (items.TryGetValue("global/" + name, out var v) && v.ValueKind == JsonValueKind.Object) config.Extra[name] = v.Clone();
        if (items.TryGetValue(GlobalBindings, out var b) && b.ValueKind == JsonValueKind.Array)
        {
            try { config.Bindings = b.Deserialize<List<ButtonBinding>>(ConfigJson.Options) ?? new List<ButtonBinding>(); }
            catch (JsonException) { /* not a binding list this PC can read: leave the bindings as they are */ }
        }

        var settings = new SortedDictionary<string, JsonElement>(StringComparer.Ordinal);
        var overrides = new SortedDictionary<string, JsonElement>(StringComparer.Ordinal);
        var profiles = new List<BindingProfile>();
        foreach (var key in items.Keys.OrderBy(k => k, StringComparer.Ordinal))
        {
            var parts = key.Split('/', 3);
            var value = items[key];
            if (parts.Length == 3 && parts[0] == "device" && value.ValueKind == JsonValueKind.Object)
            {
                if (parts[2] == "settings") settings[parts[1]] = value.Clone();
                else if (parts[2] == "overrides") overrides[parts[1]] = value.Clone();
            }
            else if (parts.Length == 3 && parts[0] == "profile")
            {
                try { if (value.Deserialize<BindingProfile>(ConfigJson.Options) is { } p) profiles.Add(p); }
                catch (JsonException) { }
            }
        }
        SetSection(config, "deviceSettings", settings);
        SetSection(config, "deviceOverrides", overrides);
        config.Profiles = profiles;
    }

    private static void SetSection(AppConfig config, string name, IReadOnlyDictionary<string, JsonElement> entries)
    {
        if (entries.Count == 0 && !config.Extra!.ContainsKey(name)) return;       // nothing before, nothing now: keep the file tidy
        config.Extra![name] = JsonSerializer.SerializeToElement(entries.ToDictionary(e => e.Key, e => e.Value), ConfigJson.Options);
    }

    /// <summary>An item's name in words, for a conflict or a preview. <paramref name="deviceName"/> turns a device id into its name.</summary>
    public static string Title(string key, Func<string, string> deviceName)
    {
        var parts = key.Split('/', 3);
        switch (parts[0])
        {
            case "global":
                return (parts.Length > 1 ? parts[1] : "") switch
                {
                    "gate" => "Effect activation (all mice)",
                    "effects" => "Effects (all mice)",
                    "pointerSpeed" => "Slow pointer (all mice)",
                    "scroll" => "Scroll mode (all mice)",
                    "ring" => "Cursor ring",
                    "keystrokes" => "Keystrokes",
                    "keepAwake" => "Keep Awake",
                    "desktop" => "Hide Desktop and Focus Dim",
                    "mirror" => "Mirror",
                    "sharedWheel" => "Wheel and smooth scrolling (all mice)",
                    _ => "Shared button settings",
                };
            case "device":
            {
                var name = parts.Length > 1 ? deviceName(parts[1]) : "A device";
                return parts[^1] == "overrides" ? $"{name}: pointer and scroll" : $"{name}: settings";
            }
            case "profile":
            {
                var name = parts.Length > 1 && parts[1] != "any" ? deviceName(parts[1]) : "all mice";
                var app = parts.Length > 2 && parts[2] != "any" ? parts[2] : "every app";
                return $"Buttons for {name} in {app}";
            }
            case "registry": return $"{(parts.Length > 1 ? deviceName(parts[1]) : "A device")} (its name and details)";
            case "keyboard": return $"{(parts.Length > 1 ? deviceName(parts[1]) : "A keyboard")} (keys, knobs and lighting)";
            default: return key;
        }
    }

    /// <summary>A short, single-line look at a value for a list of conflicts. Macro text never appears (it never travels).</summary>
    public static string Briefly(JsonElement? value, int limit = 100)
    {
        if (value is null) return "removed";
        var text = value.Value.GetRawText().ReplaceLineEndings(" ");
        return text.Length > limit ? text[..limit] + "..." : text;
    }
}
