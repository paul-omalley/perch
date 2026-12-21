using System.Text;
using System.Text.RegularExpressions;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>
/// Teleprompter auto-clean: turns a note (usually Markdown or Obsidian) into speakable blocks.
/// Pure, never throws, and reports every removal rule.
/// </summary>
public static class ScriptCleaner
{
    public static CleanResult Clean(string raw, CleanerOptions options) => new Cleaner(options).Run(raw ?? "");

    private static class Rx
    {
        public static readonly Regex CalloutHeader = new(@"^\s*>\s*\[!([^\]\s]+)\][+-]?\s*(.*)$", RegexOptions.Compiled);
        public static readonly Regex YamlKey = new(@"^[\p{L}\p{N}_][^:]{0,60}:(\s.*)?$", RegexOptions.Compiled);
        public static readonly Regex YamlTitle = new(@"^title\s*:\s*(.*)$", RegexOptions.Compiled | RegexOptions.IgnoreCase);
        public static readonly Regex Heading = new(@"^(#{1,6})(?:[ \t]+(.*))?$", RegexOptions.Compiled);
        public static readonly Regex HeadingClose = new(@"\s+#+\s*$", RegexOptions.Compiled);
        public static readonly Regex ThematicBreak = new(@"^(?:(?:\*\s*){3,}|(?:-\s*){3,}|(?:_\s*){3,})$", RegexOptions.Compiled);
        public static readonly Regex TaskItem = new(@"^(?:[-*+]|\d{1,3}[.)])\s+\[.\](?:\s|$)", RegexOptions.Compiled);
        public static readonly Regex FootnoteDef = new(@"^\[\^[^\]\s]+\]:(?:\s|$)", RegexOptions.Compiled);
        public static readonly Regex ReferenceDef = new(@"^\[[^\]^]+\]:\s+(?:https?://|<)\S+", RegexOptions.Compiled);
        public static readonly Regex ListMarker = new(@"^(?:[-*+]|\d{1,3}[.)])\s+(.*)$", RegexOptions.Compiled);
        public static readonly Regex BareMarker = new(@"^(?:[-*+]|\d{1,3}[.)])$", RegexOptions.Compiled);
        public static readonly Regex TableSeparatorCell = new(@"^:?-+:?$", RegexOptions.Compiled);
        public static readonly Regex SpeakerLabel = new(
            @"^(?:[\[(]\d{1,2}(?::\d{2}){1,2}[\])]\s+)?(?:\*\*|__)?(\p{Lu}[\p{L}'’.\-]+(?:\s+\p{Lu}[\p{L}'’.\-]+){0,3})(?:\s*[\[(]\d{1,2}(?::\d{2}){1,2}[\])])?(?::(?:\*\*|__)?|(?:\*\*|__):)(?:\s+(.*))?$",
            RegexOptions.Compiled);

        public static readonly Regex WikiLink = new(@"(!?)\[\[([^\[\]\n]*)\]\]", RegexOptions.Compiled);
        public static readonly Regex InlineQuery = new(@"`\$?=[^`\n]*`", RegexOptions.Compiled);
        public static readonly Regex Image = new(@"!\[[^\]\n]*\]\([^)\n]*\)", RegexOptions.Compiled);
        public static readonly Regex Link = new(@"\[([^\[\]\n]+)\]\((?:[^()\s]|\([^()\s]*\))*(?:\s+""[^""\n]*"")?\)", RegexOptions.Compiled);
        public static readonly Regex ReferenceLink = new(@"\[([^\[\]\n]+)\]\[[^\[\]\n]*\]", RegexOptions.Compiled);
        public static readonly Regex Autolink = new(@"<(https?://[^>\s]+)>", RegexOptions.Compiled);
        public static readonly Regex LineBreakTag = new(@"<br\s*/?>", RegexOptions.Compiled | RegexOptions.IgnoreCase);
        public static readonly Regex HtmlTag = new(@"</?(?:p|div|span|b|i|u|em|strong|a|sup|sub|small|mark|kbd|code|center|font|hr|img|ul|ol|li|h[1-6])(?:\s[^<>\n]*)?/?>", RegexOptions.Compiled | RegexOptions.IgnoreCase);
        public static readonly Regex InlineCode = new(@"`([^`\n]+)`", RegexOptions.Compiled);
        public static readonly Regex StarEmphasis = new(@"(\*{1,3})(?=\S)(.+?)(?<=\S)\1", RegexOptions.Compiled);
        public static readonly Regex UnderscoreEmphasis = new(@"(?<!\w)(_{1,3})(?=\S)(.+?)(?<=\S)\1(?!\w)", RegexOptions.Compiled);
        public static readonly Regex Strike = new(@"~~(?=\S)(.+?)(?<=\S)~~", RegexOptions.Compiled);
        public static readonly Regex Highlight = new(@"==(?=\S)(.+?)(?<=\S)==", RegexOptions.Compiled);
        public static readonly Regex Escape = new(@"\\([\\`*_{}\[\]()#+\-.!|>~=])", RegexOptions.Compiled);
        public static readonly Regex Tag = new(@"(^|\s)(#[\p{L}\p{N}_/-]*[\p{L}_][\p{L}\p{N}_/-]*)", RegexOptions.Compiled);
        public static readonly Regex FootnoteMarker = new(@"\[\^[^\]\s]+\]", RegexOptions.Compiled);
        public static readonly Regex Direction = new(@"(?<![\[!\\])\[([^\[\]\n]{1,80})\](?![\[\(:])", RegexOptions.Compiled);
    }

    private sealed class Cleaner
    {
        private const int ReportLimit = 500;
        private readonly CleanerOptions o;
        private readonly List<RemovedItem> removed = new();
        private readonly List<ScriptBlock> blocks = new();
        private readonly List<string> paragraph = new();
        private readonly HashSet<string> relatedNames;
        private readonly HashSet<string> scriptTitles;
        private string? title;

        private static readonly HashSet<string> NotSpeakers = new(StringComparer.Ordinal)
        {
            "note", "notes", "tip", "tips", "warning", "caution", "important", "remember", "example", "examples", "step", "steps", "summary", "todo",
            "reminder", "idea", "question", "answer", "answers", "goal", "goals", "agenda", "action", "actions", "result", "results", "context",
            "background", "objective", "objectives", "script", "say", "hint", "update", "status", "link", "links", "source", "sources", "quote", "definition",
            "time", "topic", "problem", "solution", "pros", "cons", "title", "name", "overview", "description", "details", "outcome", "outcomes",
            "takeaway", "takeaways", "next steps", "action items", "key points", "talking points",
        };

        public Cleaner(CleanerOptions options)
        {
            o = options.Clamped();
            relatedNames = o.RelatedHeadings.Select(HeadingKey).ToHashSet(StringComparer.Ordinal);
            scriptTitles = o.ScriptCalloutTitles.Select(t => t.ToLowerInvariant()).ToHashSet(StringComparer.Ordinal);
        }

        public CleanResult Run(string raw)
        {
            var text = raw.Replace("\r\n", "\n", StringComparison.Ordinal).Replace('\r', '\n');
            if (text.StartsWith('\uFEFF')) text = text[1..];
            var lines = text.Split('\n').ToList();

            if (o.FrontMatter && FrontMatterClose(lines) is { } close)
            {
                var body = lines.GetRange(1, close - 1);
                title = ExtractYamlTitle(body);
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
            removed.Add(new RemovedItem(rule, t.Length > ReportLimit ? t[..ReportLimit] : t));
        }

        private static string Collapse(string s) => string.Join(" ", ScriptStats.SplitWords(s));
        private static bool HasLetterOrNumber(string s) => s.Any(char.IsLetterOrDigit);
        private static string HeadingKey(string s) => s.Trim().ToLowerInvariant().TrimEnd(':').Trim();

        private void Flush()
        {
            if (paragraph.Count == 0) return;
            blocks.Add(new ScriptBlock.Spoken(string.Join(" ", paragraph)));
            paragraph.Clear();
        }

        private static int? FrontMatterClose(List<string> lines)
        {
            if (lines.Count == 0 || lines[0].Trim() != "---") return null;
            for (var i = 1; i < lines.Count; i++)
            {
                var t = lines[i].Trim();
                if (t is "---" or "...") return i;
                if (!YamlLike(lines[i])) return null;
            }
            return null;
        }

        private static bool YamlLike(string line)
        {
            var t = line.Trim();
            if (t.Length == 0 || t.StartsWith('#') || t.StartsWith("- ", StringComparison.Ordinal) || t == "-") return true;
            if (line.Length > 0 && (line[0] == ' ' || line[0] == '\t')) return true;
            return Rx.YamlKey.IsMatch(t);
        }

        private static string? ExtractYamlTitle(List<string> body)
        {
            foreach (var line in body)
            {
                var m = Rx.YamlTitle.Match(line);
                if (!m.Success) continue;
                var v = m.Groups[1].Value.Trim();
                if (v.Length >= 2 && ((v[0] == '"' && v[^1] == '"') || (v[0] == '\'' && v[^1] == '\'')))
                    v = v[1..^1].Trim();
                return v.Length == 0 ? null : v;
            }
            return null;
        }

        private static (char Ch, int Len)? FenceOpen(string line)
        {
            var t = line.Trim();
            if (t.Length < 3 || (t[0] != '`' && t[0] != '~')) return null;
            var ch = t[0];
            var len = 0;
            while (len < t.Length && t[len] == ch) len++;
            if (len < 3) return null;
            if (ch == '`' && t.IndexOf('`', len) >= 0) return null;
            return (ch, len);
        }

        private static bool IsFenceClose(string line, char ch, int len)
        {
            var t = line.Trim();
            return t.Length >= len && t.All(c => c == ch);
        }

        private List<string> RemoveFences(List<string> lines)
        {
            var result = new List<string>(lines.Count);
            var noCloser = new Dictionary<char, int>();
            var i = 0;
            while (i < lines.Count)
            {
                var open = FenceOpen(lines[i]);
                if (open is not { } f || (noCloser.TryGetValue(f.Ch, out var limit) && f.Len >= limit))
                {
                    result.Add(lines[i++]);
                    continue;
                }
                var end = i + 1;
                var found = false;
                while (end < lines.Count)
                {
                    if (IsFenceClose(lines[end], f.Ch, f.Len)) { found = true; break; }
                    end++;
                }
                if (found)
                {
                    Note("codeAndQueries", string.Join("\n", lines.GetRange(i, end - i + 1)));
                    result.Add("");
                    i = end + 1;
                }
                else
                {
                    noCloser[f.Ch] = Math.Min(noCloser.TryGetValue(f.Ch, out var prev) ? prev : int.MaxValue, f.Len);
                    result.Add(lines[i++]);
                }
            }
            return result;
        }

        private string StripDelimited(string s, string open, string close)
        {
            if (!s.Contains(open, StringComparison.Ordinal)) return s;
            var sb = new StringBuilder(s.Length);
            var pos = 0;
            while (pos < s.Length)
            {
                var o = s.IndexOf(open, pos, StringComparison.Ordinal);
                if (o < 0) break;
                var c = s.IndexOf(close, o + open.Length, StringComparison.Ordinal);
                if (c < 0) break;
                sb.Append(s, pos, o - pos);
                Note("comments", s.Substring(o + open.Length, c - (o + open.Length)));
                pos = c + close.Length;
            }
            sb.Append(s, pos, s.Length - pos);
            return sb.ToString();
        }

        private List<string> ProcessCallouts(List<string> lines)
        {
            var result = new List<string>(lines.Count);
            var i = 0;
            while (i < lines.Count)
            {
                if (!lines[i].Contains('>')) { result.Add(lines[i++]); continue; }
                var m = Rx.CalloutHeader.Match(lines[i]);
                if (!m.Success) { result.Add(lines[i++]); continue; }
                var type = m.Groups[1].Value;
                var customTitle = m.Groups[2].Value.Trim();
                var end = i + 1;
                while (end < lines.Count && lines[end].Trim().StartsWith('>')) end++;
                var body = lines.GetRange(i + 1, end - (i + 1)).Select(Dequote).ToList();
                var keep = scriptTitles.Contains(type.ToLowerInvariant()) ||
                           (customTitle.Length > 0 && scriptTitles.Contains(customTitle.ToLowerInvariant()));
                result.Add("");
                if (keep)
                {
                    if (customTitle.Length > 0 && !scriptTitles.Contains(customTitle.ToLowerInvariant()))
                        Note("callouts", customTitle);
                    result.AddRange(body);
                    result.Add("");
                }
                else
                {
                    var header = customTitle.Length == 0 ? $"[!{type}]" : $"[!{type}] {customTitle}";
                    Note("callouts", string.Join("\n", new[] { header }.Concat(body)));
                }
                i = end;
            }
            return result;
        }

        private static string Dequote(string line)
        {
            var t = line.Trim();
            if (t.StartsWith('>')) t = t[1..];
            if (t.StartsWith(' ')) t = t[1..];
            return t;
        }

        private sealed class Speakers
        {
            public HashSet<string> Repeating { get; } = new(StringComparer.Ordinal);
            public bool LabelsAlone { get; set; }
            public bool IsEmpty => Repeating.Count == 0 && !LabelsAlone;
            public bool Accepts(string name, string text) => Repeating.Contains(name) || (text.Length == 0 && LabelsAlone);
        }

        private void ProcessLines(List<string> lines)
        {
            var verbatimEnd = o.FrontMatter ? -1 : (FrontMatterClose(lines) ?? -1);
            (int Level, List<string> Lines)? related = null;
            var speakers = o.SpeakerLabels ? RepeatedSpeakers(lines, verbatimEnd + 1) : new Speakers();
            var reportedSpeakers = new HashSet<string>(StringComparer.Ordinal);

            void CloseRelated()
            {
                if (related is { } r) Note("relatedSections", string.Join("\n", r.Lines));
                related = null;
            }

            for (var i = 0; i < lines.Count; i++)
            {
                var original = lines[i];
                var work = original.Trim();

                if (i <= verbatimEnd)
                {
                    if (work.Length == 0) Flush(); else paragraph.Add(Collapse(work));
                    if (i == verbatimEnd) Flush();
                    continue;
                }

                if (related is { } rel)
                {
                    if (ParseHeading(work) is { } nextH && nextH.Level <= rel.Level) CloseRelated();
                    else { rel.Lines.Add(original); continue; }
                }

                if (work.Length == 0) { Flush(); continue; }
                if (o.Markdown)
                {
                    while (work.StartsWith('>')) work = work[1..].Trim();
                    if (work.Length == 0) { Flush(); continue; }
                }

                if (work.StartsWith('#') && ParseHeading(work) is { } h)
                {
                    Flush();
                    var stripped = StripHeadingClose(h.Text);
                    if (o.RelatedSections && relatedNames.Contains(HeadingKey(stripped)))
                    {
                        related = (h.Level, new List<string> { work });
                        continue;
                    }
                    if (o.Markdown)
                    {
                        var t = Collapse(Inline(stripped));
                        if (t.Length > 0) blocks.Add(new ScriptBlock.Heading(h.Level, t));
                        continue;
                    }
                }

                if (o.Markdown && Rx.ThematicBreak.IsMatch(work)) { Flush(); continue; }
                if (o.Markdown && Rx.BareMarker.IsMatch(work)) { Flush(); continue; }
                if (o.TagsAndTasks && Rx.TaskItem.IsMatch(work)) { Flush(); Note("tagsAndTasks", work); continue; }
                if (o.TagsAndTasks && Rx.FootnoteDef.IsMatch(work)) { Flush(); Note("tagsAndTasks", work); continue; }
                if (o.Markdown && Rx.ReferenceDef.IsMatch(work)) { Flush(); Note("markdown", work); continue; }

                if (o.Markdown && work.StartsWith('|') && work.Count(c => c == '|') >= 2)
                {
                    var cells = work.Split('|', StringSplitOptions.RemoveEmptyEntries).Select(c => c.Trim()).ToList();
                    Flush();
                    if (cells.Count > 0 && cells.All(c => c.Length == 0 || Rx.TableSeparatorCell.IsMatch(c))) continue;
                    var row = string.Join(", ", cells.Select(c => Collapse(Inline(c))).Where(c => c.Length > 0));
                    Add(row, startsItem: false);
                    Flush();
                    continue;
                }

                var startsItem = false;
                if (o.Markdown)
                {
                    var lm = Rx.ListMarker.Match(work);
                    if (lm.Success) { work = lm.Groups[1].Value; startsItem = true; }
                }
                if (!speakers.IsEmpty && ParseSpeakerLabel(work) is { } label && speakers.Accepts(label.Name, label.Text))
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

        private static (string Name, string Text)? ParseSpeakerLabel(string line)
        {
            if (!line.Contains(':')) return null;
            var m = Rx.SpeakerLabel.Match(line);
            if (!m.Success) return null;
            var name = Collapse(m.Groups[1].Value).Replace('\u2019', '\'');
            if (name.Length > 40 || NotSpeakers.Contains(name.ToLowerInvariant())) return null;
            var text = m.Groups[2].Success ? m.Groups[2].Value : "";
            return (name, text);
        }

        private Speakers RepeatedSpeakers(List<string> lines, int start)
        {
            var counts = new Dictionary<string, int>(StringComparer.Ordinal);
            var alone = new Dictionary<string, int>(StringComparer.Ordinal);
            for (var i = Math.Max(0, start); i < lines.Count; i++)
            {
                if (!lines[i].Contains(':')) continue;
                var work = lines[i].Trim();
                if (o.Markdown)
                {
                    while (work.StartsWith('>')) work = work[1..].Trim();
                    var lm = Rx.ListMarker.Match(work);
                    if (lm.Success) work = lm.Groups[1].Value;
                }
                if (ParseSpeakerLabel(work) is not { } label) continue;
                counts[label.Name] = counts.TryGetValue(label.Name, out var c) ? c + 1 : 1;
                if (label.Text.Length == 0)
                    alone[label.Name] = alone.TryGetValue(label.Name, out var a) ? a + 1 : 1;
            }
            var result = new Speakers { LabelsAlone = alone.Values.Any(v => v >= 2) };
            foreach (var kv in counts)
                if (kv.Value >= 2) result.Repeating.Add(kv.Key);
            return result;
        }

        private static (int Level, string Text)? ParseHeading(string line)
        {
            if (!line.StartsWith('#')) return null;
            var m = Rx.Heading.Match(line);
            if (!m.Success) return null;
            return (m.Groups[1].Value.Length, m.Groups[2].Success ? m.Groups[2].Value : "");
        }

        private static string StripHeadingClose(string s) => Rx.HeadingClose.Replace(s, "");

        private string Inline(string input)
        {
            var s = input;
            if (o.WikiLinks && s.Contains("[[", StringComparison.Ordinal)) s = ReplaceWikiLinks(s);
            if (o.CodeAndQueries && s.Contains('`')) s = RemoveAll(Rx.InlineQuery, s, "codeAndQueries");
            if (o.Markdown) s = CleanMarkdown(s);
            if (o.TagsAndTasks) s = CleanTagsAndFootnotes(s);
            return s;
        }

        private string RemoveAll(Regex re, string s, string rule) =>
            re.Replace(s, m => { Note(rule, m.Value); return ""; });

        private string ReplaceWikiLinks(string s) =>
            Rx.WikiLink.Replace(s, m =>
            {
                if (m.Groups[1].Value.Length > 0) { Note("wikiLinks", m.Value); return ""; }
                var inner = m.Groups[2].Value;
                var bar = inner.IndexOf('|');
                if (bar >= 0) return inner[(bar + 1)..].Trim();
                var target = inner;
                var cut = target.IndexOfAny(new[] { '#', '^' });
                if (cut >= 0)
                {
                    var before = target[..cut];
                    target = before.Length == 0 ? target[(cut + 1)..] : before;
                }
                var slash = target.LastIndexOf('/');
                if (slash >= 0) target = target[(slash + 1)..];
                return target.Trim();
            });

        private string CleanMarkdown(string input)
        {
            var s = input;
            if (s.Contains("![", StringComparison.Ordinal)) s = RemoveAll(Rx.Image, s, "markdown");
            if (s.Contains('`')) s = Rx.InlineCode.Replace(s, "$1");
            if (s.Contains("](", StringComparison.Ordinal)) s = Rx.Link.Replace(s, "$1");
            if (s.Contains("][", StringComparison.Ordinal)) s = Rx.ReferenceLink.Replace(s, "$1");
            if (s.Contains('<'))
            {
                s = Rx.Autolink.Replace(s, "$1");
                s = Rx.LineBreakTag.Replace(s, " ");
                s = Rx.HtmlTag.Replace(s, "");
            }
            if (s.Contains('*')) for (var i = 0; i < 2; i++) s = Rx.StarEmphasis.Replace(s, "$2");
            if (s.Contains('_')) for (var i = 0; i < 2; i++) s = Rx.UnderscoreEmphasis.Replace(s, "$2");
            if (s.Contains("~~", StringComparison.Ordinal)) s = Rx.Strike.Replace(s, "$1");
            if (s.Contains("==", StringComparison.Ordinal)) s = Rx.Highlight.Replace(s, "$1");
            if (s.Contains('\\')) s = Rx.Escape.Replace(s, "$1");
            return s;
        }

        private string CleanTagsAndFootnotes(string input)
        {
            var s = input;
            if (s.Contains('#'))
                s = Rx.Tag.Replace(s, m => { Note("tagsAndTasks", m.Groups[2].Value); return m.Groups[1].Value; });
            if (s.Contains("[^", StringComparison.Ordinal)) s = RemoveAll(Rx.FootnoteMarker, s, "tagsAndTasks");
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
                PushPiece(s.Substring(pos, m.Index - pos));
                Flush();
                blocks.Add(new ScriptBlock.Direction(inner));
                pos = m.Index + m.Length;
            }
            if (pos == 0) Push(s);
            else PushPiece(s[pos..]);
        }

        private static bool IsDirection(string inner) =>
            inner.Length > 0 && inner[0] != '!' && inner[0] != '^' && HasLetterOrNumber(inner);

        private void Push(string s)
        {
            var t = Collapse(s);
            if (t.Length > 0) paragraph.Add(t);
        }

        private void PushPiece(string s)
        {
            var t = Collapse(s);
            if (t.Length > 0 && HasLetterOrNumber(t)) paragraph.Add(t);
        }
    }
}
