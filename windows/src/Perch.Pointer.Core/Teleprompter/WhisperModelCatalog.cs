using System.Globalization;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>One speech model Voice mode offers on Windows: a whisper.cpp model file (run on the device by Whisper.net), downloaded on an explicit click.</summary>
public sealed record WhisperModel(string Id, string DisplayName, int ApproximateMegabytes, string FileName)
{
    /// <summary>Where the file comes from: the whisper.cpp project's public model repository on Hugging Face.</summary>
    public string Url => $"https://huggingface.co/{WhisperModelCatalog.Repository}/resolve/main/{FileName}";
}

/// <summary>
/// The speech models Voice mode offers. The ids are the Mac's (the shared voiceModel setting means the same model on both); the files differ because the Mac
/// runs WhisperKit (Core ML) and Windows runs whisper.cpp. Only these ids are ever turned into paths, so a setting can never point outside the models folder.
/// </summary>
public static class WhisperModelCatalog
{
    public const string Repository = "ggerganov/whisper.cpp";

    public static readonly IReadOnlyList<WhisperModel> Models = new[]
    {
        new WhisperModel("tiny.en", "Tiny (English, fastest)", 78, "ggml-tiny.en.bin"),
        new WhisperModel("base.en", "Base (English, smaller and faster)", 148, "ggml-base.en.bin"),
        new WhisperModel("small.en", "Small (English, recommended)", 488, "ggml-small.en.bin"),
        new WhisperModel("large-v3-turbo", "Large v3 Turbo (largest, may fall behind)", 574, "ggml-large-v3-turbo-q5_0.bin"),
    };

    /// <summary>The default when nothing is chosen. On a PC without a fast GPU, small.en is the most accurate model that keeps up in real time.</summary>
    public const string RecommendedId = "small.en";

    public static WhisperModel? Model(string id) => Models.FirstOrDefault(m => m.Id == id);
    public static bool IsValid(string id) => Model(id) != null;

    /// <summary>The model file's path inside the models folder, or null for an id not in the catalogue.</summary>
    public static string? RelativePath(string id) => Model(id)?.FileName;

    /// <summary>
    /// The model Voice mode runs: a chosen model only when it is installed (never swapped silently); with nothing chosen the recommended one when installed,
    /// else the first installed in catalogue order. Null means a download is needed.
    /// </summary>
    public static string? ModelToRun(string setting, IEnumerable<string> installed)
    {
        var have = new HashSet<string>(installed.Where(IsValid));
        if (IsValid(setting)) return have.Contains(setting) ? setting : null;
        if (have.Contains(RecommendedId)) return RecommendedId;
        return Models.FirstOrDefault(m => have.Contains(m.Id))?.Id;
    }

    /// <summary>"about 147 MB", "about 1.6 GB" or "under 1 MB" (decimal units).</summary>
    public static string? SizeDescription(long bytes)
    {
        if (bytes < 0) return null;
        var mb = bytes / 1_000_000.0;
        if (mb < 1) return "under 1 MB";
        if (mb >= 1000) return string.Format(CultureInfo.InvariantCulture, "about {0:0.0} GB", mb / 1000);
        return $"about {(int)Math.Round(mb, MidpointRounding.AwayFromZero)} MB";
    }

    public static string? SizeDescriptionMegabytes(int megabytes) => SizeDescription((long)megabytes * 1_000_000);
}
