using System.Text;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>
/// Speaker notes of HTML decks that are not session-decks, found in one pass over the page's bytes (a port of DeckNotes.swift): notes written as HTML,
/// talk tracks keyed by slide number, notes keys in scripts and cue maps. Notes are not cleaned further here: the cleaner does that downstream.
/// </summary>
internal static class DeckNotes
{
    private static readonly HashSet<string> NoteClasses = new() { "notes", "speaker-notes", "speaker-note", "presenter-notes" };
    private static readonly string[] NoteAttributes = { "data-speaker-notes", "data-presenter-notes", "data-notes" };
    private static readonly HashSet<string> VoidTags = new() { "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr", "param" };

    private sealed record OpenElement(string Name, bool IsNotes, int ContentStart);

    /// <summary>Slide numbers are the order the notes appear in; an empty note takes no number. A notes element inside another is part of it.</summary>
    public static List<(int Slide, string Notes)> MarkupNotes(byte[] bytes)
    {
        var n = bytes.Length; var result = new List<(int, string)>(); var slideCount = 0;
        var stack = new List<OpenElement>(); var openCounts = new Dictionary<string, int>(); var inNotes = false; var i = 0;
        while (i < n)
        {
            if (bytes[i] != (byte)'<') { i++; continue; }
            if (TextExtraction.Matches("<!--", bytes, i))
            {
                if (TextExtraction.Find("-->", bytes, i + 4) is not { } end) break;
                i = end + 3; continue;
            }
            if (TextExtraction.RawTextTag(bytes, i) is { } raw)
            {
                if (TextExtraction.Find("</" + raw, bytes, i + 1 + raw.Length) is not { } close) break;
                i = close + 2 + raw.Length; continue;
            }
            var closing = i + 1 < n && bytes[i + 1] == (byte)'/';
            var j = i + (closing ? 2 : 1);
            if (j >= n || !HtmlText.IsLetter(bytes[j])) { i++; continue; }
            var nameStart = j;
            while (j < n && HtmlText.IsNameByte(bytes[j])) j++;
            var name = Encoding.ASCII.GetString(bytes, nameStart, j - nameStart).ToLowerInvariant();
            if (closing)
            {
                if (TextExtraction.Find(">", bytes, j) is not { } gt) break;
                if (openCounts.GetValueOrDefault(name) > 0)
                {
                    while (stack.Count > 0)
                    {
                        var top = stack[^1]; stack.RemoveAt(stack.Count - 1);
                        openCounts[top.Name] = openCounts.GetValueOrDefault(top.Name, 1) - 1;
                        if (top.IsNotes)
                        {
                            inNotes = false;
                            if (ElementText(bytes, top.ContentStart, i) is { } text) { slideCount++; result.Add((slideCount, text)); }
                        }
                        if (top.Name == name) break;
                    }
                }
                i = gt + 1; continue;
            }
            if (TextExtraction.ParseTag(bytes, j) is not { } tag) break;
            i = tag.End;
            var isNotes = false;
            if (!inNotes)
            {
                var attributes = name == "section" ? NoteAttributes.Where(a => a != "data-notes").ToArray() : NoteAttributes;
                var attribute = attributes.FirstOrDefault(a => tag.Attributes.ContainsKey(a));
                if (attribute != null)
                {
                    var text = TextExtraction.DecodeEntities(tag.Attributes[attribute]).Trim();
                    if (text.Length > 0) { slideCount++; result.Add((slideCount, text)); }
                }
                else if (tag.Attributes.TryGetValue("class", out var classes) && classes.Split(ScriptStats.Whitespace, StringSplitOptions.RemoveEmptyEntries).Any(NoteClasses.Contains))
                    isNotes = true;
            }
            if (VoidTags.Contains(name) || bytes[tag.End - 2] == (byte)'/') continue;
            stack.Add(new OpenElement(name, isNotes, tag.End));
            openCounts[name] = openCounts.GetValueOrDefault(name) + 1;
            if (isNotes) inNotes = true;
        }
        return result;
    }

    /// <summary>The visible text of an element's content: block tags end a paragraph, entities decoded, blank lines collapsed to one.</summary>
    private static string? ElementText(byte[] bytes, int start, int end)
    {
        if (start >= end) return null;
        var stripped = HtmlText.Strip(bytes[start..end]);
        var decoded = TextExtraction.DecodeEntities(stripped);
        var lines = new List<string>();
        foreach (var line in decoded.Split('\n'))
        {
            var trimmed = line.Trim(' ', '\t', '\r', '\f', '\v', '\u00A0');
            if (trimmed.Length == 0 && (lines.Count == 0 || lines[^1].Length == 0)) continue;
            lines.Add(trimmed);
        }
        var text = string.Join("\n", lines).Trim();
        return text.Length == 0 ? null : text;
    }

    private static readonly HashSet<string> TalkTrackNames = new() { "script", "talktrack", "talk_track", "teleprompter", "speakerscript", "speaker_script", "spokenscript", "spoken_script" };
    private static readonly HashSet<string> CueMapNames = new() { "notes", "speakernotes", "speaker_notes", "presenternotes" };

    public static List<(int Slide, string Notes)> ScriptNotes(byte[] bytes) => ScanScripts(bytes, (s, a, z) => s.Scan(a, z));
    public static List<(int Slide, string Notes)> TalkTrackNotes(byte[] bytes) => ScanScripts(bytes, (s, a, z) => s.ScanIndexed(a, z, TalkTrackNames));
    public static List<(int Slide, string Notes)> CueMapNotes(byte[] bytes) => ScanScripts(bytes, (s, a, z) => s.ScanIndexed(a, z, CueMapNames));

    private static List<(int Slide, string Notes)> ScanScripts(byte[] bytes, Action<ScriptScanner, int, int> scan)
    {
        var scanner = new ScriptScanner(bytes);
        var n = bytes.Length; var i = 0;
        while (i < n)
        {
            if (bytes[i] != (byte)'<') { i++; continue; }
            if (TextExtraction.Matches("<!--", bytes, i))
            {
                if (TextExtraction.Find("-->", bytes, i + 4) is not { } end) break;
                i = end + 3; continue;
            }
            if (TextExtraction.RawTextTag(bytes, i) is not { } raw) { i++; continue; }
            if (TextExtraction.ParseTag(bytes, i + 1 + raw.Length) is not { } tag) break;
            var close = TextExtraction.Find("</" + raw, bytes, tag.End);
            if (raw == "script") scan(scanner, tag.End, close ?? n);
            if (close is not { } c) break;
            i = c + 2 + raw.Length;
        }
        return scanner.Result;
    }

    private sealed class ScriptScanner
    {
        private static readonly byte[][] Keys = new[] { "notes", "speakerNotes", "speaker_notes", "presenterNotes" }.Select(Encoding.ASCII.GetBytes).ToArray();
        private static readonly HashSet<byte> NameInitials = new() { (byte)'s', (byte)'t', (byte)'n', (byte)'p' };

        private readonly byte[] b;
        public readonly List<(int Slide, string Notes)> Result = new();
        private int count;
        private int blockCommentUnclosedFrom = int.MaxValue;
        private (int From, int To) lineSearched = (0, -1);

        public ScriptScanner(byte[] bytes) => b = bytes;

        public void Scan(int start, int end)
        {
            blockCommentUnclosedFrom = int.MaxValue; lineSearched = (0, -1);
            var p = start;
            while (p < end)
            {
                var c = b[p];
                if (c == (byte)'/' && p + 1 < end && OpensComment(p > start ? b[p - 1] : (byte)0))
                {
                    if (b[p + 1] == (byte)'/') { p = LineEnd(p, end); continue; }
                    if (b[p + 1] == (byte)'*') { p = BlockCommentEnd(p, end) ?? end; continue; }
                }
                if (c != (byte)'n' && c != (byte)'s' && c != (byte)'p') { p++; continue; }
                var previous = p > start ? b[p - 1] : (byte)0;
                if (IsIdentifierByte(previous) || previous == (byte)'.' || previous == (byte)'-') { p++; continue; }
                var key = Keys.FirstOrDefault(k => MatchesAt(k, p, end));
                if (key == null) { p++; continue; }
                var q = p + key.Length;
                if (previous == (byte)'\'' || previous == (byte)'"')
                {
                    if (!(q < end && b[q] == previous && StartsMember(p - 1, start))) { p++; continue; }
                    q++;
                }
                else if (q < end && IsIdentifierByte(b[q])) { p++; continue; }
                q = SkipTrivia(q, end);
                if (!(q < end && b[q] == (byte)':')) { p++; continue; }
                var v = SkipTrivia(q + 1, end);
                if (v >= end) return;
                switch (b[v])
                {
                    case (byte)'\'': case (byte)'"': case (byte)'`':
                    {
                        var lit = ParseString(v, end);
                        if (lit.Text != null)
                        {
                            var after = SkipTrivia(lit.Next, end);
                            if (after >= end || b[after] is (byte)',' or (byte)'}' or (byte)']' or (byte)';')
                            {
                                count++;
                                if (!lit.Dynamic && NoteText(lit.Text) is { } note) Result.Add((count, note));
                                p = lit.Next;
                            }
                            else p = v;
                        }
                        else p = Math.Max(lit.Next, v + 1);
                        break;
                    }
                    case (byte)'[':
                    {
                        var arr = ParseArray(v, end);
                        if (arr.Items != null)
                        {
                            count++;
                            var note = string.Join("\n\n", arr.Items);
                            if (note.Length > 0) Result.Add((count, note));
                            p = arr.Next;
                        }
                        else p = Math.Max(arr.Next, v + 1);
                        break;
                    }
                    default: p = v; break;
                }
            }
        }

        public void ScanIndexed(int start, int end, HashSet<string> names)
        {
            blockCommentUnclosedFrom = int.MaxValue; lineSearched = (0, -1);
            var p = start;
            while (p < end)
            {
                var c = b[p];
                if (c == (byte)'/' && p + 1 < end && OpensComment(p > start ? b[p - 1] : (byte)0))
                {
                    if (b[p + 1] == (byte)'/') { p = LineEnd(p, end); continue; }
                    if (b[p + 1] == (byte)'*') { p = BlockCommentEnd(p, end) ?? end; continue; }
                }
                if (!IsIdentifierByte(c)) { p++; continue; }
                var q = p;
                while (q < end && IsIdentifierByte(b[q])) q++;
                var advanceTo = q;
                if (q - p <= 16 && q - p >= 5 && NameInitials.Contains(TextExtraction.Lower(b[p]))
                    && names.Contains(Encoding.UTF8.GetString(b, p, q - p).ToLowerInvariant()) && IsDeclaration(p, start))
                {
                    var eq = SkipTrivia(q, end);
                    if (eq + 1 < end && b[eq] == (byte)'=' && b[eq + 1] != (byte)'=')
                    {
                        var open = SkipTrivia(eq + 1, end);
                        if (open < end && b[open] == (byte)'{') advanceTo = Math.Max(ReadIndexedObject(open, end), open + 1);
                    }
                }
                p = Math.Max(p, advanceTo);
            }
        }

        private bool IsDeclaration(int p, int scriptStart)
        {
            var k = p - 1;
            if (k >= scriptStart && b[k] == (byte)'.') return Word(k, scriptStart) is "window" or "globalThis" or "self";
            if (!(k >= scriptStart && TextExtraction.IsSpace(b[k]))) return false;
            while (k >= scriptStart && TextExtraction.IsSpace(b[k])) k--;
            return Word(k + 1, scriptStart) is "const" or "let" or "var";
        }

        private string Word(int end, int scriptStart)
        {
            var s = end;
            while (s > scriptStart && end - s < 16 && IsIdentifierByte(b[s - 1])) s--;
            return Encoding.UTF8.GetString(b, s, end - s);
        }

        private int ReadIndexedObject(int s, int end)
        {
            var k = s + 1;
            while (true)
            {
                k = SkipTrivia(k, end);
                if (k >= end) return end;
                if (b[k] == (byte)'}') return k + 1;
                byte quote = 0;
                if (b[k] == (byte)'\'' || b[k] == (byte)'"') { quote = b[k]; k++; }
                int number = 0, digits = 0;
                while (k < end && b[k] >= 48 && b[k] <= 57 && digits < 6) { number = number * 10 + (b[k] - 48); digits++; k++; }
                if (digits == 0) return k;
                if (quote != 0) { if (!(k < end && b[k] == quote)) return k; k++; }
                k = SkipTrivia(k, end);
                if (!(k < end && b[k] == (byte)':')) return k;
                k = SkipTrivia(k + 1, end);
                if (k >= end) return end;
                string? note;
                switch (b[k])
                {
                    case (byte)'\'': case (byte)'"': case (byte)'`':
                    {
                        var lit = ParseString(k, end);
                        if (lit.Text == null) return Math.Max(lit.Next, k + 1);
                        note = lit.Dynamic ? null : NoteText(lit.Text);
                        k = lit.Next; break;
                    }
                    case (byte)'[':
                    {
                        var arr = ParseArray(k, end);
                        if (arr.Items == null) return Math.Max(arr.Next, k + 1);
                        note = arr.Items.Count == 0 ? null : string.Join("\n\n", arr.Items);
                        k = arr.Next; break;
                    }
                    default: return k;
                }
                k = SkipTrivia(k, end);
                if (k >= end) return end;
                if (b[k] != (byte)',' && b[k] != (byte)'}') return k;
                if (note != null && !IsStageDirection(note)) Result.Add((number, note));
                if (b[k] == (byte)',') k++;
            }
        }

        private static bool IsStageDirection(string note) => note.StartsWith('[') && note.EndsWith(']') && note.Count(ch => ch == '[') == 1;

        /// <summary>Text is null when unterminated (Next is then where to resume).</summary>
        private readonly record struct Literal(string? Text, bool Dynamic, int Next);
        /// <summary>Items is null when the array is not all literals or is unterminated (Next is then where to resume).</summary>
        private readonly record struct ArrayValue(List<string>? Items, int Next);

        private ArrayValue ParseArray(int s, int end)
        {
            var items = new List<string>(); var k = s + 1;
            while (true)
            {
                k = SkipTrivia(k, end);
                if (k >= end) return new(null, end);
                if (b[k] == (byte)']') return new(items, k + 1);
                if (b[k] != (byte)'\'' && b[k] != (byte)'"' && b[k] != (byte)'`') return new(null, k);
                var lit = ParseString(k, end);
                if (lit.Text == null) return new(null, lit.Next);
                if (!lit.Dynamic && NoteText(lit.Text) is { } note) items.Add(note);
                k = SkipTrivia(lit.Next, end);
                if (k >= end) return new(null, end);
                if (b[k] == (byte)',') k++; else if (b[k] != (byte)']') return new(null, k);
            }
        }

        private Literal ParseString(int s, int end)
        {
            var quote = b[s]; var isTemplate = quote == (byte)'`';
            var output = new List<byte>(); var dynamic = false; var k = s + 1;
            while (k < end)
            {
                var c = b[k];
                if (c == quote) return new(Encoding.UTF8.GetString(output.ToArray()), dynamic, k + 1);
                if (c == (byte)'\\')
                {
                    if (k + 1 >= end) return new(null, false, end);
                    k = AppendEscape(k, end, output); continue;
                }
                if (c == 10 || c == 13)
                {
                    if (!isTemplate) return new(null, false, k);
                    output.Add(10);
                    k += c == 13 && k + 1 < end && b[k + 1] == 10 ? 2 : 1;
                    continue;
                }
                if (isTemplate && c == (byte)'$' && k + 1 < end && b[k + 1] == (byte)'{') dynamic = true;
                output.Add(c); k++;
            }
            return new(null, false, end);
        }

        private int AppendEscape(int k, int end, List<byte> output)
        {
            var e = b[k + 1];
            switch (e)
            {
                case (byte)'n': output.Add(10); break;
                case (byte)'r': output.Add(13); break;
                case (byte)'t': output.Add(9); break;
                case (byte)'b': output.Add(8); break;
                case (byte)'f': output.Add(12); break;
                case (byte)'v': output.Add(11); break;
                case (byte)'0': output.Add(0); break;
                case (byte)'x':
                    if (Hex(k + 2, 2, end) is { } value) { AppendScalar(value, output); return k + 4; }
                    output.Add(e); break;
                case (byte)'u': return AppendUnicodeEscape(k, end, output);
                case 10: return k + 2;
                case 13: return k + 2 + (k + 2 < end && b[k + 2] == 10 ? 1 : 0);
                case 0xE2 when k + 3 < end && b[k + 2] == 0x80 && (b[k + 3] == 0xA8 || b[k + 3] == 0xA9): return k + 4;
                default: output.Add(e); break;
            }
            return k + 2;
        }

        private int AppendUnicodeEscape(int k, int end, List<byte> output)
        {
            if (k + 2 < end && b[k + 2] == (byte)'{')
            {
                var j = k + 3; uint value = 0; var digits = 0;
                while (j < end && HexDigit(b[j]) is { } d && digits < 8) { value = value << 4 | d; digits++; j++; }
                if (digits > 0 && j < end && b[j] == (byte)'}') { AppendScalar(value, output); return j + 1; }
                output.Add((byte)'u'); return k + 2;
            }
            if (Hex(k + 2, 4, end) is not { } unit) { output.Add((byte)'u'); return k + 2; }
            if (unit >= 0xD800 && unit <= 0xDBFF)
            {
                if (k + 11 < end && b[k + 6] == (byte)'\\' && b[k + 7] == (byte)'u' && Hex(k + 8, 4, end) is { } low && low >= 0xDC00 && low <= 0xDFFF)
                {
                    AppendScalar(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00), output);
                    return k + 12;
                }
                AppendScalar(0xFFFD, output);
            }
            else AppendScalar(unit, output);
            return k + 6;
        }

        private uint? Hex(int k, int count, int end)
        {
            if (k + count > end) return null;
            uint value = 0;
            for (var j = k; j < k + count; j++) { if (HexDigit(b[j]) is not { } d) return null; value = value << 4 | d; }
            return value;
        }

        private static uint? HexDigit(byte x) => x switch
        {
            >= 48 and <= 57 => (uint)(x - 48), >= 65 and <= 70 => (uint)(x - 55), >= 97 and <= 102 => (uint)(x - 87), _ => null,
        };

        private static void AppendScalar(uint value, List<byte> output)
        {
            if (value > 0x10FFFF || (value >= 0xD800 && value <= 0xDFFF)) value = 0xFFFD;
            output.AddRange(Encoding.UTF8.GetBytes(char.ConvertFromUtf32((int)value)));
        }

        private int SkipTrivia(int from, int end)
        {
            var k = from;
            while (k < end)
            {
                var c = b[k];
                if (TextExtraction.IsSpace(c)) k++;
                else if (c == (byte)'/' && k + 1 < end && b[k + 1] == (byte)'/') k = LineEnd(k, end);
                else if (c == (byte)'/' && k + 1 < end && b[k + 1] == (byte)'*') { if (BlockCommentEnd(k, end) is not { } after) return end; k = after; }
                else break;
            }
            return k;
        }

        private int LineEnd(int k, int end)
        {
            if (k >= lineSearched.From && k <= lineSearched.To) return lineSearched.To;
            var j = k;
            while (j < end && b[j] != 10) j++;
            lineSearched = (k, j);
            return j;
        }

        private int? BlockCommentEnd(int k, int end)
        {
            if (k >= blockCommentUnclosedFrom) return null;
            for (var j = k + 2; j + 1 < end; j++) if (b[j] == (byte)'*' && b[j + 1] == (byte)'/') return j + 2;
            blockCommentUnclosedFrom = k;
            return null;
        }

        private static bool OpensComment(byte previous) =>
            previous == 0 || TextExtraction.IsSpace(previous) || previous is (byte)';' or (byte)',' or (byte)'{' or (byte)'}' or (byte)'(' or (byte)')' or (byte)'[' or (byte)']';

        private bool StartsMember(int quote, int scriptStart)
        {
            var k = quote - 1;
            while (k >= scriptStart && TextExtraction.IsSpace(b[k])) k--;
            return k < scriptStart || b[k] == (byte)'{' || b[k] == (byte)',';
        }

        private bool MatchesAt(byte[] literal, int p, int end)
        {
            if (p + literal.Length > end) return false;
            for (var k = 0; k < literal.Length; k++) if (b[p + k] != literal[k]) return false;
            return true;
        }

        private static bool IsIdentifierByte(byte x) => HtmlText.IsLetter(x) || (x >= 48 && x <= 57) || x == (byte)'_' || x == (byte)'$' || x >= 0x80;

        private static string? NoteText(string raw)
        {
            var withoutTags = raw.Contains('<') ? HtmlText.Strip(raw) : raw;
            var text = TextExtraction.DecodeEntities(withoutTags).Trim();
            return text.Length == 0 ? null : text;
        }
    }
}
