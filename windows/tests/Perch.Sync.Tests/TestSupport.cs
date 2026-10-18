using System.Text;
using System.Text.Json;
using Perch.Sync.Core;

namespace Perch.Sync.Tests;

internal static class T
{
    public static JsonElement J(string json) => PerchJson.Parse(json);
    public static JsonElement S(string s) => PerchJson.ToElement(System.Text.Json.Nodes.JsonValue.Create(s));
    public static Dictionary<string, JsonElement> Items(params (string Key, string Value)[] items) =>
        items.ToDictionary(i => i.Key, i => S(i.Value), StringComparer.Ordinal);

    public static string Fixture(string name) => Path.Combine(AppContext.BaseDirectory, "Fixtures", name);
    public static byte[] FixtureBytes(string name) => File.ReadAllBytes(Fixture(name));

    public static string TempDir()
    {
        var dir = Path.Combine(Path.GetTempPath(), "perch-sync-tests-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        return dir;
    }

    public static string Text(JsonElement? e) => e?.GetRawText() ?? "<missing>";
}

/// <summary>A WebDAV server in memory, with real conditional-write rules (a port of the Mac tests' FakeDAV).</summary>
internal sealed class FakeDav : IHttpTransport
{
    private readonly object gate = new();
    public Dictionary<string, byte[]> Files { get; } = new();
    public Dictionary<string, int> ETags { get; } = new();
    public bool FolderExists { get; set; } = true;
    public bool HonoursPreconditions { get; set; } = true;
    public string Password { get; set; } = "secret";
    /// <summary>Runs once, just before the next PUT is handled: another machine writing in between.</summary>
    public Action? BeforePut { get; set; }
    /// <summary>The same, but just before the next PROPFIND of the file.</summary>
    public Action? BeforeCheck { get; set; }
    public List<string> Log { get; } = new();
    public List<HttpRequestSpec> Requests { get; } = new();
    private int counter;

    private static string ETag(int n) => $"\"v{n}\"";

    public Task<HttpResult> PerformAsync(HttpRequestSpec request, CancellationToken cancel)
    {
        Action? hook = null;
        lock (gate)
        {
            if (request.Method == "PUT" && BeforePut != null) { hook = BeforePut; BeforePut = null; }
            else if (request.Method == "PROPFIND" && request.Uri.Segments.Last() == "state.json" && BeforeCheck != null) { hook = BeforeCheck; BeforeCheck = null; }
        }
        hook?.Invoke();
        lock (gate) return Task.FromResult(Handle(request));
    }

    private static string? Header(HttpRequestSpec r, string name) => r.Headers.LastOrDefault(h => h.Key.Equals(name, StringComparison.OrdinalIgnoreCase)).Value;

    private HttpResult Handle(HttpRequestSpec r)
    {
        Requests.Add(r);
        var path = r.Uri.Segments.Last().TrimEnd('/');
        var isFolder = path is "perch-sync" or "";
        var expected = "Basic " + Convert.ToBase64String(Encoding.UTF8.GetBytes($"paul:{Password}"));
        HttpResult Done(int status, Dictionary<string, string>? headers = null, byte[]? body = null)
        {
            Log.Add($"{r.Method} {path} -> {status}");
            return new HttpResult(status, headers ?? new Dictionary<string, string>(), body ?? Array.Empty<byte>());
        }
        if (Header(r, "Authorization") != expected) return Done(401);
        switch (r.Method)
        {
            case "PROPFIND":
                if (isFolder) return FolderExists ? Done(207) : Done(404);
                if (!ETags.TryGetValue(path, out var n)) return Done(404);
                return Done(207, null, Encoding.UTF8.GetBytes($"<d:multistatus xmlns:d=\"DAV:\"><d:response><d:propstat><d:prop><d:getetag>{ETag(n)}</d:getetag></d:prop></d:propstat></d:response></d:multistatus>"));
            case "MKCOL": FolderExists = true; return Done(201);
            case "GET":
                if (!Files.TryGetValue(path, out var data) || !ETags.TryGetValue(path, out var gn)) return Done(404);
                if (Header(r, "If-None-Match") == ETag(gn)) return Done(304);
                return Done(200, new Dictionary<string, string> { ["etag"] = ETag(gn) }, data);
            case "PUT":
                if (!FolderExists) return Done(409);
                var current = ETags.TryGetValue(path, out var cn) ? ETag(cn) : null;
                if (HonoursPreconditions)
                {
                    if (Header(r, "If-Match") is { } m && m != current) return Done(412);
                    if (Header(r, "If-None-Match") == "*" && current != null) return Done(412);
                }
                counter++; Files[path] = r.Body ?? Array.Empty<byte>(); ETags[path] = counter;
                return Done(current == null ? 201 : 204, new Dictionary<string, string> { ["etag"] = ETag(counter) });
            case "DELETE": Files.Remove(path); ETags.Remove(path); return Done(204);
            default: return Done(405);
        }
    }

    /// <summary>Another machine writes the file directly.</summary>
    public void Overwrite(SyncDocument doc)
    {
        lock (gate) { counter++; Files["state.json"] = doc.ToBytes(); ETags["state.json"] = counter; }
    }

    public SyncDocument? Current { get { lock (gate) return Files.TryGetValue("state.json", out var d) ? SyncDocument.Parse(d) : null; } }
}
