using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// Batches, reset, diff, export and import (docs/cli-api-v2.md sections 8.3 and 10). The Swift twin is SettingsBatchRoutes.swift.

internal sealed partial class SettingsRoutes
{
    private sealed class Item
    {
        public int Index { get; init; }
        public string Key { get; set; } = "";
        public Candidate? Candidate { get; set; }
        public Failure? Failure { get; set; }
        public JsonNode? Previous { get; set; }
        public bool Changed { get; set; }
    }

    /// <summary>Checks each change of a batch, then reads what they are now in one go. Nothing is written.</summary>
    private List<Item> Evaluate(JsonArray changes, string platform, bool coerce)
    {
        var items = new List<Item>(); var seen = new HashSet<SettingRef>();
        for (var i = 0; i < changes.Count; i++)
        {
            var c = changes[i];
            var item = new Item { Index = i, Key = (c as JsonObject) is { } co ? Jx.Str(co["key"]) ?? "" : "" };
            items.Add(item);
            if (c is not JsonObject o) { item.Failure = Failure.Invalid("Each change is an object: {\"key\": ..., \"value\": ...}.", "wrong-type", member: $"changes[{i}]"); continue; }
            if (o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal).FirstOrDefault(k => k is not ("key" or "value" or "scope")) is { } extra)
            { item.Failure = Failure.Invalid($"Unknown member \"{extra}\" in a change.", "unknown-member", member: extra); continue; }
            if (Jx.Str(o["key"]) is not { Length: > 0 } key) { item.Failure = Failure.Invalid("A change needs a key.", "missing-member", member: "key"); continue; }
            if (!o.ContainsKey("value")) { item.Failure = Failure.Invalid("A change needs a value.", "missing-member", member: "value"); continue; }
            try
            {
                var cand = Prepare(key, o["value"], o["scope"], null, coerce, true, platform);
                if (!seen.Add(cand.Ref)) item.Failure = Failure.Invalid($"{cand.D.Key} is in the batch more than once.", "duplicate", member: "key");
                else { item.Key = cand.D.Key; item.Candidate = cand; }
            }
            catch (ApiFailure f) { item.Failure = f.Failure; }
        }
        var live = items.Where(i => i.Candidate != null).ToList();
        var rs = Readings(live.Select(i => i.Candidate!.Ref).ToList());
        for (var n = 0; n < live.Count; n++)
        {
            var it = live[n]; var r = rs[n]; var c = it.Candidate!;
            var target = c.Value == null && !c.D.IsNullable ? c.D.Default : c.Value;
            it.Previous = r.Value;
            it.Changed = !Jx.Same(r.Value, target) || (c.Ref.Device != null && c.D.InheritsGlobal && !r.IsOwn && c.Value != null);
        }
        return items;
    }

    private static JsonObject ResultJson(Item item)
    {
        var o = new JsonObject { ["key"] = item.Key, ["ok"] = item.Failure == null };
        if (item.Failure != null) o["error"] = item.Failure.ToJson();
        else if (item.Candidate is { } c)
        {
            o["previous"] = C(item.Previous);
            o["value"] = C(c.Value == null && !c.D.IsNullable ? c.D.Default : c.Value);
            o["changed"] = item.Changed;
            o["scope"] = ScopeJson(c.D, c.Ref.Device);
        }
        return o;
    }

    private static JsonArray WouldChange(IEnumerable<Item> items) => new(items.Where(i => i.Failure == null && i.Changed && i.Candidate != null).Select(i =>
    {
        var c = i.Candidate!;
        return (JsonNode?)new JsonObject { ["key"] = c.D.Key, ["scope"] = ScopeJson(c.D, c.Ref.Device), ["from"] = C(i.Previous), ["to"] = C(c.Value == null && !c.D.IsNullable ? c.D.Default : c.Value) };
    }).ToArray());

    private static string HighestTier(IEnumerable<Item> items) => Tiers.Name(items.Where(i => i.Candidate != null).Select(i => i.Candidate!.D.Tier).DefaultIfEmpty(Tier.Safe).Max());

    private static JsonArray ChangesArray(RouteContext ctx)
    {
        if (ctx.Body["changes"] is not JsonArray changes) throw Failure.Invalid("Send {\"changes\": [{\"key\": ..., \"value\": ...}]}.", "missing-member", member: "changes").Throw();
        if (changes.Count == 0) throw Failure.Invalid("changes is empty.", "empty", member: "changes").Throw();
        if (changes.Count > 500) throw Failure.Invalid("A batch is at most 500 changes.", "too-many", member: "changes").Throw();
        return changes;
    }

    // ---- POST /v2/settings:validate

    private RouteResult Validate(RouteContext ctx)
    {
        var items = Evaluate(ChangesArray(ctx), ctx.Host.Platform, ctx.QBool("coerce"));
        return Ok(new JsonObject
        {
            ["valid"] = items.All(i => i.Failure == null), ["results"] = new JsonArray(items.Select(i => (JsonNode?)ResultJson(i)).ToArray()),
            ["wouldChange"] = WouldChange(items), ["tier"] = HighestTier(items),
        });
    }

    // ---- POST /v2/settings:apply

    private RouteResult Apply(RouteContext ctx)
    {
        if (Jx.Str(ctx.Body["ifMatch"]) is { } m && ctx.S.Revision.CheckIfMatch(m) is { } stale) return Fail(stale);
        var items = Evaluate(ChangesArray(ctx), ctx.Host.Platform, ctx.QBool("coerce"));
        var failed = items.Where(i => i.Failure != null).ToList();
        if (failed.Count > 0)
        {
            if (failed.Select(i => i.Failure!).FirstOrDefault(f => f.Code == ErrorCode.InvalidArgument) is { } inv) return Fail(inv);
            if (failed.Select(i => i.Failure!).FirstOrDefault(f => f.Code == ErrorCode.TierDenied) is { } den) return Fail(den);
            var problems = new List<JsonNode?>();
            foreach (var i in failed)
            {
                var f = i.Failure!;
                if (f.Code == ErrorCode.ValidationFailed)
                    foreach (var p in (f.Details?["problems"] as JsonArray) ?? new JsonArray())
                    {
                        var o = (JsonObject)p!.DeepClone(); o["path"] = $"changes[{i.Index}].value"; problems.Add(o);
                    }
                else problems.Add(Failure.Problem($"changes[{i.Index}]", ErrorCodes.Name(f.Code), f.Message));
            }
            return Fail(new Failure(ErrorCode.ValidationFailed, $"{failed.Count} of {items.Count} changes cannot be applied, so none were.",
                new JsonObject { ["problems"] = new JsonArray(problems.ToArray()), ["results"] = new JsonArray(items.Select(i => (JsonNode?)ResultJson(i)).ToArray()) }, "Nothing was changed."));
        }
        if (ctx.DryRun)
            return Ok(new JsonObject { ["dryRun"] = true, ["valid"] = true, ["results"] = new JsonArray(items.Select(i => (JsonNode?)ResultJson(i)).ToArray()), ["wouldChange"] = WouldChange(items), ["tier"] = HighestTier(items) });
        var cands = items.Select(i => i.Candidate!).ToList();
        var applied = Commit(ctx, cands);
        var n = applied.Count(a => a.Changed);
        var rows = cands.Zip(applied, (c, a) => (JsonNode?)new JsonObject
        {
            ["key"] = c.D.Key, ["scope"] = ScopeJson(c.D, a.Ref.Device), ["previous"] = C(a.Previous), ["value"] = C(a.Value), ["changed"] = a.Changed,
        }).ToArray();
        return Ok(new JsonObject { ["applied"] = new JsonArray(rows), ["changed"] = n, ["message"] = n == 0 ? "Nothing needed changing." : $"Changed {n} setting{(n == 1 ? "" : "s")}." });
    }

    // ---- POST /v2/settings:reset

    private sealed class ResetRequest { public List<string> Keys { get; } = new(); public string? Section; public bool All; public string? Device; public JsonNode? Scope; }

    private static ResetRequest ParseReset(RouteContext ctx)
    {
        var r = new ResetRequest(); var b = ctx.Body;
        if (b.ContainsKey("all")) r.All = Jx.Bool(b["all"]) ?? throw Failure.Invalid("all is true or false.", "wrong-type", member: "all").Throw();
        if (b.ContainsKey("keys"))
        {
            if (b["keys"] is not JsonArray list || list.Any(x => Jx.Str(x) == null)) throw Failure.Invalid("keys is a list of setting keys.", "wrong-type", member: "keys").Throw();
            r.Keys.AddRange(list.Select(x => Jx.Str(x)!));
        }
        if (b.ContainsKey("key")) r.Keys.Add(Jx.Str(b["key"]) ?? throw Failure.Invalid("key is a setting key.", "wrong-type", member: "key").Throw());
        if (b.ContainsKey("section")) r.Section = Jx.Str(b["section"]) ?? throw Failure.Invalid("section is a section name.", "wrong-type", member: "section").Throw();
        if (b.ContainsKey("device")) r.Device = Jx.Str(b["device"]) ?? throw Failure.Invalid("device is a device id.", "wrong-type", member: "device").Throw();
        if (ctx.Q("device") is { } q) r.Device ??= q;
        r.Scope = b["scope"];
        var given = new[] { r.All, r.Keys.Count > 0, r.Section != null }.Count(x => x);
        if (given != 1) throw Failure.Invalid("Give exactly one of keys, section or all.", "missing-member", member: "keys", hint: "perch setting reset <key>, reset-section <section>, or reset-all.").Throw();
        if (r.All && (r.Device != null || r.Scope != null)) throw Failure.Invalid("Resetting everything is not per device.", "scope", member: "all").Throw();
        return r;
    }

    private static bool Resettable(SettingDescriptor d, string platform) => d.Available(platform) && !d.Secret && !d.ReadOnly;

    private Tier TierOfReset(RouteContext ctx)
    {
        ResetRequest r;
        try { r = ParseReset(ctx); } catch (ApiFailure) { return Tier.Guarded; }
        if (r.All) return Tier.Destructive;
        if (r.Section != null) return registry.InSection(r.Section).Where(d => Resettable(d, ctx.Host.Platform)).Select(d => d.Tier).DefaultIfEmpty(Tier.Safe).Max();
        return r.Keys.Select(k => registry.Find(k)?.Tier).Where(t => t != null).Select(t => t!.Value).DefaultIfEmpty(Tier.Safe).Max();
    }

    private RouteResult Reset(RouteContext ctx)
    {
        var r = ParseReset(ctx);
        // Asked for the plan of a destructive reset that is not confirmed yet.
        if (r.All && ctx.PreviewOnly)
        {
            ctx.Effects.Add("Replaces every setting, button binding, workspace and macro with the defaults.");
            if (Host.SupportsResetAll) ctx.UndoNote = "A safety copy of the config is saved first (the path is in data.undo).";
            return Ok(new JsonObject { ["resets"] = "everything" });
        }
        if (Jx.Str(ctx.Body["ifMatch"]) is { } m && ctx.S.Revision.CheckIfMatch(m) is { } stale) return Fail(stale);
        var platform = ctx.Host.Platform;
        if (r.All)
        {
            if (!Host.SupportsResetAll) return Fail(Failure.Unsupported("wholeConfigReset", platform, "Resetting the whole config is not built on this platform yet."));
            if (ctx.DryRun) return Ok(new JsonObject { ["all"] = true, ["dryRun"] = true, ["message"] = "Everything would go back to the defaults." });
            var undo = Host.SaveSafetyCopy("reset");
            var (res, failure) = Host.ResetAll(Source(ctx));
            if (failure != null) return Fail(failure);
            if (!Host.RaisesConfigEvents)
            {
                var rev = ctx.S.Revision.Bump();
                ctx.Events.Publish("setting.changed", new JsonObject { ["keys"] = Jx.Strings(new[] { "*" }), ["scope"] = new JsonObject { ["kind"] = "global" }, ["revision"] = rev, ["source"] = Source(ctx) });
            }
            var o = res ?? new JsonObject();
            o["all"] = true; o["message"] = "Everything is back to the defaults.";
            if (o["undo"] == null) o["undo"] = undo;
            return Ok(o);
        }
        var cands = new List<Candidate>();
        if (r.Section != null)
        {
            var inSection = registry.InSection(r.Section).ToList();
            if (inSection.Count == 0) return Fail(Failure.NotFound("section", r.Section, hint: "perch setting list shows the sections."));
            var rows = inSection.Where(d => Resettable(d, platform)).ToList();
            if (rows.Count == 0) return Fail(Failure.Unsupported(r.Section, platform, $"No setting of {r.Section} can be reset here."));
            var first = rows[0];
            if (r.Device != null && !first.TakesDevice) return Fail(Failure.Invalid($"{r.Section} is not per device.", "scope", member: "device"));
            if (r.Device == null && first.NeedsDevice) return Fail(Failure.Invalid($"{r.Section} is a setting of one device.", "scope", member: "device", hint: "Add --device <id>."));
            foreach (var d in rows) cands.Add(PrepareReset(d.Key, r.Scope, r.Device, platform));
        }
        else foreach (var k in r.Keys) cands.Add(PrepareReset(k, r.Scope, r.Device, platform));
        var seen = new HashSet<SettingRef>();
        cands = cands.Where(c => seen.Add(c.Ref)).ToList();
        var before = Readings(cands.Select(c => c.Ref).ToList());
        var targets = cands.Select(c => c.Value == null && !c.D.IsNullable ? c.D.Default : c.Value).ToList();
        if (ctx.DryRun)
        {
            var rows = cands.Select((c, i) => (JsonNode?)new JsonObject { ["key"] = c.D.Key, ["scope"] = ScopeJson(c.D, c.Ref.Device), ["previous"] = C(before[i].Value), ["value"] = C(targets[i]), ["changed"] = !Jx.Same(before[i].Value, targets[i]) }).ToArray();
            return Ok(new JsonObject { ["dryRun"] = true, ["reset"] = new JsonArray(rows), ["changed"] = rows.Count(x => x!["changed"]!.GetValue<bool>()) });
        }
        var applied = Commit(ctx, cands);
        var n = applied.Count(a => a.Changed);
        var outRows = cands.Zip(applied, (c, a) => (JsonNode?)new JsonObject { ["key"] = c.D.Key, ["scope"] = ScopeJson(c.D, a.Ref.Device), ["previous"] = C(a.Previous), ["value"] = C(a.Value), ["changed"] = a.Changed }).ToArray();
        return Ok(new JsonObject
        {
            ["reset"] = new JsonArray(outRows), ["changed"] = n,
            ["message"] = n == 0 ? "Everything there was already at its default." : $"Put {n} setting{(n == 1 ? "" : "s")} back to {(n == 1 ? "its" : "their")} default{(n == 1 ? "" : "s")}.",
        });
    }

    // ---- GET diff and export

    private List<(SettingDescriptor D, SettingRef Ref, SettingReading R)> Held(string platform, HashSet<string>? sections, bool includeComputer, bool settableOnly)
    {
        var refs = new List<SettingRef>(); var ds = new List<SettingDescriptor>();
        var devices = Host.DeviceIds() ?? Array.Empty<string>();
        foreach (var d in registry.Descriptors)
        {
            if (!d.Available(platform) || d.Secret || (settableOnly && d.ReadOnly)) continue;
            if (sections != null && !sections.Contains(d.Section)) continue;
            if (d.ScopeKind == "computer") { if (includeComputer || sections != null) { refs.Add(new SettingRef(d.Key)); ds.Add(d); } continue; }
            if (d.ScopeKind == "global" || d.InheritsGlobal) { refs.Add(new SettingRef(d.Key)); ds.Add(d); }
            if (d.ScopeKind == "device") foreach (var dev in devices) { refs.Add(new SettingRef(d.Key, dev)); ds.Add(d); }
        }
        var rs = Readings(refs);
        return Enumerable.Range(0, refs.Count).Select(i => (ds[i], refs[i], rs[i])).ToList();
    }

    private RouteResult Diff(RouteContext ctx)
    {
        var rows = new List<JsonNode?>();
        foreach (var (d, r, rd) in Held(ctx.Host.Platform, null, true, false))
        {
            if (r.Device != null && !rd.IsOwn) continue;
            if (Jx.Same(rd.Value, d.Default)) continue;
            rows.Add(new JsonObject { ["key"] = d.Key, ["scope"] = ScopeJson(d, r.Device), ["value"] = C(rd.Value), ["default"] = C(d.Default) });
        }
        return Ok(new JsonObject { ["items"] = new JsonArray(rows.ToArray()), ["count"] = rows.Count });
    }

    private RouteResult Export(RouteContext ctx)
    {
        HashSet<string>? sections = null;
        if (ctx.Q("section") is { } s)
        {
            var names = s.Split(',').Select(x => x.Trim()).ToHashSet();
            if (names.OrderBy(x => x, StringComparer.Ordinal).FirstOrDefault(x => !registry.InSection(x).Any()) is { } bad) return Fail(Failure.NotFound("section", bad));
            sections = names;
        }
        var items = new List<JsonNode?>();
        foreach (var (d, r, rd) in Held(ctx.Host.Platform, sections, false, true))
        {
            if (r.Device != null && !rd.IsOwn) continue;
            if (rd.Value == null) continue;
            items.Add(new JsonObject { ["key"] = d.Key, ["scope"] = ScopeJson(d, r.Device), ["value"] = C(rd.Value) });
        }
        return Ok(new JsonObject
        {
            ["format"] = "perch.export", ["version"] = 1, ["kind"] = "settings", ["exportedAt"] = Iso.Format(ctx.Clock.Now),
            ["source"] = new JsonObject { ["app"] = "Perch", ["version"] = ctx.Host.AppVersion, ["platform"] = ctx.Host.Platform, ["apiVersion"] = V2Options.ApiVersion },
            ["redacted"] = true, ["containsSensitive"] = false, ["items"] = new JsonArray(items.ToArray()),
        });
    }

    // ---- POST /v2/settings:import

    private sealed class ImportPlan { public List<JsonNode?> Rows = new(); public List<Candidate> Cands = new(); public int Create, Skip, Replace, Invalid; }

    private ImportPlan MakeImportPlan(RouteContext ctx)
    {
        if (ctx.Body["file"] is not JsonObject file) throw Failure.Invalid("Send {\"file\": <an export file>}.", "missing-member", member: "file").Throw();
        if (Jx.Str(file["format"]) != "perch.export" || Jx.Str(file["kind"]) != "settings" || file["items"] is not JsonArray items)
            throw Failure.Validation("That is not a Perch settings export.", Failure.Problem("file", "not-allowed", "Expected format perch.export, kind settings and a list of items.")).Throw();
        var policy = Jx.Str(ctx.Body["onConflict"]) ?? "skip";
        if (ctx.Body.ContainsKey("onConflict") && Jx.Str(ctx.Body["onConflict"]) == null || policy is not ("skip" or "replace" or "rename"))
            throw Failure.Invalid("onConflict is skip or replace.", "wrong-type", member: "onConflict").Throw();
        if (policy == "rename") throw Failure.Invalid("A setting has one name, so it cannot be renamed on import: use skip or replace.", "not-allowed", member: "onConflict").Throw();
        if (items.Count > 2000) throw Failure.Invalid("An import is at most 2000 items.", "too-many", member: "file").Throw();
        var platform = ctx.Host.Platform;
        var rows = new List<(string Name, Candidate? Cand, List<string> Problems, bool NoTarget)>();
        var seen = new HashSet<SettingRef>();
        foreach (var item in items)
        {
            var key = Jx.Str((item as JsonObject)?["key"]) ?? "";
            var name = key.Length == 0 ? "(no key)" : key; var problems = new List<string>();
            if (item is not JsonObject io || key.Length == 0 || !io.ContainsKey("value")) { problems.Add("Each item needs a key and a value."); rows.Add((name, null, problems, false)); continue; }
            if (registry.Find(key) is { } known && !known.Available(platform)) { rows.Add((known.Key, null, problems, true)); continue; }
            Candidate? cand = null;
            try
            {
                var c = Prepare(key, io["value"], io["scope"], null, false, true, platform);
                name = c.D.Key;
                if (!seen.Add(c.Ref)) problems.Add($"{c.D.Key} is in the file more than once."); else cand = c;
            }
            catch (ApiFailure f) { problems.Add(Jx.Str((f.Failure.Details?["problems"] as JsonArray)?.FirstOrDefault()?["message"]) ?? f.Failure.Message); }
            rows.Add((name, cand, problems, false));
        }
        var live = rows.Where(r => r.Cand != null).Select(r => r.Cand!).ToList();
        var current = Readings(live.Select(c => c.Ref).ToList());
        var plan = new ImportPlan(); var n = 0;
        foreach (var row in rows)
        {
            var o = new JsonObject { ["item"] = new JsonObject { ["id"] = row.Name, ["name"] = row.Name }, ["repaired"] = new JsonArray(), ["problems"] = Jx.Strings(row.Problems) };
            if (row.NoTarget) { o["action"] = "skip"; o["noTargetHere"] = true; plan.Skip++; }
            else if (row.Problems.Count > 0) { o["action"] = "skip"; plan.Invalid++; }
            else if (row.Cand is { } c)
            {
                var r = current[n++];
                var target = c.Value == null && !c.D.IsNullable ? c.D.Default : c.Value;
                var isDefault = Jx.Same(r.Value, c.D.Default) && !(c.Ref.Device != null && c.D.InheritsGlobal && r.IsOwn);
                o["from"] = C(r.Value); o["to"] = C(target);
                if (Jx.Same(r.Value, target)) { o["action"] = "skip"; o["unchanged"] = true; plan.Skip++; }
                else if (isDefault) { o["action"] = "create"; plan.Create++; plan.Cands.Add(c); }
                else if (policy == "replace") { o["action"] = "replace"; plan.Replace++; plan.Cands.Add(c); }
                else { o["action"] = "skip"; plan.Skip++; }
            }
            plan.Rows.Add(o);
        }
        return plan;
    }

    private static JsonObject Summary(ImportPlan p) => new() { ["create"] = p.Create, ["skip"] = p.Skip, ["replace"] = p.Replace, ["rename"] = 0, ["invalid"] = p.Invalid };

    private Tier TierOfImport(RouteContext ctx)
    {
        try { return MakeImportPlan(ctx).Replace > 0 ? Tier.Destructive : Tier.Guarded; } catch (ApiFailure) { return Tier.Guarded; }
    }

    private RouteResult Import(RouteContext ctx)
    {
        var plan = MakeImportPlan(ctx);
        if (ctx.PreviewOnly)
        {
            ctx.Effects.Add(plan.Replace == 1 ? "Replaces 1 setting that is not at its default." : $"Replaces {plan.Replace} settings that are not at their defaults.");
            ctx.UndoNote = "A safety copy of the config is saved first.";
            return Ok(Summary(plan));
        }
        var data = new JsonObject { ["plan"] = new JsonArray(plan.Rows.ToArray()), ["summary"] = Summary(plan) };
        if (ctx.DryRun) { data["dryRun"] = true; return Ok(data); }
        if (plan.Cands.Count == 0) { data["changed"] = 0; return Ok(data); }
        string? undo = null;
        if (plan.Replace > 0) undo = Host.SaveSafetyCopy("import");
        var applied = Commit(ctx, plan.Cands);
        data["changed"] = applied.Count(a => a.Changed);
        data["undo"] = undo;
        return Ok(data);
    }
}
