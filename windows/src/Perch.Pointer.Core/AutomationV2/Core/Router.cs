using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

public sealed class V2Options
{
    public const string ApiVersion = "2.0";
    public const int DefaultMaxBody = 5 * 1024 * 1024, DefaultMaxV1Body = 1024 * 1024;

    public int MaxBodyBytes { get; init; } = DefaultMaxBody;
    /// <summary>/v1 keeps its own, smaller limit (Windows 1 MiB, Mac 64 KiB).</summary>
    public int MaxV1BodyBytes { get; init; } = DefaultMaxV1Body;
    public TimeSpan HandlerTimeout { get; init; } = TimeSpan.FromSeconds(30);
    /// <summary>A failed token check waits this long before the 401 so guessing over loopback is slow.</summary>
    public TimeSpan AuthFailureDelay { get; init; } = TimeSpan.FromMilliseconds(250);
    public required Func<string> Token { get; init; }
    public required Func<int> Port { get; init; }
    /// <summary>One line per request: method, route template, status, milliseconds, request id. Never a body, query, header, token or title.</summary>
    public Action<string>? Log { get; init; }
}

/// <summary>
/// The pure router (contract sections 2 and 3): no sockets. It checks Origin, Host, the token, content type, body size and strict members, matches a
/// route, applies the tier and confirm rules, If-Match and idempotency, runs the handler under a time limit and wraps every answer in the envelope.
/// The transport (<see cref="AutomationServer"/>) only reads the bytes and writes the reply.
/// </summary>
public sealed class Router
{
    private readonly V2Services s;
    private readonly ModuleCatalog catalog;
    private readonly V2Options o;
    private readonly V1Handler v1;

    public Router(V2Services services, V2Options options)
    {
        s = services; catalog = services.Catalog; o = options; v1 = new V1Handler(services, options.MaxV1BodyBytes);
    }

    public V2Services Services => s;
    public V2Options Options => o;

    private static readonly string[] GlobalQuery = { "dryRun", "confirm", "wait", "limit", "cursor", "fuzzy", "exact" };

    /// <summary>Whether the handler of this request is exempt from the 30 second limit and the socket timeouts (events and wait).</summary>
    public bool IsLongRunning(string method, string path)
    {
        if (!path.StartsWith("/v2/", StringComparison.Ordinal)) return false;
        return Match(method, path, out var route, out _, out _) && route!.LongRunning;
    }

    public async Task<ApiResponse> HandleAsync(ApiRequest req, CancellationToken ct = default)
    {
        var sw = Stopwatch.StartNew();
        var rid = RequestId(req);
        ApiResponse res;
        try { res = await Inner(req, rid, ct).ConfigureAwait(false); }
        catch (Exception) { res = Reply(req, rid, Failure500(), null); }
        res.RequestId = rid;
        res.Headers["X-Request-Id"] = rid;
        res.Headers["Cache-Control"] = "no-store";
        res.Headers["X-Content-Type-Options"] = "nosniff";
        o.Log?.Invoke($"{req.Method} {res.RouteTemplate} {res.Status} {sw.ElapsedMilliseconds}ms {rid}");
        return res;
    }

    private static Failure Failure500() => new(ErrorCode.Internal, "That failed unexpectedly.");

    private string RequestId(ApiRequest req)
    {
        if (req.Header("X-Request-Id") is { } given && given.Length is >= 1 and <= 64 && given.All(c => char.IsAsciiLetterOrDigit(c) || c is '.' or '_' or '-')) return given;
        return s.NewRequestId();
    }

    private bool IsV2(ApiRequest r) => r.Path.StartsWith("/v2/", StringComparison.Ordinal) || r.Path == "/v2";

    private async Task<ApiResponse> Inner(ApiRequest req, string rid, CancellationToken ct)
    {
        var v2 = IsV2(req);
        // A web page in a browser always sends Origin (and Sec-Fetch-Site): it must never be able to talk to Perch. (Links and shortcuts never come over HTTP, so they have neither.)
        var http = req.Channel is Channel.Token or Channel.None;
        if (http && (req.Header("Origin") != null || (req.Header("Sec-Fetch-Site") is { } site && !site.Equals("none", StringComparison.OrdinalIgnoreCase))))
            return v2 ? Reply(req, rid, Denied("origin", "Requests from web pages are not allowed."), null, "origin")
                      : Old(403, "Requests from web pages are not allowed.", "origin");
        var port = o.Port();
        var host = req.Header("Host");
        if (http && (host == null || !(host == $"127.0.0.1:{port}" || host == $"localhost:{port}")))
            return v2 ? Reply(req, rid, Denied("host", "Wrong Host."), null, "host") : Old(403, "Wrong Host.", "host");

        if (req.Path == "/ping")
        {
            if (req.Method != "GET") return OldAllow(405, "Use GET.", "GET", "/ping");
            var pong = new JsonObject { ["app"] = "Perch", ["version"] = s.Host.AppVersion, ["platform"] = s.Host.Platform, ["apiVersion"] = V2Options.ApiVersion, ["apis"] = new JsonArray("v1", "v2") };
            return new ApiResponse { Status = 200, Body = Json.Text(pong), RouteTemplate = "/ping" };
        }

        if (req.Path.StartsWith("/v1/", StringComparison.Ordinal))
        {
            if (!V1Handler.Known(req.Path)) return Old(404, "Unknown path.", "?");
            if (!await Authorised(req).ConfigureAwait(false)) return Old(401, "Missing or wrong token.", req.Path);
            return await v1.HandleAsync(req, ct).ConfigureAwait(false);
        }
        if (!v2) return Old(404, "Unknown path.", "?");

        // ---- /v2
        if (!await Authorised(req).ConfigureAwait(false))
            return WithHeader(Reply(req, rid, new Failure(ErrorCode.Unauthorized, "Missing or wrong token.", null, "Read the token from automation.json."), null, "?"), "WWW-Authenticate", "Bearer");

        if (!Match(req.Method, req.Path, out var route, out var routeParams, out var allowed))
        {
            if (allowed.Count > 0)
            {
                var r = Reply(req, rid, new Failure(ErrorCode.InvalidArgument, $"Use {string.Join(" or ", allowed)} for that path.",
                    new JsonObject { ["reason"] = "method", ["allow"] = new JsonArray(allowed.Select(a => (JsonNode?)JsonValue.Create(a)).ToArray()) }, null, 405), null, "?");
                r.Headers["Allow"] = string.Join(", ", allowed);
                return r;
            }
            return Reply(req, rid, Failure.NotFound("route", req.Path, $"There is no route {req.Path}."), null, "?");
        }
        var template = route!.Pattern;

        // ---- body
        if (req.BodyTooLarge || req.Body.Length > o.MaxBodyBytes)
            return Reply(req, rid, new Failure(ErrorCode.InvalidArgument, "That request is too large.", new JsonObject { ["reason"] = "body-too-large", ["limitBytes"] = o.MaxBodyBytes }, null, 413), null, template);
        JsonObject body = new();
        if (req.Body.Length == 0 && route.BodyRequired)
            return Reply(req, rid, Failure.Invalid("This needs a JSON body.", "body-required"), null, template);
        if (req.Body.Length > 0)
        {
            if (!JsonContentType(req.Header("Content-Type")))
                return Reply(req, rid, new Failure(ErrorCode.InvalidArgument, "The body must be application/json; charset=utf-8.", new JsonObject { ["reason"] = "content-type" }, null, 415), null, template);
            try
            {
                var node = JsonNode.Parse(req.Body, null, new JsonDocumentOptions { MaxDepth = 64 });
                if (node is not JsonObject obj) return Reply(req, rid, Failure.Invalid("The body must be a JSON object.", "body-not-object"), null, template);
                body = obj;
            }
            catch (JsonException) { return Reply(req, rid, Failure.Invalid("The body is not valid JSON.", "bad-json"), null, template); }
        }
        if (route.BodyMembers != null)
            foreach (var kv in body)
            {
                if (kv.Key == "confirm" || (kv.Key == "dryRun" && route.DryRun) || route.BodyMembers.Contains(kv.Key)) continue;
                var suggestion = Closest(kv.Key, route.BodyMembers);
                return Reply(req, rid, Failure.Invalid($"Unknown member \"{kv.Key}\".", "unknown-member", member: kv.Key, suggestion: suggestion), null, template);
            }
        if (route.QueryParams != null)
            foreach (var key in req.Query.Keys)
                if (!GlobalQuery.Contains(key) && !route.QueryParams.Contains(key))
                    return Reply(req, rid, Failure.Invalid($"Unknown query parameter \"{key}\".", "unknown-query", member: key, suggestion: Closest(key, route.QueryParams)), null, template);

        // ---- flags: dryRun and confirm
        var dryRun = false; var confirm = false;
        if (Flag(req, body, "dryRun", out var dr, out var drBad)) dryRun = dr;
        if (drBad != null) return Reply(req, rid, drBad, null, template);
        if (dryRun && !route.DryRun) return Reply(req, rid, Failure.Invalid("That route does not take dryRun.", "no-dry-run", member: "dryRun"), null, template);
        if (Flag(req, body, "confirm", out var cf, out var cfBad)) confirm = cf;
        if (cfBad != null) return Reply(req, rid, cfBad, null, template);

        var ctx = new RouteContext(req, route, routeParams!, body, s) { Confirm = confirm, DryRun = dryRun };
        try
        {
            // ---- which channels are switched on, then the tier
            var sw = s.Host.Switches;
            if (ctx.Channel is Channel.Link or Channel.Shortcut && !sw.Enabled)
                return Reply(req, rid, new Failure(ErrorCode.PermissionDenied, "Automation is switched off in Settings, Automation.", new JsonObject { ["reason"] = "automation-off" }), ctx, template);
            if (ctx.Channel == Channel.Link && !sw.LinksEnabled)
                return Reply(req, rid, new Failure(ErrorCode.PermissionDenied, "perch:// links are switched off in Settings, Automation.", new JsonObject { ["reason"] = "links-off" }), ctx, template);
            if (route.Escalation != null) ctx.Tier = Tiers.Max(ctx.Tier, route.Escalation(ctx));
            if (TierPolicy.Check(ctx.Tier, ctx.Channel, s.Host.Switches) is { } denied) return Reply(req, rid, denied, ctx, template);
            // A shortcut runs a guarded command only when "Let links run any command" is on or the action confirmed it (as the Shortcuts intents have always done).
            if (ctx.Channel == Channel.Shortcut && ctx.Tier == Tier.Guarded && !confirm && !dryRun && !sw.LinksRunAny)
                return Reply(req, rid, new Failure(ErrorCode.NeedsConfirmation, "That runs something, so it needs confirming.",
                    new JsonObject { ["effects"] = new JsonArray("Runs a command that is not a harmless toggle."), ["plan"] = new JsonObject(), ["undo"] = null }, "Send confirm: true."), ctx, template);
            var preview = ctx.Tier == Tier.Destructive && !confirm && !dryRun;
            if (preview) { ctx.DryRun = true; ctx.PreviewOnly = true; }

            // ---- If-Match
            if (route.Revisioned && req.Method != "GET" && !ctx.DryRun && s.Revision.CheckIfMatch(ctx.IfMatch) is { } stale) return Reply(req, rid, stale, ctx, template);

            // ---- idempotency
            string? idemKey = null, routeKey = null, bodyHash = null;
            if (route.Async && ctx.IdempotencyKey is { } key)
            {
                if (!IdempotencyStore.ValidKey(key)) return Reply(req, rid, Failure.Invalid("The Idempotency-Key is up to 64 letters, digits, - or _.", "idempotency-key", member: "Idempotency-Key"), ctx, template);
                idemKey = key; routeKey = req.Method + " " + route.Pattern; bodyHash = IdempotencyStore.Hash(req.Body);
                var (outcome, jobId) = s.Idempotency.Check(key, routeKey, bodyHash);
                if (outcome == IdempotencyStore.Outcome.Conflict)
                    return Reply(req, rid, new Failure(ErrorCode.Conflict, "That Idempotency-Key was used with a different request.", new JsonObject { ["reason"] = "idempotency-key" }), ctx, template);
                if (outcome == IdempotencyStore.Outcome.Replay && s.Jobs.Get(jobId!) is { } same)
                {
                    var meta = new ResponseMeta { IdempotentReplay = true };
                    return Respond(req, rid, 200, same, meta, template);
                }
            }

            // a bad ?wait= is refused before anything starts
            var waitSeconds = route.Async ? ctx.QInt("wait", 0, 0, 60) : 0;

            // ---- run it
            var result = await RunHandler(route, ctx, ct).ConfigureAwait(false);

            if (result.Failure != null) return Reply(req, rid, result.Failure, ctx, template);
            if (preview)
            {
                if (result.Job != null) result.Job.MarkCancelled();
                return Reply(req, rid, ctx.NeedsConfirmation(result.Data), ctx, template);
            }
            if (result.Stream != null)
            {
                var stream = new ApiResponse { Status = 200, ContentType = "text/event-stream; charset=utf-8", Stream = result.Stream, OnClosed = result.OnStreamClosed, RouteTemplate = template };
                foreach (var kv in result.Headers) stream.Headers[kv.Key] = kv.Value;
                return stream;
            }
            if (result.Job != null)
            {
                var job = result.Job;
                if (idemKey != null) s.Idempotency.Remember(idemKey, routeKey!, bodyHash!, job.Id);
                var wait = waitSeconds;
                JsonObject json;
                var status = 202;
                if (wait > 0)
                {
                    var (waited, timedOut) = await s.Jobs.WaitAsync(job.Id, TimeSpan.FromSeconds(wait), null, ct).ConfigureAwait(false);
                    json = waited ?? s.Jobs.Get(job.Id)!;
                    if (!timedOut) status = 200;
                }
                else json = s.Jobs.Get(job.Id)!;
                var response = Respond(req, rid, status, json, MetaOf(ctx), template);
                response.Headers["Location"] = "/v2/jobs/" + job.Id;
                return response;
            }
            var ok = Respond(req, rid, result.Status ?? 200, result.Data ?? new JsonObject(), MetaOf(ctx), template);
            if (route.Revisioned) ok.Headers["ETag"] = "\"" + s.Revision.Current + "\"";
            foreach (var kv in result.Headers) ok.Headers[kv.Key] = kv.Value;
            return ok;
        }
        catch (ApiFailure f) { return Reply(req, rid, f.Failure, ctx, template); }
        catch (Exception) { return Reply(req, rid, Failure500(), ctx, template); }
    }

    private async Task<RouteResult> RunHandler(RouteDef route, RouteContext ctx, CancellationToken ct)
    {
        var task = Task.Run(() => route.Handler(ctx), ct);
        if (route.LongRunning) return await task.ConfigureAwait(false);
        var limit = o.HandlerTimeout;
        var done = await Task.WhenAny(task, Task.Delay(limit, ct)).ConfigureAwait(false);
        if (done == task) return await task.ConfigureAwait(false);
        _ = task.ContinueWith(t => { _ = t.Exception; }, TaskContinuationOptions.OnlyOnFaulted);
        return RouteResult.Fail(new Failure(ErrorCode.Timeout, "That took too long.", new JsonObject { ["limitMs"] = (int)limit.TotalMilliseconds }));
    }

    // ---- helpers

    private static bool Flag(ApiRequest req, JsonObject body, string name, out bool value, out Failure? bad)
    {
        value = false; bad = null;
        if (req.Query.TryGetValue(name, out var q))
        {
            if (Automation.ParseBool(q) is { } b) { value = b; return true; }
            bad = Failure.Invalid($"{name} is true or false.", "bad-query", member: name); return false;
        }
        if (body.TryGetPropertyValue(name, out var n) && n != null)
        {
            if (n is JsonValue v && v.TryGetValue<bool>(out var bb)) { value = bb; return true; }
            bad = Failure.Invalid($"{name} is true or false.", "bad-type", member: name); return false;
        }
        return false;
    }

    private static bool JsonContentType(string? header)
    {
        if (header == null) return false;
        var parts = header.Split(';', StringSplitOptions.TrimEntries);
        if (!parts[0].Equals("application/json", StringComparison.OrdinalIgnoreCase)) return false;
        foreach (var p in parts.Skip(1))
            if (p.StartsWith("charset=", StringComparison.OrdinalIgnoreCase) && !p[8..].Trim('"').Equals("utf-8", StringComparison.OrdinalIgnoreCase)) return false;
        return true;
    }

    private static Failure Denied(string reason, string message) => new(ErrorCode.PermissionDenied, message, new JsonObject { ["reason"] = reason });

    private async Task<bool> Authorised(ApiRequest r)
    {
        if (r.Channel is Channel.Link or Channel.Shortcut) return true;
        var auth = r.Header("Authorization");
        if (auth != null && auth.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
        {
            var given = Encoding.UTF8.GetBytes(auth[7..].Trim());
            var expected = Encoding.UTF8.GetBytes(o.Token());
            if (given.Length == expected.Length && CryptographicOperations.FixedTimeEquals(given, expected)) return true;
        }
        if (o.AuthFailureDelay > TimeSpan.Zero) await Task.Delay(o.AuthFailureDelay).ConfigureAwait(false);
        return false;
    }

    /// <summary>
    /// The closest known name to a mistyped one, for "did you mean". Case does not matter. A candidate counts when the edit distance is at most
    /// <c>max(1, min(2, length / 3))</c>; the nearest wins and the first of equals. The Mac app and tool use the same rule.
    /// </summary>
    public static string? Closest(string text, IEnumerable<string> options)
    {
        string? best = null; var bestDistance = int.MaxValue;
        foreach (var opt in options)
        {
            var d = Distance(text.ToLowerInvariant(), opt.ToLowerInvariant());
            if (d <= Math.Max(1, Math.Min(2, opt.Length / 3)) && d < bestDistance) { bestDistance = d; best = opt; }
        }
        return best;
    }

    /// <summary>Edit distance where swapping two neighbouring letters costs one (so "nmae" is one step from "name").</summary>
    public static int Distance(string a, string b)
    {
        if (a.Length == 0) return b.Length;
        if (b.Length == 0) return a.Length;
        var d = new int[a.Length + 1, b.Length + 1];
        for (var i = 0; i <= a.Length; i++) d[i, 0] = i;
        for (var j = 0; j <= b.Length; j++) d[0, j] = j;
        for (var i = 1; i <= a.Length; i++)
            for (var j = 1; j <= b.Length; j++)
            {
                d[i, j] = Math.Min(Math.Min(d[i - 1, j] + 1, d[i, j - 1] + 1), d[i - 1, j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
                if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) d[i, j] = Math.Min(d[i, j], d[i - 2, j - 2] + 1);
            }
        return d[a.Length, b.Length];
    }

    // ---- route matching

    /// <summary>Find the route for a request. <paramref name="allowed"/> lists the methods the path does take (for 405).</summary>
    public bool Match(string method, string path, out RouteDef? route, out Dictionary<string, string>? values, out List<string> allowed)
    {
        route = null; values = null; allowed = new List<string>();
        var segs = path.Split('/', StringSplitOptions.RemoveEmptyEntries);
        RouteDef? best = null; Dictionary<string, string>? bestValues = null; var bestScore = -1;
        foreach (var r in catalog.Routes)
        {
            var pat = r.Segments;
            if (pat.Length != segs.Length) continue;
            var vals = new Dictionary<string, string>(); var literals = 0; var ok = true;
            for (var i = 0; i < pat.Length && ok; i++)
            {
                var p = pat[i];
                if (p.Length > 2 && p[0] == '{' && p[^1] == '}') { var v = ApiRequest.Decode(segs[i].Replace("+", "%2B")); if (v.Length == 0) ok = false; else vals[p[1..^1]] = v; }
                else if (p == segs[i] || p == ApiRequest.Decode(segs[i].Replace("+", "%2B"))) literals++;
                else ok = false;
            }
            if (!ok) continue;
            if (!allowed.Contains(r.Method)) allowed.Add(r.Method);
            if (r.Method != method) continue;
            if (literals > bestScore) { best = r; bestValues = vals; bestScore = literals; }
        }
        if (best == null) return false;
        route = best; values = bestValues; return true;
    }

    // ---- replies

    private ResponseMeta MetaOf(RouteContext? ctx)
    {
        var m = new ResponseMeta { Revision = s.Revision.Current };
        if (ctx != null) { m.Matched = ctx.Matched; m.TimedOut = ctx.TimedOut; m.Warnings.AddRange(ctx.Warnings); }
        return m;
    }

    private JsonObject MetaJson(string rid, ResponseMeta m) => Envelope.MetaJson(V2Options.ApiVersion, s.Host.Platform, rid, m);

    private ApiResponse Respond(ApiRequest req, string rid, int status, JsonObject data, ResponseMeta meta, string template) =>
        new() { Status = status, Body = Envelope.Ok(data, MetaJson(rid, meta)), RouteTemplate = template };

    private ApiResponse Reply(ApiRequest req, string rid, Failure f, RouteContext? ctx, string template = "?")
    {
        var res = new ApiResponse { Status = f.HttpStatus, Body = Envelope.Error(f, MetaJson(rid, MetaOf(ctx))), RouteTemplate = template };
        if (f.Code == ErrorCode.Busy && f.HttpStatus == 503) res.Headers["Retry-After"] = "1";
        return res;
    }

    private static ApiResponse WithHeader(ApiResponse r, string name, string value) { r.Headers[name] = value; return r; }

    private static ApiResponse Old(int status, string message, string template) => new() { Status = status, Body = Envelope.V1Error(message), RouteTemplate = template };

    private static ApiResponse OldAllow(int status, string message, string allow, string template)
    {
        var r = Old(status, message, template); r.Headers["Allow"] = allow; return r;
    }

    /// <summary>The 503 a full server sends (too many connections or event streams).</summary>
    public ApiResponse ServerFull(ApiRequest? req, string what)
    {
        var rid = s.NewRequestId();
        var res = new ApiResponse { Status = 503, Body = Envelope.Error(new Failure(ErrorCode.Busy, $"Perch has too many {what} open right now.", null, "Try again in a moment.", 503), MetaJson(rid, new ResponseMeta { Revision = s.Revision.Current })), RouteTemplate = "?", RequestId = rid };
        res.Headers["Retry-After"] = "1"; res.Headers["X-Request-Id"] = rid;
        return res;
    }

    /// <summary>The 413 or 400 the transport sends before it has a full request to hand over.</summary>
    public ApiResponse Malformed(string path, bool tooLarge)
    {
        var rid = s.NewRequestId();
        ApiResponse res;
        if (path.StartsWith("/v2/", StringComparison.Ordinal))
            res = tooLarge
                ? new ApiResponse { Status = 413, Body = Envelope.Error(new Failure(ErrorCode.InvalidArgument, "That request is too large.", new JsonObject { ["reason"] = "body-too-large", ["limitBytes"] = o.MaxBodyBytes }, null, 413), MetaJson(rid, new ResponseMeta())) }
                : new ApiResponse { Status = 400, Body = Envelope.Error(Failure.Invalid("That was not a request Perch understands.", "malformed-request"), MetaJson(rid, new ResponseMeta())) };
        else res = Old(400, "That was not a request Perch understands.", "?");
        res.RequestId = rid; res.Headers["X-Request-Id"] = rid;
        return res;
    }
}
