using System.Text;
using Perch.Sync.Core;
using Xunit;

namespace Perch.Sync.Tests;

public class WebDavTests
{
    private static readonly Uri Folder = new("https://sync.example.com/perch-sync");
    private static WebDavClient Client(IHttpTransport t, string password = "secret", IReadOnlyDictionary<string, string>? headers = null) =>
        new(new WebDavConfig(Folder, "paul", password, headers), t);

    [Fact]
    public void OnlyHttpsOrThisPcIsAccepted()
    {
        var dav = new FakeDav();
        Assert.Equal(WebDavErrorKind.Insecure, Assert.Throws<WebDavException>(() => new WebDavClient(new WebDavConfig(new Uri("http://sync.example.com/x"), "a", "b"), dav)).Kind);
        Assert.Equal(WebDavErrorKind.BadAddress, Assert.Throws<WebDavException>(() => new WebDavClient(new WebDavConfig(new Uri("ftp://sync.example.com/x"), "a", "b"), dav)).Kind);
        Assert.NotNull(new WebDavClient(new WebDavConfig(new Uri("http://127.0.0.1:8080/x"), "a", "b"), dav));
        Assert.NotNull(new WebDavClient(new WebDavConfig(new Uri("http://localhost/x"), "a", "b"), dav));
        // A password in the address would end up in logs and screens: refused.
        Assert.Equal(WebDavErrorKind.BadAddress, Assert.Throws<WebDavException>(() => new WebDavClient(new WebDavConfig(new Uri("https://paul:hunter2@sync.example.com/x"), "a", "b"), dav)).Kind);
    }

    [Fact]
    public void HeadersAreParsedOnePerLine()
    {
        var parsed = WebDavConfig.ParseHeaders("CF-Access-Client-Id: abc\n\nbad line\nX-Other:  two ");
        Assert.Equal(2, parsed.Count);
        Assert.Equal("abc", parsed["CF-Access-Client-Id"]);
        Assert.Equal("two", parsed["X-Other"]);
    }

    [Fact]
    public async Task RequestsAreBuiltTheWayTheMacBuildsThem()
    {
        var dav = new FakeDav();
        var client = Client(dav, headers: new Dictionary<string, string> { ["X-Proxy"] = "token", ["Authorization"] = "Bearer stray" });
        await client.PutAsync("state.json", new byte[] { 1 }, null);                                      // create only if absent
        await client.PutAsync("state.json", new byte[] { 2 }, "\"v1\"");                                  // replace only the copy that was read
        await client.GetAsync("state.json", "\"v2\"");
        var put1 = dav.Requests[0]; var put2 = dav.Requests[1]; var get = dav.Requests[2];
        string? H(HttpRequestSpec r, string n) => r.Headers.LastOrDefault(h => h.Key == n).Value;
        Assert.Equal("PUT", put1.Method);
        Assert.Equal("https://sync.example.com/perch-sync/state.json", put1.Uri.AbsoluteUri);
        Assert.Equal("*", H(put1, "If-None-Match"));
        Assert.Null(H(put1, "If-Match"));
        Assert.Equal("\"v1\"", H(put2, "If-Match"));
        Assert.Equal("application/json", put1.ContentType);
        Assert.Equal("\"v2\"", H(get, "If-None-Match"));
        Assert.Equal("token", H(put1, "X-Proxy"));
        Assert.Equal("Basic " + Convert.ToBase64String(Encoding.UTF8.GetBytes("paul:secret")), H(put1, "Authorization"));   // the login beats a stray header
        Assert.Single(put1.Headers, h => h.Key == "Authorization");
    }

    [Fact]
    public async Task AWriteWithoutConditionsSendsNone()
    {
        var dav = new FakeDav();
        await Client(dav).PutAsync("state.json", new byte[] { 1 }, "\"v1\"", conditional: false);
        Assert.DoesNotContain(dav.Requests[0].Headers, h => h.Key is "If-Match" or "If-None-Match");
    }

    [Fact]
    public void ETagsAreReadOutOfAPropfindAnswer()
    {
        Assert.Equal("\"abc\"", WebDavClient.ParseETag("<d:multistatus xmlns:d=\"DAV:\"><d:prop><d:getetag>\"abc\"</d:getetag></d:prop></d:multistatus>"));
        Assert.Equal("\"abc\"", WebDavClient.ParseETag("<D:getetag>&quot;abc&quot;</D:getetag>"));
        Assert.Equal("W/\"1\"", WebDavClient.ParseETag("<lp1:getetag> W/\"1\" </lp1:getetag>"));
        Assert.Null(WebDavClient.ParseETag("<d:multistatus/>"));
        Assert.Null(WebDavClient.ParseETag("<d:getetag></d:getetag>"));
    }

    [Fact]
    public void FileNamesAreEscapedIntoTheAddress()
    {
        var client = Client(new FakeDav());
        Assert.Equal("https://sync.example.com/perch-sync/a%20b.json", client.UriFor("a b.json").AbsoluteUri);
        Assert.Equal(Folder, client.UriFor(null));
        Assert.Equal("https://sync.example.com/perch-sync/state.json", new WebDavClient(new WebDavConfig(new Uri("https://sync.example.com/perch-sync/"), "a", "b"), new FakeDav()).UriFor("state.json").AbsoluteUri);
    }

    [Fact]
    public async Task TestingTheConnectionProvesReadWriteAndSafeOverwrites()
    {
        var dav = new FakeDav();
        var client = Client(dav);
        var report = await client.TestAsync(true);
        Assert.True(report.Ok);
        Assert.True(report.SupportsConditionalWrites);
        Assert.Empty(dav.Files);                                                                   // it left nothing behind
        Assert.DoesNotContain("secret", report.Diagnostics);                                       // and never prints the password

        dav.HonoursPreconditions = false;
        var weak = await client.TestAsync(true);
        Assert.True(weak.Ok);
        Assert.False(weak.SupportsConditionalWrites);
        Assert.Contains("double-check", weak.Summary);

        dav.Password = "different";
        var wrong = await client.TestAsync(true);
        Assert.False(wrong.Ok);
        Assert.Equal(new WebDavException(WebDavErrorKind.Unauthorized).Message, wrong.Summary);

        var missing = new FakeDav { FolderExists = false };
        var noCreate = await Client(missing).TestAsync(false);
        Assert.False(noCreate.Ok);
        Assert.True(noCreate.FolderWasMissing);
        var created = await Client(missing).TestAsync(true);
        Assert.True(created.Ok);
        Assert.True(created.FolderWasMissing);
    }

    [Fact]
    public async Task StatusCodesBecomePlainErrors()
    {
        var table = new Dictionary<int, WebDavErrorKind>
        {
            [401] = WebDavErrorKind.Unauthorized, [403] = WebDavErrorKind.Forbidden, [409] = WebDavErrorKind.ParentMissing, [412] = WebDavErrorKind.PreconditionFailed,
            [413] = WebDavErrorKind.TooLarge, [302] = WebDavErrorKind.Redirected, [500] = WebDavErrorKind.Server,
        };
        foreach (var (status, kind) in table)
        {
            var e = await Assert.ThrowsAsync<WebDavException>(() => Client(new FixedTransport(status)).PutAsync("x", new byte[] { 1 }, null));
            Assert.Equal(kind, e.Kind);
        }
    }

    [Fact]
    public async Task ANetworkFailureNeverRevealsThePassword()
    {
        var e = await Assert.ThrowsAsync<WebDavException>(() => Client(new FailingTransport("could not reach host with secret in it")).GetAsync("state.json"));
        Assert.Equal(WebDavErrorKind.Network, e.Kind);
        Assert.DoesNotContain("secret", e.Message);
    }

    [Fact]
    public async Task AHugeAnswerIsRefused()
    {
        var big = new FixedTransport(200, new byte[WebDavClient.MaximumBytes + 1]);
        var e = await Assert.ThrowsAsync<WebDavException>(() => Client(big).GetAsync("state.json"));
        Assert.Equal(WebDavErrorKind.TooLarge, e.Kind);
        await Assert.ThrowsAsync<WebDavException>(() => Client(new FakeDav()).PutAsync("x", new byte[WebDavClient.MaximumBytes + 1], null));
    }

    private sealed class FixedTransport : IHttpTransport
    {
        private readonly int status; private readonly byte[] body;
        public FixedTransport(int status, byte[]? body = null) { this.status = status; this.body = body ?? Array.Empty<byte>(); }
        public Task<HttpResult> PerformAsync(HttpRequestSpec request, CancellationToken cancel) =>
            Task.FromResult(new HttpResult(status, new Dictionary<string, string> { ["location"] = "https://elsewhere.example.com/" }, body));
    }

    private sealed class FailingTransport : IHttpTransport
    {
        private readonly string message;
        public FailingTransport(string message) { this.message = message; }
        public Task<HttpResult> PerformAsync(HttpRequestSpec request, CancellationToken cancel) => throw new HttpRequestException(message);
    }
}
