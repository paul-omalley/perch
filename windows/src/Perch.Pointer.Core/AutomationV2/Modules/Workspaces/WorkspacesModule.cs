using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// The workspaces area (contract sections 9, 10 and 13; docs/workspaces.md): list, show, create, update, rename, duplicate, delete, items, capture, export, import, plan, run (a job with
/// per-item results), status and cancel. The routes, the lookup, the plan, import and export, the run job and its results are pure code in this folder; everything that needs the app
/// goes through <see cref="IWorkspacesHost"/>. Mirrors WorkspacesModule.swift.
/// </summary>
public sealed class WorkspacesModule : IAutomationModule
{
    private readonly Func<string> makeId;

    public WorkspacesModule() : this(() => WorkspaceStore.NewId()) { }
    public WorkspacesModule(Func<string> makeId) { this.makeId = makeId; }

    public string Id => "workspaces";

    /// <summary>Whether the app has attached its workspaces host. The area reports itself unavailable until it has.</summary>
    public bool Enabled { get; set; }

    public void Register(ModuleBuilder b)
    {
        b.Area(() => Enabled ? new Capability(true) : new Capability(false, "The workspaces area is not built yet."));
        b.Feature("workspaceCancel", () => Enabled ? new Capability(true) : new Capability(false, "Cancelling a workspace run arrives with the workspaces area."));
        if (Enabled) b.Feature("workspaceCapture", () => new Capability(true));
        b.JobKind("workspace.run");
        b.EventType("workspace.changed");
        var r = new WorkspaceRoutes(makeId);
        r.Register(b);
    }
}

internal sealed class WorkspaceRoutes
{
    private readonly Func<string> makeId;
    public WorkspaceRoutes(Func<string> makeId) { this.makeId = makeId; }

    private static readonly string[] ItemMembers = { "app", "window", "display", "layout", "frame", "titleContains", "launchIfClosed", "launchTimeoutSeconds", "minimised" };
    private static readonly string[] ItemSetMembers = { "display", "layout", "frame", "titleContains", "launchIfClosed", "launchTimeoutSeconds", "minimised", "appName" };

    private void Add(ModuleBuilder b, string method, string pattern, Tier tier, Func<RouteContext, RouteResult> handler, string[]? body = null, bool bodyRequired = false, bool dryRun = false,
        bool revisioned = false, bool async = false, Func<RouteContext, Tier>? escalation = null) =>
        b.Route(new RouteDef { Method = method, Pattern = pattern, Tier = tier, Handler = ctx => Task.FromResult(handler(ctx)), BodyMembers = body, BodyRequired = bodyRequired, DryRun = dryRun, Revisioned = revisioned, Async = async, Escalation = escalation });

    public void Register(ModuleBuilder b)
    {
        Add(b, "GET", "/v2/workspaces", Tier.Safe, List, revisioned: true);
        Add(b, "POST", "/v2/workspaces", Tier.Guarded, Create, new[] { "name", "items", "from" }, dryRun: true);
        Add(b, "GET", "/v2/workspaces:status", Tier.Safe, Status);
        Add(b, "POST", "/v2/workspaces:cancel", Tier.Safe, Cancel, Array.Empty<string>());
        Add(b, "GET", "/v2/workspaces:capture", Tier.Safe, Candidates);
        Add(b, "POST", "/v2/workspaces:capture", Tier.Guarded, Capture, new[] { "name", "windows", "apps", "all" }, dryRun: true);
        Add(b, "GET", "/v2/workspaces:export", Tier.Safe, Export, escalation: ctx => ctx.QBool("includeSensitive") ? Tier.Guarded : Tier.Safe);
        Add(b, "POST", "/v2/workspaces:import", Tier.Guarded, ImportFile, new[] { "file", "onConflict", "allowRedacted" }, bodyRequired: true, dryRun: true, escalation: ImportTier);
        Add(b, "GET", "/v2/workspaces/{ref}", Tier.Safe, Show, revisioned: true);
        Add(b, "PATCH", "/v2/workspaces/{ref}", Tier.Guarded, Patch, new[] { "name", "items", "fromOpen" }, bodyRequired: true, dryRun: true, revisioned: true);
        Add(b, "DELETE", "/v2/workspaces/{ref}", Tier.Destructive, Delete, dryRun: true);
        Add(b, "POST", "/v2/workspaces/{ref}/duplicate", Tier.Guarded, Duplicate, new[] { "name" }, dryRun: true);
        Add(b, "GET", "/v2/workspaces/{ref}/plan", Tier.Safe, Plan);
        Add(b, "POST", "/v2/workspaces/{ref}/run", Tier.Guarded, Run, Array.Empty<string>(), dryRun: true, async: true);
        Add(b, "POST", "/v2/workspaces/{ref}/items", Tier.Guarded, ItemAdd, ItemMembers, bodyRequired: true, dryRun: true);
        Add(b, "PATCH", "/v2/workspaces/{ref}/items/{item}", Tier.Guarded, ItemSet, ItemSetMembers, bodyRequired: true, dryRun: true, revisioned: true);
        Add(b, "DELETE", "/v2/workspaces/{ref}/items/{item}", Tier.Guarded, ItemRemove, dryRun: true);
        Add(b, "POST", "/v2/workspaces/{ref}/items/{item}/move", Tier.Guarded, ItemMove, new[] { "to" }, bodyRequired: true, dryRun: true);
    }

    // ---- helpers

    private static IWorkspacesHost Host(RouteContext ctx) =>
        ctx.Host.Service<IWorkspacesHost>() ?? throw Failure.Unsupported("workspaces", ctx.Host.Platform, "The workspaces area is not available in this build.").Throw();

    private static string Source(RouteContext ctx) => ctx.Request.Header("X-Perch-Client") == "cli" ? "cli" : "api";

    private static RouteResult Ok(RouteContext ctx, JsonObject data, int? status = null) => RouteResult.Ok(data, status);

    private static JsonObject With(JsonObject o, string key, JsonNode? value) { o[key] = value; return o; }

    private static string Counts(int n) => $"{n} app{(n == 1 ? "" : "s")}";

    private static Failure Permission() =>
        Failure.Permission("accessibility", "Workspaces needs Accessibility permission to move windows.", "macos:Privacy_Accessibility") with { Hint = "Allow Perch in System Settings, Privacy & Security, Accessibility." };

    private static string Suggested(IEnumerable<Workspace> existing)
    {
        var list = existing.ToList();
        var n = list.Count + 1;
        var taken = list.Select(w => w.Name.ToLowerInvariant()).ToHashSet();
        while (taken.Contains($"workspace {n}")) n++;
        return $"Workspace {n}";
    }

    private static string Unique(string wanted, IEnumerable<Workspace> existing, string? exceptId = null) =>
        WorkspaceEdit.UniqueName(wanted, existing.Where(w => exceptId == null || w.Id != exceptId).Select(w => w.Name));

    private static JsonElement StampOf(DateTimeOffset now) => JsonDocument.Parse("\"" + WorkspaceStore.NowText(now.UtcDateTime) + "\"").RootElement.Clone();

    private static void EditOrThrow(RouteContext ctx, string? undo, Func<List<Workspace>, List<Workspace>?> change)
    {
        var outcome = Host(ctx).Edit(Source(ctx), undo, change);
        switch (outcome.Kind)
        {
            case WorkspaceEditKind.Applied: return;
            case WorkspaceEditKind.Declined:
                throw new Failure(ErrorCode.Conflict, "The workspace changed while it was being edited. Nothing was changed.", new JsonObject { ["reason"] = "changed" }, "Read it again and repeat the change.").Throw();
            default: throw Failure.BusyWith("Perch's main thread did not answer in time.").Throw();
        }
    }

    private static void Changed(RouteContext ctx, string action, Workspace w) =>
        ctx.Events.Publish("workspace.changed", new JsonObject { ["action"] = action, ["id"] = w.Id, ["name"] = w.Name, ["revision"] = ctx.Revision.Current, ["source"] = Source(ctx) });

    private static Workspace Find(RouteContext ctx, IReadOnlyList<Workspace> all) => ctx.Resolve(all, ctx.Param("ref"), "workspace", w => w.Id, w => w.Name);

    private static WorkspaceItem FindItem(RouteContext ctx, Workspace w) => ctx.Resolve(w.Items, ctx.Param("item"), "workspace item", i => i.Id ?? "", i => WorkspaceApi.Label(i));

    private static WorkspacePlanResult BuildPlan(IWorkspacesHost host, Workspace w) =>
        WorkspacePlanApi.Make(w, host.Displays(), host.OpenWindows(), host.ProgramExists, host.MissingPermissions());

    private static Workspace Live(List<Workspace> list, string id) => list.First(w => w.Id == id);

    // ---- reads

    private static RouteResult List(RouteContext ctx)
    {
        var host = Host(ctx);
        var rows = host.Workspaces().OrderBy(w => w.Name, StringComparer.OrdinalIgnoreCase).ThenBy(w => w.Id, StringComparer.OrdinalIgnoreCase).Select(w => (JsonNode?)WorkspaceApi.ListEntry(w)).ToList();
        var limit = 200;
        if (ctx.Q("limit") is { } l)
        {
            if (!int.TryParse(l, NumberStyles.Integer, CultureInfo.InvariantCulture, out limit) || limit < 1 || limit > 1000) throw Failure.Invalid("limit is a whole number from 1 to 1000.", "out-of-range", member: "limit").Throw();
        }
        var start = 0;
        if (ctx.Q("cursor") is { } c)
        {
            if (!int.TryParse(c, NumberStyles.Integer, CultureInfo.InvariantCulture, out start) || start < 0) throw Failure.Invalid("cursor is the value a previous reply gave as next.", "bad-cursor", member: "cursor").Throw();
        }
        var o = new JsonObject { ["items"] = new JsonArray(rows.Skip(start).Take(limit).ToArray()) };
        if (start + limit < rows.Count) o["next"] = (start + limit).ToString(CultureInfo.InvariantCulture);
        return RouteResult.Ok(o);
    }

    private static RouteResult Show(RouteContext ctx)
    {
        var host = Host(ctx);
        var w = Find(ctx, host.Workspaces());
        return RouteResult.Ok(WorkspaceApi.ShowJson(w, host.Displays()));
    }

    private static RouteResult Plan(RouteContext ctx)
    {
        var host = Host(ctx);
        var w = Find(ctx, host.Workspaces());
        return RouteResult.Ok(BuildPlan(host, w).ToJson());
    }

    // ---- create, update, delete

    private RouteResult Create(RouteContext ctx)
    {
        var host = Host(ctx);
        var existing = host.Workspaces();
        JsonNode? given = ctx.Body.ContainsKey("name") ? ctx.Body["name"] : null;
        if (ctx.Body.ContainsKey("name") && J.Str(given) == null) throw Failure.Invalid("name must be text.", "wrong-type", member: "name").Throw();
        if (ctx.Body.ContainsKey("items") && ctx.Body.ContainsKey("from")) throw Failure.Invalid("Give items or from, not both.", "conflicting-members", member: "from").Throw();
        JsonObject raw;
        if (ctx.Body.ContainsKey("from"))
        {
            if (ctx.Body["from"] is not JsonObject from) throw Failure.Invalid("from must be a workspace object.", "wrong-type", member: "from").Throw();
            var o = (JsonObject)from.DeepClone();
            o.Remove("id");                                            // a new workspace gets new ids, as a duplicate does
            if (o["items"] is JsonArray items) foreach (var e in items) if (e is JsonObject io) io.Remove("id");
            if (J.Str(given) is { } n && n.Trim().Length > 0) o["name"] = n;
            raw = o;
        }
        else
        {
            if (ctx.Body.ContainsKey("items") && ctx.Body["items"] is not JsonArray) throw Failure.Invalid("items must be a list.", "wrong-type", member: "items").Throw();
            var name = (J.Str(given) ?? "").Trim();
            raw = new JsonObject { ["name"] = name.Length == 0 ? Suggested(existing) : name, ["items"] = ctx.Body["items"]?.DeepClone() ?? new JsonArray() };
        }
        var norm = WorkspaceNormaliser.Normalise(raw, makeId);
        var w = norm == null ? null : WorkspaceNormaliser.Decode(norm.Json);
        if (norm == null || w == null)
            throw Failure.Validation("That is not a workspace.", Failure.Problem("from", "not-a-workspace", "Expected a workspace object with a name and items.")).Throw();
        var wanted = w.Name;
        w.Name = Unique(wanted, existing);
        w.CreatedAt = StampOf(ctx.Clock.Now);
        if (w.Name != wanted) ctx.Warnings.Add($"A workspace called \"{wanted}\" exists, so this one is called \"{w.Name}\".");
        var data = new JsonObject
        {
            ["workspace"] = WorkspaceApi.WorkspaceJson(w), ["repaired"] = J.Strings(norm.Repaired), ["problems"] = J.Strings(norm.Problems), ["message"] = $"Created {w.Name} ({Counts(w.Items.Count)})",
        };
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        var made = w;
        EditOrThrow(ctx, null, list => { var l = WorkspaceApi.Copy(list); l.Add(made.Clone()); return l; });
        Changed(ctx, "create", w);
        var reply = RouteResult.Ok(data, 201);
        reply.Headers["Location"] = "/v2/workspaces/" + w.Id;
        return reply;
    }

    private RouteResult Patch(RouteContext ctx)
    {
        var host = Host(ctx);
        var all = host.Workspaces();
        var w0 = Find(ctx, all);
        if (ctx.Body.Count == 0) throw Failure.Invalid("There is nothing to change.", "empty-patch", hint: "Give name, items or fromOpen.").Throw();
        string? newName = null;
        if (ctx.Body.ContainsKey("name"))
        {
            var s = J.Str(ctx.Body["name"]) ?? throw Failure.Invalid("name must be text.", "wrong-type", member: "name").Throw();
            var t = s.Trim();
            if (t.Length == 0) throw Failure.Validation("The name cannot be empty.", Failure.Problem("name", "empty", "Give the workspace a name.")).Throw();
            newName = t;
        }
        var fromOpen = false;
        if (ctx.Body.ContainsKey("fromOpen")) fromOpen = J.Bool(ctx.Body["fromOpen"]) ?? throw Failure.Invalid("fromOpen must be true or false.", "wrong-type", member: "fromOpen").Throw();
        if (ctx.Body.ContainsKey("items") && fromOpen) throw Failure.Invalid("Give items or fromOpen, not both.", "conflicting-members", member: "fromOpen").Throw();
        List<WorkspaceItem>? newItems = null;
        var repaired = new List<string>(); var problems = new List<string>();
        if (ctx.Body.ContainsKey("items"))
        {
            if (ctx.Body["items"] is not JsonArray itemsArray) throw Failure.Invalid("items must be a list.", "wrong-type", member: "items").Throw();
            var pseudo = new JsonObject { ["id"] = w0.Id, ["name"] = w0.Name, ["items"] = itemsArray.DeepClone() };
            var norm = WorkspaceNormaliser.Normalise(pseudo, makeId);
            var decoded = norm == null ? null : WorkspaceNormaliser.Decode(norm.Json);
            if (norm == null || decoded == null) throw new Failure(ErrorCode.Internal, "Perch hit an unexpected problem.").Throw();
            newItems = decoded.Items; repaired = norm.Repaired; problems = norm.Problems;
        }
        int? updatedCount = null; IReadOnlyList<string> missing = Array.Empty<string>();
        if (fromOpen)
        {
            var result = host.UpdatedFromOpen(w0.Clone()) ?? throw Permission().Throw();
            newItems = result.Workspace.Items; updatedCount = result.Updated; missing = result.Missing;
        }
        var wanted = newName; var id = w0.Id; var items = newItems;
        Func<List<Workspace>, List<Workspace>?> change = list =>
        {
            var i = list.FindIndex(x => x.Id == id);
            if (i < 0) return null;
            var l = WorkspaceApi.Copy(list);
            if (wanted != null) l[i].Name = Unique(wanted, list, id);
            if (items != null) l[i].Items = items.Select(x => x.Clone()).ToList();
            return l;
        };
        var preview = change(WorkspaceApi.Copy(all)) ?? throw new Failure(ErrorCode.Internal, "Perch hit an unexpected problem.").Throw();
        var w1 = Live(preview, id);
        var didChange = !WorkspaceApi.Same(w1, w0);
        if (wanted != null && w1.Name != wanted) ctx.Warnings.Add($"A workspace called \"{wanted}\" exists, so this one is called \"{w1.Name}\".");
        var renameOnly = newItems == null && w1.Name != w0.Name;
        var data = new JsonObject { ["workspace"] = WorkspaceApi.WorkspaceJson(w1), ["changed"] = didChange, ["repaired"] = J.Strings(repaired), ["problems"] = J.Strings(problems) };
        if (updatedCount != null) { data["updated"] = updatedCount; data["missing"] = J.Strings(missing); }
        if (!didChange) data["message"] = $"Nothing changed in {w0.Name}";
        else if (renameOnly) data["message"] = $"Renamed {w0.Name} to {w1.Name}";
        else data["message"] = $"Updated {w1.Name}" + (updatedCount != null ? $" ({updatedCount} from the open windows)" : "");
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        if (didChange)
        {
            EditOrThrow(ctx, null, change);
            Changed(ctx, renameOnly ? "rename" : "update", w1);
        }
        return RouteResult.Ok(data);
    }

    private static RouteResult Delete(RouteContext ctx)
    {
        var host = Host(ctx);
        if (ctx.PreviewOnly)
        {
            try
            {
                var found = Find(ctx, host.Workspaces());
                ctx.Effects.Add($"Deletes the workspace {found.Name} and its {Counts(found.Items.Count)}. The apps and windows are not touched.");
                ctx.UndoNote = "Perch shows an Undo button for ten seconds.";
                return RouteResult.Ok(new JsonObject { ["removes"] = new JsonObject { ["workspaces"] = 1, ["apps"] = found.Items.Count } });
            }
            catch (ApiFailure)
            {
                ctx.Effects.Add("Deletes a workspace.");
                return RouteResult.Ok(new JsonObject { ["removes"] = new JsonObject { ["workspaces"] = 1 } });
            }
        }
        var w = Find(ctx, host.Workspaces());
        var plan = new JsonObject { ["removes"] = new JsonObject { ["workspaces"] = 1, ["apps"] = w.Items.Count } };
        if (ctx.DryRun) return RouteResult.Ok(new JsonObject { ["dryRun"] = true, ["workspace"] = WorkspaceApi.Summary(w), ["plan"] = plan });
        var id = w.Id;
        EditOrThrow(ctx, $"Deleted {w.Name}", list => list.Any(x => x.Id == id) ? WorkspaceApi.Copy(list).Where(x => x.Id != id).ToList() : null);
        Changed(ctx, "delete", w);
        return RouteResult.Ok(new JsonObject { ["deleted"] = WorkspaceApi.Summary(w), ["undo"] = "Perch shows an Undo button for ten seconds.", ["message"] = $"Deleted {w.Name}" });
    }

    private RouteResult Duplicate(RouteContext ctx)
    {
        var host = Host(ctx);
        var all = host.Workspaces();
        var w = Find(ctx, all);
        string? name = null;
        if (ctx.Body.ContainsKey("name"))
        {
            var s = J.Str(ctx.Body["name"]);
            if (s == null || s.Trim().Length == 0) throw Failure.Invalid("name must be text.", "wrong-type", member: "name").Throw();
            name = s.Trim();
        }
        var copy = WorkspaceEdit.Duplicate(w, all.Select(x => x.Name));
        copy.CreatedAt = StampOf(ctx.Clock.Now);
        copy.Id = makeId();
        foreach (var i in copy.Items) i.Id = makeId();
        if (name != null) copy.Name = Unique(name, all);
        var data = new JsonObject { ["workspace"] = WorkspaceApi.WorkspaceJson(copy), ["message"] = $"Duplicated {w.Name} as {copy.Name}" };
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        var made = copy; var sourceId = w.Id;
        EditOrThrow(ctx, null, list =>
        {
            var l = WorkspaceApi.Copy(list);
            var at = (l.FindIndex(x => x.Id == sourceId) is var k and >= 0 ? k : l.Count - 1) + 1;
            l.Insert(Math.Min(Math.Max(at, 0), l.Count), made.Clone());
            return l;
        });
        Changed(ctx, "create", copy);
        var reply = RouteResult.Ok(data, 201);
        reply.Headers["Location"] = "/v2/workspaces/" + copy.Id;
        return reply;
    }

    // ---- items

    private static JsonObject ItemReply(Workspace w, WorkspaceItem? item, string message, JsonObject? extra = null)
    {
        var o = new JsonObject { ["workspace"] = WorkspaceApi.Summary(w), ["message"] = message };
        if (item != null)
        {
            o["item"] = WorkspaceApi.ItemJson(item);
            if (WorkspaceItemEdits.Position(item.Id ?? "", w.Items) is { } p) o["position"] = p;
        }
        if (extra != null) foreach (var kv in extra.ToList()) { extra.Remove(kv.Key); o[kv.Key] = kv.Value; }
        return o;
    }

    private RouteResult ItemAdd(RouteContext ctx)
    {
        var host = Host(ctx);
        var w = Find(ctx, host.Workspaces());
        var fields = WorkspaceItemEdits.Parse(ctx.Body, adding: true);
        var displays = host.Displays();
        WorkspaceItem baseItem;
        if (fields.Window is { } windowText)
        {
            var candidates = host.CaptureCandidates() ?? throw Permission().Throw();
            var win = candidates.FirstOrDefault(c => "w" + c.Window.Facts.Handle == windowText.ToLowerInvariant())
                ?? throw new Failure(ErrorCode.NotFound, $"There is no open window {windowText} that capture can save.", new JsonObject { ["kind"] = "window", ["ref"] = windowText }, "perch workspace candidates lists them.").Throw();
            baseItem = WorkspaceCapture.ItemFor(win);
        }
        else
        {
            var text = fields.App ?? "";
            var app = text.Trim().Length == 0 ? null : host.ResolveApp(text);
            if (app == null)
                throw new Failure(ErrorCode.NotFound, $"There is no app \"{text}\" here.", new JsonObject { ["kind"] = "app", ["ref"] = text }, "Give a program path such as C:\\Program Files\\App\\app.exe, or the name of an app that is open.").Throw();
            baseItem = WorkspaceItemEdits.NewItem(app, makeId);
        }
        baseItem.Id = makeId();
        var item = WorkspaceItemEdits.Apply(fields, baseItem, displays);
        var preview = w.Clone(); preview.Items.Add(item);
        var data = ItemReply(preview, item, $"Added {WorkspaceApi.Label(item)} to {w.Name}");
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        var id = w.Id;
        EditOrThrow(ctx, null, list =>
        {
            var i = list.FindIndex(x => x.Id == id);
            if (i < 0) return null;
            var l = WorkspaceApi.Copy(list); l[i].Items.Add(item.Clone()); return l;
        });
        Changed(ctx, "update", preview);
        return RouteResult.Ok(data, 201);
    }

    private RouteResult ItemSet(RouteContext ctx)
    {
        var host = Host(ctx);
        var w = Find(ctx, host.Workspaces());
        var old = FindItem(ctx, w);
        var fields = WorkspaceItemEdits.Parse(ctx.Body, adding: false);
        var item = WorkspaceItemEdits.Apply(fields, old, host.Displays());
        var preview = w.Clone();
        var at = preview.Items.FindIndex(x => x.Id == old.Id);
        if (at >= 0) preview.Items[at] = item;
        var changed = !WorkspaceApi.Same(item, old);
        var data = ItemReply(preview, item, changed ? $"Changed {WorkspaceApi.Label(item)} in {w.Name}" : $"Nothing changed for {WorkspaceApi.Label(item)}", new JsonObject { ["changed"] = changed });
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        if (changed)
        {
            var wid = w.Id; var iid = old.Id;
            EditOrThrow(ctx, null, list =>
            {
                var i = list.FindIndex(x => x.Id == wid);
                if (i < 0) return null;
                var k = list[i].Items.FindIndex(x => x.Id == iid);
                if (k < 0) return null;
                var l = WorkspaceApi.Copy(list); l[i].Items[k] = item.Clone(); return l;
            });
            Changed(ctx, "update", preview);
        }
        return RouteResult.Ok(data);
    }

    private RouteResult ItemRemove(RouteContext ctx)
    {
        var host = Host(ctx);
        var w = Find(ctx, host.Workspaces());
        var item = FindItem(ctx, w);
        var preview = w.Clone(); preview.Items.RemoveAll(x => x.Id == item.Id);
        var name = WorkspaceApi.Label(item);
        var data = ItemReply(preview, null, $"Removed {name} from {w.Name}", new JsonObject { ["removed"] = new JsonObject { ["id"] = item.Id, ["name"] = name }, ["undo"] = "Perch shows an Undo button for ten seconds." });
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        var wid = w.Id; var iid = item.Id;
        EditOrThrow(ctx, $"Removed {name} from {w.Name}", list =>
        {
            var i = list.FindIndex(x => x.Id == wid);
            if (i < 0 || !list[i].Items.Any(x => x.Id == iid)) return null;
            var l = WorkspaceApi.Copy(list); l[i].Items.RemoveAll(x => x.Id == iid); return l;
        });
        Changed(ctx, "update", preview);
        return RouteResult.Ok(data);
    }

    private RouteResult ItemMove(RouteContext ctx)
    {
        var host = Host(ctx);
        var w = Find(ctx, host.Workspaces());
        var item = FindItem(ctx, w);
        var to = J.Int(ctx.Body.ContainsKey("to") ? ctx.Body["to"] : null) ?? throw Failure.Invalid("to must be a whole number (1 is first).", "wrong-type", member: "to").Throw();
        var moved = WorkspaceItemEdits.Move(w.Items, item.Id ?? "", to)
            ?? throw Failure.Validation($"to must be from 1 to {w.Items.Count}.", Failure.Problem("to", "out-of-range", $"Must be from 1 to {w.Items.Count}.", null, 1, w.Items.Count)).Throw();
        var preview = w.Clone(); preview.Items = moved;
        var changed = !moved.Select(i => i.Id).SequenceEqual(w.Items.Select(i => i.Id));
        var data = ItemReply(preview, item, $"Moved {WorkspaceApi.Label(item)} to position {to} in {w.Name}", new JsonObject { ["changed"] = changed });
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        if (changed)
        {
            var wid = w.Id; var iid = item.Id ?? "";
            EditOrThrow(ctx, null, list =>
            {
                var i = list.FindIndex(x => x.Id == wid);
                if (i < 0) return null;
                var ms = WorkspaceItemEdits.Move(list[i].Items, iid, to);
                if (ms == null) return null;
                var l = WorkspaceApi.Copy(list); l[i].Items = ms.Select(x => x.Clone()).ToList(); return l;
            });
            Changed(ctx, "reorder", preview);
        }
        return RouteResult.Ok(data);
    }

    // ---- capture

    private static JsonObject WindowJson(CaptureCandidate c, IReadOnlyList<WorkspaceDisplay> displays)
    {
        var f = c.Window.Facts;
        var app = new JsonObject { ["name"] = c.AppName, ["pid"] = f.ProcessId };
        if (f.ExePath != null) app["exe"] = f.ExePath;
        var o = new JsonObject { ["id"] = "w" + f.Handle, ["app"] = app, ["title"] = f.Title };
        var wd = displays.FirstOrDefault(d => d.Info.Index == c.Display.Index);
        if (wd != null)
        {
            o["display"] = new JsonObject { ["id"] = wd.Id, ["index"] = wd.Info.Index + 1, ["name"] = wd.Name };
            o["frame"] = J.FrameJson(c.Fraction);
            o["place"] = $"{WorkspaceLayouts.Words(c.Fraction)} of {wd.Name}";
        }
        return o;
    }

    private static RouteResult Candidates(RouteContext ctx)
    {
        var host = Host(ctx);
        var windows = host.CaptureCandidates() ?? throw Permission().Throw();
        var displays = host.Displays();
        return RouteResult.Ok(new JsonObject { ["items"] = new JsonArray(windows.Select(w => (JsonNode?)WindowJson(w, displays)).ToArray()) });
    }

    private RouteResult Capture(RouteContext ctx)
    {
        var host = Host(ctx);
        var existing = host.Workspaces();
        string? name = null;
        if (ctx.Body.ContainsKey("name")) name = (J.Str(ctx.Body["name"]) ?? throw Failure.Invalid("name must be text.", "wrong-type", member: "name").Throw()).Trim();
        var windowIds = new List<string>(); var apps = new List<string>(); var all = false;
        if (ctx.Body.ContainsKey("windows"))
        {
            if (ctx.Body["windows"] is not JsonArray a || a.Any(x => J.Str(x) == null)) throw Failure.Invalid("windows must be a list of window ids.", "wrong-type", member: "windows").Throw();
            windowIds = a.Select(x => J.Str(x)!).ToList();
        }
        if (ctx.Body.ContainsKey("apps"))
        {
            if (ctx.Body["apps"] is not JsonArray a || a.Any(x => J.Str(x) == null)) throw Failure.Invalid("apps must be a list of app names.", "wrong-type", member: "apps").Throw();
            apps = a.Select(x => J.Str(x)!).ToList();
        }
        if (ctx.Body.ContainsKey("all")) all = J.Bool(ctx.Body["all"]) ?? throw Failure.Invalid("all must be true or false.", "wrong-type", member: "all").Throw();
        if (all && (windowIds.Count > 0 || apps.Count > 0)) throw Failure.Invalid("Give all, or windows and apps, not both.", "conflicting-members", member: "all").Throw();
        if (!all && windowIds.Count == 0 && apps.Count == 0)
            throw Failure.Invalid("Say which windows to save: windows (ids), apps, or all.", "missing-member", member: "windows", hint: "perch workspace candidates lists the windows.").Throw();
        var windows = host.CaptureCandidates() ?? throw Permission().Throw();
        var chosenIds = new HashSet<long>();
        if (all) foreach (var w in windows) chosenIds.Add(w.Window.Facts.Handle);
        foreach (var text in windowIds)
        {
            var w = windows.FirstOrDefault(c => "w" + c.Window.Facts.Handle == text.ToLowerInvariant())
                ?? throw new Failure(ErrorCode.NotFound, $"There is no open window {text} that capture can save.", new JsonObject { ["kind"] = "window", ["ref"] = text }, "perch workspace candidates lists them.").Throw();
            chosenIds.Add(w.Window.Facts.Handle);
        }
        if (apps.Count > 0)
        {
            var seen = new HashSet<string>(); var known = new List<(string Id, string Name)>();
            foreach (var w in windows) { var id = w.Window.Facts.ExePath ?? w.AppName; if (seen.Add(id)) known.Add((id, w.AppName)); }
            foreach (var text in apps)
            {
                var c = ctx.Resolve(known, text, "app", k => k.Id, k => k.Name);
                foreach (var w in windows) if ((w.Window.Facts.ExePath ?? w.AppName) == c.Id) chosenIds.Add(w.Window.Facts.Handle);
            }
        }
        var chosen = windows.Where(w => chosenIds.Contains(w.Window.Facts.Handle)).ToList();
        var wanted = string.IsNullOrEmpty(name) ? Suggested(existing) : name;
        var ws = new Workspace { Id = makeId(), Name = Unique(wanted, existing), Items = WorkspaceCapture.ItemsFor(chosen), CreatedAt = StampOf(ctx.Clock.Now) };
        foreach (var i in ws.Items) i.Id = makeId();
        var data = new JsonObject
        {
            ["workspace"] = WorkspaceApi.WorkspaceJson(ws), ["windows"] = J.Strings(chosen.Select(c => "w" + c.Window.Facts.Handle)), ["message"] = $"Saved {ws.Name} ({Counts(ws.Items.Count)})",
        };
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        var made = ws;
        EditOrThrow(ctx, null, list => { var l = WorkspaceApi.Copy(list); l.Add(made.Clone()); return l; });
        Changed(ctx, "create", ws);
        var reply = RouteResult.Ok(data, 201);
        reply.Headers["Location"] = "/v2/workspaces/" + ws.Id;
        return reply;
    }

    // ---- export and import

    private static RouteResult Export(RouteContext ctx)
    {
        var host = Host(ctx);
        var all = host.Workspaces();
        IReadOnlyList<Workspace> chosen = all;
        if (ctx.Q("ids") is { Length: > 0 } ids)
        {
            // The whole text may be one name that has a comma in it ("Mornings, quiet"); otherwise it is a list.
            Workspace? whole = null;
            try { whole = Find2(ctx, all, ids); } catch (ApiFailure) { }
            if (whole != null) chosen = all.Where(w => w.Id == whole.Id).ToList();
            else
            {
                var picked = new List<Workspace>();
                foreach (var part in ids.Split(','))
                {
                    var w = Find2(ctx, all, part);
                    if (!picked.Any(p => p.Id == w.Id)) picked.Add(w);
                }
                chosen = picked;
            }
        }
        var file = WorkspaceImportExport.ExportFile(chosen, ctx.QBool("includeSensitive"), ctx.Host.AppVersion, ctx.Host.Platform, Iso.Format(ctx.Clock.Now));
        return RouteResult.Ok(file);
    }

    private static Workspace Find2(RouteContext ctx, IReadOnlyList<Workspace> all, string text) => ctx.Resolve(all, text, "workspace", w => w.Id, w => w.Name);

    private static (JsonNode? File, string OnConflict, bool AllowRedacted) ImportArguments(RouteContext ctx)
    {
        if (!ctx.Body.ContainsKey("file")) throw Failure.Invalid("The body needs the export file as \"file\".", "missing-member", member: "file").Throw();
        var onConflict = "skip";
        if (ctx.Body.ContainsKey("onConflict"))
        {
            var s = J.Str(ctx.Body["onConflict"]) ?? throw Failure.Invalid("onConflict must be text.", "wrong-type", member: "onConflict").Throw();
            if (s is not ("skip" or "replace" or "rename"))
                throw Failure.Validation("onConflict is skip, replace or rename.", Failure.Problem("onConflict", "not-allowed", "Not a conflict policy.", J.Strings(new[] { "skip", "replace", "rename" }))).Throw();
            onConflict = s;
        }
        var allow = false;
        if (ctx.Body.ContainsKey("allowRedacted")) allow = J.Bool(ctx.Body["allowRedacted"]) ?? throw Failure.Invalid("allowRedacted must be true or false.", "wrong-type", member: "allowRedacted").Throw();
        return (ctx.Body["file"], onConflict, allow);
    }

    private WorkspaceImportExport.ImportPlan ImportPlan(RouteContext ctx)
    {
        var a = ImportArguments(ctx);
        return WorkspaceImportExport.Plan(a.File, Host(ctx).Workspaces(), a.OnConflict, a.AllowRedacted, makeId, Iso.Format(ctx.Clock.Now));
    }

    private Tier ImportTier(RouteContext ctx)
    {
        try { return ImportPlan(ctx).Replaced.Count > 0 ? Tier.Destructive : Tier.Guarded; }
        catch (Exception) { return Tier.Guarded; }
    }

    private RouteResult ImportFile(RouteContext ctx)
    {
        var host = Host(ctx);
        var a = ImportArguments(ctx);
        var plan = WorkspaceImportExport.Plan(a.File, host.Workspaces(), a.OnConflict, a.AllowRedacted, makeId, Iso.Format(ctx.Clock.Now));
        if (ctx.PreviewOnly)
        {
            ctx.Effects.Add($"Replaces {plan.Replaced.Count} existing workspace{(plan.Replaced.Count == 1 ? "" : "s")}: {string.Join(", ", plan.Replaced)}.");
            ctx.UndoNote = "Perch shows an Undo button for ten seconds.";
            return RouteResult.Ok(plan.ToJson());
        }
        var data = plan.ToJson();
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        var applied = plan.Entries.Count(e => !e.Invalid && e.Action != "skip");
        data["message"] = applied == 0 ? "Nothing to import" : $"Imported {applied} workspace{(applied == 1 ? "" : "s")}";
        if (plan.Changes)
        {
            var file = a.File; var conflict = a.OnConflict; var allow = a.AllowRedacted; var ids = makeId; var stamp = Iso.Format(ctx.Clock.Now);
            var undo = plan.Replaced.Count == 0 ? null : $"Imported {plan.Replaced.Count} workspace{(plan.Replaced.Count == 1 ? "" : "s")}";
            EditOrThrow(ctx, undo, live =>
            {
                try { return WorkspaceImportExport.Plan(file, live, conflict, allow, ids, stamp).Result; }
                catch (ApiFailure) { return null; }
            });
            if (plan.Replaced.Count > 0) data["undo"] = "Perch shows an Undo button for ten seconds.";
            foreach (var e in plan.Entries.Where(e => !e.Invalid && e.Action != "skip"))
            {
                var id = e.Action == "rename" ? (plan.Result.LastOrDefault(w => w.Name == e.NewName)?.Id ?? e.Id) : e.Id;
                ctx.Events.Publish("workspace.changed", new JsonObject { ["action"] = "import", ["id"] = id, ["name"] = e.NewName ?? e.Name, ["revision"] = ctx.Revision.Current, ["source"] = Source(ctx) });
            }
        }
        return RouteResult.Ok(data);
    }

    // ---- run, status, cancel

    private static bool Finished(JsonObject job) => job["state"]?.GetValue<string>() is "succeeded" or "failed" or "cancelled";

    private static RouteResult Status(RouteContext ctx)
    {
        var host = Host(ctx);
        var jobs = ctx.Jobs.List(kind: "workspace.run");
        var active = jobs.FirstOrDefault(j => !Finished(j));
        var last = jobs.FirstOrDefault(Finished);
        var run = host.CurrentRun();
        var o = new JsonObject { ["running"] = active != null || run != null };
        if (run != null)
        {
            o["workspace"] = new JsonObject { ["id"] = run.Id, ["name"] = run.Name };
            if (run.Of > 0) { o["step"] = run.Step; o["of"] = run.Of; }
            if (run.Label != null) o["label"] = run.Label;
        }
        if (active != null)
        {
            if (o["workspace"] == null && active["target"] is JsonObject t) o["workspace"] = new JsonObject { ["id"] = t["id"]?.DeepClone(), ["name"] = t["name"]?.DeepClone() ?? "" };
            if (active["progress"] is JsonObject p) { o["step"] = p["step"]?.DeepClone(); o["of"] = p["of"]?.DeepClone(); if (p["label"] != null) o["label"] = p["label"]!.DeepClone(); }
            o["job"] = active.DeepClone();
        }
        if (last != null) o["last"] = last.DeepClone();
        return RouteResult.Ok(o);
    }

    private static RouteResult Cancel(RouteContext ctx)
    {
        var host = Host(ctx);
        var active = ctx.Jobs.List(kind: "workspace.run").FirstOrDefault(j => !Finished(j));
        var hadRun = host.CancelCurrentRun();
        if (active != null)
        {
            var job = ctx.Jobs.Cancel(active["jobId"]!.GetValue<string>()) ?? active;
            var name = active["target"]?["name"]?.GetValue<string>() ?? "the workspace";
            return RouteResult.Ok(new JsonObject { ["cancelled"] = true, ["running"] = true, ["job"] = job, ["message"] = $"Asked {name} to stop before its next app." });
        }
        if (hadRun) return RouteResult.Ok(new JsonObject { ["cancelled"] = true, ["running"] = true, ["message"] = "Asked the workspace to stop before its next app." });
        return RouteResult.Ok(new JsonObject { ["cancelled"] = false, ["running"] = false, ["message"] = "No workspace is running." });
    }

    private static RouteResult Run(RouteContext ctx)
    {
        var host = Host(ctx);
        var w = Find(ctx, host.Workspaces());
        var plan = BuildPlan(host, w);
        if (ctx.DryRun) { var d = plan.ToJson(); d["dryRun"] = true; return RouteResult.Ok(d); }
        if (w.Items.Count == 0) throw Failure.Validation($"{w.Name} has no apps yet.", Failure.Problem("items", "empty", "The workspace has no apps to run.")).Throw();
        if (plan.Needs.Count > 0) throw Permission().Throw();
        if (host.CurrentRun() is { } busy && ctx.Jobs.ActiveOfKind("workspace.run") == null) throw Failure.BusyWith($"{busy.Name} is already running.").Throw();
        var handle = ctx.Jobs.Begin("workspace.run", new JobTarget("workspace", w.Id, w.Name), singleton: true);
        var runner = new WorkspaceRunJob(handle, plan);
        if (host.StartRun(w.Clone(), runner.Hooks()) is { } failure)
        {
            handle.Fail(failure);
            throw failure.Throw();
        }
        return RouteResult.Accepted(handle);
    }
}

/// <summary>Turns what the host reports into the job: progress, one result per item, and the final result. One per run.</summary>
internal sealed class WorkspaceRunJob
{
    private readonly JobHandle handle;
    private readonly WorkspacePlanResult plan;
    private readonly object gate = new();
    private readonly Dictionary<int, WorkspaceRunItemResult> results = new();
    private bool finished;

    public WorkspaceRunJob(JobHandle handle, WorkspacePlanResult plan) { this.handle = handle; this.plan = plan; }

    public WorkspaceRunHooks Hooks() => new()
    {
        ShouldCancel = () => handle.CancelRequested,
        Begin = _ => handle.Start(),
        Step = (index, label) => handle.Progress(index + 1, plan.Entries.Count, label),
        Item = Record,
        End = Finish,
        Fail = failure => { lock (gate) finished = true; handle.Fail(failure); },
    };

    private void Record(int index, WorkspaceRunItemResult result)
    {
        if (index < 0 || index >= plan.Entries.Count) return;
        bool first;
        lock (gate) { first = !results.ContainsKey(index) && !finished; if (first) results[index] = result; }
        if (first) handle.Item(WorkspaceRunResults.ItemJson(plan.Entries[index].Item, plan.Entries[index].Name, result));
    }

    private void Finish()
    {
        var ordered = new List<WorkspaceRunItemResult>(); var stopped = new List<int>();
        lock (gate)
        {
            if (finished) return;
            finished = true;
            for (var i = 0; i < plan.Entries.Count; i++)
            {
                if (results.TryGetValue(i, out var r)) ordered.Add(r);
                else { ordered.Add(new WorkspaceRunItemResult("stopped", $"{plan.Entries[i].Name} was not run because the run was cancelled.", WorkspaceReason.StoppedBeforeRun)); stopped.Add(i); }
            }
        }
        if (stopped.Count > 0)
        {
            foreach (var i in stopped) handle.Item(WorkspaceRunResults.ItemJson(plan.Entries[i].Item, plan.Entries[i].Name, ordered[i]));
            handle.MarkCancelled();
        }
        else
        {
            var items = new JsonArray(plan.Entries.Select((e, i) => (JsonNode?)WorkspaceRunResults.ItemJson(e.Item, e.Name, ordered[i])).ToArray());
            handle.Finish(WorkspaceRunResults.Result(items, ordered));
        }
    }
}
