using System.Text;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

public interface IClock { DateTimeOffset Now { get; } }

public sealed class SystemClock : IClock { public static readonly SystemClock Instance = new(); public DateTimeOffset Now => DateTimeOffset.Now; }

/// <summary>A clock a test sets by hand.</summary>
public sealed class FixedClock : IClock
{
    public DateTimeOffset Now { get; set; }
    public FixedClock(DateTimeOffset now) { Now = now; }
    public void Advance(TimeSpan by) => Now += by;
}

public static class Iso
{
    /// <summary>ISO 8601 with the offset, whole seconds ("2026-10-27T09:00:00+11:00").</summary>
    public static string Format(DateTimeOffset t) => t.ToString("yyyy-MM-dd'T'HH:mm:sszzz", System.Globalization.CultureInfo.InvariantCulture);
}

/// <summary>One request, as the router sees it: parsed by the transport, or built by a test. No sockets here.</summary>
public sealed class ApiRequest
{
    public string Method { get; init; } = "GET";
    /// <summary>The path as sent (still percent-encoded), without the query.</summary>
    public string Path { get; init; } = "/";
    public IReadOnlyDictionary<string, string> Query { get; init; } = new Dictionary<string, string>();
    public IReadOnlyDictionary<string, string> Headers { get; init; } = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    public byte[] Body { get; init; } = Array.Empty<byte>();
    public Channel Channel { get; init; } = Channel.Token;
    /// <summary>The transport saw more body than it would read. The router answers 413 without looking at the bytes.</summary>
    public bool BodyTooLarge { get; init; }

    public string? Header(string name) => Headers.TryGetValue(name, out var v) ? v : null;

    /// <summary>Make a request from a method, a target such as /v2/workspaces?limit=5, headers and a body.</summary>
    public static ApiRequest From(string method, string target, IEnumerable<KeyValuePair<string, string>>? headers = null, byte[]? body = null, Channel channel = Channel.Token)
    {
        var path = target; var query = new Dictionary<string, string>(StringComparer.Ordinal);
        var q = target.IndexOf('?');
        if (q >= 0)
        {
            path = target[..q];
            foreach (var pair in target[(q + 1)..].Split('&', StringSplitOptions.RemoveEmptyEntries))
            {
                var eq = pair.IndexOf('=');
                var k = Decode(eq < 0 ? pair : pair[..eq]);
                query[k] = eq < 0 ? "" : Decode(pair[(eq + 1)..]);
            }
        }
        var h = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (headers != null) foreach (var kv in headers) h[kv.Key] = kv.Value;
        return new ApiRequest { Method = method.ToUpperInvariant(), Path = path, Query = query, Headers = h, Body = body ?? Array.Empty<byte>(), Channel = channel };
    }

    public static string Decode(string s)
    {
        try { return Uri.UnescapeDataString(s.Replace('+', ' ')); } catch (UriFormatException) { return s; }
    }
}

/// <summary>A reply. Either a body, or a stream the transport pumps until the client goes (Server-Sent Events).</summary>
public sealed class ApiResponse
{
    public int Status { get; init; } = 200;
    public string Body { get; init; } = "";
    public string ContentType { get; init; } = "application/json; charset=utf-8";
    public Dictionary<string, string> Headers { get; } = new(StringComparer.OrdinalIgnoreCase);
    /// <summary>When set the transport writes the headers, then calls this with a function that writes text to the client. It returns when the stream ends.</summary>
    public Func<Func<string, CancellationToken, Task>, CancellationToken, Task>? Stream { get; init; }
    /// <summary>The route template that matched, for the log (never the path itself).</summary>
    public string RouteTemplate { get; set; } = "?";
    public string RequestId { get; set; } = "";
    /// <summary>Called by the transport when the stream ends or the client went away, to free what the stream held.</summary>
    public Action? OnClosed { get; set; }

    public JsonNode? Json => Body.Length == 0 ? null : JsonNode.Parse(Body);
}

/// <summary>The envelope of contract section 3.1.</summary>
public sealed class ResponseMeta
{
    public string? Revision { get; set; }
    public string? Matched { get; set; }
    public bool IdempotentReplay { get; set; }
    public bool TimedOut { get; set; }
    public List<string> Warnings { get; } = new();
}

/// <summary>JSON text for v2 replies and events: compact, and not escaping + or an apostrophe (so a time zone offset reads +11:00, as in the contract).</summary>
public static class Json
{
    private static readonly System.Text.Json.JsonSerializerOptions Options = new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    public static string Text(JsonNode node) => node.ToJsonString(Options);
}

public static class Envelope
{
    public static JsonObject MetaJson(string apiVersion, string platform, string requestId, ResponseMeta? m)
    {
        var o = new JsonObject { ["apiVersion"] = apiVersion, ["platform"] = platform, ["requestId"] = requestId };
        if (m?.Revision != null) o["revision"] = m.Revision;
        if (m is { Warnings.Count: > 0 }) o["warnings"] = new JsonArray(m.Warnings.Select(w => (JsonNode?)JsonValue.Create(w)).ToArray());
        if (m is { IdempotentReplay: true }) o["idempotentReplay"] = true;
        if (m?.Matched != null) o["matched"] = m.Matched;
        if (m is { TimedOut: true }) o["timedOut"] = true;
        return o;
    }

    public static string Ok(JsonObject data, JsonObject meta) => Json.Text(new JsonObject { ["ok"] = true, ["data"] = data, ["meta"] = meta });

    public static string Error(Failure failure, JsonObject meta) => Json.Text(new JsonObject { ["ok"] = false, ["error"] = failure.ToJson(), ["meta"] = meta });

    /// <summary>The old v1 error shape, for /v1 and anything that is not /v2: <c>{"ok":false,"error":"text"}</c>.</summary>
    public static string V1Error(string message) => new JsonObject { ["ok"] = false, ["error"] = message }.ToJsonString();
}
