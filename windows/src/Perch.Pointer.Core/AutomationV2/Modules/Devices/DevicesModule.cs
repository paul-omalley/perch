using System.Globalization;
using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// Devices area (contract sections 9, 10 and 13): devices (list, show, controls, rename, forget), bindings (list, show, add, set, remove, move, clear, export, import), per-app profiles (list, show, add, remove,
/// active) and a keyboard's keymap (read only). It works on the shared file format's JSON through <see cref="IDevicesHost"/>, so it never touches the app. Mirrors DevicesModule.swift: the same routes, tiers, ids and JSON.
/// The app's host sets <see cref="Ambient"/> (one runtime per app run); tests give the module a host directly.
/// </summary>
public sealed class DevicesModule : IAutomationModule
{
    /// <summary>The host the running app provides. Null until the app has attached one: then the area reports it is not available, as the stub did.</summary>
    public static volatile IDevicesHost? Ambient;

    private readonly IDevicesHost? fixedHost;
    public DevicesModule() { }
    public DevicesModule(IDevicesHost? host) { fixedHost = host; }

    public string Id => "devices";

    private IDevicesHost? HostOrNull => fixedHost ?? Ambient;
    private IDevicesHost Host => HostOrNull ?? throw Failure.Unsupported("devices", "windows", "The devices area is not available in this build.").Throw();

    internal const string SwitchingReason = "Profiles are chosen by device and front app, automatically: there is no profile to switch to.";
    internal const string UndoText = "Click Undo in the Perch window within 10 seconds (it is offered while the Perch window is open).";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => HostOrNull == null ? new Capability(false, "The devices area is not built yet.") : new Capability(true));
        b.Feature("profileSwitching", () => new Capability(false, SwitchingReason));
        b.Feature("profileRemove", () => HostOrNull == null ? new Capability(false, "The devices area is not built yet.") : new Capability(true));
        b.Feature("keyboardKeymap", () => HostOrNull is not { } h ? new Capability(false, "The devices area is not built yet.") : h.KeymapSupport() is { } why ? new Capability(false, why) : new Capability(true));
        b.Feature("keyboardKeyWrite", () => new Capability(false, "A keyboard's keys are stored in the keyboard (VIA or Vial). Writing them is not part of this release: use the Keys page."));
        b.EventType("device.connected"); b.EventType("device.disconnected"); b.EventType("device.changed"); b.EventType("binding.changed");

        b.Get("/v2/devices", DeviceList, "List devices");
        b.Get("/v2/devices/{ref}", DeviceShow, "One device with its controls");
        b.Get("/v2/devices/{ref}/controls", DeviceControls, "A device's controls");
        b.Route(new RouteDef { Method = "PATCH", Pattern = "/v2/devices/{ref}", Tier = Tier.Guarded, Handler = DeviceRename, Summary = "Rename a device", DryRun = true, BodyMembers = new[] { "name" }, BodyRequired = true });
        b.Route(new RouteDef { Method = "POST", Pattern = "/v2/devices/{ref}/forget", Tier = Tier.Destructive, Handler = DeviceForget, Summary = "Forget a device", DryRun = true });
        b.Get("/v2/bindings", BindingList, "List bindings");
        b.Route(new RouteDef { Method = "POST", Pattern = "/v2/bindings", Tier = Tier.Guarded, Handler = BindingAdd, Summary = "Add a binding", DryRun = true, Revisioned = true, BodyMembers = new[] { "device", "app", "appName", "trigger", "action", "note" }, BodyRequired = true });
        b.Route(new RouteDef { Method = "GET", Pattern = "/v2/bindings:export", Tier = Tier.Safe, Handler = BindingExport, Summary = "Export bindings", Escalation = ctx => ctx.QBool("includeSensitive") ? Tier.Guarded : Tier.Safe });
        b.Route(new RouteDef { Method = "POST", Pattern = "/v2/bindings:import", Tier = Tier.Guarded, Handler = BindingImport, Summary = "Import bindings", DryRun = true, Revisioned = true, BodyMembers = new[] { "file", "onConflict", "allowRedacted", "dryRun" }, BodyRequired = true, Escalation = ImportTier });
        b.Route(new RouteDef { Method = "POST", Pattern = "/v2/bindings:clear", Tier = Tier.Destructive, Handler = BindingClear, Summary = "Remove a device's bindings", DryRun = true, Revisioned = true, BodyMembers = new[] { "device", "app" }, BodyRequired = true });
        b.Get("/v2/bindings/{id}", BindingShow, "One binding", revisioned: true);
        b.Route(new RouteDef { Method = "PATCH", Pattern = "/v2/bindings/{id}", Tier = Tier.Guarded, Handler = BindingSet, Summary = "Change a binding", DryRun = true, Revisioned = true, BodyMembers = new[] { "trigger", "action", "note" }, BodyRequired = true });
        b.Route(new RouteDef { Method = "DELETE", Pattern = "/v2/bindings/{id}", Tier = Tier.Guarded, Handler = BindingRemove, Summary = "Remove a binding", DryRun = true, Revisioned = true });
        b.Route(new RouteDef { Method = "POST", Pattern = "/v2/bindings/{id}/move", Tier = Tier.Guarded, Handler = BindingMove, Summary = "Change a binding's place", DryRun = true, Revisioned = true, BodyMembers = new[] { "to" }, BodyRequired = true });
        b.Get("/v2/profiles", ProfileList, "List app profiles");
        b.Route(new RouteDef { Method = "POST", Pattern = "/v2/profiles", Tier = Tier.Guarded, Handler = ProfileAdd, Summary = "Give an app its own profile", DryRun = true, Revisioned = true, BodyMembers = new[] { "app", "device", "appName" }, BodyRequired = true });
        b.Get("/v2/profiles:active", ProfileActive, "What applies now, and why");
        b.Get("/v2/profiles/{ref}", ProfileShow, "One profile with its bindings");
        b.Route(new RouteDef { Method = "DELETE", Pattern = "/v2/profiles/{ref}", Tier = Tier.Destructive, Handler = ProfileRemove, Summary = "Remove an app's profile", DryRun = true, Revisioned = true });
        b.Get("/v2/keyboards/{board}/keymap", KeymapShow, "A keyboard's keymap (read only)");
    }

    // ---- shared

    private static string Source(RouteContext ctx) => ctx.Request.Header("X-Perch-Client") == "cli" ? "cli" : "api";

    private ActionContext ActionCtx()
    {
        var h = Host;
        return new ActionContext { Macros = h.Macros(), ParseShortcut = h.ParseShortcut, DescribeShortcut = h.DescribeShortcut, Support = h.ActionSupport };
    }

    private static int OrderName(string a, string b) => string.Compare(a.ToUpperInvariant(), b.ToUpperInvariant(), StringComparison.Ordinal);

    private static Task<RouteResult> Page(RouteContext ctx, IReadOnlyList<JsonNode> items)
    {
        var limit = int.TryParse(ctx.Q("limit"), NumberStyles.Integer, CultureInfo.InvariantCulture, out var l) ? Math.Min(Math.Max(l, 1), 1000) : 200;
        var offset = 0;
        if (ctx.Q("cursor") is { } c && (!int.TryParse(c, NumberStyles.Integer, CultureInfo.InvariantCulture, out offset) || offset < 0))
            return RouteResult.Fail(Failure.Invalid("cursor is from a previous reply.", "wrong-type", member: "cursor"));
        var data = new JsonObject { ["items"] = new JsonArray(items.Skip(offset).Take(limit).Select(i => (JsonNode?)i).ToArray()) };
        if (offset + limit < items.Count) data["next"] = (offset + limit).ToString(CultureInfo.InvariantCulture);
        return RouteResult.Ok(data);
    }

    private static DeviceFact FindDevice(RouteContext ctx, IEnumerable<DeviceFact> list, string text, bool record = true)
    {
        var m = Ref.Resolve(list.ToList(), text, "device", d => d.Id, d => d.Name, ctx.Fuzzy, ctx.Exact);
        if (record) ctx.Matched = m.HowName;
        return m.Item;
    }

    private static JsonObject Ids(BindingRecord r, string action) => new() { ["action"] = action, ["id"] = r.Id, ["device"] = r.Scope.Device, ["app"] = r.Scope.App };

    private static void Publish(RouteContext ctx, BindingEdit edit, bool applied)
    {
        if (!applied) return;
        foreach (var c in edit.Changes)
            ctx.Events.Publish("binding.changed", new JsonObject
            {
                ["action"] = c["action"]?.DeepClone(), ["id"] = c["id"]?.DeepClone(), ["device"] = c["device"]?.DeepClone(), ["app"] = c["app"]?.DeepClone(), ["revision"] = ctx.Revision.Current, ["source"] = Source(ctx),
            });
    }

    private static Task<RouteResult> Finish(RouteContext ctx, BindingEdit edit)
    {
        Publish(ctx, edit, !ctx.DryRun && edit.Writes);
        return RouteResult.Ok(edit.Data);
    }

    private static void PublishDevice(RouteContext ctx, string action, string id, string name, string? family) =>
        ctx.Events.Publish("device.changed", new JsonObject { ["action"] = action, ["device"] = DeviceRecords.EventDevice(id, name, family), ["revision"] = ctx.Revision.Current, ["source"] = Source(ctx) });

    private static ApiFailure Problems(string message, params JsonObject[] problems) => Failure.Validation(message, problems).Throw();

    private static JsonNode? Opt(string? s) => s == null ? null : JsonValue.Create(s);

    // ---- devices

    private Task<RouteResult> DeviceList(RouteContext ctx)
    {
        var host = Host;
        var snap = host.Bindings();
        var list = host.Devices().ToList();
        if (ctx.QBool("connected")) list = list.Where(d => d.Connected).ToList();
        if (ctx.Q("family") is { } fam)
        {
            if (!DeviceRecords.Families.Contains(fam)) return RouteResult.Fail(Failure.Invalid($"family is one of {string.Join(", ", DeviceRecords.Families)}.", "not-allowed", member: "family"));
            list = list.Where(d => d.Family == fam).ToList();
        }
        var sorted = list.OrderBy(d => d.Name, StringComparer.OrdinalIgnoreCase).ThenBy(d => d.Id, StringComparer.OrdinalIgnoreCase).ToList();
        return Page(ctx, sorted.Select(d => (JsonNode)DeviceRecords.ListEntry(d, snap)).ToList());
    }

    private Task<RouteResult> DeviceShow(RouteContext ctx)
    {
        var host = Host;
        var d = FindDevice(ctx, host.Devices(), ctx.Param("ref"));
        return RouteResult.Ok(DeviceRecords.Show(d, host.Bindings(), ActionCtx()));
    }

    private Task<RouteResult> DeviceControls(RouteContext ctx)
    {
        var d = FindDevice(ctx, Host.Devices(), ctx.Param("ref"));
        var items = d.Controls.Select(c => { var t = new TriggerRef(c.Kind, c.Value); return (JsonNode?)new JsonObject { ["trigger"] = BindingTable.TriggerView(t, d.Controls), ["hardwareId"] = BindingCodec.HardwareId(t) }; }).ToArray();
        return RouteResult.Ok(new JsonObject { ["device"] = d.Id, ["items"] = new JsonArray(items) });
    }

    private Task<RouteResult> DeviceRename(RouteContext ctx)
    {
        var host = Host;
        if (Jx.Str(ctx.Body["name"]) is not { } raw) return RouteResult.Fail(Failure.Invalid("Send {\"name\": \"...\"}.", "wrong-type", member: "name"));
        var name = raw.Trim();
        var devs = host.Devices();
        var d = FindDevice(ctx, devs, ctx.Param("ref"));
        if (name.Length == 0 || name.Length > 80)
            throw Problems("A name is 1 to 80 characters.", Failure.Problem("name", name.Length == 0 ? "empty" : "too-long", "A name is 1 to 80 characters.", null, 1, 80));
        if (!d.Renamable) throw Failure.Unsupported("deviceRename", ctx.Host.Platform, $"{d.Name} is built in: only a mouse you set up yourself can be renamed.").Throw();
        if (devs.Any(o => o.Id != d.Id && string.Equals(o.Name.Trim(), name, StringComparison.OrdinalIgnoreCase)))
            throw Problems($"Another device is already called \"{name}\".", Failure.Problem("name", "duplicate", "Another device has that name."));
        host.RenameDevice(d.Id, name, Source(ctx), !ctx.DryRun);
        if (!ctx.DryRun && d.Name != name) PublishDevice(ctx, "rename", d.Id, name, d.Family);
        var shown = d.Clone(); shown.Name = name;
        var data = DeviceRecords.ListEntry(shown, host.Bindings());
        data["previousName"] = d.Name; data["changed"] = d.Name != name;
        if (ctx.DryRun) data["dryRun"] = true;
        return RouteResult.Ok(data);
    }

    private Task<RouteResult> DeviceForget(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices();
        var d = FindDevice(ctx, devs, ctx.Param("ref"));
        if (!d.Forgettable && !ctx.PreviewOnly)
            throw Failure.Unsupported("deviceForget", ctx.Host.Platform, $"{d.Name} {(d.BuiltIn ? "is built in" : "is set up with its keyboard")}: only a mouse you set up yourself can be forgotten.").Throw();
        var snap = host.Bindings();
        var n = DeviceRecords.BindingCount(d.Id, snap); var apps = DeviceRecords.AppProfileCount(d.Id, snap);
        if (ctx.DryRun)
        {
            ctx.Effects.Add($"Forgets {d.Name} and removes it from Perch's list of devices.");
            if (d.HasOwnSettings) ctx.Effects.Add("Removes the device's own settings.");
            if (n > 0) ctx.Effects.Add($"Removes {n} binding{(n == 1 ? "" : "s")}{(apps > 0 ? $" and {apps} app profile{(apps == 1 ? "" : "s")}" : "")}.");
            ctx.UndoNote = UndoText;
        }
        var outcome = host.ForgetDevice(d.Id, Source(ctx), !ctx.DryRun);
        if (!ctx.DryRun) PublishDevice(ctx, "forget", d.Id, d.Name, d.Family);
        var data = new JsonObject
        {
            ["id"] = d.Id, ["name"] = outcome.Name,
            ["removed"] = new JsonObject { ["settings"] = outcome.RemovedSettings, ["bindings"] = outcome.RemovedBindings, ["appProfiles"] = outcome.RemovedProfiles },
        };
        if (ctx.DryRun) data["dryRun"] = true; else data["undo"] = UndoText;
        return RouteResult.Ok(data);
    }

    // ---- bindings: reading

    private static IReadOnlyList<ControlFact> ControlsOf(string? id, IEnumerable<DeviceFact> list) => list.FirstOrDefault(d => d.Id == id)?.Controls ?? new List<ControlFact>();

    private Task<RouteResult> BindingList(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices(); var snap = host.Bindings(); var actx = ActionCtx();
        string? deviceId = null;
        if (ctx.Q("device") is { Length: > 0 } dq) deviceId = FindDevice(ctx, devs, dq, false).Id;
        var app = ctx.Q("app") is { Length: > 0 } aq ? host.NormaliseApp(aq) ?? aq : null;
        TriggerRef? trigger = null;
        if (ctx.Q("trigger") is { Length: > 0 } tq)
        {
            trigger = BindingCodec.ParseTrigger(tq);
            if (trigger == null) return RouteResult.Fail(Failure.Invalid($"\"{tq}\" is not a trigger id (see perch device show).", "wrong-value", member: "trigger"));
        }
        if (ctx.QBool("effective"))
        {
            if (deviceId == null) return RouteResult.Fail(Failure.Invalid("effective=true needs a device.", "missing-member", member: "device"));
            var eff = BindingTable.Effective(snap, deviceId, app).Where(e => trigger == null || e.Record.Trigger == trigger).Select(e => (JsonNode)BindingTable.View(e.Record, ControlsOf(deviceId, devs), actx, e.Source)).ToList();
            return Page(ctx, eff);
        }
        var rows = BindingTable.Records(snap).Where(r => (deviceId == null || r.Scope.Device == deviceId) && (app == null || r.Scope.App == app) && (trigger == null || r.Trigger == trigger))
            .Select(r => (JsonNode)BindingTable.View(r, ControlsOf(r.Scope.Device, devs), actx)).ToList();
        return Page(ctx, rows);
    }

    private static BindingRecord Lookup(string text, BindingSnapshot snap)
    {
        if (BindingCodec.ParseBindingId(text) is not { } p)
            throw new Failure(ErrorCode.InvalidArgument, $"\"{text}\" is not a binding id.", new JsonObject { ["reason"] = "wrong-value", ["member"] = "id" }, "A binding id looks like istPro~~hidBit-5 (device, app, control). `perch binding list` prints them.").Throw();
        return BindingTable.Find(snap, p.Device, p.App, p.Trigger) ?? throw Failure.NotFound("binding", text).Throw();
    }

    private Task<RouteResult> BindingShow(RouteContext ctx)
    {
        var host = Host;
        var r = Lookup(ctx.Param("id"), host.Bindings());
        ctx.Matched = "id";
        return RouteResult.Ok(BindingTable.View(r, ControlsOf(r.Scope.Device, host.Devices()), ActionCtx()));
    }

    // ---- bindings: writing

    private static DeviceFact BodyDevice(RouteContext ctx, IReadOnlyList<DeviceFact> devs)
    {
        if (Jx.Str(ctx.Body["device"]) is not { Length: > 0 } text) throw Failure.Invalid("A binding belongs to a device: send \"device\".", "missing-member", member: "device").Throw();
        return FindDevice(ctx, devs, text, false);
    }

    private string? BodyApp(RouteContext ctx)
    {
        if (!ctx.Body.ContainsKey("app") || ctx.Body["app"] == null) return null;
        if (Jx.Str(ctx.Body["app"]) is not { } text || Host.NormaliseApp(text) is not { } n)
            throw Problems("That is not an app on this computer.", Failure.Problem("app", "not-an-app-here", $"An app here is named like {Host.AppExample}."));
        return n;
    }

    private static List<JsonObject> CheckTrigger(TriggerRef t, DeviceFact d, string path = "trigger")
    {
        if (d.Controls.Count > 0 && !d.Controls.Any(c => c.Kind == t.Kind && c.Value == t.Value))
            return new List<JsonObject> { Failure.Problem(path, "unknown-control", $"{d.Name} has no control {BindingCodec.TriggerId(t)}.", Jx.Strings(d.Controls.Select(c => BindingCodec.TriggerId(new TriggerRef(c.Kind, c.Value))))) };
        return new List<JsonObject>();
    }

    private Task<RouteResult> BindingAdd(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices();
        var d = BodyDevice(ctx, devs);
        var app = BodyApp(ctx);
        if (Jx.Str(ctx.Body["trigger"]) is not { } tt || BindingCodec.ParseTrigger(tt) is not { } trig)
            throw Problems("The trigger is missing or not one Perch knows.", Failure.Problem("trigger", "unreadable", "A trigger looks like hidBit-5, wheel-up, control-0x53 or gesture-30 (perch device show lists them)."));
        var problems = CheckTrigger(trig, d);
        var actx = ActionCtx();
        var built = BindingCodec.BuildAction(ctx.Body["action"]?.DeepClone(), actx);
        problems.AddRange(built.Problems);
        if (problems.Count > 0) throw Problems("That binding is not valid.", problems.ToArray());
        var action = built.Action!;
        var note = Jx.Str(ctx.Body["note"]) ?? BindingCodec.DefaultNote(action, actx);
        var scope = new BindingScope(d.Id, app);
        var id = BindingCodec.BindingId(d.Id, app, trig);
        var edit = host.EditBindings(Source(ctx), !ctx.DryRun, snap =>
        {
            if (BindingTable.Find(snap, d.Id, app, trig) != null)
                throw Problems("That control already has a binding here.", Failure.Problem("trigger", "already-bound", $"Use binding set to change {id}."));
            var work = snap.Clone();
            var own = BindingTable.Own(work, scope);
            own.Add(BindingTable.Make(trig, action, note));
            BindingTable.SetOwn(work, scope, own, Jx.Str(ctx.Body["appName"]));
            var data = BindingTable.Find(work, d.Id, app, trig) is { } rec ? BindingTable.View(rec, d.Controls, actx) : new JsonObject();
            if (ctx.DryRun) data["dryRun"] = true;
            return new BindingEdit
            {
                NewBase = BindingSnapshot.Same(work.Base, snap.Base) ? null : work.Base, NewProfiles = BindingSnapshot.Same(work.Profiles, snap.Profiles) ? null : work.Profiles, Data = data,
                Changes = { new JsonObject { ["action"] = "create", ["id"] = id, ["device"] = d.Id, ["app"] = app } },
            };
        });
        return Finish(ctx, edit);
    }

    private Task<RouteResult> BindingSet(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices(); var actx = ActionCtx();
        var body = ctx.Body;
        if (body.Count == 0) return RouteResult.Fail(Failure.Invalid("Send trigger, action or note to change.", "empty-body", member: "trigger"));
        var givenId = ctx.Param("id");
        var edit = host.EditBindings(Source(ctx), !ctx.DryRun, snap =>
        {
            var r = Lookup(givenId, snap);
            ctx.Matched = "id";
            var dev = devs.FirstOrDefault(x => x.Id == r.Scope.Device);
            var problems = new List<JsonObject>();
            var trig = r.Trigger;
            if (body["trigger"] is { } t)
            {
                if (Jx.Str(t) is { } text && BindingCodec.ParseTrigger(text) is { } parsed) trig = parsed;
                else problems.Add(Failure.Problem("trigger", "unreadable", "A trigger looks like hidBit-5, wheel-up or control-0x53."));
            }
            if (trig != r.Trigger && dev != null) problems.AddRange(CheckTrigger(trig, dev));
            var action = r.Stored["action"] ?? new JsonObject();
            if (body["action"] is { } a)
            {
                var built = BindingCodec.BuildAction(a.DeepClone(), actx);
                if (built.Ok) action = built.Action!; else problems.AddRange(built.Problems);
            }
            var note = Jx.Str(r.Stored["note"]);
            if (body.ContainsKey("note"))
            {
                if (body["note"] == null) note = null;
                else if (Jx.Str(body["note"]) is { } s) note = s;
                else problems.Add(Failure.Problem("note", "wrong-type", "note is text, or null to clear it."));
            }
            else if (body.ContainsKey("action") && Jx.Str(r.Stored["note"]) is { } old && old == BindingCodec.DefaultNote(r.Stored["action"] ?? new JsonObject(), actx)) note = BindingCodec.DefaultNote(action, actx);
            if (problems.Count > 0) throw Problems("That change is not valid.", problems.ToArray());
            var work = snap.Clone();
            var own = BindingTable.Own(work, r.Scope);
            if (trig != r.Trigger && own.Any(b => BindingTable.TriggerOf(b) == trig))
                throw Problems("That control already has a binding here.", Failure.Problem("trigger", "already-bound", $"Remove or change {BindingCodec.BindingId(r.Scope.Device, r.Scope.App, trig)} first."));
            var at = own.FindIndex(b => BindingTable.TriggerOf(b) == r.Trigger);
            if (at < 0) throw Failure.NotFound("binding", givenId).Throw();
            own[at] = BindingTable.Make(trig, action, note);
            BindingTable.SetOwn(work, r.Scope, own);
            var newId = BindingCodec.BindingId(r.Scope.Device, r.Scope.App, trig);
            var changed = !work.SameAs(snap);
            var data = BindingTable.Find(work, r.Scope.Device, r.Scope.App, trig) is { } rec ? BindingTable.View(rec, dev?.Controls ?? new List<ControlFact>(), actx) : new JsonObject();
            data["previousId"] = r.Id; data["changed"] = changed;
            if (ctx.DryRun) data["dryRun"] = true;
            var changes = new List<JsonObject>();
            if (changed)
            {
                if (newId != r.Id) { changes.Add(Ids(r, "delete")); changes.Add(new JsonObject { ["action"] = "create", ["id"] = newId, ["device"] = r.Scope.Device, ["app"] = r.Scope.App }); }
                else changes.Add(Ids(r, "update"));
            }
            return new BindingEdit
            {
                NewBase = changed && !BindingSnapshot.Same(work.Base, snap.Base) ? work.Base : null, NewProfiles = changed && !BindingSnapshot.Same(work.Profiles, snap.Profiles) ? work.Profiles : null, Data = data, Changes = changes,
            };
        });
        return Finish(ctx, edit);
    }

    private Task<RouteResult> BindingRemove(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices(); var actx = ActionCtx();
        var givenId = ctx.Param("id");
        var edit = host.EditBindings(Source(ctx), !ctx.DryRun, snap =>
        {
            var r = Lookup(givenId, snap);
            ctx.Matched = "id";
            var work = snap.Clone();
            BindingTable.SetOwn(work, r.Scope, BindingTable.Own(work, r.Scope).Where(b => BindingTable.TriggerOf(b) != r.Trigger));
            var controls = ControlsOf(r.Scope.Device, devs);
            var name = Jx.Str(BindingTable.TriggerView(r.Trigger, controls)["name"]) ?? "";
            var data = BindingTable.View(r, controls, actx);
            data["removed"] = true;
            if (ctx.DryRun) data["dryRun"] = true; else data["undo"] = UndoText;
            return new BindingEdit
            {
                NewBase = BindingSnapshot.Same(work.Base, snap.Base) ? null : work.Base, NewProfiles = BindingSnapshot.Same(work.Profiles, snap.Profiles) ? null : work.Profiles, Data = data,
                UndoMessage = $"Removed the {name} binding", Changes = { Ids(r, "delete") },
            };
        });
        return Finish(ctx, edit);
    }

    private Task<RouteResult> BindingMove(RouteContext ctx)
    {
        var host = Host;
        if (Nx.Int(ctx.Body["to"]) is not { } to) return RouteResult.Fail(Failure.Invalid("Send {\"to\": <position>} (1 is first).", "wrong-type", member: "to"));
        var givenId = ctx.Param("id");
        var actx = ActionCtx();
        var edit = host.EditBindings(Source(ctx), !ctx.DryRun, snap =>
        {
            var r = Lookup(givenId, snap);
            ctx.Matched = "id";
            var work = snap.Clone();
            var own = BindingTable.Own(work, r.Scope);
            if (to < 1 || to > own.Count) throw Problems($"There is no position {to}.", Failure.Problem("to", "out-of-range", $"to is 1 to {own.Count}.", null, 1, own.Count));
            BindingTable.SetOwn(work, r.Scope, BindingTable.Moved(own, r.Order - 1, to - 1));
            var data = BindingTable.Find(work, r.Scope.Device, r.Scope.App, r.Trigger) is { } rec ? BindingTable.View(rec, new List<ControlFact>(), actx) : new JsonObject();
            data["previousOrder"] = r.Order; data["changed"] = to != r.Order;
            if (ctx.DryRun) data["dryRun"] = true;
            var changed = to != r.Order;
            return new BindingEdit
            {
                NewBase = changed && !BindingSnapshot.Same(work.Base, snap.Base) ? work.Base : null, NewProfiles = changed && !BindingSnapshot.Same(work.Profiles, snap.Profiles) ? work.Profiles : null, Data = data,
                Changes = changed ? new List<JsonObject> { Ids(r, "move") } : new List<JsonObject>(),
            };
        });
        return Finish(ctx, edit);
    }

    // ---- clear

    private Task<RouteResult> BindingClear(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices();
        var d = BodyDevice(ctx, devs);
        var scope = new BindingScope(d.Id, BodyApp(ctx));
        var edit = host.EditBindings(Source(ctx), !ctx.DryRun, snap =>
        {
            var work = snap.Clone();
            var own = BindingTable.Records(snap).Where(r => r.Scope == scope).ToList();
            BindingTable.SetOwn(work, scope, Array.Empty<JsonNode>());
            var data = new JsonObject { ["scope"] = BindingTable.ScopeJson(scope), ["removed"] = own.Count };
            if (ctx.DryRun)
            {
                data["dryRun"] = true;
                var place = scope.App != null ? $"{d.Name} in {scope.App}" : $"{d.Name} (all apps)";
                ctx.Effects.Add($"Removes {own.Count} binding{(own.Count == 1 ? "" : "s")} from {place}.");
                ctx.UndoNote = UndoText;
            }
            else if (own.Count > 0) data["undo"] = UndoText;
            return new BindingEdit
            {
                NewBase = BindingSnapshot.Same(work.Base, snap.Base) ? null : work.Base, NewProfiles = BindingSnapshot.Same(work.Profiles, snap.Profiles) ? null : work.Profiles, Data = data,
                UndoMessage = own.Count == 0 ? null : $"Cleared {own.Count} binding{(own.Count == 1 ? "" : "s")} from {d.Name}", Changes = own.Select(r => Ids(r, "delete")).ToList(),
            };
        });
        return Finish(ctx, edit);
    }

    // ---- export and import

    private Task<RouteResult> BindingExport(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices(); var snap = host.Bindings(); var actx = ActionCtx();
        string? deviceId = null;
        if (ctx.Q("device") is { Length: > 0 } dq) deviceId = FindDevice(ctx, devs, dq, false).Id;
        var app = ctx.Q("app") is { Length: > 0 } aq ? host.NormaliseApp(aq) ?? aq : null;
        var include = ctx.QBool("includeSensitive");
        var items = new List<JsonObject>(); var sensitive = false;
        foreach (var r in BindingTable.Records(snap).Where(r => r.Scope.Device != null && (deviceId == null || r.Scope.Device == deviceId) && (app == null || r.Scope.App == app)))
        {
            var (item, s) = BindingPorts.ExportItem(r, ControlsOf(r.Scope.Device, devs), actx, include);
            items.Add(item); sensitive |= s;
        }
        return RouteResult.Ok(BindingPorts.ExportFile(items, sensitive, include, "Perch", ctx.Host.AppVersion, ctx.Host.Platform, Iso.Format(ctx.Clock.Now)));
    }

    private sealed record ImportOptions(JsonNode File, string OnConflict, bool AllowRedacted, bool Dry);

    private static ImportOptions Options(RouteContext ctx)
    {
        if (ctx.Body["file"] is not { } file) throw Failure.Invalid("Send {\"file\": <export file>}.", "missing-member", member: "file").Throw();
        var policy = ctx.Body.ContainsKey("onConflict") ? Jx.Str(ctx.Body["onConflict"]) ?? "?" : "skip";
        if (!new[] { "skip", "replace", "rename" }.Contains(policy))
            throw Problems("onConflict is skip or replace.", Failure.Problem("onConflict", "not-allowed", "Not a conflict policy.", Jx.Strings(new[] { "skip", "replace" })));
        if (ctx.Body.ContainsKey("allowRedacted") && Jx.Bool(ctx.Body["allowRedacted"]) == null) throw Failure.Invalid("allowRedacted is true or false.", "wrong-type", member: "allowRedacted").Throw();
        return new ImportOptions(file, policy, Jx.Bool(ctx.Body["allowRedacted"]) ?? false, ctx.DryRun || Jx.Bool(ctx.Body["dryRun"]) == true);
    }

    private BindingPorts.ImportOutcome OutcomeOf(ImportOptions o, IReadOnlyList<DeviceFact> devs, BindingSnapshot snap)
    {
        var host = Host;
        return BindingPorts.Plan(o.File, snap, new HashSet<string>(devs.Select(d => d.Id)), o.OnConflict, o.AllowRedacted, ActionCtx(), host.NormaliseApp, host.AppExample, id => ControlsOf(id, devs));
    }

    private Tier ImportTier(RouteContext ctx)
    {
        try
        {
            var o = Options(ctx);
            if (o.Dry || o.OnConflict != "replace") return Tier.Guarded;
            var host = Host;
            return OutcomeOf(o, host.Devices(), host.Bindings()).Replaced == 0 ? Tier.Guarded : Tier.Destructive;
        }
        catch (ApiFailure) { return Tier.Guarded; }
    }

    private Task<RouteResult> BindingImport(RouteContext ctx)
    {
        var host = Host;
        var o = Options(ctx);
        var devs = host.Devices();
        var edit = host.EditBindings(Source(ctx), !o.Dry, snap =>
        {
            var plan = OutcomeOf(o, devs, snap);
            var data = new JsonObject { ["plan"] = new JsonArray(plan.Plan.Select(p => (JsonNode?)p.DeepClone()).ToArray()), ["summary"] = plan.Summary.DeepClone() };
            if (o.Dry) data["dryRun"] = true;
            if (plan.Replaced > 0) data["undo"] = UndoText;
            if (ctx.DryRun && plan.Replaced > 0)
            {
                ctx.Effects.Add($"Replaces {plan.Replaced} existing binding{(plan.Replaced == 1 ? "" : "s")}.");
                ctx.UndoNote = UndoText;
            }
            var n = plan.NewSnap;
            return new BindingEdit
            {
                NewBase = plan.WouldChange && !BindingSnapshot.Same(n.Base, snap.Base) ? n.Base : null, NewProfiles = plan.WouldChange && !BindingSnapshot.Same(n.Profiles, snap.Profiles) ? n.Profiles : null, Data = data,
                UndoMessage = plan.Replaced > 0 ? $"Replaced {plan.Replaced} binding{(plan.Replaced == 1 ? "" : "s")} from an import" : null, Changes = plan.Changes,
            };
        });
        Publish(ctx, edit, !o.Dry && edit.Writes);
        return RouteResult.Ok(edit.Data);
    }

    // ---- profiles

    private static JsonObject ProfileEntry(BindingScope scope, string? appName, int count, IEnumerable<DeviceFact> devs) => new()
    {
        ["id"] = BindingCodec.ProfileId(scope.Device, scope.App), ["scope"] = BindingTable.ScopeView(scope, appName), ["bindingCount"] = count, ["device"] = scope.Device, ["app"] = scope.App, ["appName"] = appName,
        ["deviceName"] = scope.Device == null ? null : devs.FirstOrDefault(d => d.Id == scope.Device)?.Name,
    };

    private Task<RouteResult> ProfileList(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices(); var snap = host.Bindings();
        var appFilter = ctx.Q("app") is { } a ? host.NormaliseApp(a) ?? a : null;
        var deviceFilter = ctx.Q("device");
        var rows = BindingTable.Scopes(snap).Where(p => !p.Scope.IsEverything && (appFilter == null || p.Scope.App == appFilter) && (deviceFilter == null || p.Scope.Device == deviceFilter))
            .Select(p => (JsonNode)ProfileEntry(p.Scope, p.AppName, p.Bindings.Count, devs)).ToList();
        return Page(ctx, rows);
    }

    /// <summary>A profile by its id (<c>device~app</c>) or by a bare app id (every profile of that app).</summary>
    private List<BindingScope> ProfileScopes(string reference, BindingSnapshot snap)
    {
        var all = BindingTable.Scopes(snap).Select(s => s.Scope).Where(s => !s.IsEverything).ToList();
        if (BindingCodec.ParseProfileId(reference) is { } p) return all.Where(s => s.Device == p.Device && s.App == p.App).ToList();
        var app = Host.NormaliseApp(reference) ?? reference;
        return all.Where(s => s.App == app).ToList();
    }

    private Task<RouteResult> ProfileShow(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices(); var snap = host.Bindings(); var actx = ActionCtx();
        var reference = ctx.Param("ref");
        var found = ProfileScopes(reference, snap);
        if (found.Count == 0) throw Failure.NotFound("profile", reference).Throw();
        var appName = BindingTable.Scopes(snap).FirstOrDefault(s => s.Scope == found[0]).AppName;
        var entry = ProfileEntry(found[0], appName, BindingTable.Own(snap, found[0]).Count, devs);
        entry["bindings"] = new JsonArray(BindingTable.Records(snap).Where(r => r.Scope == found[0]).Select(r => (JsonNode?)BindingTable.View(r, ControlsOf(r.Scope.Device, devs), actx)).ToArray());
        if (found.Count > 1) entry["alsoOn"] = Jx.Strings(found.Skip(1).Select(s => BindingCodec.ProfileId(s.Device, s.App)));
        ctx.Matched = "id";
        return RouteResult.Ok(entry);
    }

    private Task<RouteResult> ProfileAdd(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices();
        if (Jx.Str(ctx.Body["app"]) is not { Length: > 0 } text) return RouteResult.Fail(Failure.Invalid("Send {\"app\": \"...\"}.", "missing-member", member: "app"));
        if (host.NormaliseApp(text) is not { } app)
            throw Problems("That is not an app on this computer.", Failure.Problem("app", "not-an-app-here", $"An app here is named like {host.AppExample}."));
        string? deviceId = null;
        if (ctx.Body.ContainsKey("device") && ctx.Body["device"] != null)
        {
            if (Jx.Str(ctx.Body["device"]) is not { } t) return RouteResult.Fail(Failure.Invalid("device is text.", "wrong-type", member: "device"));
            deviceId = FindDevice(ctx, devs, t, false).Id;
        }
        var scope = new BindingScope(deviceId, app);
        var appName = Jx.Str(ctx.Body["appName"]);
        var edit = host.EditBindings(Source(ctx), !ctx.DryRun, snap =>
        {
            if (BindingTable.ProfileIndex(snap, scope) >= 0)
                return new BindingEdit { Data = new JsonObject { ["created"] = false, ["profile"] = ProfileEntry(scope, appName, BindingTable.Own(snap, scope).Count, devs) } };
            var work = snap.Clone();
            BindingTable.SetOwn(work, scope, Array.Empty<JsonNode>(), appName);
            var data = new JsonObject { ["created"] = true, ["profile"] = ProfileEntry(scope, appName, 0, devs) };
            if (ctx.DryRun) data["dryRun"] = true;
            return new BindingEdit { NewProfiles = work.Profiles, Data = data };
        });
        return Finish(ctx, edit);
    }

    private Task<RouteResult> ProfileRemove(RouteContext ctx)
    {
        var host = Host;
        var reference = ctx.Param("ref");
        var edit = host.EditBindings(Source(ctx), !ctx.DryRun, snap =>
        {
            var found = ProfileScopes(reference, snap);
            if (found.Count == 0) throw Failure.NotFound("profile", reference).Throw();
            if (!found.All(s => s.App != null))
                throw Problems("Only an app's profile can be removed.", Failure.Problem("ref", "not-an-app-profile", "To clear a device's bindings use binding clear."));
            ctx.Matched = "id";
            var work = snap.Clone();
            var removed = 0; var changes = new List<JsonObject>();
            foreach (var s in found)
            {
                foreach (var r in BindingTable.Records(snap).Where(r => r.Scope == s)) { removed++; changes.Add(Ids(r, "delete")); }
                work.Profiles.RemoveAll(p => BindingTable.ProfileScope(p) == s);
            }
            var app = found[0].App ?? "";
            var name = BindingTable.Scopes(snap).FirstOrDefault(p => p.Scope.App == app && p.AppName != null).AppName ?? app;
            var data = new JsonObject { ["app"] = app, ["removed"] = new JsonObject { ["profiles"] = found.Count, ["bindings"] = removed } };
            if (ctx.DryRun)
            {
                data["dryRun"] = true;
                ctx.Effects.Add($"Removes the profile for {name} on {found.Count} device{(found.Count == 1 ? "" : "s")}, with {removed} binding{(removed == 1 ? "" : "s")}.");
                ctx.UndoNote = UndoText;
            }
            else data["undo"] = UndoText;
            return new BindingEdit { NewProfiles = work.Profiles, Data = data, UndoMessage = $"Removed the profile for {name}", Changes = changes };
        });
        return Finish(ctx, edit);
    }

    /// <summary>Which bindings apply now and why: the device and app that decide it, the scopes looked at from most to least specific, and the plain fact that nothing switches.</summary>
    private Task<RouteResult> ProfileActive(RouteContext ctx)
    {
        var host = Host;
        var devs = host.Devices(); var snap = host.Bindings();
        var active = host.ActiveContext();
        var deviceId = active.Device;
        if (ctx.Q("device") is { Length: > 0 } dq) deviceId = FindDevice(ctx, devs, dq, false).Id;
        var app = active.App; var appName = active.AppName;
        if (ctx.Q("app") is { Length: > 0 } aq) { app = host.NormaliseApp(aq) ?? aq; appName = BindingTable.Scopes(snap).FirstOrDefault(s => s.Scope.App == app && s.AppName != null).AppName; }
        var want = new BindingScope(deviceId, app);
        var chainScopes = BindingTable.ScopeChain(want);
        var chain = chainScopes.Select(s => (JsonNode?)new JsonObject
        {
            ["scope"] = BindingTable.ScopeJson(s), ["id"] = BindingCodec.ProfileId(s.Device, s.App),
            ["exists"] = s.IsEverything ? snap.Base.Count > 0 : BindingTable.ProfileIndex(snap, s) >= 0, ["bindingCount"] = BindingTable.Own(snap, s).Count,
        }).ToArray();
        var applies = chainScopes.Where(s => BindingTable.Own(snap, s).Count > 0).Select(s => BindingCodec.ProfileId(s.Device, s.App)).ToList();
        string reason;
        if (active.Paused) reason = "Perch is paused, so no binding runs.";
        else if (deviceId == null) reason = "No device has sent a press yet, so Perch has no device to choose bindings for. Name one with --device.";
        else if (app == null) reason = "The app in front is not known, so only the device's bindings for all apps apply.";
        else reason = applies.Count == 0 ? "Nothing is bound for this device and app: its controls do what the hardware does." : "Bindings come from the most specific profile that has the control: device and app, then the app, then the device, then everything.";
        return RouteResult.Ok(new JsonObject
        {
            ["device"] = deviceId, ["deviceName"] = devs.FirstOrDefault(d => d.Id == deviceId)?.Name, ["app"] = app, ["appName"] = appName, ["paused"] = active.Paused,
            ["chain"] = new JsonArray(chain), ["applies"] = Jx.Strings(applies), ["reason"] = reason, ["switching"] = new JsonObject { ["available"] = false, ["reason"] = SwitchingReason },
        });
    }

    // ---- keyboard keymap

    private Task<RouteResult> KeymapShow(RouteContext ctx)
    {
        var host = Host;
        var boards = host.Devices().Where(d => d.Family == "keyboard").ToList();
        var board = FindDevice(ctx, boards, ctx.Param("board"));
        int? layer = null;
        if (ctx.Q("layer") is { } l)
        {
            if (!int.TryParse(l, NumberStyles.None, CultureInfo.InvariantCulture, out var n)) return RouteResult.Fail(Failure.Invalid("layer is a number from 0.", "wrong-type", member: "layer"));
            layer = n;
        }
        var result = host.Keymap(board.Id);
        switch (result.Kind)
        {
            case KeymapKind.UnknownBoard: throw Failure.NotFound("board", ctx.Param("board")).Throw();
            case KeymapKind.NotAvailable: throw Failure.Unsupported("keyboardKeymap", ctx.Host.Platform, result.Reason ?? "The keymap is not available.").Throw();
        }
        var k = result.Info!;
        if (layer is { } ly && ly >= k.Layers)
            throw Problems($"{k.Name} has {k.Layers} layers.", Failure.Problem("layer", "out-of-range", $"layer is 0 to {k.Layers - 1}.", null, 0, k.Layers - 1));
        JsonNode Rows(int i) => new JsonArray(k.Keys[i].Select(row => (JsonNode?)new JsonArray(row.Select(s => (JsonNode?)(s == null ? null : JsonValue.Create(s))).ToArray())).ToArray());
        var o = new JsonObject { ["board"] = k.Board, ["name"] = k.Name, ["layers"] = k.Layers, ["rows"] = k.Rows, ["columns"] = k.Columns, ["writable"] = false };
        if (layer is { } one) { o["layer"] = one; o["keys"] = Rows(one); }
        else o["keys"] = new JsonArray(Enumerable.Range(0, k.Keys.Count).Select(i => (JsonNode?)Rows(i)).ToArray());
        return RouteResult.Ok(o);
    }
}
