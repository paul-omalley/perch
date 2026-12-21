using System.Globalization;

namespace Perch.Pointer.Core.Teleprompter;

public static class TeleprompterPageText
{
    public const double MaximumMinutes = 600.0;

    public static double? MinutesFrom(string? text)
    {
        var t = (text ?? "").Trim().ToLowerInvariant();
        foreach (var suffix in new[] { "minutes", "minute", "mins", "min" })
        {
            if (t.EndsWith(suffix, StringComparison.Ordinal))
            {
                t = t[..^suffix.Length].Trim();
                break;
            }
        }
        if (t.Length == 0) return null;
        double value;
        if (t.Contains(':'))
        {
            var parts = t.Split(':');
            if (parts.Length != 2 || WholeNumber(parts[0]) is not { } m || WholeNumber(parts[1]) is not { } sec || sec >= 60)
                return null;
            value = m + sec / 60.0;
        }
        else
        {
            var normal = t.Replace(',', '.');
            if (!normal.All(c => c is (>= '0' and <= '9') or '.') || normal.Count(c => c == '.') > 1 || !normal.Any(char.IsDigit))
                return null;
            if (!double.TryParse(normal, NumberStyles.Float, CultureInfo.InvariantCulture, out value))
                return null;
        }
        return double.IsFinite(value) && value > 0 && value <= MaximumMinutes ? value : null;
    }

    private static int? WholeNumber(string s) =>
        s.Length is >= 1 and <= 4 && s.All(c => c is >= '0' and <= '9') && int.TryParse(s, out var v) ? v : null;

    public static (int Wpm, string Note)? Finish(double minutes, int words)
    {
        if (words <= 0) return null;
        var wpm = TeleprompterRun.WpmForFinishingIn(minutes, words);
        var exact = words / minutes;
        var takes = Duration(words / (double)wpm * 60.0);
        if (exact > TeleprompterSettings.MaxWpm + 0.5)
            return (wpm, $"The fastest pace is {wpm} words a minute, so the script takes {takes}.");
        if (exact < TeleprompterSettings.MinWpm - 0.5)
            return (wpm, $"The slowest pace is {wpm} words a minute, so the script takes {takes}.");
        return (wpm, $"That is {wpm} words a minute.");
    }

    public static string Wpm(int wpm) => $"{wpm} words a minute";

    public static string Words(int n)
    {
        var digits = Math.Max(n, 0).ToString(CultureInfo.InvariantCulture);
        var grouped = "";
        for (var i = 0; i < digits.Length; i++)
        {
            if (i > 0 && (digits.Length - i) % 3 == 0) grouped += ",";
            grouped += digits[i];
        }
        return n == 1 ? "1 word" : $"{grouped} words";
    }

    public static string Duration(double seconds)
    {
        if (!double.IsFinite(seconds) || seconds <= 0) return "no time";
        if (seconds < 60) return "under a minute";
        var minutes = (int)Math.Round(seconds / 60.0);
        static string Count(int n, string unit) => $"{n} {unit}{(n == 1 ? "" : "s")}";
        if (minutes < 60) return "about " + Count(minutes, "minute");
        var hours = minutes / 60;
        var rest = minutes % 60;
        return "about " + Count(hours, "hour") + (rest == 0 ? "" : " " + Count(rest, "minute"));
    }

    public static string Summary(int words, int wpm) =>
        words > 0 && wpm > 0 ? $"{Words(words)}, {Duration(words / (double)wpm * 60.0)} at {Wpm(wpm)}" : "Nothing to read";

    private static readonly (string Rule, string Title, string One, string Many)[] Rules =
    {
        ("frontMatter", "Front matter", "the front matter", "the front matter"),
        ("comments", "Comment", "comment", "comments"),
        ("callouts", "Callout", "callout", "callouts"),
        ("codeAndQueries", "Code or query", "code or query block", "code or query blocks"),
        ("wikiLinks", "Embed", "embed", "embeds"),
        ("markdown", "Image or link reference", "image or link reference", "images or link references"),
        ("directions", "Stage direction", "stage direction", "stage directions"),
        ("tagsAndTasks", "Tag, task or footnote", "tag, task or footnote", "tags, tasks or footnotes"),
        ("relatedSections", "Related section", "related or links section", "related or links sections"),
        ("speakerLabels", "Speaker label", "speaker name", "speaker names"),
    };

    public static string RemovedSummary(IReadOnlyList<RemovedItem> items)
    {
        if (items.Count == 0) return "Nothing was removed.";
        var counts = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var item in items) counts[item.Rule] = counts.TryGetValue(item.Rule, out var c) ? c + 1 : 1;
        var parts = new List<string>();
        foreach (var r in Rules)
        {
            if (!counts.Remove(r.Rule, out var n)) continue;
            parts.Add(r.Rule == "frontMatter" ? r.One : $"{n} {(n == 1 ? r.One : r.Many)}");
        }
        var others = counts.Values.Sum();
        if (others > 0) parts.Add($"{others} other item{(others == 1 ? "" : "s")}");
        return "Removed " + List(parts) + ".";
    }

    public static string RuleTitle(string rule) => Rules.FirstOrDefault(r => r.Rule == rule).Title ?? "Other";

    public static string List(IReadOnlyList<string> parts) =>
        parts.Count switch { 0 => "", 1 => parts[0], _ => string.Join(", ", parts.Take(parts.Count - 1)) + " and " + parts[^1] };

    public static string OrList(IReadOnlyList<string> parts) =>
        parts.Count switch { 0 => "(none set)", 1 => parts[0], _ => string.Join(", ", parts.Take(parts.Count - 1)) + " or " + parts[^1] };

    public static string Source(string? path, string home, bool exists)
    {
        if (path == null) return "Pasted text";
        var shown = path;
        if (!string.IsNullOrEmpty(home))
        {
            var homeTrim = home.TrimEnd('\\', '/');
            if (path.StartsWith(homeTrim + "\\", StringComparison.OrdinalIgnoreCase) || path.StartsWith(homeTrim + "/", StringComparison.OrdinalIgnoreCase))
                shown = "~" + path[homeTrim.Length..];
        }
        return exists ? shown : shown + " (the file is missing, so the stored copy is used)";
    }

    public static string Place(double position, int wordCount)
    {
        if (wordCount <= 0) return "Nothing to read";
        if (!double.IsFinite(position) || position <= 0) return "At the top";
        if (position >= wordCount) return "At the end";
        var percent = Math.Clamp((int)Math.Floor(position / wordCount * 100.0), 1, 99);
        return $"Resume at {percent}%";
    }

    public static string RecentNote(DateTimeOffset lastOpened, DateTimeOffset now)
    {
        var elapsed = now - lastOpened;
        if (elapsed < TimeSpan.Zero) elapsed = TimeSpan.Zero;
        var left = ScriptLibrary.RecentsLifetime - elapsed;
        if (left <= TimeSpan.Zero) return "Removed when Perch next starts unless you pin it";
        var days = (int)Math.Ceiling(left.TotalDays);
        return $"Removed in {days} day{(days == 1 ? "" : "s")} unless you pin it";
    }
}

public sealed record ScriptSummary(
    string Id,
    string Title,
    string? SourcePath,
    bool SourceExists,
    bool Pinned,
    bool UseRaw,
    DateTimeOffset LastOpened,
    int RawWordCount)
{
    public static ScriptSummary From(StoredScript s, bool sourceExists) =>
        new(s.Id, s.Title, s.SourcePath, sourceExists, s.Pinned, s.UseRaw, s.LastOpened, ScriptStats.CountWords(s.Raw));
}

public sealed record TeleprompterLibraryGroup(string Id, string Title, IReadOnlyList<ScriptSummary> Scripts);

public static class TeleprompterLibraryGroups
{
    public static List<TeleprompterLibraryGroup> Make(IReadOnlyList<ScriptSummary> scripts)
    {
        var groups = new[]
        {
            new TeleprompterLibraryGroup("pinned", "Pinned", scripts.Where(s => s.Pinned).ToList()),
            new TeleprompterLibraryGroup("files", "From files", scripts.Where(s => !s.Pinned && s.SourcePath != null).ToList()),
            new TeleprompterLibraryGroup("recent", "Pasted (recent)", scripts.Where(s => !s.Pinned && s.SourcePath == null).ToList()),
        };
        return groups.Where(g => g.Scripts.Count > 0).ToList();
    }
}

public static class TeleprompterVoiceStatusText
{
    public abstract record Status
    {
        public sealed record Idle : Status;
        public sealed record Preparing(string Words) : Status;
        public sealed record Listening : Status;
        public sealed record Failed(string Message) : Status;
    }

    public const string NoModel = "Download a speech model to use Voice mode. Nothing is downloaded until you press Download.";
    public const string ChosenMissing = "The chosen model is not downloaded yet. Download it below, or choose one you have.";
    public const string Ready = "Ready. Voice mode listens only while it is playing; the microphone is asked for the first time it starts.";

    public static bool IsNeedsModel(Status status) =>
        status is Status.Failed f && f.Message == VoiceFollowCore.NeedsModelMessage;

    public static (string Text, bool Warning) Line(Status status, IReadOnlySet<string> installed, string chosen)
    {
        if (status is Status.Preparing p) return (p.Words, false);
        if (status is Status.Listening) return ("Listening", false);
        if (status is Status.Failed f && !IsNeedsModel(status)) return (f.Message, true);
        if (installed.Count == 0) return (NoModel, false);
        if (!installed.Contains(chosen)) return (ChosenMissing, false);
        return (Ready, false);
    }
}

public static class TeleprompterModelText
{
    public static string Supporting(WhisperModel model, bool installed, string? installedSize, double? progress)
    {
        if (progress is { } p)
        {
            var pct = (int)Math.Floor(Math.Clamp(double.IsFinite(p) ? p : 0, 0, 1) * 100.0);
            return $"Downloading, {pct}%";
        }
        if (installed) return installedSize != null ? $"Installed, {installedSize} on disk" : "Installed";
        return "Download " + (WhisperModelCatalog.SizeDescription(model.ApproximateMegabytes) ?? "the model");
    }

    public static string Chosen(string setting) =>
        WhisperModelCatalog.IsValid(setting) ? setting : WhisperModelCatalog.RecommendedId;

    public static bool IsRecommended(string id) => id == WhisperModelCatalog.RecommendedId;
}
