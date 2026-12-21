using System.Text;
using System.Text.RegularExpressions;

namespace Perch.Pointer.Core.Teleprompter;

// Teleprompter auto-clean (a port of ScriptCleaner.swift): turns a note (usually Obsidian Markdown) into the blocks that are read aloud. Pure, never throws,
// and never deletes prose it does not recognise: an unterminated fence, an unbalanced [[, a %% with no closing %%, a lone [ pass through as text. Every
// removal is reported with the name of its rule (a CleanerOptions field) so nothing disappears silently.
//
// One line-oriented pass, in this order: front matter, fenced code and query blocks, comments, callouts, then each remaining line (headings and Related
// sections, tasks, tables, lists, speaker labels, inline rules), then paragraph joining. Each paragraph becomes one spoken block.

public static class ScriptCleaner
{
    public static CleanResult Clean(string raw, CleanerOptions options) => new Cleaner(options).Run(raw);
}

internal static class Rx
{
    private static Regex Make(string pattern, RegexOptions o = RegexOptions.None) => new(pattern, o | RegexOptions.CultureInvariant, TimeSpan.FromSeconds(2));

    public static readonly Regex CalloutHeader = Make(@"^\s*>\s*\[!([^\]\s]+)\][+-]?\s*(.*)$");
    public static readonly Regex YamlKey = Make(@"^[\p{L}\p{N}_][^:]{0,60}:(\s.*)?$");
    public static readonly Regex YamlTitle = Make(@"^title\s*:\s*(.*)$", RegexOptions.IgnoreCase);
    public static readonly Regex Heading = Make(@"^(#{1,6})(?:[ \t]+(.*))?$");
    public static readonly Regex HeadingClose = Make(@"\s+#+\s*$");
    public static readonly Regex ThematicBreak = Make(@"^(?:(?:\*\s*){3,}|(?:-\s*){3,}|(?:_\s*){3,})$");
    public static readonly Regex Task = Make(@"^(?:[-*+]|\d{1,3}[.)])\s+\[.\](?:\s|$)");
    public static readonly Regex FootnoteDef = Make(@"^\[\^[^\]\s]+\]:(?:\s|$)");
    public static readonly Regex ReferenceDef = Make(@"^\[[^\]^]+\]:\s+(?:https?://|<)\S+");
    public static readonly Regex ListMarker = Make(@"^(?:[-*+]|\d{1,3}[.)])\s+(.*)$");
    public static readonly Regex BareMarker = Make(@"^(?:[-*+]|\d{1,3}[.)])$");
    public static readonly Regex TableSeparatorCell = Make(@"^:?-+:?$");
    public static readonly Regex SpeakerLabel = Make(@"^(?:[\[(]\d{1,2}(?::\d{2}){1,2}[\])]\s+)?(?:\*\*|__)?(\p{Lu}[\p{L}'’.\-]+(?:\s+\p{Lu}[\p{L}'’.\-]+){0,3})(?:\s*[\[(]\d{1,2}(?::\d{2}){1,2}[\])])?(?::(?:\*\*|__)?|(?:\*\*|__):)(?:\s+(.*))?$");

    public static readonly Regex WikiLink = Make(@"(!?)\[\[([^\[\]\n]*)\]\]");
    public static readonly Regex InlineQuery = Make(@"`\$?=[^`\n]*`");
    public static readonly Regex Image = Make(@"!\[[^\]\n]*\]\([^)\n]*\)");
    public static readonly Regex Link = Make(@"\[([^\[\]\n]+)\]\((?:[^()\s]|\([^()\s]*\))*(?:\s+""[^""\n]*"")?\)");
    public static readonly Regex ReferenceLink = Make(@"\[([^\[\]\n]+)\]\[[^\[\]\n]*\]");
    public static readonly Regex Autolink = Make(@"<(https?://[^>\s]+)>");
    public static readonly Regex LineBreakTag = Make(@"<br\s*/?>", RegexOptions.IgnoreCase);
    public static readonly Regex HtmlTag = Make(@"</?(?:p|div|span|b|i|u|em|strong|a|sup|sub|small|mark|kbd|code|center|font|hr|img|ul|ol|li|h[1-6])(?:\s[^<>\n]*)?/?>", RegexOptions.IgnoreCase);
    public static readonly Regex InlineCode = Make(@"`([^`\n]+)`");
    public static readonly Regex StarEmphasis = Make(@"(\*{1,3})(?=\S)(.+?)(?<=\S)\1");
    public static readonly Regex UnderscoreEmphasis = Make(@"(?<!\w)(_{1,3})(?=\S)(.+?)(?<=\S)\1(?!\w)");
    public static readonly Regex Strike = Make(@"~~(?=\S)(.+?)(?<=\S)~~");
    public static readonly Regex Highlight = Make(@"==(?=\S)(.+?)(?<=\S)==");
    public static readonly Regex Escape = Make(@"\\([\\`*_{}\[\]()#+\-.!|>~=])");
    public static readonly Regex Tag = Make(@"(^|\s)(#[\p{L}\p{N}_/-]*[\p{L}_][\p{L}\p{N}_/-]*)");
    public static readonly Regex FootnoteMarker = Make(@"\[\^[^\]\s]+\]");
    public static readonly Regex Direction = Make(@"(?<![\[!\\])\[([^\[\]\n]{1,80})\](?![\[\(:])");

    /// <summary>A replacement that keeps a match when the function returns null.</summary>
    public static string Transform(this Regex re, string s, Func<Match, string?> replacement) => re.Replace(s, m => replacement(m) ?? m.Value);

    /// <summary>Like NSRegularExpression's template "$1": an unmatched group gives empty text.</summary>
    public static string ReplaceGroup(this Regex re, string s, int group) => re.Replace(s, m => m.Groups[group].Value);
}

internal sealed class Cleaner
{
    private readonly CleanerOptions o;
    private readonly List<RemovedItem> removed = new();
    private readonly List<ScriptBlock> blocks = new();
    private string? title;
    private readonly List<string> paragraph = new();
    private readonly HashSet<string> relatedNames;
    private readonly HashSet<string> scriptTitles;
    private const int ReportLimit = 500;

    public Cleaner(CleanerOptions options)
    {
        o = options.Clamped();
        relatedNames = new HashSet<string>(o.RelatedHeadings.Select(HeadingKey));
        scriptTitles = new HashSet<string>(o.ScriptCalloutTitles.Select(t => t.ToLowerInvariant()));
    }

    public CleanResult Run(string raw)
    {
        var text = raw.Replace("\r\n", "\n").Replace('\r', '\n');
        if (text.StartsWith('\uFEFF')) text = text[1..];
        var lines = text.Split('\n').ToList();
        if (o.FrontMatter && FrontMatterClose(lines) is { } close)
        {
            var body = lines.GetRange(1, close - 1);
            title = YamlTitleOf(body);
            Note("frontMatter", string.Join("\n", body));
            lines.RemoveRange(0, close + 1);
        }
        if (o.CodeAndQueries) lines = RemoveFences(lines);
        if (o.Comments)
        {
            var joined = string.Join("\n", lines);
            joined = StripDelimited(joined, "<!--", "-->");
            joined = StripDelimited(joined, "%%", "%%");
            lines = joined.Split('\n').ToList();
        }
        if (o.Callouts) lines = ProcessCallouts(lines);
        ProcessLines(lines);
        return new CleanResult(title, blocks, removed);
    }

    private void Note(string rule, string text)
    {
        var t = text.Trim();
        if (t.Length == 0) return;
        removed.Add(new RemovedItem(rule, Prefix(t, ReportLimit)));
    }

    /// <summary>The first n characters (text elements, as Swift counts them).</summary>
    private static string Prefix(string s, int n)
    {
        var info = new System.Globalization.StringInfo(s);
        return info.LengthInTextElements <= n ? s : info.SubstringByTextElements(0, n);
    }

    private static string Collapse(string s) => string.Join(" ", ScriptStats.Words(s));
    private static bool HasLetterOrNumber(string s) => s.Any(c => char.IsLetter(c) || char.IsNumber(c));
    private static string TrimH(string s) => s.Trim(' ', '\t');

    private static string HeadingKey(string s)
    {
        var t = s.Trim().ToLowerInvariant();
        while (t.EndsWith(':')) t = t[..^1];
        return TrimH(t);
    }

    private void Flush()
    {
        if (paragraph.Count == 0) return;
        blocks.Add(ScriptBlock.Spoken(string.Join(" ", paragraph)));
        paragraph.Clear();
    }

    private static int? FrontMatterClose(List<string> lines)
    {
        if (lines.Count == 0 || TrimH(lines[0]) != "---") return null;
        for (var i = 1; i < lines.Count; i++)
        {
            var t = TrimH(lines[i]);
            if (t == "---" || t == "...") return i;
            if (!YamlLike(lines[i])) return null;
        }
        return null;
    }

    private static bool YamlLike(string line)
    {
        var t = TrimH(line);
        if (t.Length == 0 || t.StartsWith('#') || t.StartsWith("- ") || t == "-") return true;
        if (line.Length > 0 && (line[0] == ' ' || line[0] == '\t')) return true;
        return Rx.YamlKey.IsMatch(t);
    }

    private static string? YamlTitleOf(List<string> body)
    {
        foreach (var line in body)
        {
            var m = Rx.YamlTitle.Match(line);
            if (!m.Success) continue;
            var v = TrimH(m.Groups[1].Value);
            if (v.Length >= 2 && ((v[0] == '"' && v[^1] == '"') || (v[0] == '\'' && v[^1] == '\''))) v = TrimH(v[1..^1]);
            return v.Length == 0 ? null : v;
        }
        return null;
    }

    private static (char Char, int Length)? FenceOpen(string line)
    {
        var t = TrimH(line);
        if (t.Length == 0 || (t[0] != '`' && t[0] != '~')) return null;
        var c = t[0]; var run = 0;
        while (run < t.Length && t[run] == c) run++;
        if (run < 3) return null;
        if (c == '`' && t[run..].Contains('`')) return null;
        return (c, run);
    }

    private static bool IsFenceClose(string line, char c, int length)
    {
        var t = TrimH(line);
        return t.Length >= length && t.All(x => x == c);
    }

    private List<string> RemoveFences(List<string> lines)
    {
        var output = new List<string>(lines.Count);
        var noCloser = new Dictionary<char, int>();
        var i = 0;
        while (i < lines.Count)
        {
            if (FenceOpen(lines[i]) is not { } f || f.Length >= noCloser.GetValueOrDefault(f.Char, int.MaxValue)) { output.Add(lines[i]); i++; continue; }
            var end = i + 1; var found = false;
            while (end < lines.Count) { if (IsFenceClose(lines[end], f.Char, f.Length)) { found = true; break; } end++; }
            if (found)
            {
                Note("codeAndQueries", string.Join("\n", lines.GetRange(i, end - i + 1)));
                output.Add("");
                i = end + 1;
            }
            else
            {
                noCloser[f.Char] = Math.Min(noCloser.GetValueOrDefault(f.Char, int.MaxValue), f.Length);
                output.Add(lines[i]); i++;
            }
        }
        return output;
    }

    private string StripDelimited(string s, string open, string close)
    {
        if (!s.Contains(open, StringComparison.Ordinal)) return s;
        var output = new StringBuilder(); var pos = 0;
        while (true)
        {
            var oi = s.IndexOf(open, pos, StringComparison.Ordinal);
            if (oi < 0) break;
            var ci = s.IndexOf(close, oi + open.Length, StringComparison.Ordinal);
            if (ci < 0) break;
            output.Append(s, pos, oi - pos);
            Note("comments", s[(oi + open.Length)..ci]);
            pos = ci + close.Length;
        }
        output.Append(s, pos, s.Length - pos);
        return output.ToString();
    }

    private List<string> ProcessCallouts(List<string> lines)
    {
        var output = new List<string>(lines.Count);
        var i = 0;
        while (i < lines.Count)
        {
            Match m;
            if (!lines[i].Contains('>') || !(m = Rx.CalloutHeader.Match(lines[i])).Success) { output.Add(lines[i]); i++; continue; }
            var type = m.Groups[1].Value;
            var customTitle = TrimH(m.Groups[2].Value);
            var end = i + 1;
            while (end < lines.Count && TrimH(lines[end]).StartsWith('>')) end++;
            var body = lines.GetRange(i + 1, end - i - 1).Select(Dequote).ToList();
            var keep = scriptTitles.Contains(type.ToLowerInvariant()) || (customTitle.Length > 0 && scriptTitles.Contains(customTitle.ToLowerInvariant()));
            output.Add("");
            if (keep)
            {
                if (customTitle.Length > 0 && !scriptTitles.Contains(customTitle.ToLowerInvariant())) Note("callouts", customTitle);
                output.AddRange(body);
                output.Add("");
            }
            else
            {
                var head = customTitle.Length == 0 ? $"[!{type}]" : $"[!{type}] {customTitle}";
                Note("callouts", string.Join("\n", new[] { head }.Concat(body)));
            }
            i = end;
        }
        return output;
    }

    private static string Dequote(string line)
    {
        var t = TrimH(line);
        if (t.StartsWith('>')) t = t[1..];
        if (t.StartsWith(' ')) t = t[1..];
        return t;
    }

    private sealed class Speakers
    {
        public HashSet<string> Repeating = new();
        public bool LabelsAloneOnTheirLines;
        public bool IsEmpty => Repeating.Count == 0 && !LabelsAloneOnTheirLines;
        public bool Accepts(string name, string text) => Repeating.Contains(name) || (text.Length == 0 && LabelsAloneOnTheirLines);
    }

    private void ProcessLines(List<string> lines)
    {
        var verbatimEnd = o.FrontMatter ? -1 : (FrontMatterClose(lines) ?? -1);
        (int Level, List<string> Lines)? related = null;
        var speakers = o.SpeakerLabels ? RepeatedSpeakers(lines, verbatimEnd + 1) : new Speakers();
        var reportedSpeakers = new HashSet<string>();
        void CloseRelated() { if (related is { } r) Note("relatedSections", string.Join("\n", r.Lines)); related = null; }

        for (var i = 0; i < lines.Count; i++)
        {
            var original = lines[i];
            var work = TrimH(original);
            if (i <= verbatimEnd)
            {
                if (work.Length == 0) Flush(); else paragraph.Add(Collapse(work));
                if (i == verbatimEnd) Flush();
                continue;
            }
            if (related is { } rel)
            {
                if (HeadingOf(work) is { } hh && hh.Level <= rel.Level) CloseRelated();
                else { rel.Lines.Add(original); continue; }
            }
            if (work.Length == 0) { Flush(); continue; }
            if (o.Markdown)
            {
                while (work.StartsWith('>')) work = TrimH(work[1..]);
                if (work.Length == 0) { Flush(); continue; }
            }
            if (work.StartsWith('#') && HeadingOf(work) is { } h)
            {
                Flush();
                if (o.RelatedSections && relatedNames.Contains(HeadingKey(StripHeadingClose(h.Text)))) { related = (h.Level, new List<string> { work }); continue; }
                if (o.Markdown)
                {
                    var t = Collapse(Inline(StripHeadingClose(h.Text)));
                    if (t.Length > 0) blocks.Add(ScriptBlock.Heading(h.Level, t));
                    continue;
                }
            }
            if (o.Markdown && Rx.ThematicBreak.IsMatch(work)) { Flush(); continue; }
            if (o.Markdown && Rx.BareMarker.IsMatch(work)) { Flush(); continue; }
            if (o.TagsAndTasks && Rx.Task.IsMatch(work)) { Flush(); Note("tagsAndTasks", work); continue; }
            if (o.TagsAndTasks && Rx.FootnoteDef.IsMatch(work)) { Flush(); Note("tagsAndTasks", work); continue; }
            if (o.Markdown && Rx.ReferenceDef.IsMatch(work)) { Flush(); Note("markdown", work); continue; }

            if (o.Markdown && work.StartsWith('|') && work.Count(c => c == '|') >= 2)
            {
                var cells = work.Split('|', StringSplitOptions.RemoveEmptyEntries).Select(TrimH).ToList();
                Flush();
                if (cells.Count > 0 && cells.All(c => c.Length == 0 || Rx.TableSeparatorCell.IsMatch(c))) continue;
                var row = string.Join(", ", cells.Select(c => Collapse(Inline(c))).Where(c => c.Length > 0));
                Add(row, false);
                Flush();
                continue;
            }

            var startsItem = false;
            if (o.Markdown && Rx.ListMarker.Match(work) is { Success: true } lm) { work = lm.Groups[1].Value; startsItem = true; }
            if (!speakers.IsEmpty && SpeakerLabelOf(work) is { } label && speakers.Accepts(label.Name, label.Text))
            {
                if (reportedSpeakers.Add(label.Name)) Note("speakerLabels", label.Name + ":");
                Flush();
                if (label.Text.Length == 0) continue;
                work = label.Text;
                startsItem = true;
            }
            Add(Inline(work), startsItem);
        }
        Flush();
        CloseRelated();
    }

    private static readonly HashSet<string> NotSpeakers = new()
    {
        "note", "notes", "tip", "tips", "warning", "caution", "important", "remember", "example", "examples", "step", "steps", "summary", "todo",
        "reminder", "idea", "question", "answer", "answers", "goal", "goals", "agenda", "action", "actions", "result", "results", "context",
        "background", "objective", "objectives", "script", "say", "hint", "update", "status", "link", "links", "source", "sources", "quote", "definition",
        "time", "topic", "problem", "solution", "pros", "cons", "title", "name", "overview", "description", "details", "outcome", "outcomes",
        "takeaway", "takeaways", "next steps", "action items", "key points", "talking points",
    };

    internal static IReadOnlySet<string> SpeakerStopList => NotSpeakers;

    private static (string Name, string Text)? SpeakerLabelOf(string line)
    {
        if (!line.Contains(':')) return null;
        var m = Rx.SpeakerLabel.Match(line);
        if (!m.Success) return null;
        var name = Collapse(m.Groups[1].Value).Replace('\u2019', '\'');
        if (new System.Globalization.StringInfo(name).LengthInTextElements > 40 || NotSpeakers.Contains(name.ToLowerInvariant())) return null;
        var text = m.Groups[2].Success ? m.Groups[2].Value : "";
        return (name, text);
    }

    private Speakers RepeatedSpeakers(List<string> lines, int start)
    {
        var counts = new Dictionary<string, int>(); var alone = new Dictionary<string, int>();
        for (var i = Math.Max(start, 0); i < lines.Count; i++)
        {
            var line = lines[i];
            if (!line.Contains(':')) continue;
            var work = TrimH(line);
            if (o.Markdown)
            {
                while (work.StartsWith('>')) work = TrimH(work[1..]);
                if (Rx.ListMarker.Match(work) is { Success: true } m) work = m.Groups[1].Value;
            }
            if (SpeakerLabelOf(work) is not { } label) continue;
            counts[label.Name] = counts.GetValueOrDefault(label.Name) + 1;
            if (label.Text.Length == 0) alone[label.Name] = alone.GetValueOrDefault(label.Name) + 1;
        }
        return new Speakers { Repeating = counts.Where(kv => kv.Value >= 2).Select(kv => kv.Key).ToHashSet(), LabelsAloneOnTheirLines = alone.Values.Any(v => v >= 2) };
    }

    private static (int Level, string Text)? HeadingOf(string line)
    {
        if (!line.StartsWith('#')) return null;
        var m = Rx.Heading.Match(line);
        if (!m.Success) return null;
        return (m.Groups[1].Length, m.Groups[2].Success ? m.Groups[2].Value : "");
    }

    private static string StripHeadingClose(string s) => Rx.HeadingClose.Replace(s, "");

    private string Inline(string input)
    {
        var s = input;
        if (o.WikiLinks && s.Contains("[[")) s = WikiLinks(s);
        if (o.CodeAndQueries && s.Contains('`')) s = RemoveAll(Rx.InlineQuery, s, "codeAndQueries");
        if (o.Markdown) s = Markdown(s);
        if (o.TagsAndTasks) s = TagsAndFootnotes(s);
        return s;
    }

    private string RemoveAll(Regex re, string s, string rule) => re.Replace(s, m => { Note(rule, m.Value); return ""; });

    private string WikiLinks(string s) => Rx.WikiLink.Transform(s, m =>
    {
        if (m.Groups[1].Length > 0) { Note("wikiLinks", m.Value); return ""; }
        var inner = m.Groups[2].Value;
        var bar = inner.IndexOf('|');
        if (bar >= 0) return TrimH(inner[(bar + 1)..]);
        var target = inner;
        var cut = target.IndexOfAny(new[] { '#', '^' });
        if (cut >= 0) { var before = target[..cut]; target = before.Length == 0 ? target[(cut + 1)..] : before; }
        var slash = target.LastIndexOf('/');
        if (slash >= 0) target = target[(slash + 1)..];
        return TrimH(target);
    });

    private string Markdown(string input)
    {
        var s = input;
        if (s.Contains("![")) s = RemoveAll(Rx.Image, s, "markdown");
        if (s.Contains('`')) s = Rx.InlineCode.ReplaceGroup(s, 1);
        if (s.Contains("](")) s = Rx.Link.ReplaceGroup(s, 1);
        if (s.Contains("][")) s = Rx.ReferenceLink.ReplaceGroup(s, 1);
        if (s.Contains('<'))
        {
            s = Rx.Autolink.ReplaceGroup(s, 1);
            s = Rx.LineBreakTag.Replace(s, " ");
            s = Rx.HtmlTag.Replace(s, "");
        }
        if (s.Contains('*')) for (var k = 0; k < 2; k++) s = Rx.StarEmphasis.ReplaceGroup(s, 2);
        if (s.Contains('_')) for (var k = 0; k < 2; k++) s = Rx.UnderscoreEmphasis.ReplaceGroup(s, 2);
        if (s.Contains("~~")) s = Rx.Strike.ReplaceGroup(s, 1);
        if (s.Contains("==")) s = Rx.Highlight.ReplaceGroup(s, 1);
        if (s.Contains('\\')) s = Rx.Escape.ReplaceGroup(s, 1);
        return s;
    }

    private string TagsAndFootnotes(string input)
    {
        var s = input;
        if (s.Contains('#')) s = Rx.Tag.Replace(s, m => { Note("tagsAndTasks", m.Groups[2].Value); return m.Groups[1].Value; });
        if (s.Contains("[^")) s = RemoveAll(Rx.FootnoteMarker, s, "tagsAndTasks");
        return s;
    }

    private void Add(string s, bool startsItem)
    {
        if (startsItem) Flush();
        if (!o.Directions || !s.Contains('[')) { Push(s); return; }
        var pos = 0;
        foreach (Match m in Rx.Direction.Matches(s))
        {
            var rawInner = m.Groups[1].Value;
            var inner = Collapse(rawInner);
            if (!IsDirection(inner) || char.IsWhiteSpace(rawInner[0]) || char.IsWhiteSpace(rawInner[^1])) continue;
            PushPiece(s[pos..m.Index]);
            Flush();
            blocks.Add(ScriptBlock.Direction(inner));
            pos = m.Index + m.Length;
        }
        if (pos == 0) Push(s); else PushPiece(s[pos..]);
    }

    private static bool IsDirection(string inner) => inner.Length > 0 && inner[0] != '!' && inner[0] != '^' && HasLetterOrNumber(inner);

    private void Push(string s) { var t = Collapse(s); if (t.Length > 0) paragraph.Add(t); }

    private void PushPiece(string s) { var t = Collapse(s); if (t.Length > 0 && HasLetterOrNumber(t)) paragraph.Add(t); }
}
