using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// History snapshots, device health, Mirror cameras and the break timer (docs/cli-api-v2.md section 9.1). Mirrors HistoryHealthApi.swift.

internal sealed partial class ExtrasRoutes
{
    // ---- history

    private static JsonObject DeviceRef(ExtrasHistoryDevice d) => new() { ["id"] = d.Id, ["name"] = d.Name };

    private static ExtrasHistoryDevice LookupDevice(IExtrasHost host, RouteContext ctx) =>
        ctx.Resolve(host.HistoryDevices(), ctx.Param("device"), "device", d => d.Id, d => d.Name);

    private static string SnapshotName(ExtrasHistorySnapshot s, RouteContext ctx) => Stamp(ctx, s.Date);

    private static List<ExtrasHistorySnapshot> SnapshotList(IExtrasHost host, ExtrasHistoryDevice device) =>
        host.HistorySnapshots(device.Id).OrderByDescending(s => s.Date).ThenBy(s => s.Id, StringComparer.Ordinal).ToList();

    private static ExtrasHistorySnapshot LookupSnapshot(IExtrasHost host, RouteContext ctx, ExtrasHistoryDevice device) =>
        ctx.Resolve(SnapshotList(host, device), ctx.Param("snapshot"), "snapshot", s => s.Id, s => SnapshotName(s, ctx));

    private static JsonObject SnapshotJson(ExtrasHistorySnapshot s, RouteContext ctx)
    {
        var o = new JsonObject { ["id"] = s.Id, ["date"] = Stamp(ctx, s.Date), ["reason"] = s.Reason };
        if (!string.IsNullOrEmpty(s.Note)) o["note"] = s.Note;
        return o;
    }

    private RouteResult HistoryList(RouteContext ctx)
    {
        var host = Feature("history", ctx);
        var devices = host.HistoryDevices().OrderBy(d => d.Name, StringComparer.OrdinalIgnoreCase).ThenBy(d => d.Id, StringComparer.OrdinalIgnoreCase).ToList();
        return Page(ctx, devices.Select(d =>
        {
            var o = new JsonObject { ["device"] = DeviceRef(d), ["kind"] = d.Kind, ["count"] = d.Count };
            if (d.Latest is { } l) o["latest"] = Stamp(ctx, l);
            return (JsonNode?)o;
        }).ToList());
    }

    private RouteResult HistoryDevice(RouteContext ctx)
    {
        var host = Feature("history", ctx);
        var d = LookupDevice(host, ctx);
        var rows = SnapshotList(host, d).Select(s => (JsonNode?)SnapshotJson(s, ctx)).ToList();
        var device = DeviceRef(d);
        device["kind"] = d.Kind;
        return Page(ctx, rows, new JsonObject { ["device"] = device });
    }

    private RouteResult HistoryShow(RouteContext ctx)
    {
        var host = Feature("history", ctx);
        var d = LookupDevice(host, ctx);
        var s = LookupSnapshot(host, ctx, d);
        var cmp = host.HistoryCompare(d.Id, s.Id) ?? new ExtrasHistoryComparison(Array.Empty<string>(), false, "The device cannot be read right now.");
        var o = SnapshotJson(s, ctx);
        o["device"] = DeviceRef(d);
        o["changes"] = Strings(cmp.Changes);
        o["wouldChange"] = cmp.Changes.Count;
        o["restorable"] = cmp.Restorable;
        if (cmp.RestoreNote != null) o["restoreNote"] = cmp.RestoreNote;
        return RouteResult.Ok(o);
    }

    private RouteResult HistorySave(RouteContext ctx)
    {
        var host = Feature("history", ctx);
        var note = Text(ctx.Body, "note")?.Trim();
        var d = LookupDevice(host, ctx);
        var saved = host.HistorySave(d.Id, string.IsNullOrEmpty(note) ? null : note);
        if (!saved.IsOk) throw saved.Failure!.Throw();
        return RouteResult.Ok(new JsonObject { ["snapshot"] = SnapshotJson(saved.Value!, ctx), ["device"] = DeviceRef(d), ["message"] = $"Saved a snapshot of {d.Name}" }, 201);
    }

    private RouteResult HistoryRestore(RouteContext ctx)
    {
        var host = Feature("history", ctx);
        if (ctx.PreviewOnly) return RestorePreview(host, ctx);
        var d = LookupDevice(host, ctx);
        var s = LookupSnapshot(host, ctx, d);
        var cmp = host.HistoryCompare(d.Id, s.Id);
        if (ctx.DryRun)
            return RouteResult.Ok(new JsonObject
            {
                ["dryRun"] = true, ["device"] = DeviceRef(d), ["snapshot"] = SnapshotJson(s, ctx), ["changes"] = Strings(cmp?.Changes ?? Array.Empty<string>()),
                ["wouldChange"] = cmp?.Changes.Count ?? 0, ["restorable"] = cmp?.Restorable ?? false,
            });
        if (cmp is { Restorable: false })
        {
            var why = cmp.RestoreNote ?? "That device cannot be restored now.";
            throw Failure.Validation(why, Failure.Problem("device", "not-restorable", why)).Throw();
        }
        var handle = ctx.Jobs.Begin("history.restore", new JobTarget("device", d.Id, d.Name), singleton: true);
        handle.Start();
        host.HistoryRestore(d.Id, s.Id, result =>
        {
            if (!result.IsOk) { handle.Fail(result.Failure!); return; }
            var r = result.Value!;
            var remaining = r.Remaining ?? Array.Empty<string>();
            handle.Finish(new JsonObject
            {
                ["status"] = remaining.Count == 0 ? "ok" : "partial", ["changed"] = r.Changed, ["remaining"] = Strings(remaining), ["notes"] = Strings(r.Notes ?? Array.Empty<string>()), ["savedBefore"] = true,
            });
        });
        return RouteResult.Accepted(handle);
    }

    /// <summary>What an unconfirmed restore says it would do (the router puts it in <c>needs-confirmation</c>).</summary>
    private RouteResult RestorePreview(IExtrasHost host, RouteContext ctx)
    {
        ctx.UndoNote = "The current state is saved first as a \"Before a restore\" snapshot; restoring that one puts it back.";
        ExtrasHistoryDevice d; ExtrasHistorySnapshot s;
        try { d = LookupDevice(host, ctx); s = LookupSnapshot(host, ctx, d); }
        catch (ApiFailure)
        {
            ctx.Effects.Add("Restores a device's settings from a snapshot.");
            return RouteResult.Ok(new JsonObject());
        }
        var cmp = host.HistoryCompare(d.Id, s.Id);
        var n = cmp?.Changes.Count ?? 0;
        ctx.Effects.Add($"Puts {d.Name} back the way it was on {Stamp(ctx, s.Date)[..10]}: {Plural(n, "change")}.");
        ctx.Effects.Add("Saves the current state first as a \"Before a restore\" snapshot.");
        if (d.Kind == "keyboard") ctx.Effects.Add("Writes the keyboard's own memory: it must be plugged in by cable, and it can take a while.");
        return RouteResult.Ok(new JsonObject { ["device"] = d.Id, ["snapshot"] = s.Id, ["wouldChange"] = n });
    }

    // ---- health

    private static JsonObject HealthJson(ExtrasHealth h, RouteContext ctx)
    {
        var o = new JsonObject { ["device"] = new JsonObject { ["id"] = h.DeviceId, ["name"] = h.Name }, ["connected"] = h.Connected };
        if (h.BatteryPercent is { } p)
        {
            var b = new JsonObject { ["percent"] = p, ["charging"] = h.Charging, ["readings"] = h.Readings };
            if (h.Since is { } since) b["since"] = Stamp(ctx, since);
            if (h.LastReading is { } last) b["lastReading"] = Stamp(ctx, last);
            if (h.HoursLeft is { } hours)
            {
                b["hoursLeft"] = Math.Round(hours * 10, MidpointRounding.AwayFromZero) / 10;
                b["daysLeft"] = Math.Round(hours / 24 * 10, MidpointRounding.AwayFromZero) / 10;
            }
            o["battery"] = b;
        }
        if (h.KeyUse is { } k)
            o["keyUse"] = k.Counting ? new JsonObject { ["counting"] = true, ["days"] = k.Days, ["presses"] = k.Presses, ["suspectedDoubleTypes"] = k.SuspectedDoubleTypes } : new JsonObject { ["counting"] = false };
        return o;
    }

    private static List<ExtrasHealth> HealthItems(IExtrasHost host) =>
        host.Health().Where(h => h.BatteryPercent != null || h.KeyUse != null).OrderBy(h => h.Name, StringComparer.OrdinalIgnoreCase).ThenBy(h => h.DeviceId, StringComparer.OrdinalIgnoreCase).ToList();

    private RouteResult HealthList(RouteContext ctx) =>
        Page(ctx, HealthItems(Feature("health", ctx)).Select(h => (JsonNode?)HealthJson(h, ctx)).ToList());

    private RouteResult HealthShow(RouteContext ctx)
    {
        var items = HealthItems(Feature("health", ctx));
        var h = ctx.Resolve(items, ctx.Param("device"), "device", x => x.DeviceId, x => x.Name);
        return RouteResult.Ok(HealthJson(h, ctx));
    }

    // ---- Mirror cameras and the break timer

    private RouteResult MirrorCameras(RouteContext ctx)
    {
        var info = Feature("mirror", ctx).MirrorCameras();
        var rows = info.Cameras.OrderBy(c => c.Name, StringComparer.OrdinalIgnoreCase).ThenBy(c => c.Id, StringComparer.OrdinalIgnoreCase)
            .Select(c => (JsonNode?)new JsonObject { ["id"] = c.Id, ["name"] = c.Name, ["selected"] = c.Id == info.Selected }).ToList();
        return Page(ctx, rows, new JsonObject { ["selected"] = info.Selected is { } s ? JsonValue.Create(s) : null, ["permission"] = info.Permission });
    }

    private RouteResult BreakStatus(RouteContext ctx)
    {
        var b = Feature("breakTimer", ctx).BreakStatus();
        var o = new JsonObject { ["on"] = b.Phase != "idle", ["phase"] = b.Phase };
        if (b.Phase == "running" && b.SecondsLeft is { } left)
        {
            o["secondsLeft"] = left;
            o["endsAt"] = Stamp(ctx, ctx.Clock.Now.AddSeconds(left));
        }
        if (b.Phase == "expired" && b.OverSeconds is { } over) o["overSeconds"] = over;
        return RouteResult.Ok(o);
    }
}
