using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// The frozen v1 routes (<c>/v1/state</c>, <c>/v1/commands</c>, <c>POST /v1/command</c>): same replies as always (the Stream Deck plugin, Shortcuts and old tools read them).
/// Only additions: an <c>Allow</c> header on a 405. The token check is the router's.
/// </summary>
public sealed class V1Handler
{
    private readonly int maxBody;
    private readonly V2Services s;
    public V1Handler(V2Services services, int maxBody = 1024 * 1024) { s = services; this.maxBody = maxBody; }

    public static bool Known(string path) => path is "/v1/state" or "/v1/commands" or "/v1/command";

    private static ApiResponse Json(int status, string body, string template) => new() { Status = status, Body = body, RouteTemplate = template };
    private static ApiResponse Wrong(string use, string template)
    {
        var r = Json(405, Envelope.V1Error("Use " + use + "."), template);
        r.Headers["Allow"] = use; return r;
    }

    public async Task<ApiResponse> HandleAsync(ApiRequest r, CancellationToken ct)
    {
        if (r.BodyTooLarge || r.Body.Length > maxBody) return Json(413, Envelope.V1Error("Request too large."), r.Path);
        try
        {
            switch (r.Path)
            {
                case "/v1/state":
                    return r.Method == "GET" ? Json(200, (await s.Host.SnapshotAsync().ConfigureAwait(false)).ToJson().ToJsonString(), r.Path) : Wrong("GET", r.Path);
                case "/v1/commands":
                    return r.Method == "GET"
                        ? Json(200, new JsonArray(Automation.Commands.Select(c => (JsonNode?)c.ToJson()).ToArray()).ToJsonString(), r.Path)
                        : Wrong("GET", r.Path);
                default:
                    return r.Method == "POST" ? await RunCommand(r).ConfigureAwait(false) : Wrong("POST", r.Path);
            }
        }
        catch (Exception e) { return Json(500, Envelope.V1Error("That failed: " + e.Message), r.Path); }
    }

    private async Task<ApiResponse> RunCommand(ApiRequest r)
    {
        const string t = "/v1/command";
        AutomationInvocation invocation;
        try
        {
            if (JsonNode.Parse(r.Body) is not JsonObject o || o["command"] is not JsonValue c || !c.TryGetValue<string>(out var command) || string.IsNullOrWhiteSpace(command))
                return Json(400, Envelope.V1Error("The body needs a \"command\"."), t);
            var args = new Dictionary<string, JsonNode?>();
            if (o["args"] is JsonObject a) foreach (var kv in a) args[kv.Key] = kv.Value?.DeepClone();
            else if (o["args"] != null) return Json(400, Envelope.V1Error("\"args\" is an object."), t);
            invocation = new AutomationInvocation(command.Trim(), args);
        }
        catch (JsonException) { return Json(400, Envelope.V1Error("The body is not valid JSON."), t); }

        if (Automation.Problem(invocation) is { } problem) return Json(400, Envelope.V1Error(problem), t);
        var result = await s.Host.ExecuteAsync(invocation).ConfigureAwait(false);
        s.AfterCommand?.Invoke();
        if (!result.Ok) return Json(result.ServerFault ? 500 : result.Code == "busy" ? 409 : 400, Automation.ReplyJson(result, null).ToJsonString(), t);
        var state = await s.Host.SnapshotAsync().ConfigureAwait(false);
        return Json(200, Automation.ReplyJson(result, state).ToJsonString(), t);
    }
}
