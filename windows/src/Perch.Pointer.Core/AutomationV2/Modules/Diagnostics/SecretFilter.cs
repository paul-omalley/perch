using System.Text.RegularExpressions;

namespace Perch.Pointer.Core.V2;

/// <summary>What <see cref="SecretFilter.Redact"/> found: the text with every secret replaced, and how many replacements were made.</summary>
public sealed record SecretFilterResult(string Text, int Redactions);

/// <summary>
/// Takes secrets out of text before it leaves the app (docs/cli-api-v2.md section 9.1, "Diagnostics"): the log tail, a sync error, anything that might carry a URL with a password.
/// Pure, and the same rules on both platforms (the conformance cases pin the output): the regular expressions are those of SecretFilter.swift. A match becomes <c>***</c>.
/// </summary>
public static class SecretFilter
{
    private static Regex Make(string pattern) => new(pattern, RegexOptions.CultureInvariant);

    /// <summary>The user and password of a URL: <c>https://user:pw@host/</c> becomes <c>https://***@host/</c>.</summary>
    private static readonly Regex UrlUserinfo = Make(@"([A-Za-z][A-Za-z0-9+.\-]*://)[^/\s@""']+@");
    /// <summary><c>Bearer abc</c> and <c>Basic abc</c>.</summary>
    private static readonly Regex Scheme = Make(@"\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=\-]{6,}");
    /// <summary>A JSON web token.</summary>
    private static readonly Regex Jwt = Make(@"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{3,}");
    /// <summary><c>token=abc</c>, <c>"password": "abc"</c>, <c>Authorization: abc</c>, <c>headers=abc</c> and the like. Group 1 keeps the name and the separator.</summary>
    private static readonly Regex Pair = new(
        @"(\b(?:access[_-]?token|auth[_-]?token|token|password|passwd|passphrase|secret|api[_-]?key|apikey|authorization|headers?)[""']?\s*[=:]\s*)(""[^""]*""|'[^']*'|[^\s&;,""')}\]]+)",
        RegexOptions.CultureInvariant | RegexOptions.IgnoreCase);
    /// <summary>Thirty-two or more hex digits in a row: a token, a key, a hash of one.</summary>
    private static readonly Regex Hex = Make(@"\b[0-9A-Fa-f]{32,}\b");

    /// <summary>The text with every secret replaced. <paramref name="known"/> are exact values to remove wherever they appear (the automation token), if long enough to be a secret.</summary>
    public static SecretFilterResult Redact(string text, IEnumerable<string>? known = null)
    {
        var s = text;
        var count = 0;
        void Apply(Regex re, string template)
        {
            var n = re.Matches(s).Count;
            if (n > 0) { count += n; s = re.Replace(s, template); }
        }
        foreach (var k in known ?? Array.Empty<string>())
        {
            if (k.Length < 8) continue;
            var n = s.Split(k).Length - 1;
            if (n > 0) { count += n; s = s.Replace(k, "***", StringComparison.Ordinal); }
        }
        Apply(UrlUserinfo, "$1***@");
        Apply(Scheme, "$1 ***");
        Apply(Jwt, "***");
        Apply(Pair, "$1***");
        Apply(Hex, "***");
        // Query parameters of a URL that carry a secret were handled by Pair (?token=x).
        return new SecretFilterResult(s, count);
    }

    private static readonly Regex SchemePrefix = new(@"^[A-Za-z][A-Za-z0-9+.\-]*://", RegexOptions.CultureInvariant);

    /// <summary>Only the host (and port) of an address or a name: no user, no password, no path, no query. Anything that is not an address is returned trimmed.</summary>
    public static string HostOnly(string address)
    {
        var trimmed = address.Trim();
        var m = SchemePrefix.Match(trimmed);
        if (m.Success)
        {
            var rest = trimmed[m.Length..];
            var end = rest.IndexOfAny(new[] { '/', '?', '#' });
            var authority = end < 0 ? rest : rest[..end];
            var at = authority.LastIndexOf('@');
            if (at >= 0) authority = authority[(at + 1)..];
            if (authority.Length > 0) return authority;
        }
        // Not a URL: drop anything after a slash and anything before an @.
        var t = trimmed;
        var a = t.LastIndexOf('@');
        if (a >= 0) t = t[(a + 1)..];
        var slash = t.IndexOf('/');
        if (slash >= 0) t = t[..slash];
        return t;
    }
}
