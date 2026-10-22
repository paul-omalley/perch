using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core;

/// <summary>The files automation keeps beside config.json: the token (private, stays the same between runs) and automation.json (the port and token for clients, there only while Perch runs).</summary>
public static class AutomationFiles
{
    public const string DiscoveryName = "automation.json", TokenName = "automation.token";

    public static string DiscoveryPath(string dir) => Path.Combine(dir, DiscoveryName);
    public static string TokenPath(string dir) => Path.Combine(dir, TokenName);

    public static string NewToken() => Convert.ToHexString(RandomNumberGenerator.GetBytes(32)).ToLowerInvariant();

    /// <summary>The saved token, or a new one saved now.</summary>
    public static string LoadOrCreateToken(string dir)
    {
        try
        {
            var path = TokenPath(dir);
            if (File.Exists(path))
            {
                var saved = File.ReadAllText(path).Trim();
                if (saved.Length == 64 && saved.All(Uri.IsHexDigit)) return saved;
            }
        }
        catch (Exception) { /* make a new one */ }
        return ReplaceToken(dir);
    }

    /// <summary>Make a new token, replacing the old one.</summary>
    public static string ReplaceToken(string dir)
    {
        var token = NewToken();
        Directory.CreateDirectory(dir);
        WritePrivate(TokenPath(dir), token);
        return token;
    }

    public static void WriteDiscovery(string dir, int port, string token, int pid, string version, string platform)
    {
        Directory.CreateDirectory(dir);
        var json = new JsonObject { ["port"] = port, ["token"] = token, ["pid"] = pid, ["version"] = version, ["platform"] = platform }.ToJsonString();
        WritePrivate(DiscoveryPath(dir), json);
    }

    public static void RemoveDiscovery(string dir)
    {
        try { File.Delete(DiscoveryPath(dir)); } catch (Exception) { /* gone already, or in use: the pid check catches a stale file */ }
    }

    /// <summary>What a client reads from automation.json, or null when there is none or it is unreadable.</summary>
    public static (int Port, string Token, int Pid, string Version)? ReadDiscovery(string dir)
    {
        try
        {
            if (JsonNode.Parse(File.ReadAllText(DiscoveryPath(dir))) is not JsonObject o) return null;
            var port = o["port"]?.GetValue<int>() ?? 0;
            var token = o["token"]?.GetValue<string>() ?? "";
            if (port <= 0 || token.Length == 0) return null;
            return (port, token, o["pid"]?.GetValue<int>() ?? 0, o["version"]?.GetValue<string>() ?? "");
        }
        catch (Exception) { return null; }
    }

    /// <summary>Write a file only the current user can read: written to a temporary file first, then moved over the old one.</summary>
    private static void WritePrivate(string path, string text)
    {
        var temp = path + ".tmp";
        File.WriteAllText(temp, text, new UTF8Encoding(false));
        RestrictToCurrentUser(temp);
        File.Move(temp, path, overwrite: true);
    }

    private static void RestrictToCurrentUser(string path)
    {
        try
        {
            if (OperatingSystem.IsWindows()) RestrictWindows(path);
            else File.SetUnixFileMode(path, UnixFileMode.UserRead | UnixFileMode.UserWrite);
        }
        catch (Exception) { /* a file that cannot be locked down is still in the user's own app data folder */ }
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    private static void RestrictWindows(string path)
    {
        var info = new FileInfo(path);
        var security = info.GetAccessControl();
        security.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);       // no rules inherited from the folder
        foreach (System.Security.AccessControl.FileSystemAccessRule rule in security.GetAccessRules(true, false, typeof(System.Security.Principal.SecurityIdentifier)))
            security.RemoveAccessRule(rule);
        var me = System.Security.Principal.WindowsIdentity.GetCurrent().User!;
        security.AddAccessRule(new System.Security.AccessControl.FileSystemAccessRule(me, System.Security.AccessControl.FileSystemRights.FullControl, System.Security.AccessControl.AccessControlType.Allow));
        info.SetAccessControl(security);
    }
}

/// <summary>
/// The control server: HTTP on 127.0.0.1 only, one request per connection. It checks the token, the Host header and that there is no Origin header,
/// then answers /ping, /v1/state, /v1/commands and POST /v1/command through an <see cref="IAutomationHost"/>.
/// </summary>
public sealed class AutomationServer : IDisposable
{
    private const int MaxHeaderBytes = 64 * 1024, MaxBodyBytes = 1024 * 1024;

    private readonly IAutomationHost host;
    private readonly string dir, version, platform;
    private readonly CancellationTokenSource stopping = new();
    private TcpListener? listener;
    private string token = "";

    public AutomationServer(IAutomationHost host, string dataDir, string version, string platform = "windows")
    {
        this.host = host; dir = dataDir; this.version = version; this.platform = platform;
    }

    public int Port { get; private set; }
    public string Token => token;
    public bool Running => listener != null;

    /// <summary>Start listening (port 47615 if it is free, else any free port) and write automation.json. Returns false if it could not.</summary>
    public bool Start(int preferredPort = Automation.DefaultPort)
    {
        if (listener != null) return true;
        token = AutomationFiles.LoadOrCreateToken(dir);
        TcpListener? l = null;
        foreach (var port in new[] { preferredPort, 0 })
        {
            try
            {
                l = new TcpListener(IPAddress.Loopback, port) { ExclusiveAddressUse = true };
                l.Start(16);
                break;
            }
            catch (SocketException) { l?.Stop(); l = null; }
        }
        if (l == null) return false;
        listener = l;
        Port = ((IPEndPoint)l.LocalEndpoint).Port;
        AutomationFiles.WriteDiscovery(dir, Port, token, Environment.ProcessId, version, platform);
        _ = Task.Run(() => AcceptLoop(l, stopping.Token));
        return true;
    }

    /// <summary>Make a new token. Clients read automation.json again the next time they fail.</summary>
    public string NewToken()
    {
        token = AutomationFiles.ReplaceToken(dir);
        if (listener != null) AutomationFiles.WriteDiscovery(dir, Port, token, Environment.ProcessId, version, platform);
        return token;
    }

    public void Stop()
    {
        if (listener == null) return;
        stopping.Cancel();
        try { listener.Stop(); } catch (Exception) { /* closing anyway */ }
        listener = null;
        AutomationFiles.RemoveDiscovery(dir);
    }

    public void Dispose() => Stop();

    private async Task AcceptLoop(TcpListener l, CancellationToken stop)
    {
        while (!stop.IsCancellationRequested)
        {
            TcpClient client;
            try { client = await l.AcceptTcpClientAsync(stop).ConfigureAwait(false); }
            catch (Exception) { return; }
            _ = Task.Run(() => Serve(client, stop));
        }
    }

    // ---- one connection

    private sealed record Request(string Method, string Path, Dictionary<string, string> Headers, byte[] Body);

    private async Task Serve(TcpClient client, CancellationToken stop)
    {
        using var _ = client;
        try
        {
            client.ReceiveTimeout = client.SendTimeout = 15000;
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(stop);
            cts.CancelAfter(TimeSpan.FromSeconds(30));
            var stream = client.GetStream();
            var request = await ReadRequest(stream, cts.Token).ConfigureAwait(false);
            if (request == null) { await Write(stream, 400, Error("That was not a request Perch understands."), cts.Token).ConfigureAwait(false); return; }
            var (status, body) = await Route(request).ConfigureAwait(false);
            await Write(stream, status, body, cts.Token).ConfigureAwait(false);
        }
        catch (Exception) { /* a client that went away or sent rubbish gets nothing more */ }
    }

    private static async Task<Request?> ReadRequest(NetworkStream stream, CancellationToken ct)
    {
        var buffer = new byte[8192];
        var data = new List<byte>();
        var headerEnd = -1;
        while (headerEnd < 0)
        {
            var read = await stream.ReadAsync(buffer, ct).ConfigureAwait(false);
            if (read <= 0) return null;
            data.AddRange(buffer.AsSpan(0, read).ToArray());
            if (data.Count > MaxHeaderBytes) return null;
            headerEnd = IndexOfHeaderEnd(data);
        }
        var head = Encoding.ASCII.GetString(data.GetRange(0, headerEnd).ToArray());
        var lines = head.Split("\r\n");
        var first = lines[0].Split(' ');
        if (first.Length < 2) return null;
        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in lines.Skip(1))
        {
            var colon = line.IndexOf(':');
            if (colon > 0) headers[line[..colon].Trim()] = line[(colon + 1)..].Trim();
        }
        var length = 0;
        if (headers.TryGetValue("Content-Length", out var cl) && (!int.TryParse(cl, out length) || length < 0 || length > MaxBodyBytes)) return null;
        var body = data.GetRange(headerEnd + 4, data.Count - headerEnd - 4);
        while (body.Count < length)
        {
            var read = await stream.ReadAsync(buffer, ct).ConfigureAwait(false);
            if (read <= 0) return null;
            body.AddRange(buffer.AsSpan(0, read).ToArray());
        }
        var path = first[1];
        var q = path.IndexOf('?');
        if (q >= 0) path = path[..q];
        return new Request(first[0].ToUpperInvariant(), path, headers, body.Take(length).ToArray());
    }

    private static int IndexOfHeaderEnd(List<byte> d)
    {
        for (var i = 0; i + 3 < d.Count; i++) if (d[i] == 13 && d[i + 1] == 10 && d[i + 2] == 13 && d[i + 3] == 10) return i;
        return -1;
    }

    private static async Task Write(NetworkStream stream, int status, string json, CancellationToken ct)
    {
        var body = Encoding.UTF8.GetBytes(json);
        var reason = status switch { 200 => "OK", 400 => "Bad Request", 401 => "Unauthorized", 403 => "Forbidden", 404 => "Not Found", 405 => "Method Not Allowed", _ => "Internal Server Error" };
        var head = Encoding.ASCII.GetBytes($"HTTP/1.1 {status} {reason}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {body.Length}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n");
        await stream.WriteAsync(head, ct).ConfigureAwait(false);
        await stream.WriteAsync(body, ct).ConfigureAwait(false);
        await stream.FlushAsync(ct).ConfigureAwait(false);
    }

    private static string Error(string message) => new JsonObject { ["ok"] = false, ["error"] = message }.ToJsonString();

    // ---- routing

    private async Task<(int Status, string Body)> Route(Request r)
    {
        // A web page in a browser always sends Origin: it must never be able to talk to Perch. A Host that is not ours is the other way in (DNS rebinding).
        if (r.Headers.ContainsKey("Origin")) return (403, Error("Requests from web pages are not allowed."));
        if (!r.Headers.TryGetValue("Host", out var hostHeader) || !(hostHeader == $"127.0.0.1:{Port}" || hostHeader == $"localhost:{Port}"))
            return (403, Error("Wrong Host."));

        if (r.Path == "/ping")
            return r.Method == "GET"
                ? (200, new JsonObject { ["app"] = "Perch", ["version"] = version, ["platform"] = platform }.ToJsonString())
                : (405, Error("Use GET."));

        var known = r.Path is "/v1/state" or "/v1/commands" or "/v1/command";
        if (!known) return (404, Error("Unknown path."));
        if (!Authorised(r)) return (401, Error("Missing or wrong token."));

        try
        {
            switch (r.Path)
            {
                case "/v1/state":
                    return r.Method == "GET" ? (200, (await host.SnapshotAsync().ConfigureAwait(false)).ToJson().ToJsonString()) : (405, Error("Use GET."));
                case "/v1/commands":
                    return r.Method == "GET"
                        ? (200, new JsonArray(Automation.Commands.Select(c => (JsonNode?)c.ToJson()).ToArray()).ToJsonString())
                        : (405, Error("Use GET."));
                default:
                    return r.Method == "POST" ? await RunCommand(r).ConfigureAwait(false) : (405, Error("Use POST."));
            }
        }
        catch (Exception e) { return (500, Error("That failed: " + e.Message)); }
    }

    private bool Authorised(Request r)
    {
        if (!r.Headers.TryGetValue("Authorization", out var auth) || !auth.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase)) return false;
        var given = Encoding.UTF8.GetBytes(auth[7..].Trim());
        var expected = Encoding.UTF8.GetBytes(token);
        return given.Length == expected.Length && CryptographicOperations.FixedTimeEquals(given, expected);
    }

    private async Task<(int, string)> RunCommand(Request r)
    {
        AutomationInvocation invocation;
        try
        {
            if (JsonNode.Parse(r.Body) is not JsonObject o || o["command"] is not JsonValue c || !c.TryGetValue<string>(out var command) || string.IsNullOrWhiteSpace(command))
                return (400, Error("The body needs a \"command\"."));
            var args = new Dictionary<string, JsonNode?>();
            if (o["args"] is JsonObject a) foreach (var kv in a) args[kv.Key] = kv.Value?.DeepClone();
            else if (o["args"] != null) return (400, Error("\"args\" is an object."));
            invocation = new AutomationInvocation(command.Trim(), args);
        }
        catch (JsonException) { return (400, Error("The body is not valid JSON.")); }

        if (Automation.Problem(invocation) is { } problem) return (400, Error(problem));
        var result = await host.ExecuteAsync(invocation).ConfigureAwait(false);
        if (!result.Ok) return (result.ServerFault ? 500 : 400, Automation.ReplyJson(result, null).ToJsonString());
        var state = await host.SnapshotAsync().ConfigureAwait(false);
        return (200, Automation.ReplyJson(result, state).ToJsonString());
    }
}
