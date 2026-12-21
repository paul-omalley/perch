using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>
/// Pure automation helpers for <c>teleprompter.*</c> commands and the <c>teleprompter</c> member of <c>/v2/state</c>.
/// Never repeats script text in error messages.
/// </summary>
public static class TeleprompterAutomation
{
    public const int JumpLimit = 1000;
    public const int TitleLimit = 200;
    public const int TextLimitBytes = ScriptLimits.MaximumTextBytes;

    public abstract record JumpMove
    {
        public sealed record Sentences(int Steps) : JumpMove;
        public sealed record Sections(int Steps) : JumpMove;
    }

    public static int? Wpm(AutomationInvocation inv)
    {
        if (inv.Number("wpm") is not { } n || !double.IsFinite(n)) return null;
        return (int)Math.Clamp(Math.Round(n), TeleprompterSettings.MinWpm, TeleprompterSettings.MaxWpm);
    }

    public static JumpMove? Jump(AutomationInvocation inv)
    {
        var given = new[] { "sentences", "sections" }.Where(inv.Has).ToList();
        if (given.Count != 1) return null;
        if (inv.Number(given[0]) is not { } n || !double.IsFinite(n) || n != Math.Truncate(n)) return null;
        var steps = (int)Math.Clamp(n, -JumpLimit, JumpLimit);
        return given[0] == "sentences" ? new JumpMove.Sentences(steps) : new JumpMove.Sections(steps);
    }

    public static string? FilePath(AutomationInvocation inv)
    {
        var raw = inv.String("file")?.Trim();
        if (string.IsNullOrEmpty(raw)) return null;
        if (raw == "~" || raw.StartsWith("~/", StringComparison.Ordinal) || raw.StartsWith("~\\", StringComparison.Ordinal))
        {
            var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            return raw == "~" ? home : Path.Combine(home, raw[2..]);
        }
        if (raw.StartsWith('/') || raw.StartsWith(@"\\", StringComparison.Ordinal)) return raw;
        if (raw.Length >= 3 && char.IsLetter(raw[0]) && raw[1] == ':' && raw[2] is '\\' or '/') return raw;
        return null;
    }

    public static bool RunsInBackground(AutomationInvocation inv) =>
        inv.Command == "teleprompter.open" || (inv.Command == "teleprompter.load" && inv.Has("file"));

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
                if (Jump(inv) == null) return $"{given[0]} is a whole number (negative to go back).";
                break;
            }
            case "teleprompter.open":
            {
                var id = inv.String("id")?.Trim() ?? "";
                var name = inv.String("name")?.Trim() ?? "";
                if (id.Length == 0 && name.Length == 0) return "teleprompter.open needs the name or the id of a script in the library.";
                break;
            }
            case "teleprompter.load":
            {
                var hasFile = inv.Has("file");
                var hasText = inv.Has("text");
                if (hasFile == hasText) return hasFile ? "Give only one of file or text." : "teleprompter.load needs a file (its full path) or some text.";
                if (hasFile && FilePath(inv) == null) return "file needs the full path of the file, for example ~/Documents/talk.md.";
                if (hasText && string.IsNullOrWhiteSpace(inv.String("text"))) return "text is empty: there is nothing to read.";
                if (hasText && ScriptLimits.Problem(inv.String("text") ?? "") is { } tooLong) return tooLong + ".";
                if (inv.String("title") is { } title && title.Length > TitleLimit) return $"title is at most {TitleLimit} characters.";
                break;
            }
        }
        return null;
    }

    public static (StoredScript? Script, string? Error, string? Code) Match(IReadOnlyList<StoredScript> scripts, string? name, string? id)
    {
        var trimmedId = id?.Trim() ?? "";
        if (trimmedId.Length > 0)
        {
            var found = scripts.FirstOrDefault(s => string.Equals(s.Id, trimmedId, StringComparison.OrdinalIgnoreCase));
            return found != null
                ? (found, null, null)
                : (null, "There is no teleprompter script with that id in the library.", "not-found");
        }
        var wanted = (name ?? "").Trim();
        if (wanted.Length == 0)
            return (null, "Give the name or the id of a script in the library.", "invalid-argument");

        static string Folded(string s)
        {
            var norm = s.Trim().ToLowerInvariant().Normalize(NormalizationForm.FormD);
            var sb = new StringBuilder(norm.Length);
            foreach (var ch in norm)
                if (CharUnicodeInfo.GetUnicodeCategory(ch) != UnicodeCategory.NonSpacingMark) sb.Append(ch);
            return sb.ToString();
        }

        var key = Folded(wanted);
        var exact = scripts.Where(s => Folded(s.Title) == key).ToList();
        if (exact.Count == 1) return (exact[0], null, null);
        var partial = exact.Count == 0 ? scripts.Where(s => Folded(s.Title).Contains(key, StringComparison.Ordinal)).ToList() : exact;
        if (partial.Count == 1) return (partial[0], null, null);
        if (partial.Count == 0)
            return (null, "There is no teleprompter script with that name in the library.", "not-found");
        return (null, $"{partial.Count} teleprompter scripts match that name. Give more of the name, or the script's id.", "ambiguous");
    }

    public static JsonObject StateFeature(bool showing, bool running, TeleprompterMode mode, string? script)
    {
        var o = new JsonObject
        {
            ["showing"] = showing,
            ["running"] = running,
            ["mode"] = mode.Wire(),
        };
        if (script != null) o["script"] = script;
        return o;
    }
}
