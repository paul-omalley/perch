using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Pointer.Core.V2;

// Binding export and import (contract section 10, kind "bindings") and the diff behind binding.changed. Pure. Mirrors BindingPorts.swift.

public static class BindingPorts
{
    // ---- export

    /// <summary>Takes the text out of a shown action's launch, shell and typed-text targets (also inside a gesture or press), and names where.</summary>
    internal static (JsonNode Action, List<string> Paths) Redact(JsonNode action, string path = "action")
    {
        if (action is not JsonObject src) return (action, new List<string>());
        var o = (JsonObject)src.DeepClone();
        var paths = new List<string>();
        if (BindingCodec.SensitiveKinds.Contains(Jx.Str(o["kind"]) ?? ""))
        {
            o["target"] = null;
            var kind = Jx.Str(o["kind"]);
            o["title"] = kind == "launch" ? "Open an app, file or link" : kind == "shell" ? "Run a command" : "Type text";
            paths.Add($"{path}.target");
        }
        if (o["actions"] is JsonObject actions)
        {
            var outActions = new JsonObject();
            foreach (var kv in actions.OrderBy(k => k.Key, StringComparer.Ordinal))
            {
                var (r, p) = Redact(kv.Value!, $"{path}.actions.{kv.Key}");
                outActions[kv.Key] = r; paths.AddRange(p);
            }
            o["actions"] = outActions;
        }
        return (o, paths);
    }

    public static (JsonObject Item, bool Sensitive) ExportItem(BindingRecord r, IEnumerable<ControlFact> controls, ActionContext ctx, bool includeSensitive)
    {
        JsonNode action = BindingCodec.ActionView(r.Stored["action"] ?? new JsonObject { ["kind"] = "none" }, ctx);
        var redacted = new List<string>();
        var sensitive = r.Stored["action"] != null && BindingCodec.IsSensitive(r.Stored["action"]!);
        if (!includeSensitive) (action, redacted) = Redact(action);
        var o = new JsonObject
        {
            ["id"] = r.Id, ["scope"] = BindingTable.ScopeView(r.Scope, r.AppName), ["trigger"] = BindingCodec.TriggerId(r.Trigger), ["triggerName"] = BindingTable.TriggerView(r.Trigger, controls)["name"]?.DeepClone(),
            ["action"] = action, ["note"] = Jx.Str(r.Stored["note"]),
        };
        if (redacted.Count > 0) o["_redacted"] = Jx.Strings(redacted);
        return (o, sensitive);
    }

    public static JsonObject ExportFile(IEnumerable<JsonObject> items, bool sensitive, bool includeSensitive, string app, string version, string platform, string exportedAt) => new()
    {
        ["format"] = "perch.export", ["version"] = 1, ["kind"] = "bindings", ["exportedAt"] = exportedAt,
        ["source"] = new JsonObject { ["app"] = app, ["version"] = version, ["platform"] = platform, ["apiVersion"] = V2Options.ApiVersion },
        ["redacted"] = !includeSensitive, ["containsSensitive"] = includeSensitive && sensitive, ["items"] = new JsonArray(items.Select(i => (JsonNode?)i).ToArray()),
    };

    // ---- import

    public sealed class ImportOutcome
    {
        public List<JsonObject> Plan { get; init; } = new();
        public JsonObject Summary { get; init; } = new();
        public BindingSnapshot NewSnap { get; init; } = new();
        public int Replaced { get; init; }
        public int Created { get; init; }
        public List<JsonObject> Changes { get; init; } = new();
        public bool WouldChange => Created > 0 || Replaced > 0;
    }

    /// <summary>
    /// Reads a bindings file and works out what importing it would do. The file as a whole is <c>validation-failed</c> when it is not a bindings export, when <c>onConflict</c> is <c>rename</c> (a binding has
    /// no name to change), or when it holds redacted items and <c>allowRedacted</c> is off. A bad item is reported (<c>invalid</c>) and the others still import.
    /// </summary>
    public static ImportOutcome Plan(JsonNode file, BindingSnapshot snap, ISet<string> knownDevices, string onConflict, bool allowRedacted, ActionContext ctx,
                                     Func<string, string?> normaliseApp, string appExample, Func<string, IReadOnlyList<ControlFact>> controlsOf)
    {
        var problems = new List<JsonObject>();
        if (onConflict == "rename") problems.Add(Failure.Problem("onConflict", "not-allowed", "A binding has no name to change: use skip or replace.", Jx.Strings(new[] { "skip", "replace" })));
        if (Jx.Str(file["format"]) != "perch.export") problems.Add(Failure.Problem("file.format", "wrong-value", "This is not a Perch export file."));
        if (Jx.Str(file["kind"]) is { } k) { if (k != "bindings") problems.Add(Failure.Problem("file.kind", "wrong-kind", $"This file holds {k}, not bindings.")); }
        else problems.Add(Failure.Problem("file.kind", "missing", "The file does not say what it holds."));
        if (Nx.Int(file["version"]) is { } v && v > 1) problems.Add(Failure.Problem("file.version", "too-new", $"This file is from a newer Perch (version {v})."));
        if (file["items"] is not JsonArray items)
        {
            problems.Add(Failure.Problem("file.items", "missing", "The file has no items."));
            throw Failure.Validation("That is not a bindings export file.", problems.ToArray()).Throw();
        }
        if (!allowRedacted)
            for (var i = 0; i < items.Count; i++)
                if (items[i] is JsonObject io && io["_redacted"] is JsonArray r && r.Count > 0)
                    problems.Add(Failure.Problem($"file.items[{i}]", "redacted", "This binding has private text taken out. Import it with allowRedacted, or export with includeSensitive."));
        if (problems.Count > 0) throw Failure.Validation("That file cannot be imported.", problems.ToArray()).Throw();

        var work = snap.Clone();
        var plan = new List<JsonObject>();
        var counts = new Dictionary<string, int> { ["create"] = 0, ["skip"] = 0, ["replace"] = 0, ["rename"] = 0, ["invalid"] = 0 };
        int replaced = 0, created = 0;
        var changes = new List<JsonObject>();
        for (var i = 0; i < items.Count; i++)
        {
            var item = items[i];
            JsonObject Entry(string id, string name, string action, IEnumerable<string>? issues = null, bool noDevice = false) => new()
            {
                ["item"] = new JsonObject { ["id"] = id, ["name"] = name }, ["action"] = action, ["repaired"] = new JsonArray(), ["problems"] = Jx.Strings(issues ?? Array.Empty<string>()), ["noTargetHere"] = noDevice,
            };
            void Invalid(string why, string? id = null, string name = "") { counts["invalid"]++; plan.Add(Entry(id ?? $"item {i + 1}", name, "skip", new[] { why })); }
            if (item is not JsonObject) { Invalid("This item is not an object."); continue; }
            var device = Jx.Str(item["scope"]?["device"]) is { Length: > 0 } d0 ? d0 : null;
            var app = Jx.Str(item["scope"]?["app"]) is { Length: > 0 } a0 ? a0 : null;
            if (device == null) { Invalid("A binding needs a device in its scope."); continue; }
            var trig = Jx.Str(item["trigger"]) is { } tt ? BindingCodec.ParseTrigger(tt) : null;
            trig ??= BindingCodec.TriggerOf(item["trigger"]);
            if (trig is not { } trigger) { Invalid("The trigger is not one Perch knows.", $"{device}~{app ?? ""}"); continue; }
            if (app != null)
            {
                if (normaliseApp(app) is not { } n) { Invalid($"\"{app}\" is not an app on this computer (for example {appExample}).", BindingCodec.BindingId(device, app, trigger), Jx.Str(item["triggerName"]) ?? ""); continue; }
                app = n;
            }
            var id = BindingCodec.BindingId(device, app, trigger);
            var name = Jx.Str(item["triggerName"]) ?? Jx.Str(BindingTable.TriggerView(trigger, controlsOf(device))["name"]) ?? "";
            var redactedPaths = (item["_redacted"] as JsonArray)?.Select(Jx.Str).Where(s => s != null).ToList() ?? new List<string?>();
            var built = BindingCodec.BuildAction(item["action"]?.DeepClone(), ctx, lenient: redactedPaths.Count > 0);
            if (!built.Ok) { Invalid(Jx.Str(built.Problems.FirstOrDefault()?["message"]) ?? "The action is not valid.", id, name); continue; }
            var action = built.Action!;
            var scope = new BindingScope(device, app);
            var noDevice = !knownDevices.Contains(device);
            var own = BindingTable.Own(work, scope);
            var note = Jx.Str(item["note"]) ?? BindingCodec.DefaultNote(action, ctx);
            var stored = BindingTable.Make(trigger, action, note);
            var at = own.FindIndex(b => BindingTable.TriggerOf(b) == trigger);
            if (at >= 0)
            {
                if (onConflict == "replace")
                {
                    if (redactedPaths.Count > 0) { counts["skip"]++; plan.Add(Entry(id, name, "skip", new[] { "Private text that was taken out never replaces what is here." }, noDevice)); continue; }
                    own[at] = stored;
                    BindingTable.SetOwn(work, scope, own);
                    counts["replace"]++; replaced++;
                    changes.Add(new JsonObject { ["action"] = "update", ["id"] = id, ["device"] = device, ["app"] = app });
                    plan.Add(Entry(id, name, "replace", null, noDevice));
                }
                else { counts["skip"]++; plan.Add(Entry(id, name, "skip", null, noDevice)); }
            }
            else
            {
                own.Add(stored);
                BindingTable.SetOwn(work, scope, own, Jx.Str(item["scope"]?["appName"]));
                counts["create"]++; created++;
                changes.Add(new JsonObject { ["action"] = "create", ["id"] = id, ["device"] = device, ["app"] = app });
                plan.Add(Entry(id, name, "create", null, noDevice));
            }
        }
        var summary = new JsonObject();
        foreach (var kv in counts) summary[kv.Key] = kv.Value;
        return new ImportOutcome { Plan = plan, Summary = summary, NewSnap = work, Replaced = replaced, Created = created, Changes = changes };
    }

    // ---- what changed

    public sealed record Change(string Action, string Id, string? Device, string? App);

    /// <summary>What differs between two sets of bindings: <c>create</c>, <c>delete</c>, <c>update</c> (the action or note changed) or <c>move</c> (only the position changed). In id order.</summary>
    public static List<Change> Diff(BindingSnapshot old, BindingSnapshot @new)
    {
        var before = new Dictionary<string, BindingRecord>();
        foreach (var r in BindingTable.Records(old)) before.TryAdd(r.Id, r);
        var after = new Dictionary<string, BindingRecord>();
        foreach (var r in BindingTable.Records(@new)) after.TryAdd(r.Id, r);
        var o = new List<Change>();
        foreach (var (id, r) in after)
        {
            if (!before.TryGetValue(id, out var was)) { o.Add(new Change("create", id, r.Scope.Device, r.Scope.App)); continue; }
            if (was.Stored.ToJsonString() != r.Stored.ToJsonString()) o.Add(new Change("update", id, r.Scope.Device, r.Scope.App));
            else if (was.Order != r.Order) o.Add(new Change("move", id, r.Scope.Device, r.Scope.App));
        }
        foreach (var (id, r) in before) if (!after.ContainsKey(id)) o.Add(new Change("delete", id, r.Scope.Device, r.Scope.App));
        return o.OrderBy(c => c.Id, StringComparer.Ordinal).ToList();
    }
}
