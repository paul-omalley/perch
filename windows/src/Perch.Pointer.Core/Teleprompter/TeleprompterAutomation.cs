using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>A failed match or check: the message (never script text) and the API v2 error code name.</summary>
public sealed record TeleprompterProblem(string Message, string Code, string? Hint = null);

/// <summary>
/// The teleprompter's automation commands, the parts with no system calls (a port of TeleprompterAutomation.swift): reading and checking their arguments,
/// finding a library script by name or id, and the teleprompter member of the state. Replies and problems never repeat script text.
/// </summary>
public static class TeleprompterAutomation
{
    public const int JumpLimit = 1000;
    public const int TitleLimit = 200;
    public const int TextLimitBytes = ScriptLimits.MaximumTextBytes;

    public readonly record struct Jump(bool BySections, int Steps);

    /// <summary>The commands, in the Mac's order.</summary>
    public static readonly IReadOnlyList<string> Commands = new[]
    {
        "teleprompter.show", "teleprompter.hide", "teleprompter.toggle", "teleprompter.play", "teleprompter.pause", "teleprompter.toggle-play",
        "teleprompter.speed", "teleprompter.jump", "teleprompter.open", "teleprompter.load",
    };

    /// <summary>teleprompter.speed's words a minute, held to 60 to 300, or null when wpm is missing or not a number.</summary>
    public static int? Wpm(AutomationInvocation inv)
    {
        if (inv.Number("wpm") is not { } n || !double.IsFinite(n)) return null;
        return (int)Math.Min(Math.Max(Math.Round(n, MidpointRounding.AwayFromZero), TeleprompterSettings.MinWpm), TeleprompterSettings.MaxWpm);
    }

    /// <summary>teleprompter.jump's move, held to JumpLimit either way, or null unless exactly one of sentences and sections is a whole number.</summary>
    public static Jump? JumpOf(AutomationInvocation inv)
    {
        var given = new[] { "sentences", "sections" }.Where(inv.Has).ToList();
        if (given.Count != 1 || inv.Number(given[0]) is not { } n || !double.IsFinite(n) || n != Math.Round(n)) return null;
        var steps = (int)Math.Min(Math.Max(n, -JumpLimit), JumpLimit);
        return new Jump(given[0] == "sections", steps);
    }

    /// <summary>teleprompter.load's file as a full path (a leading ~ is the home folder), or null when it is not one.</summary>
    public static string? FilePath(AutomationInvocation inv, string? home = null)
    {
        var raw = inv.String("file")?.Trim();
        if (string.IsNullOrEmpty(raw)) return null;
        home ??= Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (raw == "~") return home;
        if (raw.StartsWith("~/") || raw.StartsWith("~\\")) return Path.Combine(home, raw[2..]);
        return Path.IsPathFullyQualified(raw) ? raw : null;
    }

    /// <summary>Commands whose work is done off the UI thread (reading the library or a file): the app replies when it is done.</summary>
    public static bool RunsInBackground(AutomationInvocation inv) => inv.Command == "teleprompter.open" || (inv.Command == "teleprompter.load" && inv.Has("file"));

    /// <summary>Why a teleprompter command cannot run, or null. Only the argument names are ever quoted.</summary>
    public static string? Problem(AutomationInvocation inv)
    {
        switch (inv.Command)
        {
            case "teleprompter.speed":
                if (!inv.Has("wpm")) return "teleprompter.speed needs wpm, the words a minute (60 to 300).";
                if (Wpm(inv) == null) return "wpm is a number of words a minute (60 to 300).";
                break;
            case "teleprompter.jump":
            {
                var given = new[] { "sentences", "sections" }.Where(inv.Has).ToList();
                if (given.Count == 0) return "teleprompter.jump needs sentences or sections (a whole number, negative to go back).";
                if (given.Count > 1) return "Give only one of sentences or sections.";
                if (JumpOf(inv) == null) return $"{given[0]} is a whole number (negative to go back).";
                break;
            }
            case "teleprompter.open":
                if (string.IsNullOrWhiteSpace(inv.String("id")) && string.IsNullOrWhiteSpace(inv.String("name"))) return "teleprompter.open needs the name or the id of a script in the library.";
                break;
            case "teleprompter.load":
            {
                bool hasFile = inv.Has("file"), hasText = inv.Has("text");
                if (hasFile == hasText) return hasFile ? "Give only one of file or text." : "teleprompter.load needs a file (its full path) or some text.";
                if (hasFile && FilePath(inv) == null) return "file needs the full path of the file, for example ~/Documents/talk.md.";
                if (hasText && string.IsNullOrWhiteSpace(inv.String("text"))) return "text is empty: there is nothing to read.";
                if (hasText && ScriptLimits.Problem(inv.String("text") ?? "") is { } tooLong) return tooLong + ".";
                if (inv.String("title") is { } title && new StringInfo(title).LengthInTextElements > TitleLimit) return $"title is at most {TitleLimit} characters.";
                break;
            }
        }
        return null;
    }

    private static string Folded(string s)
    {
        var d = s.Trim().Normalize(NormalizationForm.FormD);
        var sb = new StringBuilder();
        foreach (var c in d) if (CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark) sb.Append(c);
        return sb.ToString().Normalize(NormalizationForm.FormC).ToLowerInvariant();
    }

    /// <summary>
    /// The library script a teleprompter.open means: the one with that id; else the one with that name (any case or accent); else the one name that
    /// contains it. Messages say what went wrong without listing the library.
    /// </summary>
    public static (StoredScript? Script, TeleprompterProblem? Problem) Match(IReadOnlyList<StoredScript> scripts, string? name, string? id)
    {
        var wantedId = id?.Trim();
        if (!string.IsNullOrEmpty(wantedId))
        {
            var s = scripts.FirstOrDefault(x => string.Equals(x.Id, wantedId, StringComparison.OrdinalIgnoreCase));
            return s != null ? (s, null) : (null, new TeleprompterProblem("There is no teleprompter script with that id in the library.", "not-found"));
        }
        var wanted = (name ?? "").Trim();
        if (wanted.Length == 0) return (null, new TeleprompterProblem("Give the name or the id of a script in the library.", "invalid-argument"));
        var key = Folded(wanted);
        var exact = scripts.Where(x => Folded(x.Title) == key).ToList();
        if (exact.Count == 1) return (exact[0], null);
        var partial = exact.Count == 0 ? scripts.Where(x => Folded(x.Title).Contains(key, StringComparison.Ordinal)).ToList() : exact;
        if (partial.Count == 1) return (partial[0], null);
        if (partial.Count == 0) return (null, new TeleprompterProblem("There is no teleprompter script with that name in the library.", "not-found", "The library is on the Teleprompter page in Perch's settings."));
        return (null, new TeleprompterProblem($"{partial.Count} teleprompter scripts match that name. Give more of the name, or the script's id.", "ambiguous"));
    }

    /// <summary>The teleprompter member of the state: whether the window shows, whether it runs, the mode and the open script's title (never its text).</summary>
    public static JsonObject StateFeature(bool showing, bool running, TeleprompterMode mode, string? script)
    {
        var o = new JsonObject { ["showing"] = showing, ["running"] = running, ["mode"] = mode.ToString().ToLowerInvariant() };
        if (script != null) o["script"] = script;
        return o;
    }
}
