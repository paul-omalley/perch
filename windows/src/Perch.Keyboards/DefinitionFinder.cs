using System.Text.Json;
using Perch.Keyboards.Core;
using Perch.Platform;

namespace Perch.Keyboards;

/// <summary>
/// Looks a keyboard's definition up in VIA's public repository (github.com/the-via/keyboards) and, for a Keychron, in Keychron's own firmware repository.
/// It runs only when the person asks, and only reads public files. A port of the Mac app's KeyboardDefinitionFinder.
/// </summary>
internal static class DefinitionFinder
{
    public sealed class NotFound : Exception
    {
        public NotFound(string board, bool keychron) : base(
            $"No definition for {(board.Length == 0 ? "that keyboard" : board)} was found in VIA's public list{(keychron ? " or in Keychron's firmware files" : "")}. If its maker publishes one, choose that file instead.") { }
    }

    private const string ViaRepo = "the-via/keyboards";
    private const string KeychronRepo = "Keychron/qmk_firmware";
    private static readonly string[] KeychronBranches = { "wireless_playground", "bluetooth_playground" };

    private static readonly HttpClient Http = MakeClient();

    private static HttpClient MakeClient()
    {
        var c = new HttpClient { Timeout = TimeSpan.FromSeconds(25) };
        c.DefaultRequestHeaders.UserAgent.ParseAdd("Perch");
        return c;
    }

    public static async Task<byte[]> FindAsync(string name, string maker, int vendorId, int productId, CancellationToken ct)
    {
        try { return await FindInViaAsync(name, maker, vendorId, productId, ct); }
        catch (NotFound) when (vendorId == Keychron.VendorId)
        {
            return await FindInKeychronAsync(name, maker, vendorId, productId, ct);
        }
    }

    private static async Task<byte[]> GetAsync(string url, CancellationToken ct)
    {
        using var response = await Http.GetAsync(url, ct);
        response.EnsureSuccessStatusCode();
        return await response.Content.ReadAsByteArrayAsync(ct);
    }

    private static string EncodePath(string path) => string.Join("/", path.Split('/').Select(Uri.EscapeDataString));

    /// <summary>The file's bytes if it is a definition for exactly this USB vendor and product that Perch can read.</summary>
    private static async Task<byte[]?> TryDefinitionAsync(string url, int vendorId, int productId, CancellationToken ct)
    {
        try
        {
            var data = await GetAsync(url, ct);
            var ids = ViaDefinitionImport.UsbIds(data);
            if (ids == null || ids.Value.VendorId != vendorId || ids.Value.ProductId != productId) return null;
            return DefinitionLocator.Problem(data, vendorId, productId) == null ? data : null;
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or JsonException) { ct.ThrowIfCancellationRequested(); return null; }
    }

    private static async Task<byte[]?> FirstAsync(IEnumerable<Func<Task<byte[]?>>> work, CancellationToken ct)
    {
        var running = work.Select(w => w()).ToList();
        while (running.Count > 0)
        {
            var done = await Task.WhenAny(running);
            running.Remove(done);
            ct.ThrowIfCancellationRequested();
            if (done.Result is { } found) return found;
        }
        return null;
    }

    private static async Task<byte[]> FindInViaAsync(string name, string maker, int vendorId, int productId, CancellationToken ct)
    {
        byte[] tree;
        try { tree = await GetAsync($"https://api.github.com/repos/{ViaRepo}/git/trees/master?recursive=1", ct); }
        catch (HttpRequestException) { throw new NotFound(name, vendorId == Keychron.VendorId); }
        using var doc = JsonDocument.Parse(tree);
        if (!doc.RootElement.TryGetProperty("tree", out var nodes) || nodes.ValueKind != JsonValueKind.Array) throw new NotFound(name, vendorId == Keychron.VendorId);
        var paths = nodes.EnumerateArray().Select(n => n.TryGetProperty("path", out var p) ? p.GetString() : null).Where(p => p != null).Select(p => p!).ToList();
        var candidates = ViaRepository.Candidates(paths, new[] { name, maker });
        for (var start = 0; start < candidates.Count; start += 8)
        {
            var batch = candidates.Skip(start).Take(8).ToList();
            var found = await FirstAsync(batch.Select<string, Func<Task<byte[]?>>>(path => () => TryDefinitionAsync($"https://raw.githubusercontent.com/{ViaRepo}/master/{EncodePath(path)}", vendorId, productId, ct)), ct);
            if (found != null) { Log.Info($"Found a VIA definition for {name} in VIA's list"); return found; }
        }
        throw new NotFound(name, vendorId == Keychron.VendorId);
    }

    private static async Task<List<(string Name, string Type)>> ListingAsync(string path, string branch, CancellationToken ct)
    {
        var data = await GetAsync($"https://api.github.com/repos/{KeychronRepo}/contents/{EncodePath(path)}?ref={Uri.EscapeDataString(branch)}", ct);
        using var doc = JsonDocument.Parse(data);
        if (doc.RootElement.ValueKind != JsonValueKind.Array) return new();
        return doc.RootElement.EnumerateArray()
            .Select(e => (e.TryGetProperty("name", out var n) ? n.GetString() ?? "" : "", e.TryGetProperty("type", out var t) ? t.GetString() ?? "" : "")).ToList();
    }

    private static async Task<byte[]> FindInKeychronAsync(string name, string maker, int vendorId, int productId, CancellationToken ct)
    {
        foreach (var branch in KeychronBranches)
        {
            List<string> directories;
            try { directories = (await ListingAsync("keyboards/keychron", branch, ct)).Where(e => e.Type == "dir").Select(e => e.Name).ToList(); }
            catch (Exception e) when (e is HttpRequestException or JsonException) { continue; }
            foreach (var directory in ViaRepository.RankDirectories(directories, new[] { name, maker }))
            {
                var baseDir = $"keyboards/keychron/{directory}/via_json";
                List<string> files;
                try { files = (await ListingAsync(baseDir, branch, ct)).Where(e => e.Name.EndsWith(".json", StringComparison.Ordinal)).Select(e => e.Name).ToList(); }
                catch (Exception e) when (e is HttpRequestException or JsonException) { continue; }
                var found = await FirstAsync(files.Select<string, Func<Task<byte[]?>>>(file => () =>
                    TryDefinitionAsync($"https://raw.githubusercontent.com/{KeychronRepo}/{Uri.EscapeDataString(branch)}/{EncodePath(baseDir)}/{Uri.EscapeDataString(file)}", vendorId, productId, ct)), ct);
                if (found != null) { Log.Info($"Found a Keychron definition for {name} in {branch}/{directory}"); return found; }
            }
        }
        throw new NotFound(name, true);
    }
}
