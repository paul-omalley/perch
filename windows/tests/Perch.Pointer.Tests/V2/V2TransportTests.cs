using System.Net.Sockets;
using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>The real loopback server: parsing, limits, streaming, long polls and the connection caps.</summary>
public sealed class V2TransportTests : IDisposable
{
    private readonly string dir = Path.Combine(Path.GetTempPath(), "perch-v2-transport-" + Guid.NewGuid().ToString("N"));
    private readonly FakeHost fake = new();
    private readonly TestModule module = new();
    private readonly AutomationServer server;

    public V2TransportTests()
    {
        var runtime = V2Runtime.Create(new BasicHost(fake, "9.9.9"), AutomationModules.All().Append(module), authDelay: TimeSpan.Zero);
        runtime.Services.MinHeartbeatSeconds = 0.05;
        server = new AutomationServer(fake, dir, "9.9.9", "windows", runtime);
        Assert.True(server.Start(preferredPort: 0));
    }

    public void Dispose() { server.Dispose(); try { Directory.Delete(dir, true); } catch (Exception) { } }

    private async Task<(int Status, Dictionary<string, string> Headers, string Body)> Raw(string request, byte[]? body = null)
    {
        using var client = new TcpClient();
        await client.ConnectAsync("127.0.0.1", server.Port);
        var stream = client.GetStream();
        await stream.WriteAsync(Encoding.ASCII.GetBytes(request));
        if (body != null) { try { await stream.WriteAsync(body); } catch (IOException) { } }
        using var ms = new MemoryStream();
        var buffer = new byte[8192]; int n;
        using var cts = new CancellationTokenSource(10000);
        try { while ((n = await stream.ReadAsync(buffer, cts.Token)) > 0) ms.Write(buffer, 0, n); } catch (IOException) { }
        var text = Encoding.UTF8.GetString(ms.ToArray());
        var split = text.IndexOf("\r\n\r\n", StringComparison.Ordinal);
        var head = text[..split].Split("\r\n");
        var headers = head.Skip(1).Select(l => l.Split(':', 2)).ToDictionary(p => p[0], p => p[1].Trim(), StringComparer.OrdinalIgnoreCase);
        return (int.Parse(head[0].Split(' ')[1]), headers, text[(split + 4)..]);
    }

    private string Get(string path, params string[] extra) =>
        $"GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{server.Port}\r\nAuthorization: Bearer {server.Token}\r\n{string.Concat(extra.Select(e => e + "\r\n"))}Connection: close\r\n\r\n";

    [Fact]
    public async Task EnvelopeHeadersAndStatuses()
    {
        var (status, headers, body) = await Raw(Get("/v2/state"));
        Assert.Equal(200, status);
        Assert.Equal("application/json; charset=utf-8", headers["Content-Type"]);
        Assert.Equal("no-store", headers["Cache-Control"]); Assert.Equal("nosniff", headers["X-Content-Type-Options"]); Assert.Equal("close", headers["Connection"]);
        Assert.Matches("^r_[0-9a-f]{12}$", headers["X-Request-Id"]);
        Assert.Equal(Encoding.UTF8.GetByteCount(body), int.Parse(headers["Content-Length"]));
        Assert.DoesNotContain(headers.Keys, k => k.StartsWith("Access-Control", StringComparison.OrdinalIgnoreCase));
        Assert.True(JsonNode.Parse(body)!["ok"]!.GetValue<bool>());
        var (s404, _, b404) = await Raw(Get("/v2/none"));
        Assert.Equal(404, s404); Assert.Contains("\"not-found\"", b404);
        var (s405, h405, _) = await Raw($"DELETE /v2/state HTTP/1.1\r\nHost: 127.0.0.1:{server.Port}\r\nAuthorization: Bearer {server.Token}\r\n\r\n");
        Assert.Equal(405, s405); Assert.Equal("GET", h405["Allow"]);
    }

    [Fact]
    public async Task HostOriginAndTokenChecksAtTheSocket()
    {
        Assert.Equal(403, (await Raw($"GET /v2/state HTTP/1.1\r\nHost: evil.example\r\nAuthorization: Bearer {server.Token}\r\n\r\n")).Status);
        Assert.Equal(403, (await Raw(Get("/v2/state", "Origin: http://evil.example"))).Status);
        Assert.Equal(403, (await Raw($"OPTIONS /v2/state HTTP/1.1\r\nHost: 127.0.0.1:{server.Port}\r\nOrigin: http://evil.example\r\nAccess-Control-Request-Method: GET\r\n\r\n")).Status);
        Assert.Equal(401, (await Raw($"GET /v2/state HTTP/1.1\r\nHost: 127.0.0.1:{server.Port}\r\n\r\n")).Status);
        Assert.Equal(200, (await Raw($"GET /ping HTTP/1.1\r\nHost: localhost:{server.Port}\r\n\r\n")).Status);
    }

    [Fact]
    public async Task AnOversizedContentLengthIs413WithoutTheServerReadingTheBody()
    {
        var req = $"POST /v2/things:import HTTP/1.1\r\nHost: 127.0.0.1:{server.Port}\r\nAuthorization: Bearer {server.Token}\r\nContent-Type: application/json\r\nContent-Length: {5 * 1024 * 1024 + 1}\r\n\r\n";
        var (status, _, body) = await Raw(req);
        Assert.Equal(413, status); Assert.Contains("body-too-large", body);
    }

    [Fact]
    public async Task AFiveMegabyteBodyIsAccepted()
    {
        var json = "{\"file\":\"" + new string('a', 5 * 1024 * 1024 - 100) + "\"}";
        var bytes = Encoding.UTF8.GetBytes(json);
        var req = $"POST /v2/things:import HTTP/1.1\r\nHost: 127.0.0.1:{server.Port}\r\nAuthorization: Bearer {server.Token}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {bytes.Length}\r\n\r\n";
        var (status, _, _) = await Raw(req, bytes);
        Assert.Equal(200, status);
    }

    [Fact]
    public async Task V1KeepsItsOneMegabyteLimit()
    {
        var req = $"POST /v1/command HTTP/1.1\r\nHost: 127.0.0.1:{server.Port}\r\nAuthorization: Bearer {server.Token}\r\nContent-Type: application/json\r\nContent-Length: {1024 * 1024 + 1}\r\n\r\n";
        Assert.Equal(413, (await Raw(req)).Status);
    }

    [Fact]
    public async Task MalformedRequestsGetA400()
    {
        Assert.Equal(400, (await Raw("GARBAGE\r\n\r\n")).Status);
        var (status, _, body) = await Raw($"POST /v2/things:import HTTP/1.1\r\nHost: 127.0.0.1:{server.Port}\r\nTransfer-Encoding: chunked\r\n\r\n");
        Assert.Equal(400, status);
    }

    [Fact]
    public async Task EventsStreamOverTheSocketWithHelloReplayLiveAndHeartbeat()
    {
        server.Runtime.Events.Publish("feature.changed", new JsonObject { ["feature"] = "focusDim", ["on"] = true });
        using var client = new TcpClient();
        await client.ConnectAsync("127.0.0.1", server.Port);
        var stream = client.GetStream();
        await stream.WriteAsync(Encoding.ASCII.GetBytes(Get("/v2/events?since=1&heartbeat=0.05")));
        var reader = new StreamReader(stream, Encoding.UTF8);
        using var cts = new CancellationTokenSource(10000);
        var lines = new List<string>();
        async Task Until(Func<bool> done) { while (!done()) { var l = await reader.ReadLineAsync(cts.Token); if (l == null) break; lines.Add(l); } }
        await Until(() => lines.Any(l => l.StartsWith("event: feature.changed")));
        Assert.Contains("HTTP/1.1 200 OK", lines[0]);
        Assert.Contains(lines, l => l == "Content-Type: text/event-stream; charset=utf-8");
        Assert.Contains(lines, l => l == "event: stream.hello");
        Assert.Contains(lines, l => l.StartsWith("data: {\"id\":2,\"type\":\"stream.hello\""));
        server.Runtime.Events.Publish("job.updated", new JsonObject { ["job"] = new JsonObject() });
        await Until(() => lines.Any(l => l.StartsWith("event: job.updated")));
        await Until(() => lines.Contains(": hb"));
        Assert.Contains(": hb", lines);
        client.Close();
        for (var i = 0; i < 100 && server.Runtime.Events.StreamCount > 0; i++) await Task.Delay(50);
        Assert.Equal(0, server.Runtime.Events.StreamCount);          // a client that goes away frees its slot
    }

    [Fact]
    public async Task ALongPollOutlastsTheOrdinaryTimeouts()
    {
        var h = server.Runtime.Jobs.Begin("x"); h.Start();
        var wait = Raw(Get($"/v2/jobs/{h.Id}/wait?timeout=2"));
        await Task.Delay(500);
        h.Finish();
        var (status, _, body) = await wait;
        Assert.Equal(200, status); Assert.Contains("\"succeeded\"", body);
        var h2 = server.Runtime.Jobs.Begin("y"); h2.Start();
        var (s2, _, b2) = await Raw(Get($"/v2/jobs/{h2.Id}/wait?timeout=1"));
        Assert.Equal(200, s2); Assert.Contains("\"timedOut\":true", b2);
    }

    [Fact]
    public async Task TheThirtyThirdConnectionGets503Busy()
    {
        var idle = new List<TcpClient>();
        try
        {
            for (var i = 0; i < 32; i++) { var c = new TcpClient(); await c.ConnectAsync("127.0.0.1", server.Port); idle.Add(c); }
            await Task.Delay(300);
            var (status, headers, body) = await Raw(Get("/v2/state"));
            Assert.Equal(503, status); Assert.Equal("1", headers["Retry-After"]); Assert.Contains("\"busy\"", body);
        }
        finally { foreach (var c in idle) c.Dispose(); }
        await Task.Delay(300);
        Assert.Equal(200, (await Raw(Get("/v2/state"))).Status);
    }

    [Fact]
    public async Task TheStaleAutomationFileIsReportedByDoctor()
    {
        var other = Path.Combine(dir, "stale"); Directory.CreateDirectory(other);
        AutomationFiles.WriteDiscovery(other, 1, "a", 99999999, "1", "windows");
        using var second = new AutomationServer(fake, other, "9.9.9", "windows", null, pid => false);
        Assert.True(second.Start(preferredPort: 0));
        Assert.NotNull(second.Runtime.StaleDiscoveryFile);
        using var http = new HttpClient();
        var req = new HttpRequestMessage(HttpMethod.Get, $"http://127.0.0.1:{second.Port}/v2/doctor");
        req.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", second.Token);
        var text = await (await http.SendAsync(req)).Content.ReadAsStringAsync();
        Assert.Contains("\"config.staleAutomationFile\"", text);
        Assert.Contains("\"status\":\"warn\"", text.Substring(text.IndexOf("config.staleAutomationFile", StringComparison.Ordinal)));
    }

    [Fact]
    public async Task APortAndTokenChangeAreSeenByTheRouter()
    {
        var oldToken = server.Token;
        var fresh = server.NewToken();
        Assert.NotEqual(oldToken, fresh);
        Assert.Equal(401, (await Raw($"GET /v2/state HTTP/1.1\r\nHost: 127.0.0.1:{server.Port}\r\nAuthorization: Bearer {oldToken}\r\n\r\n")).Status);
        Assert.Equal(200, (await Raw(Get("/v2/state"))).Status);
    }
}
