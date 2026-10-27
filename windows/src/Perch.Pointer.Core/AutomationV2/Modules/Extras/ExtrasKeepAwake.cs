using System.Globalization;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// Keep Awake: status and the schedule list (docs/cli-api-v2.md section 9.1). The rules are the app's own (KeepAwakeSchedule, KeepAwakeSchedules). Mirrors KeepAwakeApi.swift.

public static class KeepAwakeApi
{
    public const string UndoText = "Perch shows an Undo button for ten seconds.";

    private static readonly string[] DayWords = { "weekdays", "weekends", "every-day" };

    /// <summary>
    /// <c>days</c> as an API value: an array or comma text of day names (<c>monday</c>, <c>mon</c>), <c>weekdays</c>, <c>weekends</c>, <c>every-day</c>. Returns the days in week order; a word that is not
    /// a day adds a problem to <paramref name="problems"/>. A value of the wrong type is <c>invalid-argument</c>.
    /// </summary>
    public static List<string> ParseDays(JsonNode? value, List<JsonObject> problems)
    {
        var words = new List<string>();
        if (J.Str(value) is { } text) words = text.Split(',', StringSplitOptions.RemoveEmptyEntries).ToList();
        else if (value is JsonArray array)
        {
            foreach (var item in array)
                words.Add(J.Str(item) ?? throw Failure.Invalid("days must be day names.", "wrong-type", member: "days").Throw());
        }
        else throw Failure.Invalid("days must be a list of day names or a comma separated text.", "wrong-type", member: "days").Throw();
        var names = KeepAwakeSchedules.DayNames;
        var chosen = new HashSet<string>();
        for (var i = 0; i < words.Count; i++)
        {
            var raw = words[i];
            var w = raw.Trim().ToLowerInvariant();
            if (w.Length == 0) continue;
            var full = names.FirstOrDefault(n => n == w || (n.Length > 3 && n.StartsWith(w, StringComparison.Ordinal) && w.Length >= 3));
            if (full != null) chosen.Add(full);
            else if (w is "weekdays" or "weekday") foreach (var n in names.Take(5)) chosen.Add(n);
            else if (w is "weekends" or "weekend") { chosen.Add("saturday"); chosen.Add("sunday"); }
            else if (w is "every-day" or "everyday" or "every day" or "daily" or "all") foreach (var n in names) chosen.Add(n);
            else problems.Add(Failure.Problem($"days[{i}]", "not-allowed", $"\"{raw}\" is not a day. Use monday to sunday, weekdays, weekends or every-day.", Strings(names.Concat(DayWords))));
        }
        if (chosen.Count == 0) return names.ToList();              // none means every day, as the typed form does
        return names.Where(chosen.Contains).ToList();
    }

    private static JsonArray Strings(IEnumerable<string> items) => new(items.Select(s => (JsonNode?)JsonValue.Create(s)).ToArray());

    /// <summary>"HH:mm" from "H:mm" or "HH:mm".</summary>
    public static string? ClockTime(string text)
    {
        var parts = text.Trim().Split(':');
        if (parts.Length != 2 || parts[0].Length > 2 || parts[1].Length != 2) return null;
        if (!int.TryParse(parts[0], NumberStyles.None, CultureInfo.InvariantCulture, out var h) || !int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out var m)) return null;
        if (h is < 0 or > 23 || m is < 0 or > 59) return null;
        return $"{h:00}:{m:00}";
    }

    public static bool Same(KeepAwakeSchedule a, KeepAwakeSchedule b) => a.Days.SequenceEqual(b.Days) && a.From == b.From && a.To == b.To && a.Enabled == b.Enabled;

    public static KeepAwakeSchedule Copy(KeepAwakeSchedule s) => new(s.Days, s.From, s.To, s.Enabled);

    public static JsonObject Json(KeepAwakeSchedule s, int index, DateTime now) => new()
    {
        ["id"] = index.ToString(CultureInfo.InvariantCulture), ["index"] = index, ["days"] = Strings(s.Days), ["from"] = s.From, ["to"] = s.To, ["enabled"] = s.Enabled,
        ["summary"] = s.Summary, ["activeNow"] = KeepAwakeSchedules.ActiveWindowEnd(new[] { s }, now) != null,
    };
}

internal sealed partial class ExtrasRoutes
{
    private static DateTime Wall(RouteContext ctx) => ctx.Clock.Now.DateTime;

    private RouteResult KeepAwakeStatus(RouteContext ctx)
    {
        var host = Feature("keepAwake", ctx);
        var s = host.KeepAwakeStatus();
        var list = host.KeepAwakeSchedules();
        var nowAt = ctx.Clock.Now;
        var o = new JsonObject
        {
            ["on"] = s.On, ["defaultMinutes"] = s.DefaultMinutes is { } m ? JsonValue.Create(m) : null,
            ["schedules"] = new JsonObject { ["count"] = list.Count, ["enabled"] = list.Count(x => x.Enabled), ["activeNow"] = KeepAwakeSchedules.ActiveWindowEnd(list, Wall(ctx)) != null },
        };
        if (s.On)
        {
            if (s.Mode != null) o["mode"] = s.Mode;
            if (s.Reason != null) o["reason"] = s.Reason;
            if (s.EndsAt is { } end) { o["endsAt"] = Stamp(ctx, end); o["secondsLeft"] = Math.Max((int)Math.Ceiling((end - nowAt).TotalSeconds), 0); }
        }
        return RouteResult.Ok(o);
    }

    private RouteResult ScheduleList(RouteContext ctx)
    {
        var host = Feature("keepAwake", ctx);
        var now = Wall(ctx);
        var rows = host.KeepAwakeSchedules().Select((s, i) => (JsonNode?)KeepAwakeApi.Json(s, i + 1, now)).ToList();
        return Page(ctx, rows);
    }

    /// <summary><c>{id}</c> as an index into the list now.</summary>
    private static int ScheduleIndex(RouteContext ctx, IReadOnlyList<KeepAwakeSchedule> list)
    {
        var reference = ctx.Param("id");
        if (!int.TryParse(reference, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) || n < 1 || n > list.Count)
            throw Failure.NotFound("schedule", reference, list.Count == 0 ? "There are no Keep Awake schedules." : $"There is no schedule \"{reference}\". There are {list.Count}: 1 to {list.Count}.",
                "perch keep-awake schedule list shows the numbers.").Throw();
        return n - 1;
    }

    private static void EditSchedules(IExtrasHost host, RouteContext ctx, string? undo, Func<List<KeepAwakeSchedule>, List<KeepAwakeSchedule>?> change) =>
        EditResult(host.EditKeepAwakeSchedules(Source(ctx), undo, change), "schedules", "Read them again and repeat the change.");

    private RouteResult ScheduleAdd(RouteContext ctx)
    {
        var host = Feature("keepAwake", ctx);
        var body = ctx.Body;
        KeepAwakeSchedule made;
        if (body.ContainsKey("text"))
        {
            var text = J.Str(body["text"]) ?? throw Failure.Invalid("text must be text.", "wrong-type", member: "text").Throw();
            if (new[] { "days", "from", "to", "enabled" }.FirstOrDefault(body.ContainsKey) is { } other)
                throw Failure.Invalid($"Give either text or {other}, not both.", "exclusive", member: "text", hint: "text is the typed form: weekdays 09:00 to 17:00").Throw();
            made = KeepAwakeSchedules.Parse(text) ?? throw Failure.Validation("Perch could not read that schedule.", Failure.Problem("text", "unreadable",
                "Include a start and end time like 09:00 to 17:00, and optionally days (Monday to Friday, weekdays, weekends).")).Throw();
        }
        else
        {
            var problems = new List<JsonObject>();
            string? Time(string member)
            {
                if (!body.ContainsKey(member)) { problems.Add(Failure.Problem(member, "required", $"{member} is required (HH:mm).")); return null; }
                if (J.Str(body[member]) is not { } s || KeepAwakeApi.ClockTime(s) is not { } t) { problems.Add(Failure.Problem(member, "bad-time", $"{member} must be a time like 09:00.")); return null; }
                return t;
            }
            var from = Time("from"); var to = Time("to");
            var days = KeepAwakeSchedules.DayNames.ToList();
            if (body.ContainsKey("days")) days = KeepAwakeApi.ParseDays(body["days"], problems);
            var enabled = true;
            if (body.ContainsKey("enabled")) enabled = J.Bool(body["enabled"]) ?? throw Failure.Invalid("enabled must be true or false.", "wrong-type", member: "enabled").Throw();
            if (from != null && to != null && KeepAwakeSchedule.Minutes(from) is { } a && KeepAwakeSchedule.Minutes(to) is { } b && a >= b)
                problems.Add(Failure.Problem("to", "out-of-range", "to must be after from: a schedule stays within one day."));
            if (problems.Count > 0) throw Failure.Validation("That is not a schedule Keep Awake can use.", problems.ToArray()).Throw();
            made = new KeepAwakeSchedule(days, from ?? "", to ?? "", enabled);
        }
        var list = host.KeepAwakeSchedules();
        var data = new JsonObject { ["schedule"] = KeepAwakeApi.Json(made, list.Count + 1, Wall(ctx)), ["count"] = list.Count + 1, ["message"] = $"Added {made.Summary}" };
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        var add = made;
        EditSchedules(host, ctx, null, live => { var l = live.Select(KeepAwakeApi.Copy).ToList(); l.Add(KeepAwakeApi.Copy(add)); return l; });
        return RouteResult.Ok(data, 201);
    }

    private RouteResult ScheduleSet(RouteContext ctx)
    {
        var host = Feature("keepAwake", ctx);
        var list = host.KeepAwakeSchedules();
        var at = ScheduleIndex(ctx, list);
        var before = list[at];
        var after = KeepAwakeApi.Copy(before);
        var body = ctx.Body;
        if (!new[] { "days", "from", "to", "enabled" }.Any(body.ContainsKey))
            throw Failure.Invalid("Give at least one of days, from, to or enabled.", "missing-member", member: "enabled").Throw();
        var problems = new List<JsonObject>();
        if (body.ContainsKey("days")) after.Days = KeepAwakeApi.ParseDays(body["days"], problems);
        foreach (var member in new[] { "from", "to" })
        {
            if (!body.ContainsKey(member)) continue;
            if (J.Str(body[member]) is not { } s || KeepAwakeApi.ClockTime(s) is not { } t) { problems.Add(Failure.Problem(member, "bad-time", $"{member} must be a time like 09:00.")); continue; }
            if (member == "from") after.From = t; else after.To = t;
        }
        if (body.ContainsKey("enabled")) after.Enabled = J.Bool(body["enabled"]) ?? throw Failure.Invalid("enabled must be true or false.", "wrong-type", member: "enabled").Throw();
        if (problems.Count == 0 && KeepAwakeSchedule.Minutes(after.From) is { } a && KeepAwakeSchedule.Minutes(after.To) is { } b && a >= b)
            problems.Add(Failure.Problem("to", "out-of-range", "to must be after from: a schedule stays within one day."));
        if (problems.Count > 0) throw Failure.Validation("That is not a schedule Keep Awake can use.", problems.ToArray()).Throw();
        var now = Wall(ctx);
        var changed = !KeepAwakeApi.Same(after, before);
        var data = new JsonObject
        {
            ["schedule"] = KeepAwakeApi.Json(after, at + 1, now), ["previous"] = KeepAwakeApi.Json(before, at + 1, now), ["changed"] = changed,
            ["message"] = changed ? $"Updated {after.Summary}" : "Nothing to change.",
        };
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        if (changed)
        {
            var (original, updated, position) = (KeepAwakeApi.Copy(before), KeepAwakeApi.Copy(after), at);
            EditSchedules(host, ctx, null, live =>
            {
                if (position >= live.Count || !KeepAwakeApi.Same(live[position], original)) return null;
                var l = live.Select(KeepAwakeApi.Copy).ToList(); l[position] = KeepAwakeApi.Copy(updated); return l;
            });
        }
        return RouteResult.Ok(data);
    }

    private RouteResult ScheduleRemove(RouteContext ctx)
    {
        var host = Feature("keepAwake", ctx);
        var list = host.KeepAwakeSchedules();
        var at = ScheduleIndex(ctx, list);
        var gone = KeepAwakeApi.Copy(list[at]);
        var data = new JsonObject
        {
            ["removed"] = KeepAwakeApi.Json(gone, at + 1, Wall(ctx)), ["count"] = list.Count - 1, ["undo"] = KeepAwakeApi.UndoText, ["message"] = $"Removed {gone.Summary}",
        };
        if (ctx.DryRun) { data["dryRun"] = true; return RouteResult.Ok(data); }
        EditSchedules(host, ctx, "Deleted the schedule", live =>
        {
            if (at >= live.Count || !KeepAwakeApi.Same(live[at], gone)) return null;
            var l = live.Select(KeepAwakeApi.Copy).ToList(); l.RemoveAt(at); return l;
        });
        return RouteResult.Ok(data);
    }
}
