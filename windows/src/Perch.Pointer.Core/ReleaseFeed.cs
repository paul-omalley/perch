using System.Text.Json;
using System.Text.RegularExpressions;

namespace Perch.Pointer.Core;

/// <summary>One published Perch release on GitHub.</summary>
public sealed record PublishedRelease(Version Version, string Tag, IReadOnlyDictionary<string, string> Assets);

/// <summary>Reads GitHub's release list for the update check. Windows releases are tagged "v1.2.3-windows", Mac ones "v1.2.3".</summary>
public static class ReleaseFeed
{
    private static readonly Regex Tag = new(@"^v(\d+\.\d+\.\d+)-windows$");

    /// <summary>The newest published Windows release, or null. Drafts and pre-releases do not count.</summary>
    public static PublishedRelease? LatestWindows(string json)
    {
        PublishedRelease? best = null;
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.ValueKind != JsonValueKind.Array) return null;
        foreach (var r in doc.RootElement.EnumerateArray())
        {
            if (Flag(r, "draft") || Flag(r, "prerelease")) continue;
            if (!r.TryGetProperty("tag_name", out var t) || t.GetString() is not { } tag || Tag.Match(tag) is not { Success: true } m) continue;
            if (!Version.TryParse(m.Groups[1].Value, out var version) || (best != null && version <= best.Version)) continue;
            var assets = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (r.TryGetProperty("assets", out var list) && list.ValueKind == JsonValueKind.Array)
                foreach (var a in list.EnumerateArray())
                    if (a.TryGetProperty("name", out var n) && a.TryGetProperty("browser_download_url", out var u) && n.GetString() is { } name && u.GetString() is { } url)
                        assets[name] = url;
            best = new PublishedRelease(version, tag, assets);
        }
        return best;
    }

    private static bool Flag(JsonElement release, string name) => release.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;
}
