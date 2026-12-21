using System.Globalization;

namespace Perch.Pointer.Core.Teleprompter;

// The words and choices the Teleprompter page builds from plain values (a port of TeleprompterPageModel.swift): the "finish in N minutes" field, pace and
// time words, the library's groups and each script's menu, the "what was removed" summary, and the speech model rows. Australian English, no dashes.

public static class TeleprompterModes
{
    public static string Title(TeleprompterMode m) => m switch { TeleprompterMode.Pace => "Pace", TeleprompterMode.Voice => "Voice", _ => "Manual" };
}

public static class TeleprompterPageText
{
    public const double MaximumMinutes = 600;

    /// <summary>Reads the "finish in" field: "5", "4.5", "4,5" or "4:30", with an optional "min" or "minutes". Null otherwise, for zero and over ten hours.</summary>
    public static double? Minutes(string text)
    {
        var t = text.Trim().ToLowerInvariant();
        foreach (var suffix in new[] { "minutes", "minute", "mins", "min" })
            if (t.EndsWith(suffix, StringComparison.Ordinal)) { t = t[..^suffix.Length].Trim(' ', '\t'); break; }
        if (t.Length == 0) return null;
        double value;
        if (t.Contains(':'))
        {
            var parts = t.Split(':');
            if (parts.Length != 2 || WholeNumber(parts[0]) is not { } m || WholeNumber(parts[1]) is not { } sec || sec >= 60) return null;
            value = m + sec / 60.0;
        }
        else
        {
            var normal = t.Replace(',', '.');
            if (!normal.All(c => char.IsAsciiDigit(c) || c == '.') || normal.Count(c => c == '.') > 1 || !normal.Any(char.IsAsciiDigit)
                || !double.TryParse(normal, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var x)) return null;
            value = x;
        }
        if (!double.IsFinite(value) || value <= 0 || value > MaximumMinutes) return null;
        return value;
    }

    private static int? WholeNumber(string s) => s.Length is > 0 and <= 4 && s.All(char.IsAsciiDigit) ? int.Parse(s, CultureInfo.InvariantCulture) : null;

    /// <summary>The pace that finishes words in minutes, and a sentence about it (held at the limit, saying how long it then takes). Null with nothing to read.</summary>
    public static (int Wpm, string Note)? Finish(double minutes, int words)
    {
        if (words <= 0) return null;
        var wpm = TeleprompterRun.WpmForFinishingIn(minutes, words);
        var exact = words / minutes;
        var takes = Duration((double)words / wpm * 60);
        if (exact > TeleprompterSettings.MaxWpm + 0.5) return (wpm, $"The fastest pace is {wpm} words a minute, so the script takes {takes}.");
        if (exact < TeleprompterSettings.MinWpm - 0.5) return (wpm, $"The slowest pace is {wpm} words a minute, so the script takes {takes}.");
        return (wpm, $"That is {wpm} words a minute.");
    }

    public static string Wpm(int wpm) => $"{wpm} words a minute";

    /// <summary>"1 word", "1,240 words" (thousands grouped with commas whatever the region).</summary>
    public static string Words(int n) => n == 1 ? "1 word" : Math.Max(n, 0).ToString("#,0", CultureInfo.InvariantCulture) + " words";

    /// <summary>"under a minute", "about 8 minutes", "about 1 hour 5 minutes"; "no time" for nothing.</summary>
    public static string Duration(double seconds)
    {
        if (!double.IsFinite(seconds) || seconds <= 0) return "no time";
        if (seconds < 60) return "under a minute";
        var minutes = (int)Math.Round(seconds / 60, MidpointRounding.AwayFromZero);
        static string Count(int n, string unit) => $"{n} {unit}{(n == 1 ? "" : "s")}";
        if (minutes < 60) return "about " + Count(minutes, "minute");
        int hours = minutes / 60, rest = minutes % 60;
        return "about " + Count(hours, "hour") + (rest == 0 ? "" : " " + Count(rest, "minute"));
    }

    public static string Summary(int words, int wpm) => words <= 0 || wpm <= 0 ? "Nothing to read" : $"{Words(words)}, {Duration((double)words / wpm * 60)} at {Wpm(wpm)}";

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

    /// <summary>"Removed the front matter, 3 comments and 1 callout." or "Nothing was removed."</summary>
    public static string RemovedSummary(IReadOnlyList<RemovedItem> items)
    {
        if (items.Count == 0) return "Nothing was removed.";
        var counts = items.GroupBy(i => i.Rule).ToDictionary(g => g.Key, g => g.Count());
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

    internal static string List(IReadOnlyList<string> parts) => parts.Count <= 1 ? parts.FirstOrDefault() ?? "" : string.Join(", ", parts.Take(parts.Count - 1)) + " and " + parts[^1];

    public static string OrList(IReadOnlyList<string> parts) => parts.Count <= 1 ? parts.FirstOrDefault() ?? "(none set)" : string.Join(", ", parts.Take(parts.Count - 1)) + " or " + parts[^1];

    /// <summary>Where a script came from: "Pasted text", or its file's path with the home folder as "~", saying so when the file has gone.</summary>
    public static string Source(string? path, string home, bool exists)
    {
        if (path == null) return "Pasted text";
        var shown = path;
        var homeSlash = home.EndsWith('\\') || home.EndsWith('/') ? home : home + Path.DirectorySeparatorChar;
        if (home.Length > 0 && path.StartsWith(homeSlash, StringComparison.OrdinalIgnoreCase)) shown = "~" + Path.DirectorySeparatorChar + path[homeSlash.Length..];
        return exists ? shown : shown + " (the file is missing, so the stored copy is used)";
    }

    /// <summary>"At the top", "Resume at 42%", "At the end" or "Nothing to read".</summary>
    public static string Place(double position, int wordCount)
    {
        if (wordCount <= 0) return "Nothing to read";
        if (!double.IsFinite(position) || position <= 0) return "At the top";
        if (position >= wordCount) return "At the end";
        var percent = Math.Min(Math.Max((int)Math.Floor(position / wordCount * 100), 1), 99);
        return $"Resume at {percent}%";
    }

    /// <summary>When an unpinned pasted script is pruned (30 days after it was last opened, checked as Perch starts).</summary>
    public static string RecentNote(DateTimeOffset lastOpened, DateTimeOffset now)
    {
        var left = ScriptLibrary.RecentsLifetime - TimeSpan.FromTicks(Math.Max((now - lastOpened).Ticks, 0));
        if (left <= TimeSpan.Zero) return "Removed when Perch next starts unless you pin it";
        var days = (int)Math.Ceiling(left.TotalDays);
        return $"Removed in {days} day{(days == 1 ? "" : "s")} unless you pin it";
    }
}

/// <summary>What the library list shows about one script, without its text.</summary>
public sealed record ScriptSummary(string Id, string Title, string? SourcePath, bool SourceExists, bool Pinned, bool UseRaw, DateTimeOffset LastOpened, int RawWordCount)
{
    public static ScriptSummary Of(StoredScript s, bool sourceExists) =>
        new(s.Id, s.Title, s.SourcePath, sourceExists, s.Pinned, s.UseRaw, s.LastOpened, ScriptStats.Words(s.Raw).Length);
}

public sealed record TeleprompterLibraryGroup(string Id, string Title, IReadOnlyList<ScriptSummary> Scripts);

public static class TeleprompterLibraryGroups
{
    /// <summary>Pinned first, then from files, then pasted ones (the recents that are pruned), each in the library's order. Empty groups left out.</summary>
    public static List<TeleprompterLibraryGroup> Make(IReadOnlyList<ScriptSummary> scripts) => new[]
    {
        new TeleprompterLibraryGroup("pinned", "Pinned", scripts.Where(s => s.Pinned).ToList()),
        new TeleprompterLibraryGroup("files", "From files", scripts.Where(s => !s.Pinned && s.SourcePath != null).ToList()),
        new TeleprompterLibraryGroup("recent", "Pasted (recent)", scripts.Where(s => !s.Pinned && s.SourcePath == null).ToList()),
    }.Where(g => g.Scripts.Count > 0).ToList();
}

/// <summary>A library script's More menu (null id is a divider).</summary>
public static class TeleprompterScriptMenu
{
    public sealed record Entry(string? Id, string Title, bool Destructive = false);

    public static List<Entry> Entries(ScriptSummary s)
    {
        var output = new List<Entry> { new("rename", "Rename"), new("pin", s.Pinned ? "Unpin" : "Pin") };
        if (s.SourcePath != null) { output.Add(new("reload", "Reload from file")); output.Add(new("reveal", "Show the file in File Explorer")); }
        output.Add(new(null, ""));
        output.Add(new("delete", "Delete", true));
        return output;
    }
}

/// <summary>The Voice section's status line. "Download a speech model first" is a prompt, not a fault: it gives way once a model is installed.</summary>
public static class TeleprompterVoiceStatusText
{
    public enum StatusKind { Idle, Preparing, Listening, Failed }
    public readonly record struct Status(StatusKind Kind, string Text = "");

    public const string NoModel = "Download a speech model to use Voice mode. Nothing is downloaded until you press Download.";
    public const string ChosenMissing = "The chosen model is not downloaded yet. Download it below, or choose one you have.";
    public const string Ready = "Ready. Voice mode listens only while it is playing, and the microphone is used only then.";

    public static bool IsNeedsModel(Status s) => s.Kind == StatusKind.Failed && s.Text == VoiceFollowCore.NeedsModelMessage;

    public static (string Text, bool Warning) Line(Status status, IReadOnlySet<string> installed, string chosen)
    {
        switch (status.Kind)
        {
            case StatusKind.Preparing: return (status.Text, false);
            case StatusKind.Listening: return ("Listening", false);
            case StatusKind.Failed when !IsNeedsModel(status): return (status.Text, true);
        }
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
            var percent = (int)Math.Floor(Math.Min(Math.Max(double.IsFinite(p) ? p : 0, 0), 1) * 100);
            return $"Downloading, {percent}%";
        }
        if (installed) return installedSize != null ? $"Installed, {installedSize} on disk" : "Installed";
        return "Download " + (WhisperModelCatalog.SizeDescriptionMegabytes(model.ApproximateMegabytes) ?? "the model");
    }

    public static string Chosen(string setting) => WhisperModelCatalog.IsValid(setting) ? setting : WhisperModelCatalog.RecommendedId;
    public static bool IsRecommended(string id) => id == WhisperModelCatalog.RecommendedId;
}
