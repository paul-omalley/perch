using System.Text;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>Linear-time HTML deck speaker-notes extractor (reveal.js markup, JS talk tracks, keyed notes arrays, cue maps).</summary>
internal static class DeckNotes
{
    private static readonly HashSet<string> NoteClasses = new(StringComparer.Ordinal) { "notes", "speaker-notes", "speaker-note", "presenter-notes" };
    private static readonly string[] NoteAttributes = { "data-speaker-notes", "data-presenter-notes", "data-notes" };
    private static readonly HashSet<string> VoidTags = new(StringComparer.Ordinal)
    {
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr", "param",
    };

    private static readonly HashSet<string> TalkTrackNames = new(StringComparer.Ordinal)
    {
        "script", "talktrack", "talk_track", "teleprompter", "speakerscript", "speaker_script", "spokenscript", "spoken_script",
    };

    private static readonly HashSet<string> CueMapNames = new(StringComparer.Ordinal)
    {
        "notes", "speakernotes", "speaker_notes", "presenternotes",
    };

    private readonly record struct OpenElement(string Name, bool IsNotes, int ContentStart);

    public static List<(int Slide, string Notes)> MarkupNotes(byte[] bytes)
    {
        var n = bytes.Length;
        var result = new List<(int Slide, string Notes)>();
        var slideCount = 0;
        var stack = new Stack<OpenElement>();
        var openCounts = new Dictionary<string, int>(StringComparer.Ordinal);
        var inNotes = false;
        var i = 0;

        while (i < n)
        {
            if (bytes[i] != (byte)'<') { i++; continue; }
            if (TextExtraction.Matches("<!--", bytes, i))
            {
                if (TextExtraction.Find("-->", bytes, i + 4) is not { } end) break;
                i = end + 3;
                continue;
            }
            if (TextExtraction.RawTextTag(bytes, i) is { } raw)
            {
                if (TextExtraction.Find("</" + raw, bytes, i + 1 + raw.Length) is not { } close) break;
                i = close + 2 + raw.Length;
                continue;
            }

            var closing = i + 1 < n && bytes[i + 1] == (byte)'/';
            var j = i + (closing ? 2 : 1);
            if (j >= n || !IsLetter(bytes[j])) { i++; continue; }
            var nameStart = j;
            while (j < n && IsNameByte(bytes[j])) j++;
            var nameBytes = new byte[j - nameStart];
            for (var k = 0; k < nameBytes.Length; k++) nameBytes[k] = TextExtraction.Lower(bytes[nameStart + k]);
            var name = Encoding.UTF8.GetString(nameBytes);

            if (closing)
            {
                if (TextExtraction.Find(">", bytes, j) is not { } gt) break;
                if (openCounts.TryGetValue(name, out var count) && count > 0)
                {
                    while (stack.Count > 0)
                    {
                        var top = stack.Pop();
                        openCounts[top.Name] = Math.Max(0, openCounts[top.Name] - 1);
                        if (top.IsNotes)
                        {
                            inNotes = false;
                            if (ElementText(bytes, top.ContentStart, i) is { } text)
                            {
                                slideCount++;
                                result.Add((slideCount, text));
                            }
                        }
                        if (top.Name == name) break;
                    }
                }
                i = gt + 1;
                continue;
            }

            if (TextExtraction.ParseTag(bytes, j) is not { } tag) break;
            i = tag.End;
            var isNotes = false;
            if (!inNotes)
            {
                var attrs = name == "section" ? NoteAttributes.Where(a => a != "data-notes") : NoteAttributes;
                var hitAttr = attrs.FirstOrDefault(a => tag.Attributes.ContainsKey(a));
                if (hitAttr != null)
                {
                    var text = TextExtraction.DecodeEntities(tag.Attributes[hitAttr]).Trim();
                    if (text.Length > 0) { slideCount++; result.Add((slideCount, text)); }
                }
                else if (tag.Attributes.TryGetValue("class", out var classes) &&
                         classes.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Any(c => NoteClasses.Contains(c)))
                {
                    isNotes = true;
                }
            }
            if (VoidTags.Contains(name) || bytes[tag.End - 2] == (byte)'/') continue;
            stack.Push(new OpenElement(name, isNotes, tag.End));
            openCounts[name] = openCounts.TryGetValue(name, out var oc) ? oc + 1 : 1;
            if (isNotes) inNotes = true;
        }
        return result;
    }

    public static List<(int Slide, string Notes)> ScriptNotes(byte[] bytes) =>
        ScanScripts(bytes, (ref ScriptScanner s, int start, int end) => s.Scan(start, end));

    public static List<(int Slide, string Notes)> TalkTrackNotes(byte[] bytes) =>
        ScanScripts(bytes, (ref ScriptScanner s, int start, int end) => s.ScanIndexed(start, end, TalkTrackNames));

    public static List<(int Slide, string Notes)> CueMapNotes(byte[] bytes) =>
        ScanScripts(bytes, (ref ScriptScanner s, int start, int end) => s.ScanIndexed(start, end, CueMapNames));

    private delegate void ScanDelegate(ref ScriptScanner scanner, int start, int end);

    private static List<(int Slide, string Notes)> ScanScripts(byte[] bytes, ScanDelegate scan)
    {
        var scanner = new ScriptScanner(bytes);
        var i = 0;
        while (i < bytes.Length)
        {
            if (bytes[i] != (byte)'<') { i++; continue; }
            if (TextExtraction.Matches("<!--", bytes, i))
            {
                if (TextExtraction.Find("-->", bytes, i + 4) is not { } end) break;
                i = end + 3;
                continue;
            }
            if (TextExtraction.RawTextTag(bytes, i) is not { } raw) { i++; continue; }
            if (TextExtraction.ParseTag(bytes, i + 1 + raw.Length) is not { } tag) break;
            var close = TextExtraction.Find("</" + raw, bytes, tag.End);
            if (raw == "script") scan(ref scanner, tag.End, close ?? bytes.Length);
            if (close is not { } c) break;
            i = c + 2 + raw.Length;
        }
        return scanner.Result;
    }

    private struct ScriptScanner
    {
        private static readonly byte[][] Keys = { Encoding.UTF8.GetBytes("notes"), Encoding.UTF8.GetBytes("speakerNotes"), Encoding.UTF8.GetBytes("speaker_notes"), Encoding.UTF8.GetBytes("presenterNotes") };
        private static readonly HashSet<byte> NameInitials = new() { (byte)'s', (byte)'t', (byte)'n', (byte)'p' };

        private readonly byte[] b;
        public readonly List<(int Slide, string Notes)> Result;
        private int count;
        private int blockCommentUnclosedFrom;
        private (int From, int To) lineSearched;

        public ScriptScanner(byte[] bytes)
        {
            b = bytes;
            Result = new List<(int Slide, string Notes)>();
            count = 0;
            blockCommentUnclosedFrom = int.MaxValue;
            lineSearched = (0, -1);
        }

        public void Scan(int start, int end)
        {
            blockCommentUnclosedFrom = int.MaxValue;
            lineSearched = (0, -1);
            var p = start;
            while (p < end)
            {
                var c = b[p];
                if (c == (byte)'/' && p + 1 < end && OpensComment(p > start ? b[p - 1] : (byte)0))
                {
                    if (b[p + 1] == (byte)'/') { p = LineEnd(p, end); continue; }
                    if (b[p + 1] == (byte)'*') { p = BlockCommentEnd(p, end) ?? end; continue; }
                }
                if (c is not ((byte)'n' or (byte)'s' or (byte)'p')) { p++; continue; }
                var previous = p > start ? b[p - 1] : (byte)0;
                if (IsIdentifierByte(previous) || previous is (byte)'.' or (byte)'-') { p++; continue; }
                byte[]? hit = null;
                foreach (var k in Keys)
                {
                    if (Matches(k, p, end)) { hit = k; break; }
                }
                if (hit == null) { p++; continue; }

                var q = p + hit.Length;
                if (previous is (byte)'\'' or (byte)'"')
                {
                    if (q >= end || b[q] != previous || !StartsMember(p - 1, start)) { p++; continue; }
                    q++;
                }
                else if (q < end && IsIdentifierByte(b[q])) { p++; continue; }

                q = SkipTrivia(q, end);
                if (q >= end || b[q] != (byte)':') { p++; continue; }
                var v = SkipTrivia(q + 1, end);
                if (v >= end) return;

                if (b[v] is (byte)'\'' or (byte)'"' or (byte)'`')
                {
                    var (ok, text, dynamic, next) = ParseString(v, end);
                    if (ok)
                    {
                        var after = SkipTrivia(next, end);
                        if (after >= end || b[after] is (byte)',' or (byte)'}' or (byte)']' or (byte)';')
                        {
                            count++;
                            if (!dynamic && NoteText(text) is { } note) Result.Add((count, note));
                            p = next;
                        }
                        else p = v;
                    }
                    else p = Math.Max(next, v + 1);
                }
                else if (b[v] == (byte)'[')
                {
                    var (ok, texts, next) = ParseArray(v, end);
                    if (ok)
                    {
                        count++;
                        var note = string.Join("\n\n", texts);
                        if (note.Length > 0) Result.Add((count, note));
                        p = next;
                    }
                    else p = Math.Max(next, v + 1);
                }
                else p = v;
            }
        }

        public void ScanIndexed(int start, int end, HashSet<string> names)
        {
            blockCommentUnclosedFrom = int.MaxValue;
            lineSearched = (0, -1);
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
                var nextP = Math.Max(p, q);
                var len = q - p;
                if (len is >= 5 and <= 16 && NameInitials.Contains(TextExtraction.Lower(b[p])))
                {
                    var lowered = new byte[len];
                    for (var k = 0; k < len; k++) lowered[k] = TextExtraction.Lower(b[p + k]);
                    if (names.Contains(Encoding.UTF8.GetString(lowered)) && IsDeclaration(p, start))
                    {
                        var eq = SkipTrivia(q, end);
                        if (eq + 1 < end && b[eq] == (byte)'=' && b[eq + 1] != (byte)'=')
                        {
                            var open = SkipTrivia(eq + 1, end);
                            if (open < end && b[open] == (byte)'{')
                                nextP = Math.Max(ReadIndexedObject(open, end), open + 1);
                        }
                    }
                }
                p = nextP;
            }
        }

        private bool IsDeclaration(int p, int scriptStart)
        {
            var k = p - 1;
            if (k >= scriptStart && b[k] == (byte)'.')
                return Word(k, scriptStart) is "window" or "globalThis" or "self";
            if (k < scriptStart || !TextExtraction.IsSpace(b[k])) return false;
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
                if (b[k] is (byte)'\'' or (byte)'"') { quote = b[k]; k++; }
                var number = 0;
                var digits = 0;
                while (k < end && b[k] is >= 48 and <= 57 && digits < 6) { number = number * 10 + (b[k] - 48); digits++; k++; }
                if (digits == 0) return k;
                if (quote != 0) { if (k >= end || b[k] != quote) return k; k++; }
                k = SkipTrivia(k, end);
                if (k >= end || b[k] != (byte)':') return k;
                k = SkipTrivia(k + 1, end);
                if (k >= end) return end;

                string? note = null;
                if (b[k] is (byte)'\'' or (byte)'"' or (byte)'`')
                {
                    var (ok, text, dynamic, next) = ParseString(k, end);
                    if (!ok) return Math.Max(next, k + 1);
                    note = dynamic ? null : NoteText(text);
                    k = next;
                }
                else if (b[k] == (byte)'[')
                {
                    var (ok, texts, next) = ParseArray(k, end);
                    if (!ok) return Math.Max(next, k + 1);
                    note = texts.Count == 0 ? null : string.Join("\n\n", texts);
                    k = next;
                }
                else return k;

                k = SkipTrivia(k, end);
                if (k >= end) return end;
                if (b[k] is not ((byte)',' or (byte)'}')) return k;
                if (note != null && !IsStageDirection(note)) Result.Add((number, note));
                if (b[k] == (byte)',') k++;
            }
        }

        private static bool IsStageDirection(string note) =>
            note.StartsWith('[') && note.EndsWith(']') && note.Count(c => c == '[') == 1;

        private (bool Ok, List<string> Texts, int Next) ParseArray(int s, int end)
        {
            var items = new List<string>();
            var k = s + 1;
            while (true)
            {
                k = SkipTrivia(k, end);
                if (k >= end) return (false, items, end);
                if (b[k] == (byte)']') return (true, items, k + 1);
                if (b[k] is not ((byte)'\'' or (byte)'"' or (byte)'`')) return (false, items, k);
                var (ok, text, dynamic, next) = ParseString(k, end);
                if (!ok) return (false, items, next);
                if (!dynamic && NoteText(text) is { } note) items.Add(note);
                k = SkipTrivia(next, end);
                if (k >= end) return (false, items, end);
                if (b[k] == (byte)',') k++;
                else if (b[k] != (byte)']') return (false, items, k);
            }
        }

        private (bool Ok, string Text, bool Dynamic, int Next) ParseString(int s, int end)
        {
            var quote = b[s];
            var isTemplate = quote == (byte)'`';
            var outBytes = new List<byte>();
            var dynamic = false;
            var k = s + 1;
            while (k < end)
            {
                var c = b[k];
                if (c == quote) return (true, Encoding.UTF8.GetString(outBytes.ToArray()), dynamic, k + 1);
                if (c == (byte)'\\')
                {
                    if (k + 1 >= end) return (false, "", false, end);
                    k = AppendEscape(k, end, outBytes);
                    continue;
                }
                if (c is 10 or 13)
                {
                    if (!isTemplate) return (false, "", false, k);
                    outBytes.Add(10);
                    k += c == 13 && k + 1 < end && b[k + 1] == 10 ? 2 : 1;
                    continue;
                }
                if (isTemplate && c == (byte)'$' && k + 1 < end && b[k + 1] == (byte)'{') dynamic = true;
                outBytes.Add(c);
                k++;
            }
            return (false, "", false, end);
        }

        private int AppendEscape(int k, int end, List<byte> outBytes)
        {
            var e = b[k + 1];
            switch (e)
            {
                case (byte)'n': outBytes.Add(10); break;
                case (byte)'r': outBytes.Add(13); break;
                case (byte)'t': outBytes.Add(9); break;
                case (byte)'b': outBytes.Add(8); break;
                case (byte)'f': outBytes.Add(12); break;
                case (byte)'v': outBytes.Add(11); break;
                case (byte)'0': outBytes.Add(0); break;
                case (byte)'x':
                    if (Hex(k + 2, 2, end) is { } hv) { AppendScalar(hv, outBytes); return k + 4; }
                    outBytes.Add(e);
                    break;
                case (byte)'u':
                    return AppendUnicodeEscape(k, end, outBytes);
                case 10: return k + 2;
                case 13: return k + 2 + (k + 2 < end && b[k + 2] == 10 ? 1 : 0);
                case 0xE2 when k + 3 < end && b[k + 2] == 0x80 && b[k + 3] is 0xA8 or 0xA9: return k + 4;
                default: outBytes.Add(e); break;
            }
            return k + 2;
        }

        private int AppendUnicodeEscape(int k, int end, List<byte> outBytes)
        {
            if (k + 2 < end && b[k + 2] == (byte)'{')
            {
                var j = k + 3;
                uint value = 0;
                var digits = 0;
                while (j < end && HexDigit(b[j]) is { } d && digits < 8) { value = (value << 4) | d; digits++; j++; }
                if (digits > 0 && j < end && b[j] == (byte)'}') { AppendScalar(value, outBytes); return j + 1; }
                outBytes.Add((byte)'u');
                return k + 2;
            }
            if (Hex(k + 2, 4, end) is not { } unit) { outBytes.Add((byte)'u'); return k + 2; }
            if (unit is >= 0xD800 and <= 0xDBFF)
            {
                if (k + 11 < end && b[k + 6] == (byte)'\\' && b[k + 7] == (byte)'u' &&
                    Hex(k + 8, 4, end) is { } low && low is >= 0xDC00 and <= 0xDFFF)
                {
                    AppendScalar(0x10000u + ((unit - 0xD800u) << 10) + (low - 0xDC00u), outBytes);
                    return k + 12;
                }
                AppendScalar(0xFFFD, outBytes);
            }
            else AppendScalar(unit, outBytes);
            return k + 6;
        }

        private uint? Hex(int k, int count, int end)
        {
            if (k + count > end) return null;
            uint value = 0;
            for (var j = k; j < k + count; j++)
            {
                if (HexDigit(b[j]) is not { } d) return null;
                value = (value << 4) | d;
            }
            return value;
        }

        private static uint? HexDigit(byte x) => x switch
        {
            >= 48 and <= 57 => (uint)(x - 48),
            >= 65 and <= 70 => (uint)(x - 55),
            >= 97 and <= 102 => (uint)(x - 87),
            _ => null,
        };

        private static void AppendScalar(uint value, List<byte> outBytes)
        {
            var rune = Rune.TryCreate((int)value, out var r) ? r : Rune.ReplacementChar;
            outBytes.AddRange(Encoding.UTF8.GetBytes(rune.ToString()));
        }

        private int SkipTrivia(int from, int end)
        {
            var k = from;
            while (k < end)
            {
                var c = b[k];
                if (TextExtraction.IsSpace(c)) k++;
                else if (c == (byte)'/' && k + 1 < end && b[k + 1] == (byte)'/') k = LineEnd(k, end);
                else if (c == (byte)'/' && k + 1 < end && b[k + 1] == (byte)'*')
                {
                    if (BlockCommentEnd(k, end) is not { } after) return end;
                    k = after;
                }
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
            var j = k + 2;
            while (j + 1 < end)
            {
                if (b[j] == (byte)'*' && b[j + 1] == (byte)'/') return j + 2;
                j++;
            }
            blockCommentUnclosedFrom = k;
            return null;
        }

        private static bool OpensComment(byte prev) =>
            prev == 0 || TextExtraction.IsSpace(prev) || prev is (byte)';' or (byte)',' or (byte)'{' or (byte)'}' or (byte)'(' or (byte)')' or (byte)'[' or (byte)']';

        private bool StartsMember(int quote, int scriptStart)
        {
            var k = quote - 1;
            while (k >= scriptStart && TextExtraction.IsSpace(b[k])) k--;
            return k < scriptStart || b[k] is (byte)'{' or (byte)',';
        }

        private bool Matches(byte[] literal, int p, int end)
        {
            if (p + literal.Length > end) return false;
            for (var k = 0; k < literal.Length; k++)
                if (b[p + k] != literal[k]) return false;
            return true;
        }

        private static bool IsIdentifierByte(byte x) => IsLetter(x) || x is >= 48 and <= 57 || x is (byte)'_' or (byte)'$' || x >= 0x80;

        private static string? NoteText(string raw)
        {
            var withoutTags = raw.Contains('<') ? HTMLText.Strip(raw) : raw;
            var text = TextExtraction.DecodeEntities(withoutTags).Trim();
            return text.Length == 0 ? null : text;
        }
    }

    private static string? ElementText(byte[] bytes, int start, int end)
    {
        if (start >= end) return null;
        var stripped = HTMLText.Strip(Encoding.UTF8.GetString(bytes, start, end - start));
        var decoded = TextExtraction.DecodeEntities(stripped);
        var lines = new List<string>();
        foreach (var line in decoded.Split('\n'))
        {
            var trimmed = line.Trim();
            if (trimmed.Length == 0 && (lines.Count == 0 || lines[^1].Length == 0)) continue;
            lines.Add(trimmed);
        }
        var text = string.Join("\n", lines).Trim();
        return text.Length == 0 ? null : text;
    }

    private static bool IsLetter(byte x) => x is (>= 65 and <= 90) or (>= 97 and <= 122);
    private static bool IsNameByte(byte x) => IsLetter(x) || x is >= 48 and <= 57 || x is (byte)':' or (byte)'-';
}
