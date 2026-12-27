using System.Text;
using System.Text.RegularExpressions;
using System.Xml;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>Pure text extraction from already-unzipped XML/HTML parts (docx, pptx, odt, deck HTML, plain text).</summary>
public static class TextExtraction
{
    public static List<string> DocxParagraphs(byte[] documentXml)
    {
        if (documentXml.Length == 0 || !XmlGuard.IsSafe(documentXml)) return new List<string>();
        try
        {
            var paragraphs = new List<string>();
            var buffers = new List<StringBuilder>();
            var stack = new List<string>();
            var inText = false;
            var fallbackDepth = 0;

            using var reader = CreateReader(documentXml);
            while (reader.Read())
            {
                if (reader.NodeType == XmlNodeType.Element)
                {
                    var name = reader.LocalName;
                    var empty = reader.IsEmptyElement;
                    switch (name)
                    {
                        case "p": buffers.Add(new StringBuilder()); break;
                        case "t": inText = true; break;
                        case "br":
                        case "cr":
                            if (fallbackDepth == 0 && buffers.Count > 0) buffers[^1].Append('\n');
                            break;
                        case "tab":
                            if (fallbackDepth == 0 && buffers.Count > 0 && stack.Count > 0 && stack[^1] == "r")
                                buffers[^1].Append(' ');
                            break;
                        case "Fallback": fallbackDepth++; break;
                    }
                    if (!empty) stack.Add(name);
                    else HandleEnd(name);
                }
                else if (reader.NodeType is XmlNodeType.Text or XmlNodeType.SignificantWhitespace or XmlNodeType.CDATA)
                {
                    if (inText && fallbackDepth == 0 && buffers.Count > 0)
                        buffers[^1].Append(reader.Value);
                }
                else if (reader.NodeType == XmlNodeType.EndElement)
                {
                    HandleEnd(reader.LocalName);
                }
            }
            return paragraphs;

            void HandleEnd(string name)
            {
                if (stack.Count > 0) stack.RemoveAt(stack.Count - 1);
                switch (name)
                {
                    case "t": inText = false; break;
                    case "Fallback": fallbackDepth = Math.Max(0, fallbackDepth - 1); break;
                    case "p":
                        if (buffers.Count == 0) break;
                        var text = buffers[^1].ToString().Trim();
                        buffers.RemoveAt(buffers.Count - 1);
                        if (fallbackDepth == 0 && text.Length > 0) paragraphs.Add(text);
                        break;
                }
            }
        }
        catch (XmlException)
        {
            return new List<string>();
        }
    }

    public static List<string> OdtParagraphs(byte[] contentXml)
    {
        if (contentXml.Length == 0 || !XmlGuard.IsSafe(contentXml)) return new List<string>();
        try
        {
            var paragraphs = new List<string>();
            StringBuilder? current = null;
            using var reader = CreateReader(contentXml);
            while (reader.Read())
            {
                if (reader.NodeType == XmlNodeType.Element)
                {
                    if (reader.LocalName is "p" or "h")
                    {
                        current = new StringBuilder();
                        if (reader.IsEmptyElement) current = null;
                    }
                    else if (reader.LocalName == "s" && current != null)
                    {
                        current.Append(' ');
                    }
                    else if (reader.LocalName == "line-break" && current != null)
                    {
                        current.Append('\n');
                    }
                }
                else if (reader.NodeType is XmlNodeType.Text or XmlNodeType.SignificantWhitespace or XmlNodeType.Whitespace)
                {
                    current?.Append(reader.Value);
                }
                else if (reader.NodeType == XmlNodeType.EndElement && reader.LocalName is "p" or "h" && current != null)
                {
                    var text = current.ToString().Trim();
                    if (text.Length > 0) paragraphs.Add(text);
                    current = null;
                }
            }
            return paragraphs;
        }
        catch (XmlException)
        {
            return new List<string>();
        }
    }

    public static List<(int Slide, string Notes)> PptxNotes(
        byte[] presentationXml,
        byte[] presentationRels,
        IReadOnlyDictionary<string, byte[]> notesByPath,
        IReadOnlyDictionary<string, byte[]> slideRelsByPath,
        IReadOnlyDictionary<string, byte[]>? slidesByPath = null)
    {
        if (presentationXml.Length == 0 || presentationRels.Length == 0) return new();
        var order = ReadSlideIds(presentationXml);
        var presRels = ReadRels(presentationRels);
        if (order == null || presRels == null) return new();

        var targetById = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var rel in presRels)
            if (!rel.IsExternal) targetById[rel.Id] = Resolve(rel.Target, "ppt");

        var result = new List<(int Slide, string Notes)>();
        var number = 0;       // the place in the slideshow, which skips hidden slides
        for (var i = 0; i < order.Count; i++)
        {
            if (!targetById.TryGetValue(order[i], out var slidePath)) { number++; continue; }
            var hidden = slidesByPath != null && Lookup(slidesByPath, slidePath) is { } xml && IsHidden(xml);
            if (!hidden) number++;
            var relsData = Lookup(slideRelsByPath, RelsPath(slidePath));
            var slideRels = relsData != null ? ReadRels(relsData) : null;
            var notesRel = slideRels?.FirstOrDefault(r => r.Type.EndsWith("/notesSlide", StringComparison.Ordinal) && !r.IsExternal);
            if (notesRel == null) continue;
            var notesData = Lookup(notesByPath, Resolve(notesRel.Target, DirectoryOf(slidePath)));
            if (notesData == null) continue;
            var body = NotesBody(notesData);
            if (body != null) result.Add((hidden ? 0 : number, body));
        }
        return result;
    }

    private static bool IsHidden(byte[] slideXml) =>
        Regex.IsMatch(Encoding.UTF8.GetString(slideXml, 0, Math.Min(slideXml.Length, 2000)), "<p:sld\\b[^>]*\\sshow=\"(0|false)\"");

    public static List<(int Slide, string Notes)> DeckNotesList(string html)
    {
        var bytes = Encoding.UTF8.GetBytes(html);
        var session = SessionDeckNotes(bytes);
        if (session.Count > 0) return session;
        var markup = DeckNotes.MarkupNotes(bytes);
        if (markup.Count > 0) return markup;
        var talkTrack = DeckNotes.TalkTrackNotes(bytes);
        if (talkTrack.Count > 0) return talkTrack;
        var keyed = DeckNotes.ScriptNotes(bytes);
        if (keyed.Count > 0) return keyed;
        return DeckNotes.CueMapNotes(bytes);
    }

    public static string? DecodeText(byte[] data)
    {
        if (data.Length == 0) return null;
        var utf8Strict = new UTF8Encoding(false, true);
        try
        {
            if (data.Length >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF)
                return utf8Strict.GetString(data, 3, data.Length - 3);
            return utf8Strict.GetString(data);
        }
        catch (DecoderFallbackException) { }

        if (data.Length >= 2)
        {
            var le = data[0] == 0xFF && data[1] == 0xFE;
            var be = data[0] == 0xFE && data[1] == 0xFF;
            if (le || be)
            {
                var len = data.Length - 2;
                if (len % 2 == 1) len--;
                return (le ? Encoding.Unicode : Encoding.BigEndianUnicode).GetString(data, 2, len);
            }
        }
        return Encoding.Latin1.GetString(data);
    }

    private static List<(int Slide, string Notes)> SessionDeckNotes(byte[] bytes)
    {
        var result = new List<(int Slide, string Notes)>();
        var slideCount = 0;
        var i = 0;
        while (i < bytes.Length)
        {
            if (bytes[i] != (byte)'<') { i++; continue; }
            if (Matches("<!--", bytes, i))
            {
                if (Find("-->", bytes, i + 4) is not { } end) break;
                i = end + 3;
                continue;
            }
            if (RawTextTag(bytes, i) is { } raw)
            {
                if (Find("</" + raw, bytes, i + 1 + raw.Length) is not { } close) break;
                i = close + 2 + raw.Length;
                continue;
            }
            if (IsOpenTag("section", bytes, i))
            {
                if (ParseTag(bytes, i + 1 + "section".Length) is not { } tag) break;
                i = tag.End;
                var classes = tag.Attributes.TryGetValue("class", out var cls) ? cls.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries) : Array.Empty<string>();
                if (!classes.Contains("slide", StringComparer.Ordinal)) continue;
                slideCount++;
                if (tag.Attributes.TryGetValue("data-notes", out var val))
                {
                    var notes = DecodeEntities(val).Trim();
                    if (notes.Length > 0) result.Add((slideCount, notes));
                }
                continue;
            }
            i++;
        }
        return result;
    }

    internal static XmlReader CreateReader(byte[] data)
    {
        var settings = new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, IgnoreComments = true };
        return XmlReader.Create(new MemoryStream(data, writable: false), settings);
    }

    private sealed record Rel(string Id, string Type, string Target, bool IsExternal);

    private static List<string>? ReadSlideIds(byte[] data)
    {
        if (!XmlGuard.IsSafe(data)) return null;
        try
        {
            var ids = new List<string>();
            using var reader = CreateReader(data);
            while (reader.Read())
            {
                if (reader.NodeType == XmlNodeType.Element && reader.LocalName == "sldId")
                {
                    var rid = reader.GetAttribute("r:id") ?? reader.GetAttribute("id", "http://schemas.openxmlformats.org/officeDocument/2006/relationships");
                    if (rid != null) ids.Add(rid);
                }
            }
            return ids;
        }
        catch (XmlException) { return null; }
    }

    private static List<Rel>? ReadRels(byte[] data)
    {
        if (!XmlGuard.IsSafe(data)) return null;
        try
        {
            var list = new List<Rel>();
            using var reader = CreateReader(data);
            while (reader.Read())
            {
                if (reader.NodeType == XmlNodeType.Element && reader.LocalName == "Relationship")
                {
                    var id = reader.GetAttribute("Id");
                    var target = reader.GetAttribute("Target");
                    if (id == null || target == null) continue;
                    list.Add(new Rel(id, reader.GetAttribute("Type") ?? "", target, reader.GetAttribute("TargetMode") == "External"));
                }
            }
            return list;
        }
        catch (XmlException) { return null; }
    }

    private static string? NotesBody(byte[] data)
    {
        if (!XmlGuard.IsSafe(data)) return null;
        try
        {
            var paragraphs = new List<string>();
            var shapeParagraphs = new List<string>();
            var inShape = false;
            string? placeholder = null;
            StringBuilder? buf = null;
            var inText = false;
            using var reader = CreateReader(data);
            while (reader.Read())
            {
                if (reader.NodeType == XmlNodeType.Element)
                {
                    var name = reader.LocalName;
                    var empty = reader.IsEmptyElement;
                    switch (name)
                    {
                        case "sp": inShape = true; placeholder = null; shapeParagraphs.Clear(); break;
                        case "ph": if (inShape) placeholder = reader.GetAttribute("type") ?? ""; break;
                        case "p": if (inShape) buf = new StringBuilder(); break;
                        case "t": inText = true; break;
                        case "br": buf?.Append('\n'); break;
                    }
                    if (empty) End(name);
                }
                else if (reader.NodeType is XmlNodeType.Text or XmlNodeType.SignificantWhitespace or XmlNodeType.CDATA)
                {
                    if (inText && buf != null) buf.Append(reader.Value);
                }
                else if (reader.NodeType == XmlNodeType.EndElement) End(reader.LocalName);
            }
            var joined = string.Join("\n", paragraphs).Trim();
            return joined.Length == 0 ? null : joined;

            void End(string name)
            {
                switch (name)
                {
                    case "t": inText = false; break;
                    case "p":
                        if (buf != null) { shapeParagraphs.Add(buf.ToString()); buf = null; }
                        break;
                    case "sp":
                        if (placeholder == "body") paragraphs.AddRange(shapeParagraphs);
                        inShape = false;
                        placeholder = null;
                        shapeParagraphs.Clear();
                        break;
                }
            }
        }
        catch (XmlException) { return null; }
    }

    private static string Resolve(string target, string baseDir)
    {
        var parts = target.StartsWith('/') ? new List<string>() : baseDir.Split('/', StringSplitOptions.RemoveEmptyEntries).ToList();
        foreach (var piece in target.Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            if (piece == ".") continue;
            if (piece == "..") { if (parts.Count > 0) parts.RemoveAt(parts.Count - 1); }
            else parts.Add(piece);
        }
        return string.Join("/", parts);
    }

    private static string DirectoryOf(string path)
    {
        var slash = path.LastIndexOf('/');
        return slash < 0 ? "" : path[..slash];
    }

    private static string RelsPath(string path)
    {
        var slash = path.LastIndexOf('/');
        return slash < 0 ? $"_rels/{path}.rels" : $"{path[..slash]}/_rels/{path[(slash + 1)..]}.rels";
    }

    private static byte[]? Lookup(IReadOnlyDictionary<string, byte[]> dict, string path) =>
        dict.TryGetValue(path, out var d) ? d : dict.TryGetValue("/" + path, out var d2) ? d2 : null;

    internal static byte Lower(byte b) => b is >= 65 and <= 90 ? (byte)(b + 32) : b;
    internal static bool IsSpace(byte b) => b is 32 or 9 or 10 or 13 or 12;

    internal static bool Matches(string literal, byte[] bytes, int i)
    {
        var lit = Encoding.UTF8.GetBytes(literal);
        if (i + lit.Length > bytes.Length) return false;
        for (var k = 0; k < lit.Length; k++)
            if (Lower(bytes[i + k]) != Lower(lit[k])) return false;
        return true;
    }

    internal static int? Find(string literal, byte[] bytes, int start)
    {
        var lit = Encoding.UTF8.GetBytes(literal).Select(Lower).ToArray();
        if (lit.Length == 0 || bytes.Length < lit.Length || start > bytes.Length - lit.Length) return null;
        var first = lit[0];
        var last = bytes.Length - lit.Length;
        for (var i = Math.Max(start, 0); i <= last; i++)
        {
            if (Lower(bytes[i]) != first) continue;
            var k = 1;
            while (k < lit.Length && Lower(bytes[i + k]) == lit[k]) k++;
            if (k == lit.Length) return i;
        }
        return null;
    }

    internal static bool IsOpenTag(string name, byte[] bytes, int i)
    {
        if (!Matches("<" + name, bytes, i)) return false;
        var after = i + 1 + name.Length;
        return after < bytes.Length && (IsSpace(bytes[after]) || bytes[after] is (byte)'/' or (byte)'>');
    }

    internal static string? RawTextTag(byte[] bytes, int i)
    {
        if (IsOpenTag("script", bytes, i)) return "script";
        if (IsOpenTag("style", bytes, i)) return "style";
        return null;
    }

    internal static (Dictionary<string, string> Attributes, int End)? ParseTag(byte[] bytes, int nameStart)
    {
        var n = bytes.Length;
        var j = nameStart;
        var attrs = new Dictionary<string, string>(StringComparer.Ordinal);
        while (j < n)
        {
            while (j < n && (IsSpace(bytes[j]) || bytes[j] == (byte)'/')) j++;
            if (j >= n) return null;
            if (bytes[j] == (byte)'>') return (attrs, j + 1);

            var nb = j;
            while (j < n && !IsSpace(bytes[j]) && bytes[j] is not ((byte)'=' or (byte)'>' or (byte)'/')) j++;
            var name = Encoding.UTF8.GetString(bytes, nb, j - nb).ToLowerInvariant();
            while (j < n && IsSpace(bytes[j])) j++;

            var value = "";
            if (j < n && bytes[j] == (byte)'=')
            {
                j++;
                while (j < n && IsSpace(bytes[j])) j++;
                if (j >= n) return null;
                var quote = bytes[j];
                if (quote is (byte)'"' or (byte)'\'')
                {
                    j++;
                    var vb = j;
                    while (j < n && bytes[j] != quote) j++;
                    if (j >= n) return null;
                    value = Encoding.UTF8.GetString(bytes, vb, j - vb);
                    j++;
                }
                else
                {
                    var vb = j;
                    while (j < n && !IsSpace(bytes[j]) && bytes[j] != (byte)'>') j++;
                    value = Encoding.UTF8.GetString(bytes, vb, j - vb);
                }
            }
            if (name.Length > 0 && !attrs.ContainsKey(name)) attrs[name] = value;
        }
        return null;
    }

    private static readonly Dictionary<string, string> NamedEntities = new(StringComparer.Ordinal)
    {
        ["amp"] = "&", ["lt"] = "<", ["gt"] = ">", ["quot"] = "\"", ["apos"] = "'", ["nbsp"] = " ",
    };

    public static string DecodeEntities(string s)
    {
        if (!s.Contains('&')) return s;
        var sb = new StringBuilder(s.Length);
        var i = 0;
        while (i < s.Length)
        {
            if (s[i] == '&')
            {
                var k = i + 1;
                while (k < s.Length && k - i <= 10 && s[k] != ';' && s[k] != '&') k++;
                if (k < s.Length && s[k] == ';')
                {
                    var token = s.Substring(i + 1, k - i - 1);
                    string? replacement = null;
                    if (token.StartsWith("#x", StringComparison.OrdinalIgnoreCase) &&
                        uint.TryParse(token.AsSpan(2), System.Globalization.NumberStyles.HexNumber, null, out var hx) &&
                        Rune.TryCreate((int)hx, out var hr))
                    {
                        replacement = hr.ToString();
                    }
                    else if (token.StartsWith('#') &&
                        uint.TryParse(token.AsSpan(1), out var dec) &&
                        Rune.TryCreate((int)dec, out var dr))
                    {
                        replacement = dr.ToString();
                    }
                    else
                    {
                        NamedEntities.TryGetValue(token, out replacement);
                    }
                    if (replacement != null)
                    {
                        sb.Append(replacement);
                        i = k + 1;
                        continue;
                    }
                }
            }
            sb.Append(s[i++]);
        }
        return sb.ToString();
    }
}

public static class ImportAssembler
{
    public static string RawFromSlides(IEnumerable<(int Slide, string Notes)> slides) =>
        string.Join("\n\n", slides.Select(s => (s.Slide == 0 ? "# Hidden slide" : $"# Slide {s.Slide}") + $"\n\n{s.Notes}"));
}
