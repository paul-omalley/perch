using System.Security.Cryptography;

namespace Perch.Pointer.Core.V2;

/// <summary>The <c>Idempotency-Key</c> header on a job-starting POST (contract section 6.3): the same key, route and body within 10 minutes returns the same job; a different body is a conflict.</summary>
public sealed class IdempotencyStore
{
    public enum Outcome { Miss, Replay, Conflict }

    private readonly object gate = new();
    private readonly Dictionary<string, (string Route, string BodyHash, string JobId, DateTimeOffset At)> keys = new();
    private readonly IClock clock;
    private readonly TimeSpan ttl;

    public IdempotencyStore(IClock clock, TimeSpan? ttl = null) { this.clock = clock; this.ttl = ttl ?? TimeSpan.FromMinutes(10); }

    public static bool ValidKey(string key) => key.Length is >= 1 and <= 64 && key.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-');

    public static string Hash(byte[] body) => Convert.ToHexString(SHA256.HashData(body));

    public (Outcome Outcome, string? JobId) Check(string key, string route, string bodyHash)
    {
        lock (gate)
        {
            Prune();
            if (!keys.TryGetValue(key, out var k)) return (Outcome.Miss, null);
            return k.Route == route && k.BodyHash == bodyHash ? (Outcome.Replay, k.JobId) : (Outcome.Conflict, null);
        }
    }

    public void Remember(string key, string route, string bodyHash, string jobId)
    {
        lock (gate) keys[key] = (route, bodyHash, jobId, clock.Now);
    }

    private void Prune()
    {
        var now = clock.Now;
        foreach (var k in keys.Where(kv => now - kv.Value.At > ttl).Select(kv => kv.Key).ToList()) keys.Remove(k);
    }
}
