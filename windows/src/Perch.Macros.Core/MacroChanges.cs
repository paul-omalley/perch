using System.Text.Json.Nodes;

namespace Perch.Macros.Core;

/// <summary>One macro that changed: its id (lower case), what happened (<c>create</c>, <c>update</c>, <c>rename</c>, <c>delete</c>) and its name now (or last).</summary>
public sealed record MacroChange(string Id, string Action, string Name);

/// <summary>What changed between two macro lists, for <c>macro.changed</c> events about edits the API did not make itself (the Macros page, sync, undo). Mirrors MacroChanges.swift.</summary>
public static class MacroChanges
{
    /// <summary>Each list maps a macro's id to its name and its JSON as stored. Ids are compared in lower case; the result is in id order.</summary>
    public static List<MacroChange> Diff(IReadOnlyDictionary<string, (string Name, string Json)> before, IReadOnlyDictionary<string, (string Name, string Json)> after)
    {
        var old = before.ToDictionary(kv => kv.Key.ToLowerInvariant(), kv => kv.Value);
        var now = after.ToDictionary(kv => kv.Key.ToLowerInvariant(), kv => kv.Value);
        var changes = new List<MacroChange>();
        foreach (var (id, m) in now)
        {
            if (!old.TryGetValue(id, out var was)) { changes.Add(new MacroChange(id, "create", m.Name)); continue; }
            if (was.Json == m.Json) continue;
            changes.Add(new MacroChange(id, was.Name != m.Name && Without(was.Json, "name") == Without(m.Json, "name") ? "rename" : "update", m.Name));
        }
        foreach (var (id, m) in old) if (!now.ContainsKey(id)) changes.Add(new MacroChange(id, "delete", m.Name));
        return changes.OrderBy(c => c.Id, StringComparer.Ordinal).ToList();
    }

    /// <summary>A create that is then edited stays a create (the burst is one event); a delete wins.</summary>
    public static MacroChange Merge(MacroChange? pending, MacroChange next) =>
        pending is { Action: "create" } && next.Action is "update" or "rename" ? new MacroChange(next.Id, "create", next.Name) : next;

    private static string Without(string json, string member)
    {
        try { var o = JsonNode.Parse(json) as JsonObject; o?.Remove(member); return o?.ToJsonString() ?? json; }
        catch (System.Text.Json.JsonException) { return json; }
    }
}
