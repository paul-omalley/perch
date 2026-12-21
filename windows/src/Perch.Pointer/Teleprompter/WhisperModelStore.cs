using System.Net.Http;
using Perch.Platform;
using Perch.Pointer.Core.Teleprompter;

namespace Perch.Pointer.Teleprompter;

/// <summary>
/// Manages local GGML Whisper model files downloaded on demand from <c>ggerganov/whisper.cpp</c>.
/// Atomic <c>.part</c> to <c>.bin</c> rename ensures interrupted downloads never count as installed.
/// </summary>
internal sealed class WhisperModelStore
{
    private static readonly HttpClient Http = new() { Timeout = Timeout.InfiniteTimeSpan };

    private readonly object gate = new();
    private readonly HashSet<string> downloading = new(StringComparer.Ordinal);
    private List<string>? cachedInstalled;

    public string DirectoryPath { get; }

    public WhisperModelStore(string directoryPath)
    {
        DirectoryPath = directoryPath;
    }

    public IReadOnlyList<string> Installed
    {
        get
        {
            lock (gate)
            {
                if (cachedInstalled != null) return cachedInstalled;
            }
            var found = WhisperModelCatalog.Models.Select(m => m.Id).Where(IsInstalled).ToList();
            lock (gate) { cachedInstalled = found; }
            return found;
        }
    }

    public void Warm() => Task.Run(() => _ = Installed);

    private void ForgetInstalled()
    {
        lock (gate) { cachedInstalled = null; }
    }

    public bool IsInstalled(string modelId)
    {
        var path = ModelPathUnchecked(modelId);
        return path != null && File.Exists(path) && new FileInfo(path).Length > 0;
    }

    public string? PathFor(string modelId) => Installed.Contains(modelId, StringComparer.Ordinal) ? ModelPathUnchecked(modelId) : null;

    public bool IsDownloading(string modelId)
    {
        lock (gate) { return downloading.Contains(modelId); }
    }

    public string? SizeDescription(string modelId)
    {
        var model = WhisperModelCatalog.Model(modelId);
        if (model == null) return null;
        var path = PathFor(modelId);
        if (path == null) return WhisperModelCatalog.SizeDescription(model.ApproximateMegabytes);
        try { return WhisperModelCatalog.SizeDescription(new FileInfo(path).Length); }
        catch { return WhisperModelCatalog.SizeDescription(model.ApproximateMegabytes); }
    }

    public async Task DownloadAsync(string modelId, Action<double> progress, CancellationToken cancellationToken = default)
    {
        var model = WhisperModelCatalog.Model(modelId)
            ?? throw new InvalidOperationException("That speech model is not one Perch offers.");
        var target = ModelPathUnchecked(modelId)!;
        lock (gate)
        {
            if (!downloading.Add(modelId))
                throw new InvalidOperationException("That speech model is already downloading.");
        }

        var temp = target + ".part";
        try
        {
            Directory.CreateDirectory(DirectoryPath);
            if (File.Exists(temp)) File.Delete(temp);

            using var response = await Http.GetAsync(model.DownloadUrl, HttpCompletionOption.ResponseHeadersRead, cancellationToken).ConfigureAwait(false);
            response.EnsureSuccessStatusCode();
            var total = response.Content.Headers.ContentLength ?? (long)model.ApproximateMegabytes * 1_000_000L;

            await using (var remote = await response.Content.ReadAsStreamAsync(cancellationToken).ConfigureAwait(false))
            await using (var local = new FileStream(temp, FileMode.Create, FileAccess.Write, FileShare.None, 81920, useAsync: true))
            {
                var buffer = new byte[81920];
                long read = 0;
                int n;
                while ((n = await remote.ReadAsync(buffer, cancellationToken).ConfigureAwait(false)) > 0)
                {
                    await local.WriteAsync(buffer.AsMemory(0, n), cancellationToken).ConfigureAwait(false);
                    read += n;
                    if (total > 0) progress(Math.Clamp((double)read / total * 0.99, 0, 0.99));
                }
            }

            File.Move(temp, target, overwrite: true);
            ForgetInstalled();
            progress(1.0);
        }
        catch (OperationCanceledException)
        {
            TryDelete(temp);
            throw;
        }
        catch (Exception e)
        {
            TryDelete(temp);
            Log.Warn("teleprompter: speech model download failed: " + e.GetType().Name);
            throw new InvalidOperationException("The speech model could not be downloaded. Check your connection and try again.", e);
        }
        finally
        {
            lock (gate) { downloading.Remove(modelId); }
            ForgetInstalled();
        }
    }

    public void Remove(string modelId)
    {
        if (IsDownloading(modelId)) return;
        var path = ModelPathUnchecked(modelId);
        if (path == null) return;
        TryDelete(path);
        TryDelete(path + ".part");
        ForgetInstalled();
    }

    private string? ModelPathUnchecked(string modelId)
    {
        var file = WhisperModelCatalog.ModelFileName(modelId);
        return file == null ? null : Path.Combine(DirectoryPath, file);
    }

    private static void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); } catch { }
    }
}
