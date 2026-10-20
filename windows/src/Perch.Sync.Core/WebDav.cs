using System.Text;
using System.Text.RegularExpressions;

namespace Perch.Sync.Core;

public sealed record HttpResult(int Status, IReadOnlyDictionary<string, string> Headers, byte[] Body)
{
    public HttpResult(int status) : this(status, new Dictionary<string, string>(), Array.Empty<byte>()) { }
    public string? Header(string name) => Headers.TryGetValue(name.ToLowerInvariant(), out var v) ? v : null;
}

/// <summary>One request, described in plain data: built here (and tested here), sent by a transport.</summary>
public sealed record HttpRequestSpec(string Method, Uri Uri, IReadOnlyList<KeyValuePair<string, string>> Headers, byte[]? Body, string? ContentType);

/// <summary>Sends one HTTP request. An interface so the sync logic can be tested against a stand-in server.</summary>
public interface IHttpTransport
{
    Task<HttpResult> PerformAsync(HttpRequestSpec request, CancellationToken cancel);
}

public sealed class WebDavConfig
{
    public Uri Folder { get; }
    public string Username { get; }
    public string Password { get; }
    /// <summary>Extra headers some set-ups need (a proxy's access token, say), one per entry.</summary>
    public IReadOnlyDictionary<string, string> Headers { get; }

    public WebDavConfig(Uri folder, string username, string password, IReadOnlyDictionary<string, string>? headers = null)
    {
        Folder = folder; Username = username; Password = password; Headers = headers ?? new Dictionary<string, string>();
    }

    /// <summary>"Name: value" lines, one header per line.</summary>
    public static Dictionary<string, string> ParseHeaders(string text)
    {
        var d = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var line in text.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
        {
            var colon = line.IndexOf(':');
            if (colon < 0) continue;
            var name = line[..colon].Trim(); var value = line[(colon + 1)..].Trim();
            if (name.Length > 0) d[name] = value;
        }
        return d;
    }
}

public enum WebDavErrorKind
{
    Insecure, BadAddress, Unauthorized, Forbidden, NotFound, ParentMissing, PreconditionFailed, Redirected, TooLarge, Server, Network, NewerFormat, Unreadable,
}

public sealed class WebDavException : Exception
{
    public WebDavErrorKind Kind { get; }
    public int Code { get; }

    public WebDavException(WebDavErrorKind kind, string? detail = null, int code = 0) : base(Describe(kind, detail, code)) { Kind = kind; Code = code; }

    private static string Describe(WebDavErrorKind kind, string? detail, int code) => kind switch
    {
        WebDavErrorKind.Insecure => "Perch only syncs over https, so your password is never sent in the clear. Use an https:// address.",
        WebDavErrorKind.BadAddress => detail ?? "That does not look like a web address for a folder.",
        WebDavErrorKind.Unauthorized => "The server did not accept the username and password.",
        WebDavErrorKind.Forbidden => "The server accepted the login but will not let this account do that (no permission to write to the folder?).",
        WebDavErrorKind.NotFound => "The folder was not found on the server.",
        WebDavErrorKind.ParentMissing => "The server says the folder does not exist yet.",
        WebDavErrorKind.PreconditionFailed => detail == null ? "The synced copy changed while Perch was working." : $"The synced copy changed while Perch was working ({detail}).",
        WebDavErrorKind.Redirected => $"The server redirected to {detail}. Use that address instead (a redirect from http to https is the usual cause).",
        WebDavErrorKind.TooLarge => "The synced copy is too big for the server or for Perch's limit.",
        WebDavErrorKind.Server => $"The server answered {code}{(string.IsNullOrEmpty(detail) ? "" : ": " + detail)}.",
        WebDavErrorKind.Network => $"Could not reach the server: {detail}",
        WebDavErrorKind.NewerFormat => $"The synced copy was made by a newer Perch (format {code}). Update Perch on this PC first.",
        _ => $"The synced copy could not be read: {detail}",
    };
}

/// <summary>A small WebDAV client: just what sync needs (read and write one file safely, make the folder, check the server).</summary>
public sealed class WebDavClient
{
    public const int MaximumBytes = 4 * 1024 * 1024;

    public WebDavConfig Config { get; }
    private readonly IHttpTransport transport;

    /// <summary>https only (so the password never travels in the clear), except to this PC itself, for testing.</summary>
    public WebDavClient(WebDavConfig config, IHttpTransport transport)
    {
        var scheme = config.Folder.Scheme.ToLowerInvariant();
        if (!config.Folder.IsAbsoluteUri || string.IsNullOrEmpty(config.Folder.Host) || (scheme != "http" && scheme != "https")) throw new WebDavException(WebDavErrorKind.BadAddress);
        if (!string.IsNullOrEmpty(config.Folder.UserInfo))
            throw new WebDavException(WebDavErrorKind.BadAddress, "Do not put the username or password in the address: type them in their own boxes.");
        var host = config.Folder.Host.ToLowerInvariant();
        var loopback = host is "localhost" or "127.0.0.1" or "[::1]" or "::1";
        if (!(scheme == "https" || (scheme == "http" && loopback))) throw new WebDavException(scheme == "http" ? WebDavErrorKind.Insecure : WebDavErrorKind.BadAddress);
        Config = config; this.transport = transport;
    }

    // ---- requests

    public Uri UriFor(string? name)
    {
        if (name == null) return Config.Folder;
        var b = new UriBuilder(Config.Folder);
        b.Path = b.Path.TrimEnd('/') + "/" + Uri.EscapeDataString(name);
        return b.Uri;
    }

    /// <summary>Builds the request. The login is always last, so it wins over a stray Authorization header in the extras.</summary>
    public HttpRequestSpec Build(string method, string? name, IEnumerable<KeyValuePair<string, string>>? headers = null, byte[]? body = null, string? contentType = null)
    {
        var list = new List<KeyValuePair<string, string>>();
        foreach (var (k, v) in Config.Headers)
            if (!k.Equals("Authorization", StringComparison.OrdinalIgnoreCase)) list.Add(new(k, v));
        var login = Convert.ToBase64String(Encoding.UTF8.GetBytes($"{Config.Username}:{Config.Password}"));
        list.Add(new("Authorization", "Basic " + login));
        if (headers != null) list.AddRange(headers);
        return new HttpRequestSpec(method, UriFor(name), list, body, contentType);
    }

    private async Task<HttpResult> SendAsync(HttpRequestSpec r, CancellationToken cancel)
    {
        try { return await transport.PerformAsync(r, cancel).ConfigureAwait(false); }
        catch (WebDavException) { throw; }
        catch (OperationCanceledException) { throw; }
        catch (Exception e) { throw new WebDavException(WebDavErrorKind.Network, Scrub(e.Message)); }
    }

    /// <summary>Error text can carry the address; it never carries the login (it is only ever in the Authorization header), but be sure.</summary>
    private string Scrub(string text) => string.IsNullOrEmpty(Config.Password) ? text : text.Replace(Config.Password, "***");

    private static void Check(HttpResult r, params int[] ok)
    {
        if (ok.Contains(r.Status)) return;
        switch (r.Status)
        {
            case 401: throw new WebDavException(WebDavErrorKind.Unauthorized);
            case 403: throw new WebDavException(WebDavErrorKind.Forbidden);
            case 404: throw new WebDavException(WebDavErrorKind.NotFound);
            case 409: throw new WebDavException(WebDavErrorKind.ParentMissing);
            case 412: throw new WebDavException(WebDavErrorKind.PreconditionFailed);
            case 413: throw new WebDavException(WebDavErrorKind.TooLarge);
            case 301 or 302 or 303 or 307 or 308: throw new WebDavException(WebDavErrorKind.Redirected, r.Header("location") ?? "another address");
            default:
                var snippet = Encoding.UTF8.GetString(r.Body, 0, Math.Min(r.Body.Length, 160)).Trim();
                throw new WebDavException(WebDavErrorKind.Server, snippet, r.Status);
        }
    }

    // ---- operations

    public abstract record Fetched
    {
        public sealed record NotModified : Fetched;
        public sealed record Missing : Fetched;
        public sealed record Found(byte[] Data, string? ETag) : Fetched;
    }

    /// <summary>Read a file. With <paramref name="ifNoneMatch"/>, an unchanged file costs one tiny answer instead of a download.</summary>
    public async Task<Fetched> GetAsync(string name, string? ifNoneMatch = null, CancellationToken cancel = default)
    {
        var headers = new List<KeyValuePair<string, string>>();
        if (ifNoneMatch != null) headers.Add(new("If-None-Match", ifNoneMatch));
        var r = await SendAsync(Build("GET", name, headers), cancel).ConfigureAwait(false);
        if (r.Status == 304) return new Fetched.NotModified();
        if (r.Status == 404) return new Fetched.Missing();
        Check(r, 200);
        if (r.Body.Length > MaximumBytes) throw new WebDavException(WebDavErrorKind.TooLarge);
        return new Fetched.Found(r.Body, r.Header("etag"));
    }

    /// <summary>
    /// Write a file, but only if nobody changed it since it was read: <paramref name="ifMatch"/> is the ETag that was read, or null to
    /// create a file that must not exist yet. Returns the new ETag if the server says it.
    /// </summary>
    public async Task<string?> PutAsync(string name, byte[] data, string? ifMatch, bool conditional = true, CancellationToken cancel = default)
    {
        if (data.Length > MaximumBytes) throw new WebDavException(WebDavErrorKind.TooLarge);
        var headers = new List<KeyValuePair<string, string>>();
        if (conditional) headers.Add(new(ifMatch == null ? "If-None-Match" : "If-Match", ifMatch ?? "*"));
        var r = await SendAsync(Build("PUT", name, headers, data, "application/json"), cancel).ConfigureAwait(false);
        Check(r, 200, 201, 204);
        return r.Header("etag");
    }

    private static readonly Regex ETagPattern = new(@"<[^>]*getetag[^>]*>\s*([^<]*?)\s*<", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    /// <summary>
    /// Do two ETags name the same version? A server can write one version two ways (a weak <c>W/"abc"</c> on a download and <c>"abc"</c> in a listing, with or without
    /// quotes, or with quotes escaped in XML), and that must not look like a change.
    /// </summary>
    public static bool SameETag(string? a, string? b)
    {
        static string? Plain(string? s)
        {
            var t = s?.Trim().Replace("&quot;", "\"");
            if (string.IsNullOrEmpty(t)) return null;
            if (t.StartsWith("W/", StringComparison.Ordinal)) t = t[2..];
            return t.Trim('"');
        }
        return Plain(a) == Plain(b);
    }

    /// <summary>The ETag out of a PROPFIND answer.</summary>
    public static string? ParseETag(string xml)
    {
        var m = ETagPattern.Match(xml);
        if (!m.Success) return null;
        var value = m.Groups[1].Value.Replace("&quot;", "\"");
        return value.Length == 0 ? null : value;
    }

    private static readonly byte[] EtagPropfind = Encoding.UTF8.GetBytes("<?xml version=\"1.0\"?><d:propfind xmlns:d=\"DAV:\"><d:prop><d:getetag/></d:prop></d:propfind>");

    /// <summary>The file's current ETag, without downloading it. Null if there is no file.</summary>
    public async Task<string?> ETagAsync(string name, CancellationToken cancel = default)
    {
        var r = await SendAsync(Build("PROPFIND", name, new[] { new KeyValuePair<string, string>("Depth", "0") }, EtagPropfind, "application/xml"), cancel).ConfigureAwait(false);
        if (r.Status == 404) return null;
        Check(r, 200, 207);
        return ParseETag(Encoding.UTF8.GetString(r.Body));
    }

    public async Task DeleteAsync(string name, CancellationToken cancel = default)
    {
        var r = await SendAsync(Build("DELETE", name), cancel).ConfigureAwait(false);
        if (r.Status == 404) return;
        Check(r, 200, 202, 204);
    }

    /// <summary>Whether the folder exists (a PROPFIND answers 207 for a folder that does).</summary>
    public async Task<bool> FolderExistsAsync(CancellationToken cancel = default)
    {
        var r = await SendAsync(Build("PROPFIND", null, new[] { new KeyValuePair<string, string>("Depth", "0") }, EtagPropfind, "application/xml"), cancel).ConfigureAwait(false);
        if (r.Status == 404) return false;
        Check(r, 200, 207);
        return true;
    }

    public async Task MakeFolderAsync(CancellationToken cancel = default)
    {
        var r = await SendAsync(Build("MKCOL", null), cancel).ConfigureAwait(false);
        Check(r, 200, 201, 405);                       // 405: it already exists
    }

    // ---- checking the server

    public sealed record Step(string Title, bool Ok, string Detail);

    public sealed class TestReport
    {
        public IReadOnlyList<Step> Steps { get; init; } = Array.Empty<Step>();
        public bool Ok { get; init; }
        /// <summary>The server refuses a write when the file changed (If-Match). Without it, sync falls back to checking just before writing.</summary>
        public bool SupportsConditionalWrites { get; init; }
        public bool FolderWasMissing { get; init; }
        public string Summary { get; init; } = "";
        /// <summary>Plain text for support: what was asked and what came back. The password is never in it.</summary>
        public string Diagnostics { get; init; } = "";
    }

    /// <summary>Prove the address, the login, reading and writing, and whether the server honours conditional writes. Leaves nothing behind.</summary>
    public async Task<TestReport> TestAsync(bool createFolder, CancellationToken cancel = default)
    {
        var steps = new List<Step>(); var log = new List<string>();
        var conditional = false; var missing = false;
        void Note(string title, bool ok, string detail) { steps.Add(new Step(title, ok, detail)); log.Add($"{(ok ? "ok  " : "FAIL")} {title}: {detail}"); }
        string Header() => $"Folder: {Config.Folder.GetLeftPart(UriPartial.Path)}\nUser: {Config.Username}\n";
        TestReport Fail(Exception e, string title)
        {
            var text = Scrub(e.Message);
            Note(title, false, text);
            return new TestReport { Steps = steps, Ok = false, SupportsConditionalWrites = false, FolderWasMissing = missing, Summary = text, Diagnostics = Header() + string.Join("\n", log) };
        }
        try
        {
            if (await FolderExistsAsync(cancel).ConfigureAwait(false)) Note("Reach the folder", true, "found it");
            else
            {
                missing = true;
                if (!createFolder) return Fail(new WebDavException(WebDavErrorKind.NotFound), "Reach the folder");
                await MakeFolderAsync(cancel).ConfigureAwait(false);
                Note("Reach the folder", true, "it did not exist, so Perch made it");
            }
        }
        catch (Exception e) when (e is WebDavException) { return Fail(e, "Reach the folder"); }

        var probe = $".perch-probe-{Guid.NewGuid().ToString("N")[..8]}.json";
        var payload = Encoding.UTF8.GetBytes("{\"probe\":true}");
        try
        {
            await PutAsync(probe, payload, null, true, cancel).ConfigureAwait(false);
            Note("Write a file", true, "created a small test file");
            // A second "create only if it does not exist" must be refused by a server that understands preconditions.
            try
            {
                await PutAsync(probe, payload, null, true, cancel).ConfigureAwait(false);
                conditional = false;
                Note("Safe overwrite check", false, "the server overwrote a file it should have protected, so Perch will check before every write instead");
            }
            catch (WebDavException e) when (e.Kind == WebDavErrorKind.PreconditionFailed)
            {
                conditional = true;
                Note("Safe overwrite check", true, "the server refuses a write when the file has changed");
            }
            if (await GetAsync(probe, null, cancel).ConfigureAwait(false) is Fetched.Found f)
            {
                var same = f.Data.AsSpan().SequenceEqual(payload);
                Note("Read it back", same, same ? "same bytes" : "different bytes came back");
            }
            else Note("Read it back", false, "the file was not there");
            await DeleteAsync(probe, cancel).ConfigureAwait(false);
            Note("Clean up", true, "removed the test file");
        }
        catch (WebDavException e)
        {
            try { await DeleteAsync(probe, cancel).ConfigureAwait(false); } catch (Exception) { /* best effort */ }
            return Fail(e, "Write a file");
        }
        var ok = steps.All(s => s.Ok || s.Title == "Safe overwrite check");
        return new TestReport
        {
            Steps = steps, Ok = ok, SupportsConditionalWrites = conditional, FolderWasMissing = missing,
            Summary = ok
                ? (conditional ? "Connected. Reading and writing work, and the server protects against overwrites."
                               : "Connected. Reading and writing work, but the server does not protect against overwrites, so Perch will double-check before each write.")
                : "Something failed.",
            Diagnostics = Header() + string.Join("\n", log),
        };
    }
}
