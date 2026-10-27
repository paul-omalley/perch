using Perch.Pointer.Core.V2;
using Xunit;

namespace Perch.Pointer.Tests.V2;

/// <summary>The secret filter: the same regular expressions as SecretFilter.swift, so the same text comes out on both platforms (the conformance cases pin the log tail; these pin the rest).</summary>
public class SecretFilterTests
{
    private static string Text(string input, params string[] known) => SecretFilter.Redact(input, known).Text;

    [Theory]
    [InlineData("Authorization: Bearer abcdef0123456789", "Authorization: *** ***")]            // the scheme, then the Authorization pair
    [InlineData("sent Bearer abcdefgh to the server", "sent Bearer *** to the server")]
    [InlineData("sent Basic dXNlcjpwYXNz to the server", "sent Basic *** to the server")]
    [InlineData("a Bearer of bad news", "a Bearer of bad news")]                                 // too short to be a credential
    public void BearerAndBasicValuesAreTakenOut(string input, string expected) => Assert.Equal(expected, Text(input));

    [Fact]
    public void AJsonWebTokenIsTakenOut()
    {
        var jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U";
        Assert.Equal("got ***.", Text($"got {jwt}."));
        Assert.Equal("eyJabc.def", Text("eyJabc.def"));                                           // not long enough to be one
    }

    [Theory]
    [InlineData("https://paul:hunter2@dav.example.com/perch", "https://***@dav.example.com/perch")]
    [InlineData("webdav+tls://paul@host:8443/x?y=1", "webdav+tls://***@host:8443/x?y=1")]
    [InlineData("https://dav.example.com/perch", "https://dav.example.com/perch")]
    [InlineData("mail me at paul@example.com", "mail me at paul@example.com")]                    // an address with no scheme is left alone
    public void TheUserAndPasswordOfAUrlAreTakenOut(string input, string expected) => Assert.Equal(expected, Text(input));

    [Theory]
    [InlineData("password=hunter2 saved", "password=*** saved")]
    [InlineData("Password: hunter2", "Password: ***")]
    [InlineData("\"api_key\": \"abc123\"", "\"api_key\": ***")]
    [InlineData("apikey='abc 123' next", "apikey=*** next")]
    [InlineData("GET /x?token=abc123&mode=1", "GET /x?token=***&mode=1")]
    [InlineData("headers=X-Proxy-Auth:abc", "headers=***")]
    [InlineData("passphrase = open sesame", "passphrase = *** sesame")]                           // a bare value ends at the first space
    [InlineData("secret:s3cr3t,more", "secret:***,more")]
    [InlineData("the token was fine", "the token was fine")]                                      // a word with no separator and value is not a pair
    public void KeyValuePairsAreTakenOut(string input, string expected) => Assert.Equal(expected, Text(input));

    [Fact]
    public void ThirtyTwoOrMoreHexDigitsAreTakenOut()
    {
        var hex32 = "0123456789abcdef0123456789abcdef";
        Assert.Equal("key *** end", Text($"key {hex32} end"));
        Assert.Equal("key *** end", Text($"key {hex32}{hex32} end"));
        Assert.Equal($"key {hex32[..31]} end", Text($"key {hex32[..31]} end"));                   // 31 is not enough
        Assert.Equal($"id {hex32}x", Text($"id {hex32}x"));                                       // not at a word edge
    }

    [Fact]
    public void AKnownValueIsTakenOutWhereverItAppearsAndNothingShortIsTreatedAsASecret()
    {
        Assert.Equal("a *** b *** c", Text("a supersecret b supersecret c", "supersecret"));
        Assert.Equal("a pw b", Text("a pw b", "pw"));
        var r = SecretFilter.Redact("a supersecret b supersecret c", new[] { "supersecret" });
        Assert.Equal(2, r.Redactions);
    }

    [Fact]
    public void RedactionsAreCounted()
    {
        var r = SecretFilter.Redact("https://paul:hunter2@dav.example.com/perch?token=abc password=x");
        Assert.Equal("https://***@dav.example.com/perch?token=*** password=***", r.Text);
        Assert.Equal(3, r.Redactions);
        Assert.Equal(0, SecretFilter.Redact("Perch started").Redactions);
    }

    [Theory]
    [InlineData("dav.example.com", "dav.example.com")]
    [InlineData("  dav.example.com  ", "dav.example.com")]
    [InlineData("https://paul:hunter2@dav.example.com:8443/perch?token=abc", "dav.example.com:8443")]
    [InlineData("https://dav.example.com/perch/folder", "dav.example.com")]
    [InlineData("https://dav.example.com", "dav.example.com")]
    [InlineData("paul@dav.example.com/perch", "dav.example.com")]
    [InlineData("dav.example.com:8443/perch", "dav.example.com:8443")]
    public void OnlyTheHostIsKept(string address, string expected) => Assert.Equal(expected, SecretFilter.HostOnly(address));
}
