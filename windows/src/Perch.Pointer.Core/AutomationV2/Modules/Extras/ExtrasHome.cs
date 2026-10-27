using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// Home quick actions (docs/cli-api-v2.md section 9.1): the ordered list of ids the Home page shows, with the validation of its Edit list. Mirrors HomeApi.swift.

internal static class HomeApi
{
    public sealed record Tile(string Id, string Title, string Kind, string Summary);

    public static Tile TileOf(HomeAction a) => new(a.Id, a.Title, a.Kind == HomeActionKind.Toggle ? "toggle" : "act", a.Summary);

    public static Tile WorkspaceTile(ExtrasHomeWorkspace w) => new(HomeCatalog.WorkspacePrefix + w.Id, w.Name, "act", $"Run the workspace {w.Name}");

    /// <summary>Everything that may be chosen: the fixed actions this PC can do, then a tile for each saved workspace.</summary>
    public static List<Tile> Available(IEnumerable<ExtrasHomeWorkspace> workspaces) =>
        HomeCatalog.Actions.Where(a => a.AvailableOnWindows).Select(TileOf).Concat(workspaces.Select(WorkspaceTile)).ToList();

    public static JsonObject Json(Tile t) => new() { ["id"] = t.Id, ["title"] = t.Title, ["kind"] = t.Kind, ["summary"] = t.Summary };
}

internal sealed partial class ExtrasRoutes
{
    private static JsonObject HomeJson(IReadOnlyList<string> ids, IExtrasHost host)
    {
        var all = HomeApi.Available(host.HomeWorkspaces());
        var known = new Dictionary<string, HomeApi.Tile>();
        foreach (var t in all) known.TryAdd(t.Id, t);
        var shown = ids.Where(known.ContainsKey).Select(i => known[i]).ToList();
        return new JsonObject
        {
            ["ids"] = Strings(ids),
            ["items"] = new JsonArray(shown.Select(t => { var j = HomeApi.Json(t); j["shown"] = true; return (JsonNode?)j; }).ToArray()),
            ["available"] = new JsonArray(all.Select(t => { var j = HomeApi.Json(t); j["inUse"] = ids.Contains(t.Id); return (JsonNode?)j; }).ToArray()),
            ["default"] = Strings(HomeSettings.DefaultQuickActions),
        };
    }

    private RouteResult HomeShow(RouteContext ctx)
    {
        var host = Feature("home", ctx);
        return RouteResult.Ok(HomeJson(host.HomeQuickActions(), host));
    }

    private static void EditHomeList(IExtrasHost host, RouteContext ctx, Func<List<string>, List<string>?> change) =>
        EditResult(host.EditHome(Source(ctx), change), "Home list", "Read it again and repeat the change.");

    private static void HomeChanged(RouteContext ctx, IReadOnlyList<string> ids) =>
        ctx.Events.Publish("home.changed", new JsonObject { ["ids"] = Strings(ids), ["revision"] = ctx.Revision.Current, ["source"] = Source(ctx) });

    private RouteResult HomeSet(RouteContext ctx)
    {
        var host = Feature("home", ctx);
        if (ctx.Body["ids"] is not JsonArray list) throw Failure.Invalid("ids must be a list of quick action ids.", "wrong-type", member: "ids").Throw();
        var ids = new List<string>();
        foreach (var item in list) ids.Add(J.Str(item) ?? throw Failure.Invalid("ids must be a list of quick action ids.", "wrong-type", member: "ids").Throw());
        var known = HomeApi.Available(host.HomeWorkspaces()).Select(t => t.Id).ToHashSet();
        var problems = new List<JsonObject>();
        var seen = new HashSet<string>();
        for (var i = 0; i < ids.Count; i++)
        {
            var id = ids[i];
            if (!known.Contains(id))
            {
                var why = HomeCatalog.IsWorkspaceId(id) ? $"There is no workspace for \"{id}\"." : $"\"{id}\" is not a quick action. perch home list shows the choices.";
                problems.Add(Failure.Problem($"ids[{i}]", "unknown", why));
            }
            else if (!seen.Add(id)) problems.Add(Failure.Problem($"ids[{i}]", "duplicate", $"\"{id}\" is in the list more than once."));
        }
        if (problems.Count > 0) throw Failure.Validation("That is not a Home list.", problems.ToArray()).Throw();
        var previous = host.HomeQuickActions();
        var kept = previous.Where(p => !known.Contains(p) && !ids.Contains(p)).ToList();
        var final = ids.Concat(kept).ToList();
        var changed = !final.SequenceEqual(previous);
        var data = new JsonObject
        {
            ["ids"] = Strings(final), ["previous"] = Strings(previous), ["changed"] = changed, ["kept"] = Strings(kept), ["message"] = changed ? "Set the Home quick actions" : "Nothing to change.",
        };
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        if (changed)
        {
            var wanted = ids;
            EditHomeList(host, ctx, live => wanted.Concat(live.Where(x => !known.Contains(x) && !wanted.Contains(x))).ToList());
            HomeChanged(ctx, final);
        }
        return RouteResult.Ok(data);
    }

    private RouteResult HomeReset(RouteContext ctx)
    {
        var host = Feature("home", ctx);
        var previous = host.HomeQuickActions();
        var defaults = HomeSettings.DefaultQuickActions;
        var changed = !previous.SequenceEqual(defaults);
        var data = new JsonObject
        {
            ["ids"] = Strings(defaults), ["previous"] = Strings(previous), ["changed"] = changed, ["kept"] = new JsonArray(), ["message"] = changed ? "Reset the Home quick actions" : "Nothing to change.",
        };
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        if (changed)
        {
            EditHomeList(host, ctx, _ => defaults.ToList());
            HomeChanged(ctx, defaults);
        }
        return RouteResult.Ok(data);
    }
}
