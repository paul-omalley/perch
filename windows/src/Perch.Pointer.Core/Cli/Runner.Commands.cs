using System.Net.Http;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Core.Cli;

public sealed partial class CliRun
{
    private bool StderrIsTty => options.StderrIsTty?.Invoke() ?? !Console.IsErrorRedirected;

    // ---- a command from the table

    private string? Val(string name) =>
        parsed.Positionals.TryGetValue(name, out var p) ? p : parsed.Options.TryGetValue(name, out var o) && o != null ? (o is JsonArray a ? string.Join(",", a.Select(x => Render.Value(x))) : Render.Value(o)) : null;

    private JsonNode? ReadMember(string source)
    {
        // @file or @- (stdin): the JSON in it becomes the member.
        var where = source[1..];
        try
        {
            var text = where == "-" ? (options.ReadStdin ?? Console.In.ReadToEnd)() : (options.ReadFile ?? File.ReadAllText)(where);
            return JsonNode.Parse(text);
        }
        catch (Exception e) when (e is System.Text.Json.JsonException or IOException or UnauthorizedAccessException or ArgumentException) { throw new CliFileException(where); }
    }

    /// <summary>A file (or standard input) given with --from-file could not be read as JSON.</summary>
    private sealed class CliFileException : Exception { public CliFileException(string where) : base($"Could not read JSON from {where}.") { } }

    private async Task<int> RunGeneric(CliCommand cmd)
    {
        if (cmd.Request == null || cmd.Request.RpcCommand != null)
        {
            error.WriteLine($"perch: {cmd.Name} is not available in this build.");
            return CliExit.Unsupported;
        }
        var req = cmd.Request;
        var confirm = flags.Yes;
        while (true)
        {
            string method, path; string? body;
            try { (method, path, body) = Build(cmd, req, confirm); }
            catch (CliFileException e) { error.WriteLine($"perch: {e.Message}"); return CliExit.Usage; }
            var r = await client.SendAsync(new HttpMethod(method), path, body, ct, null, IdempotencyHeaders(cmd)).ConfigureAwait(false);
            if (IsOk(r, out var env))
            {
                var data = (JsonObject)env!["data"]!;
                if (flags.Envelope) { output.WriteLine(Render.Pretty(env)); return JobOutcomeExit(data); }
                if (data["jobId"] != null && data["kind"] != null && data["state"] != null && (cmd.Async || r.Status == 202))
                {
                    if (flags.Wait)
                    {
                        if (!Render.JobFinished(data) && !flags.Quiet && !flags.Json) output.WriteLine(Render.JobAccepted(data));
                        return await Follow(data).ConfigureAwait(false);
                    }
                    if (flags.Json) output.WriteLine(Render.Pretty(data));
                    else if (flags.Quiet) output.WriteLine(Render.Value(data["jobId"]));
                    else output.WriteLine(Render.JobAccepted(data));
                    return Render.JobFinished(data) ? Render.JobExit(data) : CliExit.Ok;
                }
                return Print(cmd, data);
            }
            // Needs confirming: ask when a person is there, otherwise say what would happen and stop.
            if (r.Status == 428 && !confirm && r.Json?["error"] is JsonObject ce && ce["code"]?.GetValue<string>() == "needs-confirmation")
            {
                var effects = (ce["details"]?["effects"] as JsonArray)?.Select(e => Render.Value(e)).ToList() ?? new List<string> { Render.Value(ce["message"]) };
                if (Interactive && !flags.Json && !flags.Envelope)
                {
                    foreach (var e in effects) error.WriteLine(e);
                    error.Write("Continue? [y/N] ");
                    var answer = (options.ReadLine ?? Console.In.ReadLine)();
                    if (answer != null && answer.Trim().StartsWith("y", StringComparison.OrdinalIgnoreCase)) { confirm = true; continue; }
                    error.WriteLine("Nothing was changed.");
                    return CliExit.NeedsConfirmation;
                }
                return ReportFor(cmd, r);
            }
            return ReportFor(cmd, r);
        }
    }

    /// <summary>An error reply. The older commands (legacyJson rows) keep the v1 error shape for --json, unless another v2-only flag asks for more (contract section 12.5).</summary>
    private int ReportFor(CliCommand cmd, HttpResult r)
    {
        if (cmd.LegacyJson && flags.Json && !flags.Envelope && !flags.Wait && !flags.DryRun && r.Json?["error"] is JsonObject le && le["code"]?.GetValue<string>() != "unauthorized")
        {
            output.WriteLine(Render.Pretty(Render.V1Error(le)));
            return ErrorsExit(le["code"]?.GetValue<string>());
        }
        return Report(r);
    }

    private static int JobOutcomeExit(JsonObject data) => data["jobId"] != null && Render.JobFinished(data) ? Render.JobExit(data) : CliExit.Ok;

    private IDictionary<string, string>? IdempotencyHeaders(CliCommand cmd) => null;

    private (string Method, string Path, string? Body) Build(CliCommand cmd, CliRequest req, bool confirm)
    {
        var route = Regex.Replace(req.Route, @"\{(\w+)\}", m => Uri.EscapeDataString(Val(m.Groups[1].Value) ?? ""));
        var query = new List<string>();
        foreach (var (param, name) in req.Query)
            if (Val(name) is { } v) query.Add($"{Uri.EscapeDataString(param)}={Uri.EscapeDataString(v).Replace("%2C", ",").Replace("%2A", "*")}");     // commas and stars stay as they are, as on the Mac
        if (flags.DryRun) query.Add("dryRun=true");
        if (flags.Fuzzy) query.Add("fuzzy=true");
        if (flags.Exact) query.Add("exact=true");
        if (flags.IncludeSensitive) query.Add("includeSensitive=true");
        query.Sort(StringComparer.Ordinal);
        string? body = null;
        if (req.Method is "POST" or "PUT" or "PATCH")
        {
            JsonObject o;
            if (req.BodyFromFile != null && Val(req.BodyFromFile) is { } file) o = ReadMember("@" + file) as JsonObject ?? new JsonObject();
            else
            {
                o = new JsonObject();
                foreach (var (member, name) in req.Body)
                {
                    // "@from-file": the member is the JSON in the file named by that option (or standard input for "-").
                    if (name.StartsWith('@')) { if (Val(name[1..]) is { } fromFile && ReadMember("@" + fromFile) is { } member2) o[member] = member2; continue; }
                    JsonNode? v = parsed.Options.TryGetValue(name, out var typed) && typed != null ? typed.DeepClone() : parsed.Positionals.TryGetValue(name, out var s) ? JsonValue.Create(s) : null;
                    if (v == null) continue;
                    if (v is JsonValue jv && jv.TryGetValue<string>(out var text) && text.StartsWith('@') && text.Length > 1) v = ReadMember(text);
                    o[member] = v;
                }
            }
            if (confirm) o["confirm"] = true;
            body = o.ToJsonString();
        }
        else if (confirm) query.Add("confirm=true");
        return (req.Method, route + (query.Count > 0 ? "?" + string.Join("&", query) : ""), body);
    }

    private int Print(CliCommand cmd, JsonObject data)
    {
        var o = cmd.Output;
        // --out <file> (an export): the data as pretty JSON into the file, the way --json would print it.
        if (parsed.Options.TryGetValue("out", out var outNode) && outNode is JsonValue outValue && outValue.TryGetValue<string>(out var outPath))
        {
            try { (options.WriteFile ?? File.WriteAllText)(outPath, Render.Pretty(data) + "\n"); }
            catch (Exception) { error.WriteLine($"perch: Could not write {outPath}."); return CliExit.Failed; }
            if (!flags.Quiet) output.WriteLine($"Wrote {outPath}");
            return CliExit.Ok;
        }
        if (flags.Json) { output.WriteLine(Render.Pretty(data)); return o.Kind == "job" ? JobOutcomeExit(data) : CliExit.Ok; }
        if (cmd.Path.Count == 2 && cmd.Path[0] == "log" && cmd.Path[1] == "tail") { foreach (var line in data["lines"] as JsonArray ?? new JsonArray()) output.WriteLine(Render.Value(line)); return CliExit.Ok; }     // the log, one line each
        switch (o.Kind)
        {
            case "table":
            {
                var items = Render.At(data, o.ItemsPath ?? "items") as JsonArray ?? new JsonArray();
                if (flags.Quiet) { foreach (var i in items) output.WriteLine(Render.Value(Render.At(i, o.QuietPath ?? "id"))); return CliExit.Ok; }
                output.Write(Render.Table(items.ToList(), o.Columns));
                if (data["next"] != null) error.WriteLine("(more: --cursor " + Render.Value(data["next"]) + ")");
                return CliExit.Ok;
            }
            case "record": output.Write(Render.Record(data)); return CliExit.Ok;
            case "value": output.WriteLine(Render.Value(data["value"])); return CliExit.Ok;
            case "job": output.Write(data["jobId"] != null ? Render.Job(data) : Render.Record(data)); return JobOutcomeExit(data);     // a dry run answers with a plan, not a job
            case "raw": output.WriteLine(Render.Pretty(data)); return CliExit.Ok;
            default:
                if (!flags.Quiet) output.WriteLine(data["message"]?.GetValue<string>() ?? "Done.");
                return CliExit.Ok;
        }
    }

    // ---- following a job

    private async Task<int> Follow(JsonObject job)
    {
        var id = job["jobId"]!.GetValue<string>();
        var seq = job["updateSeq"]?.GetValue<long>() ?? 0;
        var total = flags.Timeout ?? TimeSpan.FromSeconds(60);
        var started = DateTime.UtcNow; var virtualWaited = TimeSpan.Zero;       // a wait that times out used up all its seconds, whatever the clock says
        var show = !flags.Quiet && !flags.Json && !flags.Envelope && StderrIsTty;
        string? lastProgress = null;
        while (!Render.JobFinished(job))
        {
            var left = total - (DateTime.UtcNow - started > virtualWaited ? DateTime.UtcNow - started : virtualWaited);
            if (left <= TimeSpan.Zero)
            {
                error.WriteLine($"perch: timed out waiting; job {id} is still running.");
                error.WriteLine($"hint: perch job wait {id}");
                if (flags.Json) output.WriteLine(Render.Pretty(job));
                return CliExit.Timeout;
            }
            var secs = (int)Math.Clamp(Math.Ceiling(left.TotalSeconds), 1, 25);
            var r = await client.SendAsync(HttpMethod.Get, $"/v2/jobs/{Uri.EscapeDataString(id)}/wait?timeout={secs}&since={seq}", null, ct, TimeSpan.FromSeconds(secs + 15)).ConfigureAwait(false);
            if (!IsOk(r, out var env)) return Report(r);
            var next = (JsonObject)env!["data"]!;
            var nextSeq = next["updateSeq"]?.GetValue<long>() ?? seq;
            if (!Render.JobFinished(next) && nextSeq == seq) virtualWaited += TimeSpan.FromSeconds(secs);      // nothing changed: the wait ran its whole length
            job = next; seq = nextSeq;
            if (show && job["progress"] is JsonObject p)
            {
                var line = $"  step {Render.Value(p["step"])} of {Render.Value(p["of"])}{(p["label"] != null ? ": " + Render.Value(p["label"]) : "")}";
                if (line != lastProgress) { error.WriteLine(line); lastProgress = line; }
            }
        }
        if (flags.Json || flags.Envelope) output.WriteLine(Render.Pretty(job));
        else output.Write(Render.Job(job));
        return Render.JobExit(job);
    }

    private async Task<int> JobWait()
    {
        var id = parsed.Positionals["id"];
        var r = await client.SendAsync(HttpMethod.Get, $"/v2/jobs/{Uri.EscapeDataString(id)}", null, ct).ConfigureAwait(false);
        if (!IsOk(r, out var env)) return Report(r);
        return await Follow((JsonObject)env!["data"]!).ConfigureAwait(false);
    }

    // ---- events

    private async Task<int> Events()
    {
        using var stopAt = CancellationTokenSource.CreateLinkedTokenSource(ct);
        if (flags.Timeout is { } t) stopAt.CancelAfter(t);
        var token = stopAt.Token;
        long? last = parsed.Options.TryGetValue("since", out var s) && s != null ? s.GetValue<long>() : null;
        var count = parsed.Options.TryGetValue("count", out var c) && c != null ? c.GetValue<long>() : (long?)null;
        var filter = Val("filter");
        long seen = 0; var attempts = 0;
        while (!token.IsCancellationRequested)
        {
            var q = new List<string> { "heartbeat=15" };
            if (filter != null) q.Add("types=" + Uri.EscapeDataString(filter).Replace("%2C", ",").Replace("%2A", "*"));
            if (last != null) q.Add("since=" + last);
            HttpResponseMessage? response = null;
            var gotSomething = false;
            try
            {
                response = await client.OpenStreamAsync("/v2/events?" + string.Join("&", q), token).ConfigureAwait(false);
                if ((int)response.StatusCode != 200)
                {
                    var body = await response.Content.ReadAsStringAsync(token).ConfigureAwait(false);
                    return Report(new HttpResult((int)response.StatusCode, body, new Dictionary<string, string>()));
                }
                using var stream = await response.Content.ReadAsStreamAsync(token).ConfigureAwait(false);
                using var reader = new StreamReader(stream, Encoding.UTF8);
                var data = new StringBuilder();
                string? line;
                while ((line = await reader.ReadLineAsync(token).ConfigureAwait(false)) != null)
                {
                    if (line.StartsWith("data:", StringComparison.Ordinal)) data.Append(line[5..].TrimStart());
                    else if (line.Length == 0 && data.Length > 0)
                    {
                        var ev = JsonNode.Parse(data.ToString()) as JsonObject;
                        data.Clear();
                        if (ev == null) continue;
                        var etype = ev["type"]?.GetValue<string>();
                        gotSomething = true;
                        if (ev["id"] != null && etype != "stream.hello") last = ev["id"]!.GetValue<long>();
                        if (etype == "stream.hello") continue;
                        if (etype == "stream.lost")
                        {
                            output.WriteLine(flags.Json || flags.Envelope ? Render.Compact(ev) : Render.EventLine(ev));
                            continue;
                        }
                        output.WriteLine(flags.Json || flags.Envelope ? Render.Compact(ev) : Render.EventLine(ev));
                        if (++seen >= (count ?? long.MaxValue)) return CliExit.Ok;
                    }
                }
            }
            catch (OperationCanceledException) { return CliExit.Ok; }
            catch (Exception e) when (e is HttpRequestException or IOException) { }
            finally { response?.Dispose(); }

            // The stream ended without us asking: reconnect with the last id, up to five times in a row, then say Perch has gone.
            if (token.IsCancellationRequested) return CliExit.Ok;
            attempts = gotSomething ? 0 : attempts + 1;
            if (attempts > 5) { error.WriteLine("perch: Perch stopped sending events (it may have quit)."); return CliExit.NotRunning; }
            try { await Task.Delay(gotSomething ? 50 : 200, token).ConfigureAwait(false); } catch (OperationCanceledException) { return CliExit.Ok; }
        }
        return CliExit.Ok;
    }

    // ---- doctor

    private async Task<int> Doctor(ConnectResult connected)
    {
        var checks = new List<JsonObject>();
        void Add(DoctorCheck c) => checks.Add(c.ToJson("cli"));
        var link = connected.Link;

        Add(connected.Discovery != null ? DoctorCheck.Pass("connect.discovery", "Finding Perch", $"Read {connected.DiscoveryFile} (port {flags.Port ?? connected.Discovery.Value.Port}).")
            : DoctorCheck.Fail("connect.discovery", "Finding Perch", connected.Message, new DoctorRemediation("Start Perch (or use --launch). Is Allow automation on in Settings, Automation?", null, "perch:Automation")));
        if (connected.Discovery == null) Add(DoctorCheck.Skip("connect.process", "Perch process"));
        else if (connected.Discovery.Value.Pid > 0 && !connected.ProcessAlive)
            Add(DoctorCheck.Fail("connect.process", "Perch process", $"{connected.DiscoveryFile} is left over from a Perch that has quit.", new DoctorRemediation("Start Perch; it replaces the file.")));
        else Add(DoctorCheck.Pass("connect.process", "Perch process", connected.Discovery.Value.Pid > 0 ? $"Process {connected.Discovery.Value.Pid} is running." : "Running."));

        JsonObject? server = null; var tokenFine = false;
        if (link == null)
        {
            Add(connected.Stage == "ping" ? DoctorCheck.Fail("connect.ping", "Perch answers", connected.Message) : DoctorCheck.Skip("connect.ping", "Perch answers"));
            Add(DoctorCheck.Skip("version.api", "API version")); Add(DoctorCheck.Skip("connect.token", "Token"));
        }
        else
        {
            Add(DoctorCheck.Pass("connect.ping", "Perch answers", $"Perch {link.AppVersion} on {link.Platform} at port {link.Port}."));
            if (link.IsOld) Add(DoctorCheck.Fail("version.api", "API version", "This Perch is older than the perch tool and speaks only the first API; only the old commands work.", new DoctorRemediation("Update Perch.")));
            else if (link.Major != 2) Add(DoctorCheck.Fail("version.api", "API version", $"The tool speaks API {ApiVersion} but Perch speaks {link.ApiVersion}.", new DoctorRemediation(link.Major > 2 ? "Update the perch tool." : "Update Perch.")));
            else if (link.ApiVersion != ApiVersion) Add(DoctorCheck.Pass("version.api", "API version", $"The tool speaks {ApiVersion}; Perch speaks {link.ApiVersion} (the same major, so it works)."));
            else Add(DoctorCheck.Pass("version.api", "API version", "Tool and Perch both speak API " + ApiVersion + "."));
            if (link.IsOld || link.Major != 2) Add(DoctorCheck.Skip("connect.token", "Token"));
            else
            {
                var r = await client.SendAsync(HttpMethod.Get, "/v2/doctor", null, ct).ConfigureAwait(false);
                if (IsOk(r, out var env)) { server = (JsonObject)env!["data"]!; tokenFine = true; Add(DoctorCheck.Pass("connect.token", "Token", "The token in automation.json is accepted.")); }
                else if (r.Status == 401) Add(DoctorCheck.Fail("connect.token", "Token", "Perch refused the token.", new DoctorRemediation("Try again in a moment (Perch may have restarted). If it keeps happening, make a new token in Settings, Automation.", null, "perch:Automation")));
                else { tokenFine = true; Add(DoctorCheck.Pass("connect.token", "Token", "The token in automation.json is accepted.")); Add(DoctorCheck.Warn("doctor.server", "Perch's own checks", "Perch could not run its checks (HTTP " + r.Status + ").")); }
            }
        }
        Add(DoctorCheck.Pass("version.tool", "The perch tool", $"perch {ToolVersion}, API {ApiVersion}."));

        var all = checks.Concat((server?["checks"] as JsonArray)?.OfType<JsonObject>().Select(c => (JsonObject)c.DeepClone()) ?? Enumerable.Empty<JsonObject>()).ToList();
        // --check a,b: print and exit by only those checks: an id, or a prefix before the dot (perm is every perm.*).
        var wanted = (Val("check") ?? "").Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        static bool Matches(JsonObject c, string w) { var id = c["id"]?.GetValue<string>() ?? ""; return id == w || id.StartsWith(w + ".", StringComparison.Ordinal); }
        if (wanted.Length > 0)
        {
            if (wanted.FirstOrDefault(w => !all.Any(c => Matches(c, w))) is { } unknown)
            {
                var ids = string.Join(", ", all.Select(c => c["id"]?.GetValue<string>()));
                return Fail($"There is no check called \"{unknown}\".", CliExit.Usage, $"The checks are: {ids}." + (link != null ? "" : " Perch's own checks are listed only when Perch is running."));
            }
            all = all.Where(c => wanted.Any(w => Matches(c, w))).ToList();
        }
        int Count(string st) => all.Count(c => c["status"]?.GetValue<string>() == st);
        var doctor = new JsonObject
        {
            ["healthy"] = Count("fail") == 0,
            ["summary"] = new JsonObject { ["pass"] = Count("pass"), ["warn"] = Count("warn"), ["fail"] = Count("fail"), ["skip"] = Count("skip") },
            ["checks"] = new JsonArray(all.Select(c => (JsonNode?)c).ToArray()),
        };
        if (fixedSteps.Count > 0) doctor["fixed"] = new JsonArray(fixedSteps.Select(f => (JsonNode?)JsonValue.Create(f)).ToArray());
        if (flags.Json || flags.Envelope) output.WriteLine(Render.Pretty(doctor));
        else { foreach (var step in fixedSteps) output.WriteLine("Fixed: " + step); output.Write(Render.Doctor(doctor)); }
        _ = tokenFine;
        if (link == null && (wanted.Length == 0 || all.Any(c => c["origin"]?.GetValue<string>() != "cli"))) return CliExit.NotRunning;
        var strict = parsed.Options.TryGetValue("strict", out var st) && st?.GetValue<bool>() == true;
        return Count("fail") > 0 || (strict && Count("warn") > 0) ? CliExit.Failed : CliExit.Ok;
    }

    // ---- completion

    private int CompletionCommand()
    {
        output.Write(Completion.Generate(parsed.Positionals["shell"], table));
        return CliExit.Ok;
    }
}
