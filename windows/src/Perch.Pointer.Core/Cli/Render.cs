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

    /// <summary>JSON as the Mac tool prints it, so the two tools' output matches: keys sorted, two-space indent, <c>"key" : value</c>, empty containers on separate lines.</summary>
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
                if (keys.Count == 0) { sb.Append(pretty ? "{\n" + new string(' ', depth * 2) + "}" : "{}"); return; }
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
                if (a.Count == 0) { sb.Append(pretty ? "[\n" + new string(' ', depth * 2) + "]" : "[]"); return; }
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
    public static string Value(JsonNode? n) => n == null ? "" : AutomationCli.ValueText(n);

    public static JsonNode? At(JsonNode? n, string path)
    {
        foreach (var part in path.Split('.', StringSplitOptions.RemoveEmptyEntries))
            n = n is JsonObject o && o.TryGetPropertyValue(part, out var v) ? v : null;
        return n;
    }

    // ---- tables and records

    public static string Table(IReadOnlyList<JsonNode?> rows, IReadOnlyList<CliColumn>? columns, bool header = true)
    {
        if (rows.Count == 0) return "(none)\n";
        var cols = columns?.ToList() ?? Infer(rows);
        if (cols.Count == 0) return "";
        var cells = rows.Select(r => cols.Select(c => Value(At(r, c.Path))).ToList()).ToList();
        var widths = cols.Select((c, i) => Math.Max(c.Width ?? 0, Math.Max(header ? c.Header.Length : 0, cells.Count == 0 ? 0 : cells.Max(row => row[i].Length)))).ToList();
        var sb = new StringBuilder();
        if (header) sb.Append(Line(cols.Select(c => c.Header).ToList(), widths)).Append('\n');
        foreach (var row in cells) sb.Append(Line(row, widths)).Append('\n');
        return sb.ToString();
    }

    private static string Line(IReadOnlyList<string> cells, IReadOnlyList<int> widths)
    {
        var sb = new StringBuilder();
        for (var i = 0; i < cells.Count; i++)
        {
            if (i == cells.Count - 1) sb.Append(cells[i]); else sb.Append(cells[i].PadRight(widths[i])).Append("  ");
        }
        return sb.ToString().TrimEnd();
    }

    private static List<CliColumn> Infer(IReadOnlyList<JsonNode?> rows)
    {
        var first = rows.OfType<JsonObject>().FirstOrDefault();
        if (first == null) return new();
        return first.Where(kv => kv.Value is JsonValue).Take(6).Select(kv => new CliColumn(kv.Key.ToUpperInvariant(), kv.Key)).ToList();
    }

    public static string Record(JsonObject o, string indent = "")
    {
        var sb = new StringBuilder();
        var width = o.Count == 0 ? 0 : o.Max(kv => kv.Key.Length);
        foreach (var kv in o)
        {
            if (kv.Value is JsonObject child && child.Count > 0) { sb.Append(indent).Append(kv.Key).Append(":\n").Append(Record(child, indent + "  ")); continue; }
            sb.Append(indent).Append((kv.Key + ":").PadRight(width + 2)).Append(Value(kv.Value)).Append('\n');
        }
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

    public static string Job(JsonObject job)
    {
        var state = job["state"]?.GetValue<string>() ?? "?";
        var status = job["result"]?["status"]?.GetValue<string>();
        var kind = job["kind"]?.GetValue<string>(); var name = job["target"]?["name"]?.GetValue<string>();
        var sb = new StringBuilder($"Job {job["jobId"]?.GetValue<string>() ?? "?"}: {state}{(status is "partial" ? " (partial)" : "")}\n");
        if (kind != null) sb.Append($"  {kind}{(name != null ? " " + name : "")}\n");
        if (job["progress"] is JsonObject p && state is "accepted" or "running") sb.Append($"  step {Value(p["step"])} of {Value(p["of"])}{(p["label"] != null ? ": " + Value(p["label"]) : "")}\n");
        if (job["cancelRequested"]?.GetValue<bool>() == true && state is "accepted" or "running") sb.Append("  cancel requested\n");
        if (job["error"] is JsonObject e) sb.Append($"  error: {Value(e["message"])} ({Value(e["code"])})\n");
        if (job["result"]?["items"] is JsonArray items)
            foreach (var it in items.OfType<JsonObject>())
            {
                var outcome = Value(it["outcome"]);
                sb.Append($"  {Value(it["item"]?["name"] ?? it["item"]?["id"])}  {outcome}{(it["note"] != null ? ": " + Value(it["note"]) : "")}\n");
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
        if (error["code"]?.GetValue<string>() == "needs-confirmation")
        {
            if (Find("effects") is JsonArray eff) foreach (var e in eff) sb.Append("  - ").Append(Value(e)).Append('\n');
            if (Find("undo") is { } undo && Value(undo).Length > 0) sb.Append("  Undo: ").Append(Value(undo)).Append('\n');
            sb.Append("Run it again with --yes to go ahead.\n");
        }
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

    public static string Capabilities(JsonObject caps)
    {
        var sb = new StringBuilder();
        var build = caps["build"] as JsonObject;
        sb.Append($"Perch {Value(build?["version"])} on {Value(build?["platform"])}, API {Value(caps["apiVersion"])}\n\nAreas:\n");
        foreach (var kv in (caps["areas"] as JsonObject) ?? new JsonObject()) sb.Append(Cap(kv.Key, kv.Value));
        sb.Append("\nFeatures:\n");
        foreach (var kv in (caps["features"] as JsonObject) ?? new JsonObject()) sb.Append(Cap(kv.Key, kv.Value));
        if (caps["permissions"] is JsonObject perms && perms.Count > 0)
        {
            sb.Append("\nPermissions:\n");
            foreach (var kv in perms) sb.Append($"  {kv.Key,-24} {Value(kv.Value)}\n");
        }
        if (caps["limits"] is JsonObject limits)
        {
            sb.Append("\nLimits:\n");
            foreach (var kv in limits) sb.Append($"  {kv.Key,-24} {Value(kv.Value)}\n");
        }
        return sb.ToString();
    }

    private static string Cap(string name, JsonNode? c)
    {
        var yes = c?["available"]?.GetValue<bool>() == true;
        var extra = c?["mode"] != null ? " (" + Value(c["mode"]) + ")" : "";
        var why = !yes && c?["reason"] != null ? "  " + Value(c["reason"]) : "";
        return $"  {name,-24} {(yes ? "yes" : "no ")}{extra}{why}\n";
    }

    // ---- events

    public static string EventLine(JsonObject e)
    {
        var type = Value(e["type"]); var data = e["data"] as JsonObject;
        string time;
        try { time = DateTimeOffset.Parse(Value(e["time"]), CultureInfo.InvariantCulture).ToString("HH:mm:ss", CultureInfo.InvariantCulture); } catch (FormatException) { time = "--:--:--"; }
        string DeviceText(string verb) => $"{verb}: {Value(data?["device"]?["name"] ?? data?["device"]?["id"])} ({Value(data?["device"]?["id"])})";
        string summary = type switch
        {
            "job.updated" => $"{Value(At(data, "job.kind"))} {Value(At(data, "job.state"))} {Value(At(data, "job.jobId"))}",
            "feature.changed" => $"{Value(data?["feature"])} {(data?["on"]?.GetValue<bool>() == true ? "on" : "off")}",
            "device.connected" => DeviceText("connected"),
            "device.disconnected" => DeviceText("disconnected"),
            "display.changed" => $"{Value(data?["count"])} displays",
            "setting.changed" => $"{string.Join(", ", (data?["keys"] as JsonArray)?.Select(k => Value(k)) ?? Array.Empty<string>())} (revision {Value(data?["revision"])}, from {Value(data?["source"])})".Replace("  ", " ").TrimStart(),
            "workspace.changed" or "macro.changed" => $"{Value(data?["action"])}: {Value(data?["name"] ?? data?["id"])}",
            _ => Compact(data),
        };
        return $"{time}  {type,-20}  {summary}";
    }
}
