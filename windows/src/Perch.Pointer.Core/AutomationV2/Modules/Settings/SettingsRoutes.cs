using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// The routes of the settings area (docs/cli-api-v2.md sections 8.3, 10 and 13). Every write goes through <see cref="ISettingsHost.Apply"/>, which the app implements over the same
/// engine update the settings window uses, so validation, persistence, undo, sync and the revision and setting.changed happen as for a click. The Swift twin is SettingsRoutes.swift.
/// </summary>
internal sealed partial class SettingsRoutes
{
    private readonly Func<ISettingsHost?> hostFn;
    private readonly SettingsRegistry registry;

    public SettingsRoutes(Func<ISettingsHost?> host, SettingsRegistry registry) { hostFn = host; this.registry = registry; }

    private ISettingsHost Host => hostFn() ?? throw Failure.Unsupported("settings", "windows", "The settings area is not built yet.").Throw();

    public IEnumerable<RouteDef> Routes()
    {
        yield return new RouteDef { Method = "GET", Pattern = "/v2/settings", Revisioned = true, Handler = ctx => List(ctx), Summary = "List the settings" };
        yield return new RouteDef { Method = "GET", Pattern = "/v2/settings/{key}", Revisioned = true, Handler = ctx => Describe(ctx), Summary = "One setting and its value" };
        yield return new RouteDef { Method = "PUT", Pattern = "/v2/settings/{key}", Async = true, DryRun = true, Revisioned = true, BodyMembers = new[] { "value", "scope" }, BodyRequired = true,
            Escalation = ctx => TierOfKey(ctx.Params.GetValueOrDefault("key")), Handler = ctx => Set(ctx), Summary = "Change a setting" };
        yield return new RouteDef { Method = "DELETE", Pattern = "/v2/settings/{key}", DryRun = true, Revisioned = true,
            Escalation = ctx => TierOfKey(ctx.Params.GetValueOrDefault("key")), Handler = ctx => ResetOne(ctx), Summary = "Put a setting back to its default" };
        foreach (var prefix in new[] { "/v2/settings:", "/v2/settings/" })
        {
            yield return new RouteDef { Method = "POST", Pattern = prefix + "validate", BodyMembers = new[] { "changes" }, BodyRequired = true, Handler = ctx => Validate(ctx), Summary = "Check a batch without changing anything" };
            yield return new RouteDef { Method = "POST", Pattern = prefix + "apply", DryRun = true, Revisioned = true, BodyMembers = new[] { "changes", "ifMatch" }, BodyRequired = true,
                Escalation = ctx => TierOfChanges(ctx.Body["changes"]), Handler = ctx => Apply(ctx), Summary = "Apply a batch, all or nothing" };
            yield return new RouteDef { Method = "POST", Pattern = prefix + "reset", DryRun = true, Revisioned = true, BodyMembers = new[] { "keys", "key", "section", "scope", "device", "all", "ifMatch" }, BodyRequired = true,
                Escalation = ctx => TierOfReset(ctx), Handler = ctx => Reset(ctx), Summary = "Reset keys, a section or everything" };
            yield return new RouteDef { Method = "GET", Pattern = prefix + "diff", Revisioned = true, Handler = ctx => Diff(ctx), Summary = "Settings that differ from their defaults" };
            yield return new RouteDef { Method = "GET", Pattern = prefix + "export", Revisioned = true, Handler = ctx => Export(ctx), Summary = "Export settings" };
            yield return new RouteDef { Method = "POST", Pattern = prefix + "import", DryRun = true, Revisioned = true, BodyMembers = new[] { "file", "onConflict", "allowRedacted" }, BodyRequired = true,
                Escalation = ctx => TierOfImport(ctx), Handler = ctx => Import(ctx), Summary = "Import settings" };
        }
    }

    // ---- small helpers

    private Tier TierOfKey(string? name) => name != null && registry.Find(name) is { } d ? d.Tier : Tier.Safe;

    private Tier TierOfChanges(JsonNode? changes)
    {
        var t = Tier.Safe;
        foreach (var c in (changes as JsonArray) ?? new JsonArray())
            if (c is JsonObject o && Jx.Str(o["key"]) is { } k && registry.Find(k) is { } d) t = Tiers.Max(t, d.Tier);
        return t;
    }

    private static string Source(RouteContext ctx) => ctx.Request.Header("X-Perch-Client") == "cli" ? "cli" : (ctx.Channel == Channel.Token ? "api" : Tiers.ChannelName(ctx.Channel));

    private static JsonObject ScopeJson(SettingDescriptor d, string? device, bool? inherited = null)
    {
        if (d.ScopeKind == "computer") return new JsonObject { ["kind"] = "computer" };
        if (device != null && d.TakesDevice)
        {
            var s = new JsonObject { ["kind"] = "device", ["device"] = device };
            if (inherited != null && d.InheritsGlobal) s["inherited"] = inherited;
            return s;
        }
        return new JsonObject { ["kind"] = "global" };
    }

    private static JsonNode? C(JsonNode? n) => n?.DeepClone();
    private static Failure Busy() => new(ErrorCode.Busy, "Perch's main thread did not answer in time.", null, "Try again in a moment.");
    private static RouteResult Ok(JsonObject data) => RouteResult.Ok(data);
    private static RouteResult Fail(Failure f) => RouteResult.Fail(f);

    // ---- key and scope

    private (SettingDescriptor D, bool Alias) ResolveKey(string name, string platform)
    {
        if (registry.Find(name) is not { } d)
            throw new Failure(ErrorCode.NotFound, $"There is no setting called \"{name}\".", new JsonObject { ["kind"] = "setting", ["ref"] = name },
                registry.Suggestion(name) is { } s ? $"Did you mean {s}? perch setting list shows them all." : "perch setting list shows them all.").Throw();
        if (!d.Available(platform))
        {
            var other = d.Platforms.FirstOrDefault() ?? "another platform";
            throw Failure.Unsupported(d.Key, platform, $"{d.Key} is a {(other == "mac" ? "Mac" : "Windows")} setting.").Throw();
        }
        return (d, !d.Lower.Equals(name.Trim().ToLowerInvariant(), StringComparison.Ordinal));
    }

    private static bool ValidDeviceId(string s) => s.Length is > 0 and <= 64 && s.All(c => char.IsAscii(c) && (char.IsLetterOrDigit(c) || c is '.' or '_' or '-'));

    /// <summary>The device a request is about, from ?device= and a body scope, checked against what the key allows. Null is the shared value (or this computer).</summary>
    private string? ResolveDevice(SettingDescriptor d, string? query, JsonNode? scope)
    {
        var device = query;
        if (scope != null)
        {
            if (scope is not JsonObject o || Jx.Str(o["kind"]) is not { } kind || kind is not ("global" or "computer" or "device"))
                throw Failure.Invalid("scope is {\"kind\": \"global\"}, {\"kind\": \"computer\"} or {\"kind\": \"device\", \"device\": \"<id>\"}.", "scope", member: "scope").Throw();
            if (o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal).FirstOrDefault(k => k is not ("kind" or "device")) is { } extra)
                throw Failure.Invalid($"Unknown member \"{extra}\" in scope.", "unknown-member", member: "scope").Throw();
            if (kind == "device")
            {
                if (Jx.Str(o["device"]) is not { Length: > 0 } id) throw Failure.Invalid("A device scope needs a device id.", "scope", member: "scope").Throw();
                if (query != null && query != id) throw Failure.Invalid("scope and ?device= name different devices.", "scope", member: "scope").Throw();
                device = id;
            }
            else
            {
                if (query != null) throw Failure.Invalid("scope and ?device= disagree.", "scope", member: "scope").Throw();
                if ((d.ScopeKind == "computer" && kind != "computer") || (d.ScopeKind != "computer" && kind == "computer"))
                    throw Failure.Invalid($"{d.Key} is not a {kind} setting.", "scope", member: "scope").Throw();
            }
        }
        if (d.ScopeKind is "computer" or "global")
        {
            if (device != null) throw Failure.Invalid($"{d.Key} applies to {(d.ScopeKind == "computer" ? "this computer" : "everything")}, not to one device.", "scope", member: "device", hint: "Leave the device out.").Throw();
            return null;
        }
        if (d.ScopeKind != "device") throw Failure.Invalid($"{d.Key} cannot be given a scope.", "scope", member: "scope").Throw();
        if (device != null)
        {
            if (!ValidDeviceId(device)) throw Failure.Invalid($"\"{device}\" is not a device id.", "scope", member: "device").Throw();
            if (Host.DeviceIds() is { } known && !known.Contains(device))
                throw new Failure(ErrorCode.NotFound, $"There is no device called \"{device}\".", new JsonObject { ["kind"] = "device", ["ref"] = device }, "perch device list shows them.").Throw();
        }
        else if (d.NeedsDevice)
            throw Failure.Invalid($"{d.Key} is a setting of one device.", "scope", member: "device", hint: "Add --device <id> (?device=<id>); perch device list shows the ids.").Throw();
        return device;
    }

    private sealed class Candidate
    {
        public required SettingDescriptor D { get; init; }
        public required SettingRef Ref { get; init; }
        public JsonNode? Value { get; set; }
        public bool Alias { get; init; }
    }

    private (SettingDescriptor D, string? Device, bool Alias) Target(string key, bool writing, JsonNode? scope, string? device, bool batch, string platform)
    {
        var (d, alias) = ResolveKey(key, platform);
        if (d.Secret)
            throw new Failure(ErrorCode.TierDenied, $"{d.Key} is a secret: it can never be set through the API.", new JsonObject { ["tier"] = "guarded", ["channel"] = "token", ["reason"] = "secret" }, "Change this in the Perch app.").Throw();
        if (d.ReadOnly)
            throw new Failure(ErrorCode.TierDenied, $"{d.Key} can be read but not changed through the API.", new JsonObject { ["tier"] = "guarded", ["channel"] = "token", ["reason"] = "read-only" }, "Change this in the Perch app.").Throw();
        if (batch && d.IsHardwareWrite && writing)
            throw Failure.Invalid($"{d.Key} writes the device itself, so it cannot be in a batch.", "hardware-write", member: "key", hint: $"Set it on its own: perch setting set {d.Key} <value> --device <id>.").Throw();
        return (d, ResolveDevice(d, device, scope), alias);
    }

    private Candidate Prepare(string key, JsonNode? value, JsonNode? scope, string? device, bool coerce, bool batch, string platform)
    {
        var (d, dev, alias) = Target(key, value != null, scope, device, batch, platform);
        var v = value;
        if (coerce && Jx.Str(v) is { } text && d.Type != "string" && d.Type != "color") v = SettingValidation.Coerce(d, text);
        if (alias) v = SettingValidation.LegacyValue(d.Key, v);
        var c = SettingValidation.Check(d, v);
        if (!c.Ok) throw Failure.Validation(Jx.Str(c.Problems!.First?["message"]) ?? "That value is not allowed.", c.Problems!.List.ToArray()).Throw();
        return new Candidate { D = d, Ref = new SettingRef(d.Key, dev), Value = c.Value, Alias = alias };
    }

    private Candidate PrepareReset(string key, JsonNode? scope, string? device, string platform)
    {
        var (d, dev, alias) = Target(key, false, scope, device, false, platform);
        return new Candidate { D = d, Ref = new SettingRef(d.Key, dev), Value = ResetValue(d, dev), Alias = alias };
    }

    /// <summary>The value a reset puts in: unset for a key that can be unset or a mouse's own copy, else the default.</summary>
    private static JsonNode? ResetValue(SettingDescriptor d, string? device) => d.IsNullable || (d.InheritsGlobal && device != null) ? null : C(d.Default);

    private IReadOnlyList<SettingReading> Readings(IReadOnlyList<SettingRef> refs)
    {
        if (refs.Count == 0) return Array.Empty<SettingReading>();
        var r = Host.Read(refs);
        if (r == null || r.Count != refs.Count) throw Busy().Throw();
        return r;
    }

    // ---- GET /v2/settings

    private RouteResult List(RouteContext ctx)
    {
        var platform = ctx.Host.Platform;
        var wanted = ctx.Q("platform") ?? platform;
        if (wanted is not ("mac" or "windows" or "all")) return Fail(Failure.Invalid("platform is mac, windows or all.", "wrong-type", member: "platform"));
        if (ctx.Q("scope") is { } sc && sc is not ("global" or "computer" or "device")) return Fail(Failure.Invalid("scope is global, computer or device.", "wrong-type", member: "scope"));
        if (ctx.Q("tier") is { } tr && tr is not ("safe" or "guarded" or "destructive")) return Fail(Failure.Invalid("tier is safe, guarded or destructive.", "wrong-type", member: "tier"));
        var prefix = ctx.Q("prefix")?.ToLowerInvariant(); var section = ctx.Q("section"); var q = ctx.Q("q")?.ToLowerInvariant();
        var all = registry.Descriptors.Where(d =>
        {
            if (wanted != "all" && !d.Platforms.Contains(wanted)) return false;
            if (prefix != null && !d.Lower.StartsWith(prefix, StringComparison.Ordinal)) return false;
            if (section != null && d.Section != section) return false;
            if (ctx.Q("scope") is { } s && d.ScopeKind != s) return false;
            if (ctx.Q("tier") is { } t && Tiers.Name(d.Tier) != t) return false;
            if (q != null && !(d.Lower.Contains(q, StringComparison.Ordinal) || d.Title.ToLowerInvariant().Contains(q, StringComparison.Ordinal) || d.Summary.ToLowerInvariant().Contains(q, StringComparison.Ordinal)
                               || d.Aliases.Any(a => a.ToLowerInvariant().Contains(q, StringComparison.Ordinal)))) return false;
            return true;
        }).ToList();
        var limit = int.TryParse(ctx.Q("limit"), NumberStyles.Integer, CultureInfo.InvariantCulture, out var l) ? Math.Min(Math.Max(l, 1), 1000) : 200;
        var start = ctx.Q("cursor") is { } cur && int.TryParse(cur, NumberStyles.Integer, CultureInfo.InvariantCulture, out var cs) ? cs : 0;
        if (start < 0) return Fail(Failure.Invalid("cursor is a number from a previous reply.", "wrong-type", member: "cursor"));
        var total = all.Count;
        var items = all.Skip(start).Take(limit).ToList();
        var withValues = ctx.QBool("values") || ctx.Q("include") == "values";
        string? device = null;
        if (ctx.Q("device") is { } dq)
        {
            device = dq;
            if (Host.DeviceIds() is { } known && !known.Contains(dq)) return Fail(new Failure(ErrorCode.NotFound, $"There is no device called \"{dq}\".", new JsonObject { ["kind"] = "device", ["ref"] = dq }));
        }
        var rows = items.Select(d => d.ToJson()).ToList();
        if (withValues)
        {
            var refs = new List<SettingRef>(); var at = new List<int>();
            for (var i = 0; i < items.Count; i++)
            {
                var d = items[i];
                if (d.Secret || !d.Available(platform)) continue;
                if (d.ScopeKind == "device") { if (d.InheritsGlobal || device != null) { refs.Add(new SettingRef(d.Key, device)); at.Add(i); } }
                else { refs.Add(new SettingRef(d.Key)); at.Add(i); }
            }
            var rs = Readings(refs);
            for (var n = 0; n < at.Count; n++)
            {
                var i = at[n]; var d = items[i]; var r = rs[n]; var o = rows[i];
                o["value"] = C(r.Value);
                o["isDefault"] = Jx.Same(r.Value, d.Default);
                if (d.InheritsGlobal && device != null && d.TakesDevice) o["inherited"] = !r.IsOwn;
            }
            for (var i = 0; i < items.Count; i++)
                if (items[i].Secret && items[i].Available(platform)) rows[i]["isSet"] = Host.IsSet(items[i].Key) is { } b ? b : null;
        }
        var data = new JsonObject { ["items"] = new JsonArray(rows.Select(r => (JsonNode?)r).ToArray()) };
        if (start + items.Count < total) data["next"] = (start + items.Count).ToString(CultureInfo.InvariantCulture);
        return Ok(data);
    }

    // ---- GET /v2/settings/{key}

    private RouteResult Describe(RouteContext ctx)
    {
        var (d, alias) = ResolveKey(ctx.Param("key"), ctx.Host.Platform);
        ctx.Matched = alias ? "name" : "id";
        var data = new JsonObject { ["key"] = d.Key, ["descriptor"] = d.ToJson() };
        if (d.Secret) { data["isSet"] = Host.IsSet(d.Key) is { } b ? b : null; return Ok(data); }
        string? device;
        try { device = ResolveDevice(d, ctx.Q("device"), null); }
        catch (ApiFailure) when (d.NeedsDevice && ctx.Q("device") == null)
        {
            data["default"] = C(d.Default); data["scope"] = new JsonObject { ["kind"] = "device" };
            return Ok(data);
        }
        if (ctx.Q("app") != null) return Fail(Failure.Invalid("No setting is per app in API 2.0: per-app scope carries bindings only.", "scope", member: "app"));
        var r = Readings(new[] { new SettingRef(d.Key, device) })[0];
        data["value"] = C(r.Value);
        data["default"] = C(d.Default);
        data["isDefault"] = Jx.Same(r.Value, d.Default);
        data["scope"] = ScopeJson(d, device, device == null ? null : !r.IsOwn);
        return Ok(data);
    }

    // ---- PUT and DELETE /v2/settings/{key}

    private RouteResult Set(RouteContext ctx)
    {
        if (!ctx.Body.ContainsKey("value")) return Fail(Failure.Invalid("Send {\"value\": ...}.", "missing-member", member: "value"));
        return Change(ctx, ctx.Param("key"), ctx.Body["value"], ctx.Body["scope"], false);
    }

    private RouteResult ResetOne(RouteContext ctx) => Change(ctx, ctx.Param("key"), null, null, true);

    private RouteResult Change(RouteContext ctx, string key, JsonNode? raw, JsonNode? scope, bool reset)
    {
        var platform = ctx.Host.Platform;
        var cand = reset ? PrepareReset(key, scope, ctx.Q("device"), platform) : Prepare(key, raw, scope, ctx.Q("device"), ctx.QBool("coerce"), false, platform);
        var before = Readings(new[] { cand.Ref })[0];
        var d = cand.D;
        // A write of a device runs in the background and is a job (docs/cli-api-v2.md section 6.1).
        if (d.IsHardwareWrite && cand.Value != null && !ctx.DryRun)
        {
            var handle = ctx.Jobs.Begin("setting.set", new JobTarget("setting", d.Key, d.Title));
            handle.Start();
            try
            {
                var a = Commit(ctx, new[] { cand })[0];
                handle.Finish(new JsonObject
                {
                    ["status"] = "ok", ["key"] = d.Key, ["previous"] = C(a.Previous), ["value"] = C(a.Value), ["changed"] = a.Changed,
                    ["scope"] = ScopeJson(d, cand.Ref.Device), ["note"] = "Perch passes the change on to the device in the background.",
                }, "ok");
            }
            catch (ApiFailure f) { handle.Fail(f.Failure); }
            return RouteResult.Accepted(handle);
        }
        if (ctx.DryRun)
        {
            var target = cand.Value == null && !d.IsNullable ? d.Default : cand.Value;
            return Ok(ReplyOf(d, cand.Ref, before.Value, target, !Jx.Same(before.Value, target), reset, true));
        }
        var applied = Commit(ctx, new[] { cand })[0];
        return Ok(ReplyOf(d, applied.Ref, applied.Previous, applied.Value, applied.Changed, reset, false));
    }

    private static JsonObject ReplyOf(SettingDescriptor d, SettingRef r, JsonNode? previous, JsonNode? value, bool changed, bool reset, bool dryRun)
    {
        var o = new JsonObject { ["key"] = d.Key, ["previous"] = C(previous), ["value"] = C(value), ["changed"] = changed, ["scope"] = ScopeJson(d, r.Device) };
        var verb = dryRun ? "would be" : "is now";
        o["message"] = reset ? $"{d.Key} {(changed ? (dryRun ? "would go back to" : "went back to") : "was already")} {Jx.Words(value)}"
                             : (changed ? $"{d.Key} {verb} {Jx.Words(value)}" : $"{d.Key} is already {Jx.Words(value)}");
        if (dryRun) o["dryRun"] = true;
        return o;
    }

    /// <summary>Writes the changes through the host (all or none) and raises the events the host does not raise itself.</summary>
    private IReadOnlyList<SettingApplied> Commit(RouteContext ctx, IReadOnlyList<Candidate> cands)
    {
        var host = Host;
        var (applied, failure) = host.Apply(cands.Select(c => new SettingChange(c.Ref, C(c.Value))).ToList(), Source(ctx));
        if (failure != null) throw failure.Throw();
        var touched = cands.Zip(applied!, (c, a) => (c, a)).Where(x => x.a.Changed).ToList();
        var configKeys = touched.Where(x => x.c.D.ScopeKind != "computer").Select(x => x.c.D.Key).Distinct().OrderBy(k => k, StringComparer.Ordinal).ToList();
        var computerKeys = touched.Where(x => x.c.D.ScopeKind == "computer").Select(x => x.c.D.Key).Distinct().OrderBy(k => k, StringComparer.Ordinal).ToList();
        var devices = touched.Where(x => x.c.Ref.Device != null).Select(x => x.c.Ref.Device!).Distinct().ToList();
        if (configKeys.Count > 0 && !host.RaisesConfigEvents)
        {
            var onlyDevice = touched.Where(x => x.c.D.ScopeKind != "computer").All(x => x.c.Ref.Device != null);
            var scope = onlyDevice && devices.Count == 1 ? new JsonObject { ["kind"] = "device", ["device"] = devices[0] } : new JsonObject { ["kind"] = "global" };
            var rev = ctx.S.Revision.Bump();
            ctx.Events.Publish("setting.changed", new JsonObject { ["keys"] = Jx.Strings(configKeys), ["scope"] = scope, ["revision"] = rev, ["source"] = Source(ctx) });
        }
        if (computerKeys.Count > 0)
            ctx.Events.Publish("setting.changed", new JsonObject { ["keys"] = Jx.Strings(computerKeys), ["scope"] = new JsonObject { ["kind"] = "computer" }, ["revision"] = ctx.S.Revision.Current, ["source"] = Source(ctx) });
        return applied!;
    }
}
