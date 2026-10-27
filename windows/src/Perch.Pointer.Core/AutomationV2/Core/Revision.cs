using System.Security.Cryptography;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// One counter for the shared config (contract section 8.5), bumped on every config change whatever its source. The value is an opaque
/// "&lt;epoch&gt;-&lt;n&gt;" where the epoch is random per app run, so a revision from before a restart never matches.
/// </summary>
public sealed class ConfigRevision
{
    private readonly object gate = new();
    private long n;

    public ConfigRevision(string? epoch = null, long start = 1)
    {
        Epoch = epoch ?? Convert.ToHexString(RandomNumberGenerator.GetBytes(2)).ToLowerInvariant(); n = start;
    }

    public string Epoch { get; }
    public string Current { get { lock (gate) return $"{Epoch}-{n}"; } }

    /// <summary>Raised after a bump, with the new value. Not raised while holding the lock.</summary>
    public event Action<string>? Bumped;

    public string Bump()
    {
        string value;
        lock (gate) { n++; value = $"{Epoch}-{n}"; }
        Bumped?.Invoke(value);
        return value;
    }

    /// <summary>Compares an If-Match header with the current revision. Null when it matches, absent or "*"; a conflict failure otherwise.</summary>
    public Failure? CheckIfMatch(string? header)
    {
        if (string.IsNullOrWhiteSpace(header)) return null;
        var current = Current;
        foreach (var raw in header.Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries))
        {
            var tag = raw.StartsWith("W/", StringComparison.Ordinal) ? raw[2..] : raw;
            tag = tag.Trim('"');
            if (tag == "*" || tag == current) return null;
        }
        return new Failure(ErrorCode.Conflict, "The settings changed since you read them.",
            new System.Text.Json.Nodes.JsonObject { ["expected"] = header.Trim().Trim('"'), ["current"] = current },
            "Read them again and retry.");
    }
}
