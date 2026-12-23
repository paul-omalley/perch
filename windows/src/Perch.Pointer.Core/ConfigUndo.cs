using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

// Undo instead of "are you sure?": a delete that can be taken back acts at once, and the window offers Undo for ten seconds. Each edit here is a
// pure function on the config: it makes the change and hands back a ConfigUndo holding exactly what it replaced, so Restore puts the file back
// as it was (the tests compare the whole config text). A port of the Mac's ConfigUndo.swift. The Mac and Windows follow the same list; the
// classification of which actions undo and which still ask is in docs/design-system.md.
//
// The Windows config keeps most sections as raw JSON (AppConfig.Extra), so a slice is captured as JSON: the section as it was, or the fact that
// it was not there at all (so a restore of an absent section removes it, the way the Mac puts a nil macros list back).

/// <summary>The parts of the config an undoable edit touched, as they were before it.</summary>
public sealed class ConfigUndo
{
    public enum Slice { Workspaces, Scenes, Macros, Profiles, DeviceSettings, DeviceOverrides, KeepAwakeSchedules, Home, DeskKvm }

    private sealed record Part(bool Present, JsonNode? Value);

    private readonly Dictionary<Slice, Part> parts = new();

    private static readonly Dictionary<Slice, string> SectionNames = new()
    {
        [Slice.Workspaces] = WorkspaceStore.Section, [Slice.Scenes] = PointerConfig.ScenesSection, [Slice.Macros] = "macros", [Slice.DeviceSettings] = PointerConfig.DeviceSettingsSection,
        [Slice.DeviceOverrides] = PointerConfig.DeviceOverridesSection, [Slice.Home] = PointerConfig.HomeSection, [Slice.DeskKvm] = PointerConfig.DeskKvmSection,
    };

    private const string KeepAwakeSection = PointerConfig.KeepAwakeSection, SchedulesKey = "schedules";

    /// <summary>What the given parts are now.</summary>
    public static ConfigUndo Capture(IEnumerable<Slice> slices, AppConfig config)
    {
        var undo = new ConfigUndo();
        foreach (var slice in slices.Distinct())
        {
            switch (slice)
            {
                case Slice.Profiles:
                    undo.parts[slice] = new Part(true, JsonSerializer.SerializeToNode(config.Profiles, ConfigJson.Options));
                    break;
                case Slice.KeepAwakeSchedules:
                    {
                        var keepAwake = KeepAwakeObject(config);
                        var present = keepAwake?.ContainsKey(SchedulesKey) ?? false;
                        undo.parts[slice] = new Part(present, present ? keepAwake![SchedulesKey]?.DeepClone() : null);
                        break;
                    }
                default:
                    {
                        var name = SectionNames[slice];
                        if (config.Extra != null && config.Extra.TryGetValue(name, out var element))
                            undo.parts[slice] = new Part(true, JsonNode.Parse(element.GetRawText()));
                        else undo.parts[slice] = new Part(false, null);
                        break;
                    }
            }
        }
        return undo;
    }

    /// <summary>Puts every captured part back exactly as it was. Parts that were not captured are left alone, so a change made since to anything else stays.</summary>
    public void Restore(AppConfig config)
    {
        foreach (var (slice, part) in parts)
        {
            switch (slice)
            {
                case Slice.Profiles:
                    config.Profiles = part.Value?.Deserialize<List<BindingProfile>>(ConfigJson.Options) ?? new List<BindingProfile>();
                    break;
                case Slice.KeepAwakeSchedules:
                    RestoreSchedules(config, part);
                    break;
                default:
                    {
                        var name = SectionNames[slice];
                        if (part.Present) { config.Extra ??= new Dictionary<string, JsonElement>(); config.Extra[name] = ToElement(part.Value); }
                        else config.Extra?.Remove(name);
                        break;
                    }
            }
        }
    }

    public bool IsEmpty => parts.Count == 0;

    /// <summary>The parts this undo puts back.</summary>
    public IReadOnlyCollection<Slice> Slices => parts.Keys;

    // ---- the pieces

    internal static JsonElement ToElement(JsonNode? node) => JsonSerializer.SerializeToElement(node, ConfigJson.Options);

    internal static JsonObject? KeepAwakeObject(AppConfig config) =>
        config.Extra != null && config.Extra.TryGetValue(KeepAwakeSection, out var e) && e.ValueKind == JsonValueKind.Object
            ? JsonNode.Parse(e.GetRawText()) as JsonObject : null;

    private static void RestoreSchedules(AppConfig config, Part part)
    {
        var obj = KeepAwakeObject(config);
        if (obj == null)
        {
            if (!part.Present) return;
            // The Keep Awake section is gone or odd: bring the schedules back inside a section of their own, unless it holds something that is not an object.
            if (config.Extra != null && config.Extra.ContainsKey(KeepAwakeSection)) return;
            obj = new JsonObject();
        }
        if (part.Present) obj[SchedulesKey] = part.Value?.DeepClone(); else obj.Remove(SchedulesKey);
        config.Extra ??= new Dictionary<string, JsonElement>();
        config.Extra[KeepAwakeSection] = ToElement(obj);
    }
}

/// <summary>The reversible deletions. Each returns the undo, or null if there was nothing to delete (so no toast is shown for a no-op).</summary>
public static class ConfigEdits
{
    private static string? IdOf(JsonNode? node) => node is JsonObject o && o["id"] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;

    /// <summary>The workspaces as raw JSON with their ids (one without an id gets the same made-up id the rest of Perch gives it; one that is not an object has none).</summary>
    private static List<(JsonNode Node, string? Id)> WorkspaceNodes(AppConfig config)
    {
        var list = new List<(JsonNode, string?)>();
        if (config.Extra == null || !config.Extra.TryGetValue(WorkspaceStore.Section, out var section) || section.ValueKind != JsonValueKind.Array) return list;
        foreach (var element in section.EnumerateArray())
        {
            string? id = null;
            try { id = Workspace.FromJson(element, out _).Id; } catch (JsonException) { }
            list.Add((JsonNode.Parse(element.GetRawText())!, id));
        }
        return list;
    }

    private static void WriteWorkspaces(AppConfig config, IEnumerable<JsonNode> nodes)
    {
        var array = new JsonArray(nodes.Select(n => n.DeepClone()).ToArray());
        config.Extra ??= new Dictionary<string, JsonElement>();
        config.Extra[WorkspaceStore.Section] = ConfigUndo.ToElement(array);
    }

    /// <summary>Delete a workspace. Its apps and windows are not touched; a Home tile for it simply stops showing.</summary>
    public static ConfigUndo? DeleteWorkspace(string id, AppConfig config)
    {
        var all = WorkspaceNodes(config);
        if (!all.Any(w => string.Equals(w.Id, id, StringComparison.OrdinalIgnoreCase))) return null;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Workspaces }, config);
        WriteWorkspaces(config, all.Where(w => !string.Equals(w.Id, id, StringComparison.OrdinalIgnoreCase)).Select(w => w.Node));
        return undo;
    }

    /// <summary>Delete a scene. Its Home tile simply stops showing.</summary>
    public static ConfigUndo? DeleteScene(string id, AppConfig config)
    {
        if (config.Extra == null || !config.Extra.TryGetValue(SceneStore.Section, out var section) || section.ValueKind != JsonValueKind.Array) return null;
        var nodes = JsonNode.Parse(section.GetRawText()) as JsonArray;
        if (nodes == null) return null;
        bool Matches(JsonNode? n) => string.Equals(IdOf(n), id, StringComparison.OrdinalIgnoreCase);
        if (!nodes.Any(Matches)) return null;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Scenes }, config);
        config.Extra[SceneStore.Section] = ConfigUndo.ToElement(new JsonArray(nodes.Where(n => !Matches(n)).Select(n => n!.DeepClone()).ToArray()));
        return undo;
    }

    /// <summary>Delete a Desk KVM preset. Its Home tile simply stops showing.</summary>
    public static ConfigUndo? DeleteDeskKvmPreset(string id, AppConfig config)
    {
        if (config.Extra == null || !config.Extra.TryGetValue(PointerConfig.DeskKvmSection, out var section) || section.ValueKind != JsonValueKind.Object) return null;
        if (JsonNode.Parse(section.GetRawText()) is not JsonObject obj || obj["presets"] is not JsonArray nodes) return null;
        bool Matches(JsonNode? n) => string.Equals(IdOf(n), id, StringComparison.OrdinalIgnoreCase);
        if (!nodes.Any(Matches)) return null;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.DeskKvm }, config);
        obj["presets"] = new JsonArray(nodes.Where(n => !Matches(n)).Select(n => n!.DeepClone()).ToArray());
        config.Extra[PointerConfig.DeskKvmSection] = ConfigUndo.ToElement(obj);
        return undo;
    }

    /// <summary>Take one or more apps out of a workspace.</summary>
    public static ConfigUndo? RemoveWorkspaceItems(IEnumerable<string> itemIds, string workspaceId, AppConfig config)
    {
        var wanted = itemIds.ToHashSet();
        var all = WorkspaceNodes(config);
        var at = all.FindIndex(w => string.Equals(w.Id, workspaceId, StringComparison.OrdinalIgnoreCase));
        if (at < 0 || all[at].Node is not JsonObject workspace || workspace["items"] is not JsonArray items) return null;
        if (!items.Any(i => IdOf(i) is { } itemId && wanted.Contains(itemId))) return null;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Workspaces }, config);
        var kept = items.Where(i => !(IdOf(i) is { } itemId && wanted.Contains(itemId))).Select(i => i!.DeepClone()).ToArray();
        workspace["items"] = new JsonArray(kept);
        WriteWorkspaces(config, all.Select(w => w.Node));
        return undo;
    }

    /// <summary>
    /// Delete a macro. Bindings that played it stay (and show "Macro not found" until another is chosen), so only the macro list is captured.
    /// A macro that cannot be read is matched by its id in the file and removed like the rest.
    /// </summary>
    public static ConfigUndo? DeleteMacro(string id, AppConfig config)
    {
        if (config.Extra == null || !config.Extra.TryGetValue("macros", out var section) || section.ValueKind != JsonValueKind.Array) return null;
        var wanted = id.ToLowerInvariant();
        var nodes = JsonNode.Parse(section.GetRawText()) as JsonArray;
        if (nodes == null) return null;
        bool Matches(JsonNode? n) => IdOf(n)?.ToLowerInvariant() == wanted;
        if (!nodes.Any(Matches)) return null;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Macros }, config);
        config.Extra["macros"] = ConfigUndo.ToElement(new JsonArray(nodes.Where(n => !Matches(n)).Select(n => n!.DeepClone()).ToArray()));
        return undo;
    }

    /// <summary>Remove an app's profile (its own button or gesture choices, for every device).</summary>
    public static ConfigUndo? RemoveAppProfiles(string appId, AppConfig config)
    {
        if (!config.Profiles.Any(p => p.App == appId)) return null;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Profiles }, config);
        config.Profiles.RemoveAll(p => p.App == appId);
        return undo;
    }

    /// <summary>
    /// The configuration half of forgetting a device: its own settings, its overrides and its app profiles. (The registry entry and the photo
    /// are the app's to keep for the undo; they are not part of the config file.)
    /// </summary>
    public static ConfigUndo ForgetDevice(string key, AppConfig config)
    {
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.DeviceSettings, ConfigUndo.Slice.DeviceOverrides, ConfigUndo.Slice.Profiles }, config);
        foreach (var section in new[] { PointerConfig.DeviceSettingsSection, PointerConfig.DeviceOverridesSection })
        {
            if (config.Extra == null || !config.Extra.TryGetValue(section, out var element) || element.ValueKind != JsonValueKind.Object) continue;
            if (JsonNode.Parse(element.GetRawText()) is not JsonObject obj || !obj.Remove(key)) continue;
            config.Extra[section] = ConfigUndo.ToElement(obj);
        }
        config.Profiles.RemoveAll(p => p.Device == key);
        return undo;
    }

    /// <summary>Delete one Keep Awake schedule.</summary>
    public static ConfigUndo? DeleteKeepAwakeSchedule(int index, AppConfig config)
    {
        var obj = ConfigUndo.KeepAwakeObject(config);
        if (obj?["schedules"] is not JsonArray schedules || index < 0 || index >= schedules.Count) return null;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.KeepAwakeSchedules }, config);
        schedules.RemoveAt(index);
        config.Extra![PointerConfig.KeepAwakeSection] = ConfigUndo.ToElement(obj);
        return undo;
    }

    /// <summary>Put Home's quick actions back to the usual set.</summary>
    public static ConfigUndo? ResetQuickActions(AppConfig config)
    {
        if (PointerConfig.Home(config).QuickActions.SequenceEqual(HomeSettings.DefaultQuickActions)) return null;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Home }, config);
        PointerConfig.UpdateHome(config, h => h.Reset());
        return undo;
    }

    /// <summary>Take one quick action off Home.</summary>
    public static ConfigUndo? RemoveQuickAction(string id, AppConfig config)
    {
        if (!PointerConfig.Home(config).QuickActions.Contains(id)) return null;
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Home }, config);
        PointerConfig.UpdateHome(config, h => h.Set(id, false));
        return undo;
    }
}
