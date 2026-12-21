using System.Text;
using System.Xml;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>
/// Pure text extraction from already-unzipped file parts (a port of the Mac's TextExtraction.swift). The zip reading is in <see cref="ZipParts"/>;
/// everything here takes bytes or a string and returns text. Corrupt or empty input never throws: it gives an empty list (or null for DecodeText).
/// </summary>
public static class TextExtraction
{
    // ---- Word

    /// <summary>
    /// Paragraphs of a word/document.xml, in document order. Runs (w:t) are joined with nothing between, w:br and w:cr become a newline,
    /// whitespace-only paragraphs are dropped, and deleted runs (w:delText) and mc:Fallback duplicates are ignored. Malformed XML gives [].
    /// </summary>
    public static List<string> DocxParagraphs(byte[] documentXml)
    {
        if (documentXml.Length == 0) return new();
        var paragraphs = new List<string>();
        var stack = new List<string>();
        var buffers = new List<StringBuilder>();
        var inText = false; var fallbackDepth = 0;
        bool Active() => fallbackDepth == 0 && buffers.Count > 0;
        try
        {
            using var r = Reader(documentXml);
            while (r.Read())
            {
                switch (r.NodeType)
                {
                    case XmlNodeType.Element:
                    {
                        var name = r.LocalName; var empty = r.IsEmptyElement;
                        switch (name)
                        {
                            case "p": buffers.Add(new StringBuilder()); break;
                            case "t": inText = true; break;
                            case "br": case "cr": if (Active()) buffers[^1].Append('\n'); break;
                            case "tab": if (Active() && stack.Count > 0 && stack[^1] == "r") buffers[^1].Append(' '); break;
                            case "Fallback": fallbackDepth++; break;
                        }
                        stack.Add(name);
                        if (empty) End(name);
                        break;
                    }
                    case XmlNodeType.EndElement: End(r.LocalName); break;
                    case XmlNodeType.Text: case XmlNodeType.CDATA: case XmlNodeType.SignificantWhitespace: case XmlNodeType.Whitespace:
                        if (inText && Active()) buffers[^1].Append(r.Value);
                        break;
                }
            }
        }
        catch (XmlException) { return new(); }
        return paragraphs;

        void End(string name)
        {
            if (stack.Count > 0) stack.RemoveAt(stack.Count - 1);
            switch (name)
            {
                case "t": inText = false; break;
                case "Fallback": fallbackDepth = Math.Max(0, fallbackDepth - 1); break;
                case "p":
                    if (buffers.Count == 0) break;
                    var text = buffers[^1].ToString(); buffers.RemoveAt(buffers.Count - 1);
                    var trimmed = text.Trim();
                    if (fallbackDepth == 0 && trimmed.Length > 0) paragraphs.Add(trimmed);
                    break;
            }
        }
    }

    /// <summary>
    /// Paragraphs of an OpenDocument content.xml (text:p and text:h), in order; text:line-break is a newline, text:s a space, text:tab a space.
    /// Office annotations are skipped. Malformed XML gives [].
    /// </summary>
    public static List<string> OdtParagraphs(byte[] contentXml)
    {
        if (contentXml.Length == 0) return new();
        var paragraphs = new List<string>();
        var buffers = new List<StringBuilder>();
        var skip = 0;
        try
        {
            using var r = Reader(contentXml);
            while (r.Read())
            {
                if (r.NodeType == XmlNodeType.Element)
                {
                    var name = r.LocalName; var empty = r.IsEmptyElement;
                    if (name is "annotation" or "note-citation") { if (!empty) skip++; continue; }
                    if (skip > 0) continue;
                    switch (name)
                    {
                        case "p": case "h": if (!empty) buffers.Add(new StringBuilder()); break;
                        case "line-break": if (buffers.Count > 0) buffers[^1].Append('\n'); break;
                        case "s":
                            var count = int.TryParse(r.GetAttribute("text:c") ?? r.GetAttribute("c"), out var c) ? Math.Clamp(c, 1, 100) : 1;
                            if (buffers.Count > 0) buffers[^1].Append(' ', count);
                            break;
                        case "tab": if (buffers.Count > 0) buffers[^1].Append(' '); break;
                    }
                }
                else if (r.NodeType == XmlNodeType.EndElement)
                {
                    if (r.LocalName is "annotation" or "note-citation") { skip = Math.Max(0, skip - 1); continue; }
                    if (skip > 0) continue;
                    if (r.LocalName is "p" or "h" && buffers.Count > 0)
                    {
                        var t = buffers[^1].ToString().Trim(); buffers.RemoveAt(buffers.Count - 1);
                        if (t.Length > 0) { if (buffers.Count > 0) buffers[^1].Append(t).Append(' '); else paragraphs.Add(t); }
                    }
                }
                else if (r.NodeType is XmlNodeType.Text or XmlNodeType.CDATA or XmlNodeType.Whitespace or XmlNodeType.SignificantWhitespace)
                {
                    if (skip == 0 && buffers.Count > 0) buffers[^1].Append(r.Value);
                }
            }
        }
        catch (XmlException) { return new(); }
        return paragraphs;
    }

    // ---- PowerPoint

    private sealed record Relationship(string Id, string Type, string Target, bool IsExternal);

    /// <summary>
    /// Speaker notes of a .pptx, in the slide order given by presentation.xml (not file order). Path keys are zip-root-relative, as in the archive
    /// (ppt/notesSlides/notesSlide1.xml, ppt/slides/_rels/slide1.xml.rels); a leading slash is tolerated. Slide is the 1-based position in the
    /// presentation. Slides with no notes, or only whitespace, are omitted; a missing or corrupt part drops only that slide.
    /// </summary>
    public static List<(int Slide, string Notes)> PptxNotes(byte[] presentationXml, byte[] presentationRels,
        IReadOnlyDictionary<string, byte[]> notesByPath, IReadOnlyDictionary<string, byte[]> slideRelsByPath)
    {
        var result = new List<(int, string)>();
        if (presentationXml.Length == 0 || presentationRels.Length == 0) return result;
        var order = IdList(presentationXml);
        var rels = Rels(presentationRels);
        if (order == null || rels == null) return result;
        var targetById = new Dictionary<string, string>();
        foreach (var rel in rels) if (!rel.IsExternal) targetById[rel.Id] = Resolve(rel.Target, "ppt");
        for (var offset = 0; offset < order.Count; offset++)
        {
            if (!targetById.TryGetValue(order[offset], out var slidePath)) continue;
            if (Lookup(slideRelsByPath, RelsPath(slidePath)) is not { } slideRelsData || Rels(slideRelsData) is not { } slideRels) continue;
            var notesRel = slideRels.FirstOrDefault(x => x.Type.EndsWith("/notesSlide", StringComparison.Ordinal) && !x.IsExternal);
            if (notesRel == null) continue;
            if (Lookup(notesByPath, Resolve(notesRel.Target, Directory(slidePath))) is not { } notesData || NotesBody(notesData) is not { } notes) continue;
            result.Add((offset + 1, notes));
        }
        return result;
    }

    private static XmlReader Reader(byte[] data) => XmlReader.Create(new MemoryStream(data), new XmlReaderSettings
    {
        DtdProcessing = DtdProcessing.Ignore, XmlResolver = null, IgnoreComments = true, IgnoreProcessingInstructions = true, CheckCharacters = false,
    });

    private static List<string>? IdList(byte[] data)
    {
        var ids = new List<string>();
        try
        {
            using var r = Reader(data);
            while (r.Read())
            {
                if (r.NodeType != XmlNodeType.Element || r.LocalName != "sldId") continue;
                string? rid = r.GetAttribute("r:id");
                if (rid == null && r.MoveToFirstAttribute())
                {
                    do { if (r.Name.EndsWith(":id", StringComparison.Ordinal)) { rid = r.Value; break; } } while (r.MoveToNextAttribute());
                    r.MoveToElement();
                }
                if (rid != null) ids.Add(rid);
            }
        }
        catch (XmlException) { return null; }
        return ids;
    }

    private static List<Relationship>? Rels(byte[] data)
    {
        var list = new List<Relationship>();
        try
        {
            using var r = Reader(data);
            while (r.Read())
            {
                if (r.NodeType != XmlNodeType.Element || r.LocalName != "Relationship") continue;
                var id = r.GetAttribute("Id"); var target = r.GetAttribute("Target");
                if (id == null || target == null) continue;
                list.Add(new Relationship(id, r.GetAttribute("Type") ?? "", target, r.GetAttribute("TargetMode") == "External"));
            }
        }
        catch (XmlException) { return null; }
        return list;
    }

    /// <summary>The text of the body placeholder of one notes slide, trimmed; null if it has none or is only whitespace.</summary>
    private static string? NotesBody(byte[] data)
    {
        var paragraphs = new List<string>();
        var inShape = false; string? placeholderType = null; var shapeParagraphs = new List<string>();
        StringBuilder? buffer = null; var inText = false;
        try
        {
            using var r = Reader(data);
            while (r.Read())
            {
                if (r.NodeType == XmlNodeType.Element)
                {
                    var name = r.LocalName; var empty = r.IsEmptyElement;
                    switch (name)
                    {
                        case "sp": inShape = true; placeholderType = null; shapeParagraphs = new(); break;
                        case "ph": if (inShape) placeholderType = r.GetAttribute("type") ?? ""; break;
                        case "p": if (inShape) buffer = new StringBuilder(); break;
                        case "t": inText = true; break;
                        case "br": buffer?.Append('\n'); break;
                    }
                    if (empty) End(name);
                }
                else if (r.NodeType == XmlNodeType.EndElement) End(r.LocalName);
                else if (r.NodeType is XmlNodeType.Text or XmlNodeType.CDATA or XmlNodeType.Whitespace or XmlNodeType.SignificantWhitespace)
                {
                    if (inText) buffer?.Append(r.Value);
                }
            }
        }
        catch (XmlException) { return null; }
        var text = string.Join("\n", paragraphs).Trim();
        return text.Length == 0 ? null : text;

        void End(string name)
        {
            switch (name)
            {
                case "t": inText = false; break;
                case "p": if (buffer != null) { shapeParagraphs.Add(buffer.ToString()); buffer = null; } break;
                case "sp":
                    if (placeholderType == "body") paragraphs.AddRange(shapeParagraphs);
                    inShape = false; placeholderType = null; shapeParagraphs = new();
                    break;
            }
        }
    }

    /// <summary>Zip-root-relative path of a relationship target found in a part under <paramref name="baseDir"/>.</summary>
    internal static string Resolve(string target, string baseDir)
    {
        var parts = target.StartsWith('/') ? new List<string>() : baseDir.Split('/', StringSplitOptions.RemoveEmptyEntries).ToList();
        foreach (var piece in target.Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            if (piece == ".") continue;
            if (piece == "..") { if (parts.Count > 0) parts.RemoveAt(parts.Count - 1); continue; }
            parts.Add(piece);
        }
        return string.Join("/", parts);
    }

    private static string Directory(string path) { var i = path.LastIndexOf('/'); return i < 0 ? "" : path[..i]; }

    private static string RelsPath(string path)
    {
        var i = path.LastIndexOf('/');
        return i < 0 ? $"_rels/{path}.rels" : $"{path[..i]}/_rels/{path[(i + 1)..]}.rels";
    }

    private static byte[]? Lookup(IReadOnlyDictionary<string, byte[]> d, string path) =>
        d.TryGetValue(path, out var v) ? v : d.TryGetValue("/" + path, out var w) ? w : null;

    // ---- Deck HTML

    /// <summary>
    /// Speaker notes from an HTML deck, from the first of these that finds any: session-deck data-notes on section.slide, notes written as HTML,
    /// a talk track keyed by slide number, a notes key in a script, a notes map keyed by slide number. [] when the page has none (see DeckNotes).
    /// </summary>
    public static List<(int Slide, string Notes)> DeckNotes(string html)
    {
        var bytes = Encoding.UTF8.GetBytes(html);
        var sessionDeck = SessionDeckNotes(bytes);
        if (sessionDeck.Count > 0) return sessionDeck;
        var markup = Teleprompter.DeckNotes.MarkupNotes(bytes);
        if (markup.Count > 0) return markup;
        var talk = Teleprompter.DeckNotes.TalkTrackNotes(bytes);
        if (talk.Count > 0) return talk;
        var keyed = Teleprompter.DeckNotes.ScriptNotes(bytes);
        if (keyed.Count > 0) return keyed;
        return Teleprompter.DeckNotes.CueMapNotes(bytes);
    }

    private static List<(int Slide, string Notes)> SessionDeckNotes(byte[] bytes)
    {
        var n = bytes.Length; var result = new List<(int, string)>(); var slideCount = 0; var i = 0;
        while (i < n)
        {
            if (bytes[i] != (byte)'<') { i++; continue; }
            if (Matches("<!--", bytes, i))
            {
                if (Find("-->", bytes, i + 4) is not { } end) break;
                i = end + 3; continue;
            }
            if (RawTextTag(bytes, i) is { } raw)
            {
                if (Find("</" + raw, bytes, i + 1 + raw.Length) is not { } close) break;
                i = close + 2 + raw.Length; continue;
            }
            if (IsOpenTag("section", bytes, i))
            {
                if (ParseTag(bytes, i + 1 + "section".Length) is not { } tag) break;
                i = tag.End;
                var classes = (tag.Attributes.GetValueOrDefault("class") ?? "").Split(ScriptStats.Whitespace, StringSplitOptions.RemoveEmptyEntries);
                if (!classes.Contains("slide")) continue;
                slideCount++;
                if (tag.Attributes.TryGetValue("data-notes", out var value))
                {
                    var notes = DecodeEntities(value).Trim();
                    if (notes.Length > 0) result.Add((slideCount, notes));
                }
                continue;
            }
            i++;
        }
        return result;
    }

    // ---- Plain text

    private static readonly Encoding StrictUtf8 = new UTF8Encoding(false, true);

    /// <summary>
    /// Decodes the bytes of a text file: UTF-8 (a leading BOM is dropped), then UTF-16 when it starts with a BOM, then Windows-1252
    /// (falling back to Latin-1 for the bytes 1252 leaves undefined). Only empty data gives null.
    /// </summary>
    public static string? DecodeText(byte[] data)
    {
        if (data.Length == 0) return null;
        try
        {
            if (data.Length >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF) return StrictUtf8.GetString(data, 3, data.Length - 3);
            return StrictUtf8.GetString(data);
        }
        catch (DecoderFallbackException) { }
        if (data.Length >= 2)
        {
            var le = data[0] == 0xFF && data[1] == 0xFE; var be = data[0] == 0xFE && data[1] == 0xFF;
            if (le || be)
            {
                var len = (data.Length - 2) / 2 * 2;
                try { return (le ? new UnicodeEncoding(false, false, true) : new UnicodeEncoding(true, false, true)).GetString(data, 2, len); }
                catch (DecoderFallbackException) { }
            }
        }
        return Windows1252(data);
    }

    private static readonly char[] Cp1252High =
    {
        '\u20AC', '\u0081', '\u201A', '\u0192', '\u201E', '\u2026', '\u2020', '\u2021', '\u02C6', '\u2030', '\u0160', '\u2039', '\u0152', '\u008D', '\u017D', '\u008F',
        '\u0090', '\u2018', '\u2019', '\u201C', '\u201D', '\u2022', '\u2013', '\u2014', '\u02DC', '\u2122', '\u0161', '\u203A', '\u0153', '\u009D', '\u017E', '\u0178',
    };

    /// <summary>Windows-1252 without needing the code pages provider (the five undefined bytes read as Latin-1).</summary>
    private static string Windows1252(byte[] data)
    {
        var chars = new char[data.Length];
        for (var i = 0; i < data.Length; i++) { var b = data[i]; chars[i] = b >= 0x80 && b <= 0x9F ? Cp1252High[b - 0x80] : (char)b; }
        return new string(chars);
    }

    // ---- HTML scanning helpers (shared with DeckNotes and HtmlText)

    internal static byte Lower(byte b) => b >= 65 && b <= 90 ? (byte)(b + 32) : b;
    internal static bool IsSpace(byte b) => b == 32 || b == 9 || b == 10 || b == 13 || b == 12;

    /// <summary>Case-insensitive prefix match of an ASCII literal at <paramref name="i"/>.</summary>
    internal static bool Matches(string literal, byte[] bytes, int i)
    {
        if (i < 0 || i + literal.Length > bytes.Length) return false;
        for (var k = 0; k < literal.Length; k++) if (Lower(bytes[i + k]) != Lower((byte)literal[k])) return false;
        return true;
    }

    internal static int? Find(string literal, byte[] bytes, int start)
    {
        if (literal.Length == 0 || bytes.Length < literal.Length || start > bytes.Length - literal.Length) return null;
        var lit = literal.Select(c => Lower((byte)c)).ToArray();
        var first = lit[0]; var last = bytes.Length - lit.Length;
        for (var i = Math.Max(start, 0); i <= last; i++)
        {
            if (Lower(bytes[i]) != first) continue;
            var k = 1;
            while (k < lit.Length && Lower(bytes[i + k]) == lit[k]) k++;
            if (k == lit.Length) return i;
        }
        return null;
    }

    /// <summary>&lt;name followed by whitespace, / or &gt;.</summary>
    internal static bool IsOpenTag(string name, byte[] bytes, int i)
    {
        if (!Matches("<" + name, bytes, i)) return false;
        var after = i + 1 + name.Length;
        if (after >= bytes.Length) return false;
        return IsSpace(bytes[after]) || bytes[after] == (byte)'/' || bytes[after] == (byte)'>';
    }

    internal static string? RawTextTag(byte[] bytes, int i)
    {
        foreach (var name in new[] { "script", "style" }) if (IsOpenTag(name, bytes, i)) return name;
        return null;
    }

    internal sealed record Tag(Dictionary<string, string> Attributes, int End);

    /// <summary>
    /// Parses attributes from just after the tag name to the closing &gt;, respecting quoted values (a &gt; inside a quoted value does not end the tag).
    /// Null when the tag is cut off.
    /// </summary>
    internal static Tag? ParseTag(byte[] bytes, int nameStart)
    {
        var n = bytes.Length; var j = nameStart; var attributes = new Dictionary<string, string>();
        while (j < n)
        {
            while (j < n && (IsSpace(bytes[j]) || bytes[j] == (byte)'/')) j++;
            if (j >= n) return null;
            if (bytes[j] == (byte)'>') return new Tag(attributes, j + 1);
            var nameBegin = j;
            while (j < n && !IsSpace(bytes[j]) && bytes[j] != (byte)'=' && bytes[j] != (byte)'>' && bytes[j] != (byte)'/') j++;
            var name = Encoding.UTF8.GetString(bytes, nameBegin, j - nameBegin).ToLowerInvariant();
            while (j < n && IsSpace(bytes[j])) j++;
            var value = "";
            if (j < n && bytes[j] == (byte)'=')
            {
                j++;
                while (j < n && IsSpace(bytes[j])) j++;
                if (j >= n) return null;
                var quote = bytes[j];
                if (quote == (byte)'"' || quote == (byte)'\'')
                {
                    j++; var vb = j;
                    while (j < n && bytes[j] != quote) j++;
                    if (j >= n) return null;
                    value = Encoding.UTF8.GetString(bytes, vb, j - vb); j++;
                }
                else
                {
                    var vb = j;
                    while (j < n && !IsSpace(bytes[j]) && bytes[j] != (byte)'>') j++;
                    value = Encoding.UTF8.GetString(bytes, vb, j - vb);
                }
            }
            if (name.Length > 0 && !attributes.ContainsKey(name)) attributes[name] = value;
        }
        return null;
    }

    private static readonly Dictionary<string, string> Named = new() { ["amp"] = "&", ["lt"] = "<", ["gt"] = ">", ["quot"] = "\"", ["apos"] = "'", ["nbsp"] = " " };

    /// <summary>
    /// Decodes numeric (&amp;#10;, &amp;#x41;) and the common named entities, in a single left-to-right pass, so &amp;amp;quot; becomes the text &amp;quot;.
    /// Works on Unicode scalars, as the Mac's does.
    /// </summary>
    internal static string DecodeEntities(string s)
    {
        if (!s.Contains('&')) return s;
        var scalars = new List<int>();
        for (var x = 0; x < s.Length; x++)
        {
            if (char.IsHighSurrogate(s[x]) && x + 1 < s.Length && char.IsLowSurrogate(s[x + 1])) { scalars.Add(char.ConvertToUtf32(s[x], s[x + 1])); x++; }
            else scalars.Add(s[x]);
        }
        var sb = new StringBuilder();
        var i = 0;
        while (i < scalars.Count)
        {
            var c = scalars[i];
            if (c == '&')
            {
                var k = i + 1;
                while (k < scalars.Count && k - i <= 10 && scalars[k] != ';' && scalars[k] != '&') k++;
                if (k < scalars.Count && scalars[k] == ';')
                {
                    var token = new StringBuilder(); for (var q = i + 1; q < k; q++) Append(token, scalars[q]);
                    var t = token.ToString();
                    string? replacement = null;
                    if (t.StartsWith("#x") || t.StartsWith("#X")) replacement = Scalar(t[2..], 16);
                    else if (t.StartsWith('#')) replacement = Scalar(t[1..], 10);
                    else Named.TryGetValue(t, out replacement);
                    if (replacement != null) { sb.Append(replacement); i = k + 1; continue; }
                }
            }
            Append(sb, c);
            i++;
        }
        return sb.ToString();

        static string? Scalar(string digits, int radix)
        {
            if (digits.Length == 0 || digits.Any(ch => !Uri.IsHexDigit(ch)) || (radix == 10 && digits.Any(ch => !char.IsAsciiDigit(ch)))) return null;
            try
            {
                var v = Convert.ToUInt32(digits, radix);
                if (v > 0x10FFFF || (v >= 0xD800 && v <= 0xDFFF)) return null;
                return char.ConvertFromUtf32((int)v);
            }
            catch (OverflowException) { return null; }
        }
    }

    private static void Append(StringBuilder sb, int scalar)
    {
        if (scalar > 0xFFFF) sb.Append(char.ConvertFromUtf32(scalar)); else sb.Append((char)scalar);
    }
}

/// <summary>Turns per-slide notes into one raw script that ScriptCleaner treats as sections.</summary>
public static class ImportAssembler
{
    /// <summary>A Markdown heading "# Slide N", a blank line, then that slide's notes; slides separated by a blank line.</summary>
    public static string Raw(IEnumerable<(int Slide, string Notes)> slides) => string.Join("\n\n", slides.Select(s => $"# Slide {s.Slide}\n\n{s.Notes}"));
}
