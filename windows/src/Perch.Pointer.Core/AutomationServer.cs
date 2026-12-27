using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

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
    public static (int Port, string Token, int Pid, string Version)? ReadDiscovery(string dir) => ReadDiscoveryFile(DiscoveryPath(dir));

    /// <summary>The same, from a given automation.json file (the tool's --host-file). A file without a token takes the one in automation.token beside it.</summary>
    public static (int Port, string Token, int Pid, string Version)? ReadDiscoveryFile(string file)
    {
        try
        {
            if (JsonNode.Parse(File.ReadAllText(file)) is not JsonObject o) return null;
            var port = o["port"]?.GetValue<int>() ?? 0;
            var token = o["token"]?.GetValue<string>() ?? "";
            if (token.Length == 0)
            {
                var beside = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(file)) ?? ".", TokenName);
                if (File.Exists(beside)) token = File.ReadAllText(beside).Trim();
            }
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
/// The control server: HTTP on 127.0.0.1 only, one request per connection. This is only the transport (sockets, limits, timeouts, streaming): it reads a
/// request, hands it to the pure <see cref="Router"/> (token, Host and Origin checks, the /v1 routes, API v2) and writes the reply.
/// </summary>
public sealed class AutomationServer : IDisposable
{
    private const int MaxHeaderBytes = 64 * 1024, MaxConnections = 32;
    private static readonly TimeSpan HeaderTimeout = TimeSpan.FromSeconds(10), BodyTimeout = TimeSpan.FromSeconds(15), WriteTimeout = TimeSpan.FromSeconds(15);

    private readonly string dir, version, platform;
    private readonly CancellationTokenSource stopping = new();
    private readonly Func<int, bool> processAlive;
    private TcpListener? listener;
    private string token = "";
    private int connections;

    /// <param name="host">The app. A plain <see cref="IAutomationHost"/> is wrapped; a platform host that is an <see cref="IV2Host"/> is used as it is.</param>
    /// <param name="runtime">The API v2 runtime to serve; one is built from the host when none is given.</param>
    public AutomationServer(IAutomationHost host, string dataDir, string version, string platform = "windows", V2Runtime? runtime = null, Func<int, bool>? processAlive = null)
    {
        dir = dataDir; this.version = version; this.platform = platform;
        this.processAlive = processAlive ?? DefaultAlive;
        Runtime = runtime ?? V2Runtime.Create(host as IV2Host ?? new BasicHost(host, version, platform));
        Runtime.Bind(() => token, () => Port);
    }

    public V2Runtime Runtime { get; }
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
        Runtime.Services.Port = Port;
        // An automation.json from a Perch that is gone (its process is not there) is replaced; doctor says so.
        if (AutomationFiles.ReadDiscovery(dir) is { } old && old.Pid > 0 && old.Pid != Environment.ProcessId && !processAlive(old.Pid))
            Runtime.StaleDiscoveryFile = AutomationFiles.DiscoveryPath(dir);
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

    private static bool DefaultAlive(int pid)
    {
        try { using var p = System.Diagnostics.Process.GetProcessById(pid); return !p.HasExited; }
        catch (Exception) { return false; }
    }

    private async Task AcceptLoop(TcpListener l, CancellationToken stop)
    {
        while (!stop.IsCancellationRequested)
        {
            TcpClient client;
            try { client = await l.AcceptTcpClientAsync(stop).ConfigureAwait(false); }
            catch (Exception) { return; }
            if (Interlocked.Increment(ref connections) > MaxConnections)
            {
                Interlocked.Decrement(ref connections);
                _ = Task.Run(() => Refuse(client));
                continue;
            }
            _ = Task.Run(async () =>
            {
                try { await Serve(client, stop).ConfigureAwait(false); }
                finally { Interlocked.Decrement(ref connections); }
            });
        }
    }

    // ---- one connection

    private async Task Refuse(TcpClient client)
    {
        using var _ = client;
        try
        {
            using var cts = new CancellationTokenSource(WriteTimeout);
            var stream = client.GetStream();
            await WriteResponse(stream, client, Port, Runtime.Router.ServerFull(null, "connections"), cts.Token).ConfigureAwait(false);
            // The request was never read, and Windows resets a connection closed with unread bytes, which can lose the reply. Finish sending, then read them.
            client.Client.Shutdown(SocketShutdown.Send);
            using var drain = new CancellationTokenSource(TimeSpan.FromSeconds(1));
            var rest = new byte[1024];
            while (await stream.ReadAsync(rest, drain.Token).ConfigureAwait(false) > 0) { }
        }
        catch (Exception) { }
    }

    private async Task Serve(TcpClient client, CancellationToken stop)
    {
        using var _ = client;
        try
        {
            var stream = client.GetStream();
            var request = await ReadRequest(stream, stop).ConfigureAwait(false);
            if (request.Failure != null) { await WriteResponse(stream, client, Port, request.Failure, stop).ConfigureAwait(false); return; }
            var response = await Runtime.Router.HandleAsync(request.Request!, stop).ConfigureAwait(false);
            await WriteResponse(stream, client, Port, response, stop).ConfigureAwait(false);
        }
        catch (Exception) { /* a client that went away or sent rubbish gets nothing more */ }
    }

    private sealed record Parsed(ApiRequest? Request, ApiResponse? Failure);

    private async Task<Parsed> ReadRequest(NetworkStream stream, CancellationToken stop)
    {
        using var head = CancellationTokenSource.CreateLinkedTokenSource(stop);
        head.CancelAfter(HeaderTimeout);
        var buffer = new byte[16384];
        using var data = new MemoryStream();
        var headerEnd = -1;
        while (headerEnd < 0)
        {
            var read = await stream.ReadAsync(buffer, head.Token).ConfigureAwait(false);
            if (read <= 0) return Bad("/", false);
            data.Write(buffer, 0, read);
            if (data.Length > MaxHeaderBytes) return Bad("/", false);
            headerEnd = IndexOfHeaderEnd(data.GetBuffer(), (int)data.Length);
        }
        var bytes = data.GetBuffer();
        var headText = Encoding.ASCII.GetString(bytes, 0, headerEnd);
        var lines = headText.Split("\r\n");
        var first = lines[0].Split(' ');
        if (first.Length < 2) return Bad("/", false);
        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in lines.Skip(1))
        {
            var colon = line.IndexOf(':');
            if (colon > 0) headers[line[..colon].Trim()] = line[(colon + 1)..].Trim();
        }
        var target = first[1];
        var pathOnly = target.Contains('?') ? target[..target.IndexOf('?')] : target;
        var limit = pathOnly.StartsWith("/v2", StringComparison.Ordinal) ? Runtime.Router.Options.MaxBodyBytes : Runtime.Router.Options.MaxV1BodyBytes;
        if (headers.ContainsKey("Transfer-Encoding")) return Bad(pathOnly, false);

        long length = 0;
        if (headers.TryGetValue("Content-Length", out var cl) && (!long.TryParse(cl, out length) || length < 0)) return Bad(pathOnly, false);
        var tooLarge = length > limit;
        var body = Array.Empty<byte>();
        if (!tooLarge && length > 0)
        {
            using var bodyCts = CancellationTokenSource.CreateLinkedTokenSource(stop);
            bodyCts.CancelAfter(BodyTimeout);
            var have = (int)data.Length - (headerEnd + 4);
            using var all = new MemoryStream((int)length);
            all.Write(bytes, headerEnd + 4, Math.Min(have, (int)length));
            while (all.Length < length)
            {
                var read = await stream.ReadAsync(buffer, bodyCts.Token).ConfigureAwait(false);
                if (read <= 0) return Bad(pathOnly, false);
                all.Write(buffer, 0, Math.Min(read, (int)(length - all.Length)));
            }
            body = all.ToArray();
        }
        var req = ApiRequest.From(first[0], target, headers, body);
        if (tooLarge) req = new ApiRequest { Method = req.Method, Path = req.Path, Query = req.Query, Headers = req.Headers, Body = Array.Empty<byte>(), BodyTooLarge = true };
        return new Parsed(req, null);

        Parsed Bad(string path, bool large) => new(null, Runtime.Router.Malformed(path, large));
    }

    private static int IndexOfHeaderEnd(byte[] d, int count)
    {
        for (var i = 0; i + 3 < count; i++) if (d[i] == 13 && d[i + 1] == 10 && d[i + 2] == 13 && d[i + 3] == 10) return i;
        return -1;
    }

    private static string Reason(int status) => status switch
    {
        200 => "OK", 201 => "Created", 202 => "Accepted", 400 => "Bad Request", 401 => "Unauthorized", 403 => "Forbidden", 404 => "Not Found",
        405 => "Method Not Allowed", 409 => "Conflict", 412 => "Precondition Failed", 413 => "Payload Too Large", 415 => "Unsupported Media Type",
        422 => "Unprocessable Content", 428 => "Precondition Required", 501 => "Not Implemented", 503 => "Service Unavailable", 504 => "Gateway Timeout", _ => "Internal Server Error",
    };

    private static async Task WriteResponse(NetworkStream stream, TcpClient client, int port, ApiResponse res, CancellationToken stop)
    {
        var sb = new StringBuilder();
        sb.Append($"HTTP/1.1 {res.Status} {Reason(res.Status)}\r\nContent-Type: {res.ContentType}\r\n");
        if (res.Stream == null) sb.Append($"Content-Length: {Encoding.UTF8.GetByteCount(res.Body)}\r\n");
        sb.Append("Connection: close\r\n");
        if (!res.Headers.ContainsKey("Cache-Control")) sb.Append("Cache-Control: no-store\r\n");
        if (!res.Headers.ContainsKey("X-Content-Type-Options")) sb.Append("X-Content-Type-Options: nosniff\r\n");
        foreach (var kv in res.Headers) sb.Append(kv.Key).Append(": ").Append(kv.Value).Append("\r\n");
        sb.Append("\r\n");
        try
        {
            using (var cts = CancellationTokenSource.CreateLinkedTokenSource(stop)) { cts.CancelAfter(WriteTimeout); await stream.WriteAsync(Encoding.ASCII.GetBytes(sb.ToString()), cts.Token).ConfigureAwait(false); }
            if (res.Stream == null)
            {
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(stop); cts.CancelAfter(WriteTimeout);
                await stream.WriteAsync(Encoding.UTF8.GetBytes(res.Body), cts.Token).ConfigureAwait(false);
                await stream.FlushAsync(cts.Token).ConfigureAwait(false);
                return;
            }
            // A stream: runs until the client goes, a write is not accepted for 15 seconds, or Perch stops. Reading from the socket tells us the client left.
            using var life = CancellationTokenSource.CreateLinkedTokenSource(stop);
            _ = Task.Run(async () =>
            {
                try { var one = new byte[64]; while (await stream.ReadAsync(one, life.Token).ConfigureAwait(false) > 0) { } }
                catch (Exception) { }
                finally { try { life.Cancel(); } catch (ObjectDisposedException) { } }
            });
            await res.Stream(async (text, ct) =>
            {
                using var w = CancellationTokenSource.CreateLinkedTokenSource(ct, life.Token);
                w.CancelAfter(WriteTimeout);
                await stream.WriteAsync(Encoding.UTF8.GetBytes(text), w.Token).ConfigureAwait(false);
                await stream.FlushAsync(w.Token).ConfigureAwait(false);
            }, life.Token).ConfigureAwait(false);
        }
        finally { res.OnClosed?.Invoke(); }
    }
}
