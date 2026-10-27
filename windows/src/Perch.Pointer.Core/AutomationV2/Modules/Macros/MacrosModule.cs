using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// Macros area (contract sections 9, 10 and 13): Perch's own macros (list, show, create, update, rename, duplicate, delete, validate, export, import, run as a job, stop, status) and the keyboard macros of
/// VIA and Vial boards (read-only). It works on the shared file format's JSON through <see cref="IMacrosHost"/>, so it never touches the app. Mirrors MacrosModule.swift: the same routes, tiers, ids and JSON.
/// </summary>
public sealed class MacrosModule : IAutomationModule
{
    public string Id => "macros";

    /// <summary>Members a macro body may carry that only exist in what <c>show</c> prints: accepted and left out, so a shown macro can be sent back.</summary>
    private static readonly string[] ReadOnlyMembers = { "id", "bindingCount", "problems", "running", "containsSensitive" };
    private static readonly string[] Definition = { "name", "mode", "repeatCount", "gapMs", "ifRunning", "steps" };
    internal const string UndoText = "Click Undo in the Perch window within 10 seconds (it is offered while the Perch window is open).";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(true));
        b.Feature("vialMacroWrite", () => new Capability(false, KeyboardMacroApi.WriteReason));
        b.Feature("keyboardMacroWrite", () => new Capability(false, KeyboardMacroApi.WriteReason));
        b.Feature("macroRecord", () => new Capability(false, "Recording needs a person and an OS permission: record in the Macros page."));
        b.JobKind("macro.run");
        b.EventType("macro.changed");

        b.Get("/v2/macros", List, "List Perch macros");
        b.Post("/v2/macros", Tier.Guarded, Create, "Make a macro", body: Definition.Concat(ReadOnlyMembers).ToArray(), dryRun: true, revisioned: true);
        b.Get("/v2/macros:status", Status, "Which macros are playing");
        b.Route(new RouteDef { Method = "GET", Pattern = "/v2/macros:export", Tier = Tier.Safe, Handler = Export, Summary = "Export macros", Escalation = ctx => ctx.QBool("includeSensitive") ? Tier.Guarded : Tier.Safe });
        b.Route(new RouteDef { Method = "POST", Pattern = "/v2/macros:validate", Tier = Tier.Safe, Handler = Validate, Summary = "Check a macro without saving it", BodyMembers = new[] { "macro" }, BodyRequired = true });
        b.Post("/v2/macros:stop-all", Tier.Guarded, StopAll, "Stop every macro", body: Array.Empty<string>());
        b.Route(new RouteDef
        {
            Method = "POST", Pattern = "/v2/macros:import", Tier = Tier.Guarded, Handler = Import, Summary = "Import macros", DryRun = true, Revisioned = true,
            BodyMembers = new[] { "file", "onConflict", "allowRedacted", "dryRun" }, BodyRequired = true, Escalation = ImportTier,
        });
        b.Get("/v2/macros/{ref}", Show, "One macro with every step", revisioned: true);
        b.Patch("/v2/macros/{ref}", Tier.Guarded, Update, "Change a macro or its steps", body: Definition.Concat(new[] { "ops" }).Concat(ReadOnlyMembers).ToArray());
        b.Delete("/v2/macros/{ref}", Tier.Destructive, Delete, "Delete a macro");
        b.Post("/v2/macros/{ref}/duplicate", Tier.Guarded, Duplicate, "Copy a macro", body: new[] { "name" }, dryRun: true, revisioned: true);
        b.Post("/v2/macros/{ref}/run", Tier.Guarded, Run, "Run a macro as a job", body: Array.Empty<string>(), async: true, dryRun: true);
        b.Post("/v2/macros/{ref}/stop", Tier.Guarded, Stop, "Stop a macro", body: Array.Empty<string>());

        b.Get("/v2/keyboards", KeyboardList, "VIA and Vial keyboards");
        b.Get("/v2/keyboards/{board}/macros", KeyboardSlots, "A keyboard's macro slots");
        b.Route(new RouteDef { Method = "GET", Pattern = "/v2/keyboards/{board}/macros:export", Tier = Tier.Safe, Handler = KeyboardExport, Summary = "Export a keyboard's macros", Escalation = ctx => ctx.QBool("includeSensitive") ? Tier.Guarded : Tier.Safe });
        b.Get("/v2/keyboards/{board}/macros/{slot}", KeyboardSlot, "One keyboard macro");
        b.Route(new RouteDef { Method = "PUT", Pattern = "/v2/keyboards/{board}/macros/{slot}", Tier = Tier.Guarded, Handler = KeyboardWrite, Summary = "Write a keyboard macro (not available)" });
        b.Route(new RouteDef { Method = "POST", Pattern = "/v2/keyboards/{board}/macros:import", Tier = Tier.Guarded, Handler = KeyboardWrite, Summary = "Import keyboard macros (not available)" });
    }

    // ---- helpers

    private static IMacrosHost Host(RouteContext ctx) =>
        ctx.Host.Service<IMacrosHost>() ?? throw Failure.Unsupported("macros", ctx.Host.Platform, "The macros area is not available in this build.").Throw();

    private static string Source(RouteContext ctx) => ctx.Request.Header("X-Perch-Client") == "cli" ? "cli" : "api";

    private static string IdOf(JsonNode? m) => MacroApi.Str(MacroApi.Get(m, "id")) ?? "";
    private static string NameOf(JsonNode? m) => MacroApi.Str(MacroApi.Get(m, "name")) ?? "";

    private static JsonObject Find(RouteContext ctx, IEnumerable<JsonObject> list, string? text = null, bool recordMatch = true)
    {
        var match = Ref.Resolve(list.ToList(), text ?? ctx.Param("ref"), "macro", m => IdOf(m), m => NameOf(m), ctx.Fuzzy, ctx.Exact);
        if (recordMatch) ctx.Matched = match.HowName;
        return match.Item;
    }

    private static List<string> Names(IEnumerable<JsonObject> list, string? except = null) =>
        list.Where(m => except == null || !string.Equals(IdOf(m).Trim(), except.Trim(), StringComparison.OrdinalIgnoreCase)).Select(m => NameOf(m)).ToList();

    private static int Bindings(IReadOnlyDictionary<string, int> counts, string id) => counts.TryGetValue(id.ToLowerInvariant(), out var n) ? n : 0;

    private static List<JsonObject> Sorted(IEnumerable<JsonObject> list) => list.OrderBy(m => NameOf(m), StringComparer.OrdinalIgnoreCase).ThenBy(m => IdOf(m), StringComparer.OrdinalIgnoreCase).ToList();

    /// <summary>The reply of a write that changed a macro: the macro as <c>show</c> prints it, with what the call did.</summary>
    private static JsonObject Reply(JsonObject raw, IReadOnlyDictionary<string, int> counts, JsonObject? extras, bool dry, ISet<string> running)
    {
        var id = IdOf(raw);
        var o = MacroApi.View(raw, Bindings(counts, id), running.Contains(id.ToLowerInvariant()));
        if (extras != null) foreach (var kv in extras) o[kv.Key] = kv.Value?.DeepClone();
        if (dry) o["dryRun"] = true;
        return o;
    }

    private static void Publish(RouteContext ctx, MacroEdit edit, bool applied)
    {
        if (!applied) return;
        foreach (var c in edit.Changes)
            ctx.Events.Publish("macro.changed", new JsonObject
            {
                ["action"] = c["action"]?.DeepClone(), ["id"] = c["id"]?.DeepClone(), ["name"] = c["name"]?.DeepClone(), ["revision"] = ctx.Revision.Current, ["source"] = Source(ctx),
            });
    }

    private static RouteResult Finish(RouteContext ctx, MacroEdit edit)
    {
        Publish(ctx, edit, !ctx.DryRun && edit.NewList != null);
        return RouteResult.Ok(edit.Data);
    }

    private static Failure Invalid(string message, params JsonObject[] problems) => Failure.Validation(message, problems);
    private static JsonArray Strings(IEnumerable<string> items) => new(items.Select(s => (JsonNode?)JsonValue.Create(s)).ToArray());

    // ---- reading

    private static Task<RouteResult> List(RouteContext ctx)
    {
        var host = Host(ctx);
        var macros = host.Macros();
        var counts = host.BindingCounts(); var running = host.RunningIds();
        var limit = int.TryParse(ctx.Q("limit"), NumberStyles.Integer, CultureInfo.InvariantCulture, out var l) ? Math.Min(Math.Max(l, 1), 1000) : 200;
        var offset = 0;
        if (ctx.Q("cursor") is { } c && (!int.TryParse(c, NumberStyles.Integer, CultureInfo.InvariantCulture, out offset) || offset < 0))
            return RouteResult.Fail(Failure.Invalid("cursor is from a previous reply.", "wrong-type", member: "cursor"));
        var sorted = Sorted(macros);
        var page = sorted.Skip(offset).Take(limit).Select(m => (JsonNode?)MacroApi.ListEntry(m, Bindings(counts, IdOf(m)), running.Contains(IdOf(m).ToLowerInvariant()))).ToArray();
        var data = new JsonObject { ["items"] = new JsonArray(page) };
        if (offset + limit < sorted.Count) data["next"] = (offset + limit).ToString(CultureInfo.InvariantCulture);
        return RouteResult.Ok(data);
    }

    private static Task<RouteResult> Show(RouteContext ctx)
    {
        var host = Host(ctx);
        var raw = Find(ctx, host.Macros());
        var id = IdOf(raw);
        return RouteResult.Ok(MacroApi.View(raw, Bindings(host.BindingCounts(), id), host.RunningIds().Contains(id.ToLowerInvariant())));
    }

    private static bool Active(JsonObject job) => job["state"]?.GetValue<string>() is "accepted" or "running";

    private static Task<RouteResult> Status(RouteContext ctx)
    {
        var host = Host(ctx);
        List<JsonObject> list;
        try { list = host.Macros().ToList(); } catch (ApiFailure) { list = new(); }
        var jobs = ctx.Jobs.List(kind: "macro.run").Where(Active).ToList();
        var items = host.RunningIds().OrderBy(i => i, StringComparer.Ordinal).Select(id =>
        {
            var named = list.FirstOrDefault(m => string.Equals(IdOf(m), id, StringComparison.OrdinalIgnoreCase));
            var o = new JsonObject { ["id"] = id, ["name"] = named == null ? "" : NameOf(named) };
            if (jobs.FirstOrDefault(j => string.Equals(MacroApi.Str(MacroApi.Get(j["target"], "id")), id, StringComparison.OrdinalIgnoreCase)) is { } job) o["jobId"] = job["jobId"]?.DeepClone();
            return (JsonNode?)o;
        }).ToArray();
        return RouteResult.Ok(new JsonObject { ["count"] = items.Length, ["limit"] = MacroApi.MaxConcurrent, ["running"] = new JsonArray(items) });
    }

    // ---- writing

    private static Task<RouteResult> Create(RouteContext ctx)
    {
        var host = Host(ctx);
        var body = ctx.Body;
        var edit = host.Edit(Source(ctx), !ctx.DryRun, (list, counts) =>
        {
            var problems = new List<JsonObject>();
            var built = MacroApi.Build(body, null, Names(list), host.NewMacroId(), "New macro", problems) ?? throw Invalid("That macro is not valid.", problems.ToArray()).Throw();
            return new MacroEdit
            {
                NewList = list.Append(built).ToList(), Data = Reply(built, counts, null, ctx.DryRun, new HashSet<string>()),
                Changes = { new JsonObject { ["action"] = "create", ["id"] = built["id"]!.DeepClone(), ["name"] = built["name"]!.DeepClone() } },
            };
        });
        return Finish(ctx, edit);
    }

    private static Task<RouteResult> Update(RouteContext ctx)
    {
        var host = Host(ctx);
        var body = (JsonObject)ctx.Body.DeepClone();
        foreach (var k in ReadOnlyMembers) if (k != "id") body.Remove(k);
        var givenId = MacroApi.Str(body["id"]);
        body.Remove("id");
        if (body.ContainsKey("steps") && body.ContainsKey("ops")) return RouteResult.Fail(Failure.Invalid("Send steps (replace them all) or ops (edit them), not both.", "conflicting-members", member: "ops"));
        var edit = host.Edit(Source(ctx), !ctx.DryRun, (list, counts) =>
        {
            var raw = Find(ctx, list);
            var id = IdOf(raw);
            if (givenId != null && !string.Equals(givenId.Trim(), id.Trim(), StringComparison.OrdinalIgnoreCase))
                throw Invalid("The id in the body is not this macro's.", Failure.Problem("id", "id-mismatch", "A macro's id cannot be changed.")).Throw();
            var problems = new List<JsonObject>();
            var baseMacro = MacroApi.CanonicalWithExtras(raw);
            var definition = (JsonObject)body.DeepClone();
            definition.Remove("ops");
            var built = MacroApi.Build(definition, baseMacro, Names(list, id), id, "", problems) ?? throw Invalid("That macro is not valid.", problems.ToArray()).Throw();
            if (body["ops"] is { } ops)
            {
                if (ops is not JsonArray opList) throw Invalid("That macro is not valid.", Failure.Problem("ops", "wrong-type", "\"ops\" is a list of edits.")).Throw();
                var steps = MacroApi.ApplyOps(opList, (JsonArray)baseMacro["steps"]!, problems) ?? throw Invalid("Those edits are not valid.", problems.ToArray()).Throw();
                if (steps.Count > MacroApi.MaxSteps) throw Invalid("Those edits are not valid.", Failure.Problem("ops", "too-many", $"A macro can have at most {MacroApi.MaxSteps} steps.", null, null, MacroApi.MaxSteps)).Throw();
                built["steps"] = steps;
            }
            var changed = built.Select(kv => kv.Key).Where(k => !JsonNode.DeepEquals(built[k], baseMacro[k])).OrderBy(k => k, StringComparer.Ordinal).ToList();
            var outList = list.ToList();
            var at = outList.FindIndex(m => IdOf(m) == id);
            if (at >= 0 && changed.Count > 0) outList[at] = built;
            var action = changed.Count == 1 && changed[0] == "name" ? "rename" : "update";
            var extras = new JsonObject { ["changed"] = Strings(changed) };
            if (changed.Contains("name")) extras["previousName"] = raw["name"]?.DeepClone();
            var result = new MacroEdit { NewList = changed.Count == 0 ? null : outList, Data = Reply(built, counts, extras, ctx.DryRun, host.RunningIds()) };
            if (changed.Count > 0) result.Changes.Add(new JsonObject { ["action"] = action, ["id"] = id, ["name"] = built["name"]?.DeepClone() });
            return result;
        });
        return Finish(ctx, edit);
    }

    private static Task<RouteResult> Duplicate(RouteContext ctx)
    {
        var host = Host(ctx);
        var body = ctx.Body;
        var edit = host.Edit(Source(ctx), !ctx.DryRun, (list, counts) =>
        {
            var raw = Find(ctx, list);
            var problems = new List<JsonObject>();
            var baseMacro = MacroApi.CanonicalWithExtras(raw);
            var definition = new JsonObject();
            if (body["name"] is { } n) definition["name"] = n.DeepClone();
            var built = MacroApi.Build(definition, baseMacro, Names(list), host.NewMacroId(), "", problems) ?? throw Invalid("That name is not valid.", problems.ToArray()).Throw();
            if (!body.ContainsKey("name"))
            {
                var trimmed = NameOf(raw).Trim();
                built["name"] = MacroApi.UniqueName($"{(trimmed.Length == 0 ? "Macro" : trimmed)} copy", Names(list));
            }
            var outList = list.ToList();
            var at = outList.FindIndex(m => IdOf(m) == IdOf(raw));
            outList.Insert(at >= 0 ? at + 1 : outList.Count, built);
            var extras = new JsonObject { ["source"] = new JsonObject { ["id"] = raw["id"]?.DeepClone(), ["name"] = raw["name"]?.DeepClone() } };
            return new MacroEdit
            {
                NewList = outList, Data = Reply(built, counts, extras, ctx.DryRun, new HashSet<string>()),
                Changes = { new JsonObject { ["action"] = "create", ["id"] = built["id"]!.DeepClone(), ["name"] = built["name"]!.DeepClone() } },
            };
        });
        return Finish(ctx, edit);
    }

    /// <summary>What a delete does (and what a dry run, and the confirmation's <c>plan</c>, say it would do).</summary>
    private static JsonObject DeleteData(IMacrosHost host, JsonObject raw, IReadOnlyDictionary<string, int> counts, bool dry)
    {
        var id = IdOf(raw);
        var data = new JsonObject
        {
            ["deleted"] = new JsonObject { ["id"] = id, ["name"] = NameOf(raw) }, ["bindingCount"] = Bindings(counts, id),
            ["stopsRunning"] = host.RunningIds().Contains(id.ToLowerInvariant()), ["undo"] = UndoText,
        };
        if (dry) data["dryRun"] = true;
        return data;
    }

    private static Task<RouteResult> Delete(RouteContext ctx)
    {
        var host = Host(ctx);
        var edit = host.Edit(Source(ctx), !ctx.DryRun, (list, counts) =>
        {
            var raw = Find(ctx, list);
            var id = IdOf(raw); var name = NameOf(raw);
            var n = Bindings(counts, id);
            var data = DeleteData(host, raw, counts, ctx.DryRun);
            if (ctx.DryRun)
            {
                // What the confirmation says when the request was not confirmed (the router turns these into the 428).
                ctx.Effects.Add($"Deletes the macro \"{name}\" and its {((raw["steps"] as JsonArray)?.Count ?? 0)} steps.");
                if (n > 0) ctx.Effects.Add($"{n} binding{(n == 1 ? "" : "s")} that run it stay and show \"Macro not found\" until another macro is chosen.");
                if (host.RunningIds().Contains(id.ToLowerInvariant())) ctx.Effects.Add("It is playing now, and is stopped.");
                ctx.UndoNote = UndoText;
            }
            var label = name.Length == 0 ? "the macro" : $"\"{name}\"";
            return new MacroEdit
            {
                NewList = list.Where(m => IdOf(m) != id).ToList(), Data = data, UndoMessage = $"Deleted {label}" + (n == 0 ? "" : $", used by {n}"),
                Stop = { id }, Changes = { new JsonObject { ["action"] = "delete", ["id"] = id, ["name"] = name } },
            };
        });
        return Finish(ctx, edit);
    }

    private static Task<RouteResult> Validate(RouteContext ctx)
    {
        Host(ctx);
        if (ctx.Body["macro"] is not JsonObject src) return RouteResult.Fail(Failure.Invalid("Send {\"macro\": {...}}.", "wrong-type", member: "macro"));
        var body = (JsonObject)src.DeepClone();
        var problems = new List<JsonObject>();
        foreach (var key in body.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal))
            if (!Definition.Contains(key) && !ReadOnlyMembers.Contains(key)) problems.Add(Failure.Problem($"macro.{key}", "unknown-member", $"A macro has no \"{key}\"."));
        foreach (var k in ReadOnlyMembers) body.Remove(k);
        var inner = new List<JsonObject>();
        var built = MacroApi.Build(body, null, new List<string>(), "", "New macro", inner);
        foreach (var p in inner) { p["path"] = "macro." + (MacroApi.Str(p["path"]) ?? ""); problems.Add(p); }
        var data = new JsonObject { ["valid"] = problems.Count == 0, ["problems"] = new JsonArray(problems.Select(p => (JsonNode?)p).ToArray()), ["warnings"] = new JsonArray() };
        if (problems.Count == 0 && built != null)
        {
            built["id"] = "";
            data["warnings"] = Strings(MacroApi.Problems(built));
            var shown = MacroApi.CanonicalWithExtras(built);
            shown.Remove("id");
            data["macro"] = shown;
        }
        return RouteResult.Ok(data);
    }

    // ---- export and import

    private static Task<RouteResult> Export(RouteContext ctx)
    {
        var host = Host(ctx);
        var macros = host.Macros();
        var chosen = Sorted(macros);
        if (ctx.Q("ids") is { Length: > 0 } ids)
        {
            var picked = new List<JsonObject>();
            foreach (var part in ids.Split(',').Select(p => p.Trim()).Where(p => p.Length > 0))
            {
                var raw = Find(ctx, macros, part, recordMatch: false);
                if (!picked.Any(p => IdOf(p) == IdOf(raw))) picked.Add(raw);
            }
            chosen = picked;
        }
        return RouteResult.Ok(MacroApi.ExportFile(chosen, ctx.QBool("includeSensitive"), "Perch", ctx.Host.AppVersion, ctx.Host.Platform, Iso.Format(ctx.Clock.Now)));
    }

    private sealed record ImportOptions(JsonNode File, string OnConflict, bool AllowRedacted, bool Dry);

    private static ImportOptions Options(RouteContext ctx)
    {
        if (ctx.Body["file"] is not { } file) throw Failure.Invalid("Send {\"file\": <export file>}.", "missing-member", member: "file").Throw();
        var policy = ctx.Body.ContainsKey("onConflict") ? MacroApi.Str(ctx.Body["onConflict"]) ?? "?" : "skip";
        if (!new[] { "skip", "replace", "rename" }.Contains(policy))
            throw Invalid("onConflict is skip, replace or rename.", Failure.Problem("onConflict", "not-allowed", "Not a conflict policy.", Strings(new[] { "skip", "replace", "rename" }))).Throw();
        if (ctx.Body.ContainsKey("allowRedacted") && MacroApi.Bool(ctx.Body["allowRedacted"]) == null) throw Failure.Invalid("allowRedacted is true or false.", "wrong-type", member: "allowRedacted").Throw();
        return new ImportOptions(file, policy, MacroApi.Bool(ctx.Body["allowRedacted"]) ?? false, ctx.DryRun || MacroApi.Bool(ctx.Body["dryRun"]) == true);
    }

    private static MacroApi.ImportOutcome PlanOf(IMacrosHost host, ImportOptions o, IReadOnlyList<JsonObject> list) =>
        MacroApi.PlanImport(o.File, o.OnConflict, o.AllowRedacted, list, host.NewMacroId);

    private static Tier ImportTier(RouteContext ctx)
    {
        try
        {
            var host = Host(ctx);
            var o = Options(ctx);
            if (o.Dry || o.OnConflict != "replace") return Tier.Guarded;
            return PlanOf(host, o, host.Macros()).Replaced.Count == 0 ? Tier.Guarded : Tier.Destructive;
        }
        catch (ApiFailure) { return Tier.Guarded; }
    }

    /// <summary>What an import does (and what a dry run, and the confirmation's <c>plan</c>, say it would do).</summary>
    private static JsonObject ImportData(MacroApi.ImportOutcome plan, bool dry)
    {
        var data = new JsonObject { ["plan"] = new JsonArray(plan.Plan.Select(p => (JsonNode?)p.DeepClone()).ToArray()), ["summary"] = plan.Summary.DeepClone() };
        if (dry) data["dryRun"] = true;
        if (plan.Replaced.Count > 0) data["undo"] = UndoText;
        return data;
    }

    private static Task<RouteResult> Import(RouteContext ctx)
    {
        var host = Host(ctx);
        var o = Options(ctx);
        var edit = host.Edit(Source(ctx), !o.Dry, (list, _) =>
        {
            var plan = PlanOf(host, o, list);
            if (o.Dry && plan.Replaced.Count > 0)
            {
                var names = string.Join(", ", plan.Replaced.Select(r => $"\"{r.Name}\""));
                ctx.Effects.Add($"Replaces {plan.Replaced.Count} existing macro{(plan.Replaced.Count == 1 ? "" : "s")}: {names}.");
                ctx.UndoNote = UndoText;
            }
            var label = $"Replaced {plan.Replaced.Count} macro{(plan.Replaced.Count == 1 ? "" : "s")} from an import";
            return new MacroEdit
            {
                NewList = plan.WouldChange ? plan.NewList : null, Data = ImportData(plan, o.Dry), UndoMessage = plan.Replaced.Count == 0 ? null : label,
                Stop = plan.Replaced.Select(r => r.Id).ToList(), Changes = plan.Changes,
            };
        });
        Publish(ctx, edit, !o.Dry && edit.NewList != null);
        return RouteResult.Ok(edit.Data);
    }

    // ---- running

    private static JsonObject? ActiveJob(RouteContext ctx, string id) =>
        ctx.Jobs.List(kind: "macro.run").FirstOrDefault(j => Active(j) && string.Equals(MacroApi.Str(MacroApi.Get(j["target"], "id")), id, StringComparison.OrdinalIgnoreCase));

    private static RouteResult Refuse(JobHandle handle, Failure failure) { handle.Fail(failure); return RouteResult.Fail(failure); }

    private static Task<RouteResult> Run(RouteContext ctx)
    {
        var host = Host(ctx);
        var raw = Find(ctx, host.Macros());
        var id = IdOf(raw); var name = NameOf(raw);
        var steps = raw["steps"] as JsonArray ?? new JsonArray();
        var playing = host.RunningIds();
        var reasons = new List<string>();
        if (!steps.Take(MacroApi.MaxSteps).Any(MacroApi.Plays)) reasons.Add("none-of-the-steps-can-play");
        if (playing.Contains(id.ToLowerInvariant())) reasons.Add("already-playing"); else if (playing.Count >= MacroApi.MaxConcurrent) reasons.Add("too-many-running");
        if (ctx.DryRun)
        {
            return RouteResult.Ok(new JsonObject
            {
                ["macro"] = new JsonObject { ["id"] = id, ["name"] = name }, ["canRun"] = reasons.Count == 0, ["reasons"] = Strings(reasons), ["stepCount"] = Math.Min(steps.Count, MacroApi.MaxSteps),
                ["mode"] = MacroApi.Canonical(raw)["mode"]!.DeepClone(), ["running"] = playing.Count, ["limit"] = MacroApi.MaxConcurrent, ["dryRun"] = true,
            });
        }
        if (reasons.Contains("none-of-the-steps-can-play"))
            return RouteResult.Fail(Failure.Validation("None of this macro's steps can play.", Failure.Problem("steps", "nothing-to-play", "Add a step that does something.")));
        if (reasons.Contains("already-playing"))
        {
            var d = new JsonObject { ["macro"] = new JsonObject { ["id"] = id, ["name"] = name } };
            if (ActiveJob(ctx, id) is { } j) d["jobId"] = j["jobId"]?.DeepClone();
            return RouteResult.Fail(new Failure(ErrorCode.Busy, $"The macro \"{name}\" is already playing.", d, "Stop it first: perch macro stop."));
        }
        if (reasons.Contains("too-many-running"))
            return RouteResult.Fail(new Failure(ErrorCode.Busy, "Too many macros are running.", new JsonObject { ["limit"] = MacroApi.MaxConcurrent }, "Wait for one to finish, or stop them: perch macro stop-all."));

        var handle = ctx.Jobs.Begin("macro.run", new JobTarget("macro", id, name));
        handle.Start();
        handle.OnCancel(() => host.StopRun(id));
        var lastProgress = DateTimeOffset.MinValue; var progressGate = new object();
        var stepCount = Math.Min(steps.Count, MacroApi.MaxSteps);
        var clock = ctx.Clock;
        var outcome = host.StartRun(raw,
            (step, of, type) =>
            {
                lock (progressGate)
                {
                    var now = clock.Now;
                    if (lastProgress != DateTimeOffset.MinValue && (now - lastProgress).TotalSeconds < 0.25) return;
                    lastProgress = now;
                }
                handle.Progress(step, of, $"step {step}: {type}");
            },
            (ending, passes, ms) =>
            {
                var state = ending == "completed" ? "finished" : ending == "time-limit" ? "time-limit" : "stopped";
                var result = new JsonObject
                {
                    ["status"] = "ok", ["macro"] = new JsonObject { ["id"] = id, ["name"] = name }, ["state"] = state, ["runs"] = passes, ["steps"] = stepCount, ["durationMs"] = ms,
                };
                if (ending == "stopped") { lock (handle.Gate) handle.Result = result; handle.MarkCancelled(); }
                else handle.Finish(result);
            });
        switch (outcome.Kind)
        {
            case MacroRunStartKind.Started:
                if (handle.CancelRequested) host.StopRun(id);
                return RouteResult.Accepted(handle);
            case MacroRunStartKind.Busy:
                return Refuse(handle, new Failure(ErrorCode.Busy, "Too many macros are running.", new JsonObject { ["limit"] = MacroApi.MaxConcurrent }, "Wait for one to finish, or stop them: perch macro stop-all."));
            case MacroRunStartKind.Empty:
                return Refuse(handle, Failure.Validation("None of this macro's steps can play.", Failure.Problem("steps", "nothing-to-play", "Add a step that does something.")));
            case MacroRunStartKind.Paused:
                return Refuse(handle, new Failure(ErrorCode.Busy, "Perch is paused.", null, "Resume Perch first: perch perch resume."));
            default:
            {
                var permission = outcome.Permission ?? "accessibility";
                var f = Failure.Permission(permission, $"Perch needs the {permission} permission to press keys and click for a macro.", permission == "accessibility" ? "macos:Privacy_Accessibility" : null)
                    with { Hint = "Allow Perch in Privacy and Security, then run the macro again." };
                return Refuse(handle, f);
            }
        }
    }

    private static Task<RouteResult> Stop(RouteContext ctx)
    {
        var host = Host(ctx);
        var raw = Find(ctx, host.Macros());
        var id = IdOf(raw);
        var data = new JsonObject { ["id"] = id, ["name"] = raw["name"]?.DeepClone() };
        var wasPlaying = host.RunningIds().Contains(id.ToLowerInvariant());
        if (ActiveJob(ctx, id) is { } job) { ctx.Jobs.Cancel(MacroApi.Str(job["jobId"])!); data["jobId"] = job["jobId"]?.DeepClone(); }
        host.StopRun(id);
        data["stopped"] = wasPlaying;
        return RouteResult.Ok(data);
    }

    private static Task<RouteResult> StopAll(RouteContext ctx)
    {
        var host = Host(ctx);
        // Counted first: cancelling the API's jobs stops their macros, and the rest are stopped after.
        var playing = host.RunningIds().Count;
        foreach (var job in ctx.Jobs.List(kind: "macro.run").Where(Active)) ctx.Jobs.Cancel(MacroApi.Str(job["jobId"])!);
        host.StopAllRuns();
        return RouteResult.Ok(new JsonObject { ["stopped"] = playing });
    }

    // ---- keyboard macros

    private static KeyboardBoardInfo Board(RouteContext ctx, IMacrosHost host)
    {
        var match = Ref.Resolve(host.Keyboards(), ctx.Param("board"), "keyboard", b => b.Id, b => b.Name, ctx.Fuzzy, ctx.Exact);
        ctx.Matched = match.HowName;
        return match.Item;
    }

    private static int Slot(string text, KeyboardBoardInfo b)
    {
        if (!int.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) || n < 0 || n >= b.Slots.Count)
            throw Failure.NotFound("keyboard macro slot", text, hint: b.Slots.Count == 0 ? "This keyboard's macros have not been read yet." : $"Slots are numbered from 0 to {b.Slots.Count - 1}.").Throw();
        return n;
    }

    private static Task<RouteResult> KeyboardList(RouteContext ctx)
    {
        var sorted = Host(ctx).Keyboards().OrderBy(b => b.Name, StringComparer.OrdinalIgnoreCase).ThenBy(b => b.Id, StringComparer.OrdinalIgnoreCase);
        return RouteResult.Ok(new JsonObject { ["items"] = new JsonArray(sorted.Select(b => (JsonNode?)KeyboardMacroApi.BoardEntry(b)).ToArray()) });
    }

    private static Task<RouteResult> KeyboardSlots(RouteContext ctx) => RouteResult.Ok(KeyboardMacroApi.SlotList(Board(ctx, Host(ctx))));

    private static Task<RouteResult> KeyboardSlot(RouteContext ctx)
    {
        var b = Board(ctx, Host(ctx));
        return RouteResult.Ok(KeyboardMacroApi.SlotShow(b, Slot(ctx.Param("slot"), b)));
    }

    private static Task<RouteResult> KeyboardExport(RouteContext ctx)
    {
        var b = Board(ctx, Host(ctx));
        List<int>? slots = null;
        if (ctx.Q("slots") is { Length: > 0 } s)
        {
            slots = new List<int>();
            foreach (var part in s.Split(',').Select(p => p.Trim())) { var n = Slot(part, b); if (!slots.Contains(n)) slots.Add(n); }
        }
        return RouteResult.Ok(KeyboardMacroApi.ExportFile(b, slots, ctx.QBool("includeSensitive"), ctx.Host.AppVersion, ctx.Host.Platform, Iso.Format(ctx.Clock.Now)));
    }

    private static Task<RouteResult> KeyboardWrite(RouteContext ctx)
    {
        Board(ctx, Host(ctx));
        return RouteResult.Fail(new Failure(ErrorCode.UnsupportedOnPlatform, KeyboardMacroApi.WriteReason,
            new JsonObject { ["feature"] = "keyboardMacroWrite", ["platform"] = ctx.Host.Platform, ["reason"] = KeyboardMacroApi.WriteReason }, "Open Perch, then Keyboards, Macros."));
    }
}
