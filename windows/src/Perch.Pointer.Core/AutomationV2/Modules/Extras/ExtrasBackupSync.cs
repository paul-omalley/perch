using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// Backups and sync (docs/cli-api-v2.md section 9.1). A request never names a path: a backup is one of the files the backup folder holds, found by the one lookup rule.
// Nothing here takes or returns a password, passphrase, header or token. Mirrors BackupSyncApi.swift.

internal sealed partial class ExtrasRoutes
{
    private static JsonObject BackupFileJson(ExtrasBackupFile f, RouteContext ctx) =>
        new() { ["id"] = f.Name, ["name"] = f.Name, ["date"] = Stamp(ctx, f.Date), ["size"] = f.Size, ["automatic"] = f.Automatic };

    /// <summary>Newest first, then by name.</summary>
    private static List<ExtrasBackupFile> SortedFiles(IExtrasHost host) =>
        host.BackupFiles().OrderByDescending(f => f.Date).ThenBy(f => f.Name, StringComparer.Ordinal).ToList();

    private static ExtrasBackupFile LookupBackup(IExtrasHost host, RouteContext ctx) =>
        ctx.Resolve(SortedFiles(host), ctx.Param("ref"), "backup", f => f.Name, f => f.Name);

    private RouteResult BackupList(RouteContext ctx)
    {
        var host = Feature("backup", ctx);
        var s = host.BackupSettings();
        var files = SortedFiles(host);
        var extra = new JsonObject
        {
            ["folder"] = new JsonObject { ["path"] = s.Path, ["isDefault"] = s.IsDefault, ["exists"] = s.Exists }, ["automatic"] = s.Automatic, ["keep"] = s.Keep,
            ["includeMacros"] = s.IncludeMacros, ["hasSavedPassphrase"] = s.HasSavedPassphrase,
        };
        if (files.Count > 0) extra["lastBackup"] = Stamp(ctx, files[0].Date);
        return Page(ctx, files.Select(f => (JsonNode?)BackupFileJson(f, ctx)).ToList(), extra);
    }

    private RouteResult BackupShow(RouteContext ctx)
    {
        var host = Feature("backup", ctx);
        var file = LookupBackup(host, ctx);
        var info = Inspect(host, file);
        return RouteResult.Ok(InspectJson(file, info, ctx));
    }

    private static ExtrasBackupInspect Inspect(IExtrasHost host, ExtrasBackupFile file)
    {
        var r = host.BackupInspect(file.Name);
        return r.IsOk ? r.Value! : throw r.Failure!.Throw();
    }

    private static JsonObject InspectJson(ExtrasBackupFile file, ExtrasBackupInspect info, RouteContext ctx)
    {
        var o = BackupFileJson(file, ctx);
        o["createdAt"] = Stamp(ctx, info.CreatedAt);
        if (info.Host != null) o["host"] = info.Host;
        if (info.AppVersion != null) o["appVersion"] = info.AppVersion;
        o["itemCount"] = info.ItemCount;
        o["macros"] = info.Macros;
        o["changes"] = new JsonArray(info.Changes.Select(c => (JsonNode?)new JsonObject { ["item"] = c.Item, ["kind"] = c.Kind, ["details"] = Strings(c.Details ?? Array.Empty<string>()) }).ToArray());
        o["wouldChange"] = info.Changes.Count;
        return o;
    }

    private RouteResult BackupCreate(RouteContext ctx)
    {
        var host = Feature("backup", ctx);
        var handle = ctx.Jobs.Begin("backup.create", new JobTarget("backup", "new", "New backup"), singleton: true);
        handle.Start();
        var clock = ctx.Clock;
        host.BackupCreate(result =>
        {
            if (!result.IsOk) { handle.Fail(result.Failure!); return; }
            var made = result.Value!;
            var offset = clock.Now.Offset;
            handle.Finish(new JsonObject
            {
                ["status"] = "ok",
                ["backup"] = new JsonObject { ["id"] = made.File.Name, ["name"] = made.File.Name, ["size"] = made.File.Size, ["automatic"] = made.File.Automatic, ["date"] = Iso.Format(made.File.Date.ToOffset(offset)) },
                ["notes"] = Strings(made.Notes ?? Array.Empty<string>()),
            });
        });
        return RouteResult.Accepted(handle);
    }

    private static string? MacrosWords(string macros) => macros switch
    {
        "sealed-openable" => "Sealed macros are opened with the passphrase saved on this computer.",
        "sealed-needs-passphrase" => "Sealed macros stay out: they need a passphrase, which the API never takes.",
        _ => null,
    };

    /// <summary>What an unconfirmed restore says it would do (the router puts it in <c>needs-confirmation</c>).</summary>
    private void BackupRestorePlan(IExtrasHost host, RouteContext ctx, out JsonObject plan)
    {
        ctx.UndoNote = "A safety copy of your settings is saved first, and each mouse's history gets a snapshot. Keyboards are not touched.";
        ExtrasBackupFile file;
        try { file = LookupBackup(host, ctx); }
        catch (ApiFailure)
        {
            ctx.Effects.Add("Replaces this computer's settings with a backup.");
            plan = new JsonObject();
            return;
        }
        ctx.Effects.Add($"Replaces this computer's shared settings, names and profiles with the backup made on {Stamp(ctx, file.Date)[..10]}.");
        ctx.Effects.Add("Saves a safety copy of your settings and a history snapshot of each mouse first.");
        ctx.Effects.Add("Keyboards in the backup are set aside for you to decide on in the app: nothing is written to a keyboard.");
        var changes = 0;
        var r = host.BackupInspect(file.Name);
        if (r.IsOk)
        {
            changes = r.Value!.Changes.Count;
            if (MacrosWords(r.Value.Macros) is { } w) ctx.Effects.Add(w);
        }
        plan = new JsonObject { ["backup"] = file.Name, ["wouldChange"] = changes };
    }

    private RouteResult BackupRestore(RouteContext ctx)
    {
        var host = Feature("backup", ctx);
        if (ctx.PreviewOnly) { BackupRestorePlan(host, ctx, out var plan); return RouteResult.Ok(plan); }
        var file = LookupBackup(host, ctx);
        if (ctx.DryRun)
        {
            var preview = InspectJson(file, Inspect(host, file), ctx);
            preview["dryRun"] = true;
            return RouteResult.Ok(preview);
        }
        var handle = ctx.Jobs.Begin("backup.restore", new JobTarget("backup", file.Name, file.Name), singleton: true);
        handle.Start();
        host.BackupRestore(file.Name, result =>
        {
            if (!result.IsOk) { handle.Fail(result.Failure!); return; }
            var r = result.Value!;
            var o = new JsonObject
            {
                ["status"] = r.Macros == "left-out" ? "partial" : "ok", ["settingsChanged"] = r.SettingsChanged, ["names"] = r.Names, ["keyboardsWaiting"] = Strings(r.KeyboardsWaiting ?? Array.Empty<string>()),
                ["macros"] = r.Macros, ["notes"] = Strings(r.Notes ?? Array.Empty<string>()),
            };
            if (r.SafetyCopy != null) o["safetyCopy"] = r.SafetyCopy;
            handle.Finish(o);
        });
        return RouteResult.Accepted(handle);
    }

    // ---- sync

    private static JsonObject SyncJson(ExtrasSyncStatus s, RouteContext ctx)
    {
        var o = new JsonObject
        {
            ["enabled"] = s.Enabled, ["configured"] = s.Configured, ["state"] = s.State, ["conflicts"] = s.Conflicts,
            ["settings"] = new JsonObject { ["enabled"] = "computer.sync.enabled", ["folder"] = "computer.sync.folder" },
        };
        if (s.LastSynced is { } d) o["lastSynced"] = Stamp(ctx, d);
        if (!string.IsNullOrEmpty(s.Detail)) o["detail"] = SecretFilter.Redact(s.Detail).Text;
        if (!string.IsNullOrEmpty(s.Error)) o["error"] = SecretFilter.Redact(s.Error).Text;
        if (!string.IsNullOrEmpty(s.Host)) o["host"] = SecretFilter.HostOnly(s.Host);
        return o;
    }

    private RouteResult SyncStatus(RouteContext ctx) => RouteResult.Ok(SyncJson(Feature("sync", ctx).SyncStatus(), ctx));

    private RouteResult SyncNow(RouteContext ctx)
    {
        var host = Feature("sync", ctx);
        var s = host.SyncStatus();
        if (!s.Enabled) throw (Failure.Validation("Sync is off.", Failure.Problem("sync", "off", "Sync is off.")) with { Hint = "Turn it on in Backup and Sync (computer.sync.enabled)." }).Throw();
        if (!s.Configured) throw (Failure.Validation("Sync is not set up.", Failure.Problem("sync", "not-configured", "Sync is not set up.")) with { Hint = "Set up the server in Backup and Sync." }).Throw();
        var handle = ctx.Jobs.Begin("sync.now", new JobTarget("sync", "sync", "Sync"), singleton: true);
        handle.Start();
        var clock = ctx.Clock;
        string At(DateTimeOffset d) => Iso.Format(d.ToOffset(clock.Now.Offset));
        host.SyncNow(result =>
        {
            if (!result.IsOk)
            {
                var f = result.Failure!;
                handle.Fail(new Failure(f.Code, SecretFilter.Redact(f.Message).Text, f.Details, f.Hint));
                return;
            }
            var after = result.Value!;
            switch (after.State)
            {
                case "error":
                    handle.Fail(new Failure(ErrorCode.Internal, SecretFilter.Redact(after.Error ?? "Sync failed.").Text));
                    break;
                case "conflicts":
                case "needs-choice":
                {
                    var o = new JsonObject { ["status"] = "partial", ["state"] = after.State, ["conflicts"] = after.Conflicts, ["message"] = "Sync needs you to choose in the app." };
                    if (after.LastSynced is { } d) o["lastSynced"] = At(d);
                    handle.Finish(o);
                    break;
                }
                default:
                {
                    var o = new JsonObject { ["status"] = "ok", ["state"] = after.State };
                    if (after.LastSynced is { } d) o["lastSynced"] = At(d);
                    if (!string.IsNullOrEmpty(after.Detail)) o["detail"] = SecretFilter.Redact(after.Detail).Text;
                    handle.Finish(o);
                    break;
                }
            }
        });
        return RouteResult.Accepted(handle);
    }
}
