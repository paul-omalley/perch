using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Tests.V2;

/// <summary>
/// A fake of the app's side of the devices area, built from the <c>devices</c> member of a conformance host fixture (docs/conformance/hosts/devices.json): the devices with their controls, the stored bindings and
/// profiles in the shared file format, the macros, the app in front and the keymaps. Writes it applies are noted so a test can see them. Never touches a device. Mirrors Tests/RemapperCoreTests/DevicesTestSupport.swift.
/// </summary>
internal sealed class FakeDevicesHost : IDevicesHost
{
    public List<DeviceFact> Devs;
    public BindingSnapshot Snap;
    public List<(string Id, string Name)> MacroList;
    public Dictionary<string, JsonObject> Shortcuts = new();
    public string AppRule;
    public string AppExampleText;
    public Dictionary<string, string> Unsupported = new();
    public ActiveContext Active;
    public Dictionary<string, JsonObject> Keymaps = new();
    public List<string> UndoMessages = new(), Renamed = new(), Forgotten = new();
    public int EditCount;
    public Action OnChange = () => { };

    public FakeDevicesHost(JsonObject fixture)
    {
        Devs = (fixture["devices"] as JsonArray)?.OfType<JsonObject>().Select(d => new DeviceFact
        {
            Id = Jx.Str(d["id"]) ?? "", Name = Jx.Str(d["name"]) ?? "", Maker = Jx.Str(d["maker"]) ?? "", Family = Jx.Str(d["family"]) ?? "mouse", Connected = Jx.Bool(d["connected"]) ?? false, Transport = Jx.Str(d["transport"]),
            Registered = Jx.Bool(d["registered"]) ?? true, BuiltIn = Jx.Bool(d["builtIn"]) ?? false, Renamable = Jx.Bool(d["renamable"]) ?? false, Forgettable = Jx.Bool(d["forgettable"]) ?? false,
            VendorId = Jx.Int(d["vendorId"]), ProductId = Jx.Int(d["productId"]), BatteryPercent = Jx.Int(d["batteryPercent"]), Charging = Jx.Bool(d["charging"]), Firmware = Jx.Str(d["firmware"]),
            Pages = (d["pages"] as JsonArray)?.Select(Jx.Str).Where(s => s != null).Select(s => s!).ToList() ?? new(),
            Controls = (d["controls"] as JsonArray)?.OfType<JsonObject>().Select(c => new ControlFact(Jx.Str(c["kind"]) ?? "", Jx.Int(c["value"]) ?? 0, Jx.Str(c["name"]) ?? "")).ToList() ?? new(),
            HasOwnSettings = Jx.Bool(d["hasOwnSettings"]) ?? false, Notes = (d["notes"] as JsonArray)?.Select(Jx.Str).Where(s => s != null).Select(s => s!).ToList() ?? new(),
        }).ToList() ?? new();
        Snap = new BindingSnapshot((fixture["base"] as JsonArray)?.Where(n => n != null).Select(n => n!) ?? Array.Empty<JsonNode>(), (fixture["profiles"] as JsonArray)?.Where(n => n != null).Select(n => n!) ?? Array.Empty<JsonNode>());
        MacroList = (fixture["macros"] as JsonArray)?.OfType<JsonObject>().Select(m => (Jx.Str(m["id"]) ?? "", Jx.Str(m["name"]) ?? "")).ToList() ?? new();
        if (fixture["shortcuts"] is JsonObject s) foreach (var kv in s) if (kv.Value is JsonObject o) Shortcuts[kv.Key] = o;
        AppRule = Jx.Str(fixture["appRule"]) ?? "dotted";
        AppExampleText = Jx.Str(fixture["appExample"]) ?? "com.apple.Safari";
        if (fixture["unsupported"] is JsonObject u) foreach (var kv in u) if (Jx.Str(kv.Value) is { } r) Unsupported[kv.Key] = r;
        var a = fixture["active"];
        Active = new ActiveContext(Jx.Str(a?["app"]), Jx.Str(a?["appName"]), Jx.Str(a?["device"]), Jx.Bool(a?["paused"]) ?? false);
        if (fixture["keymaps"] is JsonObject k) foreach (var kv in k) if (kv.Value is JsonObject o) Keymaps[kv.Key] = o;
    }

    public IReadOnlyList<DeviceFact> Devices() => Devs.Select(d => d.Clone()).ToList();
    public BindingSnapshot Bindings() => Snap.Clone();
    public IReadOnlyList<(string Id, string Name)> Macros() => MacroList;

    public BindingEdit EditBindings(string source, bool apply, Func<BindingSnapshot, BindingEdit> body)
    {
        var edit = body(Snap.Clone());
        if (!apply || !edit.Writes) return edit;
        EditCount++;
        if (edit.UndoMessage != null) UndoMessages.Add(edit.UndoMessage);
        if (edit.NewBase != null) Snap.Base = edit.NewBase.Select(n => n.DeepClone()).ToList();
        if (edit.NewProfiles != null) Snap.Profiles = edit.NewProfiles.Select(n => n.DeepClone()).ToList();
        OnChange();
        return edit;
    }

    public void RenameDevice(string id, string name, string source, bool apply)
    {
        if (!apply) return;
        var d = Devs.FirstOrDefault(x => x.Id == id);
        if (d != null) { d.Name = name; Renamed.Add($"{id}={name}"); }
        OnChange();
    }

    public ForgetOutcome ForgetDevice(string id, string source, bool apply)
    {
        var d = Devs.FirstOrDefault(x => x.Id == id) ?? throw Failure.NotFound("device", id).Throw();
        var bindings = DeviceRecords.BindingCount(id, Snap);
        var profiles = BindingTable.Scopes(Snap).Count(p => p.Scope.Device == id && p.Scope.App != null);
        if (apply)
        {
            Devs.RemoveAll(x => x.Id == id);
            Snap.Profiles.RemoveAll(p => BindingTable.ProfileScope(p).Device == id);
            Forgotten.Add(id); UndoMessages.Add($"Forgot {d.Name}");
            OnChange();
        }
        return new ForgetOutcome(d.Name, d.HasOwnSettings, bindings, profiles);
    }

    public JsonObject? ParseShortcut(string text) => Shortcuts.TryGetValue(text.ToLowerInvariant(), out var o) ? (JsonObject)o.DeepClone() : null;

    public string? DescribeShortcut(JsonNode action)
    {
        string Key(JsonNode v) => $"{Jx.Int(v["keyCode"]) ?? -1}|" + string.Join(",", ((v["modifiers"] as JsonArray)?.Select(Jx.Str).Where(s => s != null).Select(s => s!) ?? Enumerable.Empty<string>()).OrderBy(s => s, StringComparer.Ordinal));
        var want = Key(action);
        return Shortcuts.FirstOrDefault(kv => Key(kv.Value) == want).Key;
    }

    public string? ActionSupport(JsonNode action)
    {
        if (Jx.Str(action["kind"]) is { } k && Unsupported.TryGetValue(k, out var r)) return r;
        if (Jx.Str(action["preset"]) is { } p && Unsupported.TryGetValue(p, out var r2)) return r2;
        return null;
    }

    public ActiveContext ActiveContext() => Active;

    public KeymapResult Keymap(string board)
    {
        if (!Keymaps.TryGetValue(board, out var k)) return KeymapResult.Unknown;
        if (Jx.Str(k["notAvailable"]) is { } why) return KeymapResult.NotAvailable(why);
        var keys = (k["keys"] as JsonArray)?.Select(layer => (IReadOnlyList<IReadOnlyList<string?>>)((layer as JsonArray) ?? new JsonArray()).Select(row => (IReadOnlyList<string?>)((row as JsonArray) ?? new JsonArray()).Select(Jx.Str).ToList()).ToList()).ToList()
            ?? new List<IReadOnlyList<IReadOnlyList<string?>>>();
        return KeymapResult.Of(new KeymapInfo(board, Jx.Str(k["name"]) ?? "", Jx.Int(k["layers"]) ?? keys.Count, Jx.Int(k["rows"]) ?? 0, Jx.Int(k["columns"]) ?? 0, keys));
    }

    public string? KeymapSupport() => Keymaps.Count == 0 ? "No keyboard keymap has been read." : null;

    public string? NormaliseApp(string text)
    {
        var t = text.Trim();
        if (AppRule == "exe") { var l = t.ToLowerInvariant(); return l.EndsWith(".exe") && l.Length > 4 ? l : null; }
        return !t.ToLowerInvariant().EndsWith(".exe") && Regex.IsMatch(t, "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$") ? t : null;
    }

    public string AppExample => AppExampleText;
}
