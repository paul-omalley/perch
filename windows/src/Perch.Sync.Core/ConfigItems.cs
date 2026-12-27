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
    /// <summary>
    /// One shared ("global/...") item: its name on the server (the Mac's name, never changed once data exists), the top-level config section
    /// this PC keeps it in, what it is called in a conflict or preview, and whether it is a JSON object or an array.
    /// </summary>
    public sealed record GlobalItem(string Name, string Title, string? Section = null, JsonValueKind Kind = JsonValueKind.Object)
    {
        /// <summary>The top-level key in config.json.</summary>
        public string ConfigSection => Section ?? Name;
        public string Key => "global/" + Name;

        internal bool Accepts(JsonElement v) => Kind == JsonValueKind.Array ? v.ValueKind == JsonValueKind.Array : v.ValueKind == JsonValueKind.Object;
    }

    /// <summary>
    /// THE place to register a shared setting so that it syncs and is in a backup (both read this list; so do <see cref="IsNative"/> and
    /// <see cref="Title"/>). A new feature whose settings live in their own top-level section of config.json, and that the Mac also keeps
    /// as <c>global/&lt;name&gt;</c>, adds one line here, using the Mac's name exactly (see SyncItems.swift). Nothing else is needed: any change
    /// made through <c>IPerchHost.UpdateConfig</c> already schedules a push, and a pull goes back through <c>UpdateConfig</c>, so the feature's
    /// own <c>ConfigChanged</c> handler sees the new values live. Sections that must stay per PC go in <see cref="PerComputerSections"/> instead,
    /// and a test fails until every section a feature declares is in one list or the other.
    /// </summary>
    public static readonly IReadOnlyList<GlobalItem> Globals = new GlobalItem[]
    {
        new("gate", "Effect activation (all mice)"),
        new("effects", "Effects (all mice)"),
        new("pointerSpeed", "Slow pointer (all mice)"),
        new("scroll", "Scroll mode (all mice)"),
        new("ring", "Cursor ring"),
        new("sharedWheel", "Wheel and smooth scrolling (all mice)"),
        new("keystrokes", "Keystrokes"),
        new("keepAwake", "Keep Awake"),
        new("desktop", "Hide Desktop and Focus Dim"),
        new("mirror", "Mirror"),
        // ADD NEW SHARED SETTINGS HERE, one line each, with the Mac's name. For the Mac's global/pointerTools (Cursor Wrap, Auto Hide Cursor,
        // spotlight, Mouse Jump) that is: new("pointerTools", "Pointer tools (wrap, auto hide, spotlight, Mouse Jump)"),
        new("pointerTools", "Pointer tools (wrap, auto hide, spotlight, Mouse Jump)"),
        // The Mac's global/macros: the same array as the macros section of config.json.
        new("macros", "Macros (all devices)", Kind: JsonValueKind.Array),
        // The Mac's global/modifierBindings: what controls do while Ctrl, Alt, Shift or the Windows key is held.
        new("modifierBindings", "Buttons with modifier keys", Kind: JsonValueKind.Array),
        // The Mac's global/windowTools (Always On Top) and global/workspaces (named sets of apps and window places; an array).
        new("windowTools", "Always On Top"),
        new("workspaces", "Workspaces", Kind: JsonValueKind.Array),
        // The Mac's global/zoomTools (Zoom, Draw and the break timer; docs/zoomit.md).
        new("zoomTools", "Zoom and Draw"),
        // The Mac's global/home: which quick actions Home shows, in order ({ "quickActions": [...] }; docs/home-design.md).
        new("home", "Home (quick actions)"),
        // The Mac's global/hyperKey: Hyper key source and tap action.
        new("hyperKey", "Hyper key"),
        // The Mac's global/teleprompter: floating script reader settings.
        new("teleprompter", "Teleprompter"),
        // The Mac's global/scenes: reversible bundles of presenting tools, audio choices and an optional workspace.
        new("scenes", "Scenes", Kind: JsonValueKind.Array),
        // The Mac's global/talkTimer: countdown timer with haptic pacing cues.
        new("talkTimer", "Talk Timer", Kind: JsonValueKind.Object),
        // The Mac's global/deskKvm: Desk KVM monitor control, opt-in Easy-Switch flag and presets.
        new("deskKvm", "Desk KVM", Kind: JsonValueKind.Object),
        // The Mac's global/cheatSheet: the cheat sheet's optional global shortcut.
        new("cheatSheet", "Cheat sheet", Kind: JsonValueKind.Object),
    };

    /// <summary>The shared items that are JSON objects, by name (the list as it was before <see cref="Globals"/>; kept for callers that only want those).</summary>
    public static readonly string[] GlobalSections = Globals.Where(g => g.Kind == JsonValueKind.Object).Select(g => g.Name).ToArray();

    /// <summary>
    /// The shared items this PC read and wrote itself before macros were added, in the order they were first released. A PC that has no
    /// record of which items it treated as its own assumes exactly these, so it notices the ones added since (see <see cref="NativeItemMigration"/>).
    /// </summary>
    public static readonly string[] OriginalNative =
    {
        "global/bindings", "global/gate", "global/effects", "global/pointerSpeed", "global/scroll", "global/ring", "global/sharedWheel",
        "global/keystrokes", "global/keepAwake", "global/desktop", "global/mirror",
    };

    /// <summary>
    /// Top-level sections of config.json that are handled item by item rather than as one <c>global/...</c> item (bindings, per-app profiles and
    /// the two per-device sections) or that are only a format marker.
    /// </summary>
    public static readonly string[] StructuralSections = { "version", "bindings", "profiles", "deviceSettings", "deviceOverrides" };

    /// <summary>
    /// Top-level sections that deliberately never travel (a PC's own business, like a permission, a machine-bound token, or per-machine audio endpoint IDs).
    /// </summary>
    public static readonly string[] PerComputerSections = { "audio" };

    /// <summary>The names of every shared item this PC reads and writes itself, as server keys ("global/bindings", "global/ring", ...).</summary>
    public static IEnumerable<string> NativeGlobalKeys() => new[] { GlobalBindings }.Concat(Globals.Select(g => g.Key));

    public const string GlobalBindings = "global/bindings";

    private static GlobalItem? GlobalFor(string key)
    {
        var parts = key.Split('/', 3);
        return parts[0] == "global" && parts.Length == 2 ? Globals.FirstOrDefault(g => g.Name == parts[1]) : null;
    }

    public static string ProfileKey(string? device, string? app) => $"profile/{(string.IsNullOrEmpty(device) ? "any" : device)}/{(string.IsNullOrEmpty(app) ? "any" : app)}";

    /// <summary>Whether this PC reads and writes the item itself (everything else is carried through untouched).</summary>
    public static bool IsNative(string key)
    {
        var parts = key.Split('/', 3);
        return parts[0] switch
        {
            "global" => parts.Length == 2 && (parts[1] == "bindings" || GlobalFor(key) != null),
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
        foreach (var g in Globals)
            if (config.Extra != null && config.Extra.TryGetValue(g.ConfigSection, out var v) && g.Accepts(v)) items[g.Key] = v.Clone();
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
        foreach (var g in Globals)
            if (items.TryGetValue(g.Key, out var v) && g.Accepts(v)) config.Extra[g.ConfigSection] = v.Clone();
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
                return parts.Length == 2 && GlobalFor(key) is { } g ? g.Title : "Shared button settings";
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
