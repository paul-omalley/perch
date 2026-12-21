namespace Perch.Pointer.Core.Teleprompter;

/// <summary>One downloadable Whisper speech model from the public <c>ggerganov/whisper.cpp</c> GGML repository.</summary>
public sealed record WhisperModel(
    string Id,
    string DisplayName,
    int ApproximateMegabytes,
    string FileName)
{
    public string DownloadUrl => $"https://huggingface.co/{WhisperModelCatalog.Repository}/resolve/main/{FileName}";
}

/// <summary>
/// Catalogue of speech models Voice mode offers on Windows (whisper.cpp GGML models loaded via Whisper.net).
/// Keeps the exact four model IDs used on macOS so synced <c>teleprompter.voiceModel</c> values match across platforms.
/// </summary>
public static class WhisperModelCatalog
{
    public const string Repository = "ggerganov/whisper.cpp";
    public const string RecommendedId = "small.en";

    public static readonly IReadOnlyList<WhisperModel> Models = new[]
    {
        new WhisperModel("tiny.en", "Tiny (English, fastest)", 78, "ggml-tiny.en.bin"),
        new WhisperModel("base.en", "Base (English, smaller and faster)", 148, "ggml-base.en.bin"),
        new WhisperModel("small.en", "Small (English, recommended)", 488, "ggml-small.en.bin"),
        new WhisperModel("large-v3-turbo", "Large v3 Turbo (largest, may fall behind)", 1625, "ggml-large-v3-turbo.bin"),
    };

    public static WhisperModel? Model(string? id) =>
        id == null ? null : Models.FirstOrDefault(m => string.Equals(m.Id, id, StringComparison.Ordinal));

    public static bool IsValid(string? id) => Model(id) != null;

    public static string? ModelFileName(string? id) => Model(id)?.FileName;

    public static string? ModelToRun(string setting, IEnumerable<string> installed)
    {
        var have = installed.Where(IsValid).ToHashSet(StringComparer.Ordinal);
        if (IsValid(setting)) return have.Contains(setting) ? setting : null;
        if (have.Contains(RecommendedId)) return RecommendedId;
        return Models.FirstOrDefault(m => have.Contains(m.Id))?.Id;
    }

    public static string? SizeDescription(long bytes)
    {
        if (bytes < 0) return null;
        var mb = bytes / 1_000_000.0;
        if (mb < 1) return "under 1 MB";
        if (mb >= 1000) return FormattableString.Invariant($"about {mb / 1000.0:0.0} GB");
        return $"about {(int)Math.Round(mb)} MB";
    }

    public static string? SizeDescription(int megabytes) => SizeDescription((long)megabytes * 1_000_000L);
}
