using System.Diagnostics;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Core.Cli;

public sealed record HttpResult(int Status, string Body, IReadOnlyDictionary<string, string> Headers)
{
    public JsonNode? Json { get { try { return Body.Length == 0 ? null : JsonNode.Parse(Body); } catch (System.Text.Json.JsonException) { return null; } } }
}

/// <summary>Why the tool could not reach Perch: the stage that failed, for doctor and for the message.</summary>
public sealed record ConnectResult(ServerLink? Link, string Stage, string Message, string? DiscoveryFile, (int Port, string Token, int Pid, string Version)? Discovery, bool ProcessAlive);

public sealed class ServerLink
{
    public required string Host { get; init; }
    public int Port { get; set; }
    public string Token { get; set; } = "";
    public string BaseUri => $"http://{Host}:{Port}";
    public string? ApiVersion { get; set; }
    public string PingBody { get; set; } = "";
    public string? AppVersion { get; set; }
    public string? Platform { get; set; }
    /// <summary>No apiVersion in /ping: an old Perch that speaks only /v1.</summary>
    public bool IsOld => ApiVersion == null;
    public int? Major => ApiVersion != null && int.TryParse(ApiVersion.Split('.')[0], out var m) ? m : null;
}

/// <summary>Reaches Perch: reads automation.json, checks the process, pings, sends requests with the token and reads the file again after one 401.</summary>
public sealed class CliClient
{
    private readonly HttpClient http;
    private readonly AutomationCliOptions options;
    private readonly GlobalFlags flags;
    public ServerLink? Link { get; private set; }

    public CliClient(HttpClient http, AutomationCliOptions options, GlobalFlags flags) { this.http = http; this.options = options; this.flags = flags; }

    public string DiscoveryFile => flags.HostFile ?? AutomationFiles.DiscoveryPath(options.DataDir);

    private (int Port, string Token, int Pid, string Version)? Read() => flags.HostFile != null ? AutomationFiles.ReadDiscoveryFile(flags.HostFile) : AutomationFiles.ReadDiscovery(options.DataDir);

    private static bool DefaultAlive(int pid)
    {
        try { using var p = Process.GetProcessById(pid); return !p.HasExited; }
        catch (Exception) { return false; }
    }

    public async Task<ConnectResult> ConnectAsync(bool launch, CancellationToken ct)
    {
        var first = await TryConnect(ct).ConfigureAwait(false);
        if (first.Link != null || !launch || options.Launch == null) return first;
        if (!options.Launch()) return first with { Message = "Perch could not be started." };
        var deadline = DateTime.UtcNow + (options.LaunchWait ?? TimeSpan.FromSeconds(10));
        while (DateTime.UtcNow < deadline)
        {
            await Task.Delay(250, ct).ConfigureAwait(false);
            var again = await TryConnect(ct).ConfigureAwait(false);
            if (again.Link != null) return again;
        }
        return first with { Message = "Perch was started but did not answer in time." };
    }

    private async Task<ConnectResult> TryConnect(CancellationToken ct)
    {
        var file = DiscoveryFile;
        var d = Read();
        if (d == null) return new ConnectResult(null, "discovery", $"There is no readable automation.json at {file}.", file, null, false);
        var alive = (options.ProcessAlive ?? DefaultAlive)(d.Value.Pid);
        if (d.Value.Pid > 0 && !alive) return new ConnectResult(null, "process", $"{file} names a Perch (process {d.Value.Pid}) that is not running.", file, d, false);
        var link = new ServerLink { Host = "127.0.0.1", Port = flags.Port ?? d.Value.Port, Token = d.Value.Token };
        try
        {
            var r = await SendRaw(link, HttpMethod.Get, "/ping", null, null, false, TimeSpan.FromSeconds(5), ct).ConfigureAwait(false);
            if (r.Status != 200 || r.Json is not JsonObject o) return new ConnectResult(null, "ping", $"Nothing at port {link.Port} answered like Perch.", file, d, true);
            link.PingBody = r.Body; link.ApiVersion = o["apiVersion"]?.GetValue<string>(); link.AppVersion = o["version"]?.GetValue<string>(); link.Platform = o["platform"]?.GetValue<string>();
            Link = link;
            return new ConnectResult(link, "ok", "Connected.", file, d, true);
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or OperationCanceledException or IOException)
        {
            return new ConnectResult(null, "ping", $"Nothing answered at port {link.Port}.", file, d, true);
        }
    }

    private async Task<HttpResult> SendRaw(ServerLink link, HttpMethod method, string path, string? token, string? body, bool authed, TimeSpan timeout, CancellationToken ct, IDictionary<string, string>? headers = null)
    {
        using var request = new HttpRequestMessage(method, link.BaseUri + path);
        if (authed) { request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", link.Token); request.Headers.TryAddWithoutValidation("X-Perch-Client", "cli"); }      // events say who made a change: cli
        if (body != null) request.Content = new StringContent(body, Encoding.UTF8, "application/json");
        if (headers != null) foreach (var kv in headers) request.Headers.TryAddWithoutValidation(kv.Key, kv.Value);
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(timeout);
        using var response = await http.SendAsync(request, cts.Token).ConfigureAwait(false);
        var text = await response.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false);
        var h = response.Headers.Concat(response.Content.Headers).ToDictionary(x => x.Key, x => string.Join(",", x.Value), StringComparer.OrdinalIgnoreCase);
        return new HttpResult((int)response.StatusCode, text, h);
    }

    /// <summary>Send with the token. A 401 may mean Perch restarted with a new token: read automation.json again and try once more.</summary>
    public async Task<HttpResult> SendAsync(HttpMethod method, string path, string? body, CancellationToken ct, TimeSpan? timeout = null, IDictionary<string, string>? headers = null)
    {
        var link = Link ?? throw new InvalidOperationException("Not connected.");
        var limit = timeout ?? flags.Timeout ?? TimeSpan.FromSeconds(15);
        var result = await SendRaw(link, method, path, null, body, true, limit, ct, headers).ConfigureAwait(false);
        if (result.Status != 401) return result;
        var fresh = Read();
        if (fresh == null) return result;
        var newPort = flags.Port ?? fresh.Value.Port;
        if (fresh.Value.Token == link.Token && newPort == link.Port) return result;           // nothing changed, so asking again cannot help
        link.Port = newPort; link.Token = fresh.Value.Token;
        return await SendRaw(link, method, path, null, body, true, limit, ct, headers).ConfigureAwait(false);
    }

    /// <summary>Open a streaming GET (events). The caller reads lines until it is done. A 401 is tried once more only if automation.json has a new token or port.</summary>
    public async Task<HttpResponseMessage> OpenStreamAsync(string path, CancellationToken ct)
    {
        var link = Link ?? throw new InvalidOperationException("Not connected.");
        for (var attempt = 0; ; attempt++)
        {
            var request = new HttpRequestMessage(HttpMethod.Get, link.BaseUri + path);
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", link.Token);
            request.Headers.TryAddWithoutValidation("X-Perch-Client", "cli");
            var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
            if ((int)response.StatusCode != 401 || attempt == 1) return response;
            var fresh = Read();
            if (fresh == null || (fresh.Value.Token == link.Token && (flags.Port ?? fresh.Value.Port) == link.Port)) return response;
            response.Dispose();
            link.Port = flags.Port ?? fresh.Value.Port; link.Token = fresh.Value.Token;
        }
    }
}
