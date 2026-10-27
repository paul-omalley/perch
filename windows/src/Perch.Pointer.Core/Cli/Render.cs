using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Core.Cli;

/// <summary>Turns replies into the text the tool prints. Pure, so it is all tested.</summary>
public static class Render
{
    private static readonly JsonSerializerOptions Plain = new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    /// <summary>JSON as the Mac tool prints it (Apple's pretty printer), so the two tools' output matches: keys sorted, two-space indent, <c>"key" : value</c>, an empty container as an opening bracket, a blank line and the closing bracket.</summary>
    public static string Pretty(JsonNode? n)
    {
        var sb = new StringBuilder();
        Write(sb, n, 0, true);
        return sb.ToString();
    }

    /// <summary>One line, keys sorted, no spaces (the lines of <c>perch events --json</c>).</summary>
    public static string Compact(JsonNode? n)
    {
        var sb = new StringBuilder();
        Write(sb, n, 0, false);
        return sb.ToString();
    }

    private static void Write(StringBuilder sb, JsonNode? n, int depth, bool pretty)
    {
        switch (n)
        {
            case null: sb.Append("null"); return;
            case JsonObject o:
            {
                var keys = o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal).ToList();
                if (keys.Count == 0) { sb.Append(pretty ? "{\n\n" + new string(' ', depth * 2) + "}" : "{}"); return; }
                sb.Append('{');
                for (var i = 0; i < keys.Count; i++)
                {
                    if (i > 0) sb.Append(',');
                    if (pretty) sb.Append('\n').Append(' ', (depth + 1) * 2);
                    sb.Append(JsonValue.Create(keys[i])!.ToJsonString(Plain)).Append(pretty ? " : " : ":");
                    Write(sb, o[keys[i]], depth + 1, pretty);
                }
                if (pretty) sb.Append('\n').Append(' ', depth * 2);
                sb.Append('}');
                return;
            }
            case JsonArray a:
            {
                if (a.Count == 0) { sb.Append(pretty ? "[\n\n" + new string(' ', depth * 2) + "]" : "[]"); return; }
                sb.Append('[');
                for (var i = 0; i < a.Count; i++)
                {
                    if (i > 0) sb.Append(',');
                    if (pretty) sb.Append('\n').Append(' ', (depth + 1) * 2);
                    Write(sb, a[i], depth + 1, pretty);
                }
                if (pretty) sb.Append('\n').Append(' ', depth * 2);
                sb.Append(']');
                return;
            }
            default: sb.Append(n.ToJsonString(Plain)); return;
        }
    }

    /// <summary>A value as one line: text as it is, true and false, numbers without a trailing .0, anything else as compact JSON.</summary>
    public static string Value(JsonNode? n) => n == null ? "" : n is JsonObject or JsonArray ? Compact(n) : AutomationCli.ValueText(n);

    public static JsonNode? At(JsonNode? n, string path)
    {
        foreach (var part in path.Split('.', StringSplitOptions.RemoveEmptyEntries))
            n = n is JsonObject o && o.TryGetPropertyValue(part, out var v) ? v : null;
        return n;
    }

    // ---- tables and records

    /// <summary>An aligned table with a header; the last column is not padded. The Mac tool prints the same text (a column is as wide as its declared width or its widest cell, then one space).</summary>
    public static string Table(IReadOnlyList<JsonNode?> rows, IReadOnlyList<CliColumn>? columns, bool header = true)
    {
        if (rows.Count == 0) return "(none)\n";
        var cols = columns?.ToList() ?? Infer(rows);
        if (cols.Count == 0) return "";
        var cells = new List<List<string>>();
        if (header) cells.Add(cols.Select(c => c.Header).ToList());
        foreach (var r in rows) cells.Add(cols.Select(c => Value(At(r, c.Path))).ToList());
        var widths = cols.Select((c, i) => c.Width ?? cells.Max(row => row[i].Length)).ToList();
        var sb = new StringBuilder();
        foreach (var row in cells)
        {
            for (var i = 0; i < row.Count; i++)
            {
                if (i == row.Count - 1) sb.Append(row[i]);
                else sb.Append(row[i].PadRight(Math.Max(widths[i], row[i].Length))).Append(' ');
            }
            sb.Append('\n');
        }
        return sb.ToString();
    }

    private static List<CliColumn> Infer(IReadOnlyList<JsonNode?> rows)
    {
        var first = rows.OfType<JsonObject>().FirstOrDefault();
        if (first == null) return new();
        return first.Where(kv => kv.Value is JsonValue).Take(6).Select(kv => new CliColumn(kv.Key.ToUpperInvariant(), kv.Key)).ToList();
    }

    /// <summary>`key: value` lines for a record, keys sorted; a nested value is shown as compact JSON (the Mac tool prints the same).</summary>
    public static string Record(JsonObject o)
    {
        var width = o.Count == 0 ? 0 : o.Max(kv => kv.Key.Length);
        var sb = new StringBuilder();
        foreach (var key in o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal))
            sb.Append((key + ":").PadRight(width + 2)).Append(Value(o[key])).Append('\n');
        return sb.ToString();
    }

    // ---- jobs

    public static string JobHeader(JsonObject job)
    {
        var id = job["jobId"]?.GetValue<string>() ?? "?"; var kind = job["kind"]?.GetValue<string>() ?? "";
        var name = job["target"]?["name"]?.GetValue<string>();
        return $"{id} ({kind}{(name != null ? ": " + name : "")})";
    }

    public static string JobAccepted(JsonObject job) => $"Accepted job {JobHeader(job)}";

    /// <summary>A job as text (the Mac tool prints the same): the state, what it is, progress while it runs, an error, the counts and one line per item.</summary>
    public static string Job(JsonObject job)
    {
        var state = job["state"]?.GetValue<string>() ?? "?";
        var status = job["result"]?["status"]?.GetValue<string>();
        var kind = job["kind"]?.GetValue<string>(); var name = job["target"]?["name"]?.GetValue<string>();
        var running = state is "accepted" or "running";
        var sb = new StringBuilder($"Job {job["jobId"]?.GetValue<string>() ?? "?"}: {state}{(status is "partial" ? " (partial)" : "")}\n");
        if (kind != null) sb.Append($"  {kind}{(name != null ? " " + name : "")}\n");
        if (job["progress"] is JsonObject p && running) sb.Append($"  step {Value(p["step"])} of {Value(p["of"])}{(p["label"] != null ? ": " + Value(p["label"]) : "")}\n");
        if (job["cancelRequested"]?.GetValue<bool>() == true && running) sb.Append("  cancel requested\n");
        if (job["error"] is JsonObject e) sb.Append($"  error: {Value(e["message"])} ({Value(e["code"])})\n");
        if (job["result"]?["counts"] is JsonObject counts && counts.Count > 0)
            sb.Append("  ").Append(string.Join(", ", counts.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal).Select(k => $"{k} {Value(counts[k])}"))).Append('\n');
        if (job["result"]?["items"] is JsonArray items && items.Count > 0)
        {
            string ItemName(JsonObject it) => Value(it["item"]?["name"] ?? it["item"]?["id"]);
            var list = items.OfType<JsonObject>().ToList();
            var width = list.Max(it => ItemName(it).Length);
            foreach (var it in list)
                sb.Append($"  {ItemName(it).PadRight(width)}  {Value(it["outcome"])}{(it["note"] != null ? ": " + Value(it["note"]) : "")}\n");
        }
        return sb.ToString();
    }

    public static bool JobFinished(JsonObject job) => job["state"]?.GetValue<string>() is "succeeded" or "failed" or "cancelled";

    /// <summary>The exit code a finished job gives (contract section 6.4).</summary>
    public static int JobExit(JsonObject job) => job["state"]?.GetValue<string>() switch
    {
        "succeeded" => job["result"]?["status"]?.GetValue<string>() == "partial" ? 1 : 0,
        "failed" => ErrorCodes.ExitForName(job["error"]?["code"]?.GetValue<string>()),
        "cancelled" => 11,
        _ => 0,
    };

    // ---- errors

    /// <summary>The error object as lines for stderr: <c>perch: message</c>, <c>hint: ...</c>, and for ambiguous the candidates.</summary>
    public static string ErrorText(JsonObject error)
    {
        var sb = new StringBuilder("perch: ").Append(Value(error["message"])).Append('\n');
        if (error["hint"] != null) sb.Append("hint: ").Append(Value(error["hint"])).Append('\n');
        // The contract keeps these in details; a server that puts them beside the message is read the same.
        JsonNode? Find(string name) => error["details"]?[name] ?? error[name];
        if (Find("candidates") is JsonArray cands)
            foreach (var c in cands.OfType<JsonObject>()) sb.Append("  ").Append(Value(c["id"])).Append("  ").Append(Value(c["name"])).Append('\n');
        var code = error["code"]?.GetValue<string>();
        if (code == "needs-confirmation")
        {
            if (Find("effects") is JsonArray eff) foreach (var e in eff) sb.Append("  - ").Append(Value(e)).Append('\n');
            if (Find("undo") is { } undo && Value(undo).Length > 0) sb.Append("  Undo: ").Append(Value(undo)).Append('\n');
            sb.Append("Run again with --yes to do it.\n");
        }
        if (code == "validation-failed" && Find("problems") is JsonArray problems && (problems.Count > 1 || Value(error["message"]).Length == 0))
            foreach (var p in problems.OfType<JsonObject>()) sb.Append("  ").Append(Value(p["path"])).Append(": ").Append(Value(p["message"])).Append('\n');
        if (code == "invalid-argument" && Find("suggestion") is { } suggestion && !Value(error["message"]).Contains(Value(suggestion)))
            sb.Append("hint: did you mean \"").Append(Value(suggestion)).Append("\"?\n");
        return sb.ToString();
    }

    // ---- the old (v1) shapes

    /// <summary>A /v2/command reply's data as the v1 reply: <c>{ok, message, value?, state?}</c> in that order.</summary>
    public static JsonObject V1Reply(JsonObject data)
    {
        var o = new JsonObject { ["ok"] = true, ["message"] = data["message"]?.DeepClone() };
        if (data["value"] != null) o["value"] = data["value"]!.DeepClone();
        if (data["state"] != null) o["state"] = data["state"]!.DeepClone();
        return o;
    }

    public static JsonObject V1Error(JsonObject error) => new() { ["ok"] = false, ["error"] = error["message"]?.DeepClone(), ["code"] = error["code"]?.DeepClone() };

    private static readonly string[] V2OnlyState = { "apiVersion", "revision", "workspace", "macros", "breakTimer", "jobs" };

    /// <summary>The v1 state: the v2 state without the members v2 added.</summary>
    public static JsonObject V1State(JsonObject state)
    {
        var o = (JsonObject)state.DeepClone();
        foreach (var k in V2OnlyState) o.Remove(k);
        return o;
    }

    // ---- doctor

    public static string Doctor(JsonObject doctor)
    {
        var sb = new StringBuilder("Perch doctor\n\n");
        foreach (var c in (doctor["checks"] as JsonArray ?? new JsonArray()).OfType<JsonObject>())
        {
            var status = Value(c["status"]);
            sb.Append($"{status,-4}  {Value(c["id"]),-22}  {Value(c["title"])}");
            if (c["message"] != null) sb.Append(": ").Append(Value(c["message"]));
            sb.Append('\n');
            if (c["remediation"] is JsonObject r && status is "warn" or "fail")
            {
                sb.Append("      fix: ").Append(Value(r["hint"]));
                if (r["command"] != null) sb.Append("  (run: ").Append(Value(r["command"])).Append(')');
                sb.Append('\n');
            }
        }
        var s = doctor["summary"] as JsonObject;
        sb.Append($"\n{Value(s?["pass"])} passed, {Value(s?["warn"])} warnings, {Value(s?["fail"])} failed, {Value(s?["skip"])} skipped\n");
        return sb.ToString();
    }

    /// <summary>`perch capabilities` as text: what exists on this Perch, and why anything does not (the Mac tool prints the same).</summary>
    public static string Capabilities(JsonObject caps)
    {
        var sb = new StringBuilder();
        var build = caps["build"] as JsonObject;
        sb.Append($"Perch {Value(build?["version"])} on {Value(build?["platform"])}, api {Value(caps["apiVersion"])}\n");
        void List(string title, JsonObject? o)
        {
            if (o == null || o.Count == 0) return;
            sb.Append($"\n{title}:\n");
            var w = o.Max(kv => kv.Key.Length) + 2;
            foreach (var key in o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal))
            {
                var v = o[key];
                if (v is JsonObject vo && vo["available"] is JsonValue av && av.TryGetValue<bool>(out var available))
                {
                    var line = "  " + key.PadRight(w) + (available ? "available" : "not available");
                    if (vo["mode"] is { } mode) line += $" ({Value(mode)})";
                    if (vo["reason"] is { } reason) line += $": {Value(reason)}";
                    sb.Append(line).Append('\n');
                }
                else sb.Append("  ").Append(key.PadRight(w)).Append(Value(v)).Append('\n');
            }
        }
        List("Areas", caps["areas"] as JsonObject);
        List("Features", caps["features"] as JsonObject);
        List("Permissions", caps["permissions"] as JsonObject);
        List("Limits", caps["limits"] as JsonObject);
        return sb.ToString();
    }

    // ---- events

    /// <summary>One event as a line (the Mac tool prints the same): the time, the type padded to 18, then what happened.</summary>
    public static string EventLine(JsonObject e)
    {
        var type = Value(e["type"]); var data = e["data"] as JsonObject;
        if (type == "stream.lost") return $"events lost ({Value(data?["reason"])}); read the state again.";
        // the time of day as written in the event (the Mac tool cuts it the same way)
        var time = Value(e["time"]);
        if (time.IndexOf('T') is var tIndex and >= 0) time = time[(tIndex + 1)..];
        foreach (var sep in new[] { '+', '-', 'Z' }) if (time.IndexOf(sep) is var cut and >= 0) { time = time[..cut]; break; }
        string DeviceText(string verb) => $"{verb}: {Value(data?["device"]?["name"])} ({Value(data?["device"]?["id"])})";
        string Job()
        {
            var j = data?["job"] as JsonObject;
            var s = $"{Value(j?["jobId"])} {Value(j?["kind"])} {Value(j?["state"])}";
            if (j?["progress"] is JsonObject p && p["step"] != null && p["of"] != null) { s += $" {Value(p["step"])}/{Value(p["of"])}"; if (p["label"] != null) s += " " + Value(p["label"]); }
            return s;
        }
        string summary = type switch
        {
            "stream.hello" => "",
            "job.updated" => Job(),
            "feature.changed" => $"{Value(data?["feature"])} {(data?["on"]?.GetValue<bool>() == true ? "on" : "off")}" + (data?["detail"] is JsonValue d && d.TryGetValue<string>(out var detail) ? $" ({detail})" : ""),
            "device.connected" => DeviceText("connected"),
            "device.disconnected" => DeviceText("disconnected"),
            "binding.changed" => $"{Value(data?["action"])}: {Value(data?["id"])}",
            "device.changed" => $"{Value(data?["action"])}: {Value(data?["device"]?["name"])} ({Value(data?["device"]?["id"])})",
            "display.changed" => $"{Value(data?["count"])} displays",
            "setting.changed" => $"keys: {string.Join(", ", (data?["keys"] as JsonArray)?.Select(k => Value(k)) ?? Array.Empty<string>())} ({Value(data?["source"])})",
            "home.changed" => $"{(data?["ids"] as JsonArray)?.Count ?? 0} quick actions ({Value(data?["source"])})",
            "sync.changed" => Value(data?["state"]) + (data?["detail"] is JsonValue sd && sd.TryGetValue<string>(out var syncDetail) ? $" ({syncDetail})" : ""),
            "backup.created" => $"{Value(data?["name"])} ({Value(data?["size"])} bytes)",
            "workspace.changed" or "macro.changed" => $"{Value(data?["action"])}: {(data?["name"] is JsonValue nv && nv.TryGetValue<string>(out var nm) ? nm : Value(data?["id"]))}",
            _ => Compact(data),
        };
        return $"{time} {type.PadRight(18)} {summary}";
    }
}
