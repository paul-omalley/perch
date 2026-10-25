using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Catalog;
using Perch.Core.Config;
using Perch.Keyboards.Core;

namespace Perch.Sync.Core;

public enum SnapshotReason
{
    /// <summary>Taken when Perch started, so there is always a "before".</summary>
    Connected,
    /// <summary>Taken just before the first change of a session.</summary>
    BeforeChange,
    /// <summary>Taken a little after changes stop, so the result of an editing session is kept.</summary>
    AfterChange,
    /// <summary>Saved by hand.</summary>
    Manual,
    /// <summary>Taken just before a restore, so a restore can itself be undone.</summary>
    BeforeRestore,
}

public static class SnapshotReasons
{
    /// <summary>The name used in files (the Mac's raw values).</summary>
    public static string Raw(this SnapshotReason r) => r switch
    {
        SnapshotReason.Connected => "connected", SnapshotReason.BeforeChange => "beforeChange", SnapshotReason.AfterChange => "afterChange",
        SnapshotReason.Manual => "manual", _ => "beforeRestore",
    };

    public static SnapshotReason? FromRaw(string? raw) => raw switch
    {
        "connected" => SnapshotReason.Connected, "beforeChange" => SnapshotReason.BeforeChange, "afterChange" => SnapshotReason.AfterChange,
        "manual" => SnapshotReason.Manual, "beforeRestore" => SnapshotReason.BeforeRestore, _ => null,
    };

    public static string Title(this SnapshotReason r) => r switch
    {
        SnapshotReason.Connected => "When Perch started",
        SnapshotReason.BeforeChange => "Before a change",
        SnapshotReason.AfterChange => "After changes",
        SnapshotReason.Manual => "Saved by you",
        _ => "Before a restore",
    };

    /// <summary>Snapshots the person asked for, or that make a restore reversible, are never thinned out.</summary>
    public static bool IsPinned(this SnapshotReason r) => r is SnapshotReason.Manual or SnapshotReason.BeforeRestore;
}

/// <summary>One difference between two snapshots, in words a person can read. Macro text and typed text are never included.</summary>
public sealed record SnapshotChange(string Area, string Text);

/// <summary>
/// What Perch holds for one device in the shared config: its settings, its pointer and scroll overrides, and its button profiles
/// (the Mac calls this "mouse state"; here it is the same for every kind of device). Values stay as raw JSON.
/// </summary>
public sealed class DeviceConfigState
{
    public JsonElement? Settings { get; init; }
    public JsonElement? Overrides { get; init; }
    public IReadOnlyList<JsonElement> Profiles { get; init; } = Array.Empty<JsonElement>();

    public bool IsEmpty => Settings == null && Overrides == null && Profiles.Count == 0;

    public static DeviceConfigState From(AppConfig config, string device) => new()
    {
        Settings = Section(config, "deviceSettings", device),
        Overrides = Section(config, "deviceOverrides", device),
        Profiles = config.Profiles.Where(p => p.Device == device).Select(p => JsonSerializer.SerializeToElement(p, ConfigJson.Options)).ToList(),
    };

    private static JsonElement? Section(AppConfig config, string section, string device) =>
        config.Extra != null && config.Extra.TryGetValue(section, out var all) && all.ValueKind == JsonValueKind.Object && all.TryGetProperty(device, out var v) && v.ValueKind != JsonValueKind.Null
            ? v.Clone() : null;

    /// <summary>Put this state back into <paramref name="config"/> for one device, replacing what it held. Edit a copy, then hand it to the host.</summary>
    public void Apply(AppConfig config, string device)
    {
        config.Extra ??= new Dictionary<string, JsonElement>();
        SetSection(config, "deviceSettings", device, Settings);
        SetSection(config, "deviceOverrides", device, Overrides);
        config.Profiles.RemoveAll(p => p.Device == device);
        foreach (var p in Profiles)
            if (p.Deserialize<BindingProfile>(ConfigJson.Options) is { } profile) config.Profiles.Add(profile);
    }

    private static void SetSection(AppConfig config, string section, string device, JsonElement? value)
    {
        var map = new SortedDictionary<string, JsonElement>(StringComparer.Ordinal);
        if (config.Extra!.TryGetValue(section, out var all) && all.ValueKind == JsonValueKind.Object)
            foreach (var p in all.EnumerateObject()) map[p.Name] = p.Value.Clone();
        if (value.HasValue) map[device] = value.Value.Clone(); else map.Remove(device);
        if (map.Count == 0 && !config.Extra.ContainsKey(section)) return;
        config.Extra[section] = JsonSerializer.SerializeToElement(map.ToDictionary(e => e.Key, e => e.Value), ConfigJson.Options);
    }

    public bool SameAs(DeviceConfigState? other)
    {
        if (other == null) return false;
        if (!PerchJson.DeepEquals(Settings, other.Settings) || !PerchJson.DeepEquals(Overrides, other.Overrides) || Profiles.Count != other.Profiles.Count) return false;
        for (var i = 0; i < Profiles.Count; i++) if (!PerchJson.DeepEquals(Profiles[i], other.Profiles[i])) return false;
        return true;
    }

    public JsonObject ToNode()
    {
        var o = new JsonObject();
        if (Settings.HasValue) o["settings"] = PerchJson.Node(Settings.Value);
        if (Overrides.HasValue) o["overrides"] = PerchJson.Node(Overrides.Value);
        var arr = new JsonArray();
        foreach (var p in Profiles) arr.Add(PerchJson.Node(p));
        o["profiles"] = arr;
        return o;
    }

    public static DeviceConfigState FromElement(JsonElement e) => new()
    {
        Settings = e.Prop("settings") is { ValueKind: not JsonValueKind.Null } s ? s.Clone() : null,
        Overrides = e.Prop("overrides") is { ValueKind: not JsonValueKind.Null } o ? o.Clone() : null,
        Profiles = e.Prop("profiles") is { ValueKind: JsonValueKind.Array } p ? p.EnumerateArray().Select(x => x.Clone()).ToList() : new List<JsonElement>(),
    };
}

/// <summary>A device's whole configuration at one moment, kept so a change can be seen and undone.</summary>
public sealed class DeviceSnapshot
{
    public string Id { get; set; } = "";
    public string DeviceID { get; set; } = "";
    public string DeviceName { get; set; } = "";
    public DateTimeOffset Date { get; set; } = DateTimeOffset.UtcNow;
    public SnapshotReason Reason { get; set; }
    public string? Note { get; set; }
    /// <summary>A keyboard's own state, if a feature supplies one. Carried as it came, never interpreted here.</summary>
    public JsonElement? Keyboard { get; set; }
    public DeviceConfigState? Mouse { get; set; }

    public bool SameContent(DeviceSnapshot other) =>
        PerchJson.DeepEquals(Keyboard, other.Keyboard) && (Mouse == null ? other.Mouse == null : Mouse.SameAs(other.Mouse));

    /// <summary>The keyboard's state in this snapshot, if it holds one that can be read.</summary>
    public KeyboardState? KeyboardState => Keyboard.HasValue ? Perch.Keyboards.Core.KeyboardState.FromElement(Keyboard.Value) : null;

    public byte[] ToBytes()
    {
        var o = PerchJson.Obj(("deviceID", DeviceID), ("deviceName", DeviceName), ("date", PerchJson.FormatDate(Date)), ("reason", Reason.Raw()));
        if (Note != null) o["note"] = Note;
        if (Keyboard.HasValue) o["keyboard"] = PerchJson.Node(Keyboard.Value);
        if (Mouse != null) o["mouse"] = Mouse.ToNode();
        return PerchJson.WriteBytes(PerchJson.ToElement(o));
    }

    public static DeviceSnapshot? TryParse(byte[] data)
    {
        try
        {
            var e = PerchJson.Parse(data);
            if (e.ValueKind != JsonValueKind.Object || SnapshotReasons.FromRaw(e.Str("reason")) is not { } reason || !PerchJson.TryParseDate(e.Str("date"), out var date)) return null;
            return new DeviceSnapshot
            {
                DeviceID = e.Str("deviceID") ?? "", DeviceName = e.Str("deviceName") ?? "", Date = date, Reason = reason, Note = e.Str("note"),
                Keyboard = e.Prop("keyboard") is { ValueKind: not JsonValueKind.Null } k ? k.Clone() : null,
                Mouse = e.Prop("mouse") is { ValueKind: JsonValueKind.Object } m ? DeviceConfigState.FromElement(m) : null,
            };
        }
        catch (JsonException) { return null; }
    }
}

/// <summary>How many snapshots to keep: recent ones all, then one a day, then one a week. Saved-by-hand and before-restore ones, and the newest, are never removed.</summary>
public static class SnapshotRetention
{
    public static HashSet<string> IdsToKeep(IEnumerable<DeviceSnapshot> snapshots, DateTimeOffset now, TimeZoneInfo? zone = null)
    {
        var z = zone ?? TimeZoneInfo.Local;
        var sorted = snapshots.OrderByDescending(s => s.Date).ToList();
        var keep = new HashSet<string>();
        if (sorted.Count > 0) keep.Add(sorted[0].Id);
        var days = new HashSet<DateTime>(); var weeks = new HashSet<(int, int)>();
        foreach (var s in sorted)
        {
            if (s.Reason.IsPinned()) { keep.Add(s.Id); continue; }
            var age = (now - s.Date).TotalSeconds;
            var local = TimeZoneInfo.ConvertTime(s.Date, z);
            if (age < 3 * 86_400) keep.Add(s.Id);
            else if (age < 60 * 86_400) { if (days.Add(local.Date)) keep.Add(s.Id); }
            else if (age < 400 * 86_400) { if (weeks.Add((ISOWeek.GetYear(local.DateTime), ISOWeek.GetWeekOfYear(local.DateTime)))) keep.Add(s.Id); }
        }
        return keep;
    }
}

/// <summary>Snapshots on disk: one folder per device, one JSON file per snapshot, named by when it was taken.</summary>
public sealed class SnapshotStore
{
    public string Directory { get; }
    private readonly Random random = new();
    private readonly object gate = new();

    public SnapshotStore(string directory) { Directory = directory; }

    private string Folder(string deviceId)
    {
        var safe = new string(deviceId.Select(c => Path.GetInvalidFileNameChars().Contains(c) || c == '/' ? '_' : c).ToArray());
        return Path.Combine(Directory, safe);
    }

    public string PathFor(string deviceId, string id) => Path.Combine(Folder(deviceId), id + ".json");

    private string MakeId(DateTimeOffset date, SnapshotReason reason)
    {
        int suffix;
        lock (gate) suffix = random.Next(0, 0x10000);
        return $"{date.ToUniversalTime().ToString("yyyyMMdd'T'HHmmss'Z'", CultureInfo.InvariantCulture)}-{reason.Raw()}-{suffix:x}";
    }

    /// <summary>Every snapshot of a device, newest first. A file that cannot be read is skipped.</summary>
    public List<DeviceSnapshot> List(string deviceId)
    {
        var folder = Folder(deviceId);
        if (!System.IO.Directory.Exists(folder)) return new List<DeviceSnapshot>();
        var result = new List<DeviceSnapshot>();
        foreach (var file in System.IO.Directory.EnumerateFiles(folder, "*.json"))
        {
            try
            {
                if (DeviceSnapshot.TryParse(File.ReadAllBytes(file)) is { } s) { s.Id = Path.GetFileNameWithoutExtension(file); result.Add(s); }
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
        return result.OrderByDescending(s => s.Date).ToList();
    }

    public DeviceSnapshot? Latest(string deviceId) => List(deviceId).FirstOrDefault();

    /// <summary>Save a snapshot. With <paramref name="skipIfUnchanged"/>, nothing is written when the newest snapshot already holds exactly this. Returns where it went, or null if skipped.</summary>
    public string? Record(DeviceSnapshot snapshot, bool skipIfUnchanged = true)
    {
        if (skipIfUnchanged && Latest(snapshot.DeviceID) is { } last && last.SameContent(snapshot)) return null;
        snapshot.Id = MakeId(snapshot.Date, snapshot.Reason);
        System.IO.Directory.CreateDirectory(Folder(snapshot.DeviceID));
        var target = PathFor(snapshot.DeviceID, snapshot.Id);
        var temp = target + ".tmp";
        File.WriteAllBytes(temp, snapshot.ToBytes());
        File.Move(temp, target, true);
        return target;
    }

    public void Delete(string deviceId, string id)
    {
        try { File.Delete(PathFor(deviceId, id)); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }

    /// <summary>Remove the snapshots retention does not keep.</summary>
    public int Prune(string deviceId, DateTimeOffset? now = null, TimeZoneInfo? zone = null)
    {
        var all = List(deviceId);
        var keep = SnapshotRetention.IdsToKeep(all, now ?? DateTimeOffset.UtcNow, zone);
        var drop = all.Where(s => !keep.Contains(s.Id)).ToList();
        foreach (var s in drop) Delete(deviceId, s.Id);
        return drop.Count;
    }

    /// <summary>Every device that has snapshots.</summary>
    public List<string> Devices() =>
        System.IO.Directory.Exists(Directory) ? System.IO.Directory.EnumerateDirectories(Directory).Select(d => Path.GetFileName(d)).Where(n => !n.StartsWith('.')).OrderBy(n => n, StringComparer.Ordinal).ToList() : new List<string>();
}

/// <summary>What a restore did: how many things it changed, and whatever still differs afterwards.</summary>
public sealed class RestoreReport
{
    public int Changed { get; init; }
    public IReadOnlyList<SnapshotChange> Remaining { get; init; } = Array.Empty<SnapshotChange>();
    public IReadOnlyList<string> Notes { get; init; } = Array.Empty<string>();
    public string? Failure { get; init; }
    /// <summary>What it was read back from: the config for a mouse's settings, the keyboard itself for a keyboard's.</summary>
    public string ReadBackFrom { get; init; } = "config";

    public bool Clean => Failure == null && Remaining.Count == 0;

    public string Summary
    {
        get
        {
            if (Failure != null) return Failure;
            var head = Changed == 0 ? "Nothing needed changing." : $"Restored {Changed} {(Changed == 1 ? "change" : "changes")}.";
            if (Remaining.Count == 0) return head + $" Read back from the {ReadBackFrom}: it matches." + (Notes.Count == 0 ? "" : " " + string.Join(" ", Notes));
            return head + $" {Remaining.Count} {(Remaining.Count == 1 ? "difference remains" : "differences remain")} after reading it back.";
        }
    }

    public static RestoreReport Failed(string why) => new() { Failure = why };
}

public static class SnapshotDiff
{
    private static readonly Dictionary<string, string> SettingTitles = new()
    {
        ["dpi"] = "Resolution (DPI)", ["wheelMode"] = "Wheel mode", ["smartShift"] = "SmartShift", ["smartShiftThreshold"] = "SmartShift threshold",
        ["invertScroll"] = "Invert scroll", ["invertThumbWheel"] = "Invert thumb wheel", ["hapticsEnabled"] = "Haptics", ["hapticLevel"] = "Haptic strength",
        ["reportRate"] = "Report rate", ["liftOffDistance"] = "Lift-off distance", ["triggerActuation"] = "Click actuation", ["triggerRapid"] = "Rapid trigger",
        ["triggerHaptics"] = "Click haptics", ["runOnMouse"] = "Run on the mouse", ["reverseVerticalScroll"] = "Reverse vertical scroll",
        ["reverseHorizontalScroll"] = "Reverse horizontal scroll", ["cpiStages"] = "Resolution stages", ["scrollDirection"] = "Scroll direction",
    };

    /// <summary>
    /// What <paramref name="newer"/> changes compared with <paramref name="older"/>. A device key (for naming buttons) is optional, and so is the naming for a keyboard's own
    /// keys (its custom keycodes and the titles of its lighting controls, so they read as words rather than numbers).
    /// </summary>
    public static List<SnapshotChange> Between(DeviceSnapshot older, DeviceSnapshot newer, string? device = null, KeyboardDiffNaming? keyboardNaming = null)
    {
        var list = new List<SnapshotChange>();
        // A keyboard's snapshot holds its own state and, if there is any, what the config has for it: settings that are not set count as none.
        var keyboardSnapshots = older.Keyboard.HasValue || newer.Keyboard.HasValue;
        var om = keyboardSnapshots && older.Mouse is { IsEmpty: true } ? null : older.Mouse;
        var nm = keyboardSnapshots && newer.Mouse is { IsEmpty: true } ? null : newer.Mouse;
        if (om != null && nm != null) list.AddRange(Config(om, nm, device ?? newer.DeviceID));
        else if (om != null || nm != null) list.Add(new SnapshotChange("Settings", "One of these snapshots has no settings."));
        if (!PerchJson.DeepEquals(older.Keyboard, newer.Keyboard))
        {
            if (older.Keyboard.HasValue && newer.Keyboard.HasValue)
            {
                var a = KeyboardState.FromElement(older.Keyboard.Value); var b = KeyboardState.FromElement(newer.Keyboard.Value);
                if (a != null && b != null)
                {
                    var changes = KeyboardStateDiff.Between(a, b, keyboardNaming).Select(c => new SnapshotChange(c.Area, c.Text)).ToList();
                    list.AddRange(changes.Count > 0 ? changes : new[] { new SnapshotChange("Keyboard", "The keyboard's own settings differ.") });
                }
                else list.Add(new SnapshotChange("Keyboard", "The keyboard's own settings differ."));
            }
            else list.Add(new SnapshotChange("Keyboard", "One of these snapshots has no keyboard settings."));
        }
        return list;
    }

    public static List<SnapshotChange> Config(DeviceConfigState a, DeviceConfigState b, string? device)
    {
        var list = new List<SnapshotChange>();
        foreach (var c in FlatDifferences(a.Settings, b.Settings))
            list.Add(new SnapshotChange("Settings", $"{(SettingTitles.TryGetValue(c.Path, out var t) ? t : Humanise(c.Path))}: {c.Old} to {c.New}"));
        foreach (var c in FlatDifferences(a.Overrides, b.Overrides))
            list.Add(new SnapshotChange("Pointer and scroll", $"{Humanise(c.Path)}: {c.Old} to {c.New}"));

        var oldProfiles = Profiles(a); var newProfiles = Profiles(b);
        foreach (var app in oldProfiles.Keys.Union(newProfiles.Keys).OrderBy(k => k, StringComparer.Ordinal))
        {
            oldProfiles.TryGetValue(app, out var old); newProfiles.TryGetValue(app, out var nw);
            var scope = nw ?? old;
            var name = scope == null ? "All apps" : (scope.AppName ?? scope.App ?? "All apps");
            var ob = Map(old); var nb = Map(nw);
            foreach (var trigger in ob.Keys.Union(nb.Keys).OrderBy(t => t.Kind, StringComparer.Ordinal).ThenBy(t => t.Value))
            {
                ob.TryGetValue(trigger, out var o); nb.TryGetValue(trigger, out var n);
                if (o != null && n != null && SameAction(o.Action, n.Action)) continue;
                var button = ControlCatalog.Title(trigger, device);
                if (o == null && n != null) list.Add(new SnapshotChange("Buttons", $"{name} · {button}: set to {Describe(n.Action)}"));
                else if (o != null && n == null) list.Add(new SnapshotChange("Buttons", $"{name} · {button}: removed (was {Describe(o.Action)})"));
                else if (o != null && n != null) list.Add(new SnapshotChange("Buttons", $"{name} · {button}: {Describe(o.Action)} to {Describe(n.Action)}"));
            }
        }
        return list;
    }

    private static Dictionary<string, BindingProfile> Profiles(DeviceConfigState s)
    {
        var d = new Dictionary<string, BindingProfile>(StringComparer.Ordinal);
        foreach (var e in s.Profiles)
        {
            try { if (e.Deserialize<BindingProfile>(ConfigJson.Options) is { } p) d.TryAdd(p.App ?? "", p); }
            catch (JsonException) { }
        }
        return d;
    }

    private static Dictionary<Trigger, ButtonBinding> Map(BindingProfile? p)
    {
        var d = new Dictionary<Trigger, ButtonBinding>();
        foreach (var b in p?.Bindings ?? new List<ButtonBinding>()) d.TryAdd(b.Trigger, b);
        return d;
    }

    private static bool SameAction(ActionSpec a, ActionSpec b) => ConfigJson.Serialize(a) == ConfigJson.Serialize(b);

    /// <summary>An action in a few words. Typed text and shell commands are not repeated, since they can hold secrets.</summary>
    public static string Describe(ActionSpec action)
    {
        if (!string.IsNullOrEmpty(action.Preset) && ActionCatalog.Entry(action.Preset) is { } entry && !string.IsNullOrEmpty(entry.Title)) return entry.Title;
        return action.Kind switch
        {
            ActionKinds.Shortcut => "a keyboard shortcut",
            ActionKinds.TypeText => "type text",
            ActionKinds.Shell => "run a command",
            ActionKinds.Launch => "open " + (action.Target == null ? "something" : (Uri.TryCreate(action.Target, UriKind.Absolute, out var u) && !string.IsNullOrEmpty(u.Host) ? u.Host : Path.GetFileName(action.Target.TrimEnd('/', '\\')))),
            ActionKinds.System => action.SystemAction ?? "a system action",
            ActionKinds.Media => action.MediaKey ?? "a media key",
            ActionKinds.MouseClick => "a mouse click",
            ActionKinds.None => "nothing",
            ActionKinds.Passthrough => "the button's normal action",
            _ => action.Kind,
        };
    }

    public sealed record FlatChange(string Path, string Old, string New);

    /// <summary>The leaf values that differ between two JSON values, by name.</summary>
    public static List<FlatChange> FlatDifferences(JsonElement? a, JsonElement? b)
    {
        var fa = Flat(a); var fb = Flat(b);
        var list = new List<FlatChange>();
        foreach (var k in fa.Keys.Union(fb.Keys).OrderBy(k => k, StringComparer.Ordinal))
        {
            fa.TryGetValue(k, out var x); fb.TryGetValue(k, out var y);
            if (x != y) list.Add(new FlatChange(k, x ?? "not set", y ?? "not set"));
        }
        return list;
    }

    private static Dictionary<string, string> Flat(JsonElement? value)
    {
        var d = new Dictionary<string, string>(StringComparer.Ordinal);
        if (value.HasValue) Walk(value.Value, "", d);
        return d;
    }

    private static void Walk(JsonElement e, string path, Dictionary<string, string> d)
    {
        switch (e.ValueKind)
        {
            case JsonValueKind.Object:
                foreach (var p in e.EnumerateObject()) Walk(p.Value, path.Length == 0 ? p.Name : path + "." + p.Name, d);
                break;
            case JsonValueKind.Array:
                d[path] = string.Join(", ", e.EnumerateArray().Select(x => x.ValueKind == JsonValueKind.String ? x.GetString() : x.GetRawText()));
                break;
            case JsonValueKind.True: d[path] = "on"; break;
            case JsonValueKind.False: d[path] = "off"; break;
            case JsonValueKind.Null: break;
            case JsonValueKind.String: d[path] = e.GetString() ?? ""; break;
            default: d[path] = e.GetRawText(); break;
        }
    }

    public static string Humanise(string path)
    {
        var spaced = new System.Text.StringBuilder();
        foreach (var c in path.Replace(".", " · "))
        {
            if (char.IsUpper(c) && spaced.Length > 0 && spaced[^1] != ' ') spaced.Append(' ');
            spaced.Append(c);
        }
        var s = spaced.ToString();
        return s.Length == 0 ? s : char.ToUpperInvariant(s[0]) + s[1..].ToLowerInvariant();
    }
}
